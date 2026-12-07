#!/usr/bin/env python3
# /// script
# requires-python = ">=3.10"
# dependencies = [
#     "PySide6-Essentials>=6.7",
# ]
# ///
"""Cross-platform PokePad Remote build, test, live device log, and Git release studio."""

from __future__ import annotations

import argparse
import ctypes
import json
import os
import platform
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Callable

ROOT_DIR = Path(__file__).resolve().parent
SYSTEM = platform.system()  # "Windows", "Darwin", "Linux"
ARCH = platform.machine()   # e.g. "AMD64", "x86_64", "arm64"

if SYSTEM == "Darwin":
    _path_parts = os.environ.get("PATH", "").split(os.pathsep) if os.environ.get("PATH") else []
    for _brew_dir in ("/opt/homebrew/bin", "/usr/local/bin"):
        if os.path.isdir(_brew_dir) and _brew_dir not in _path_parts:
            _path_parts.insert(0, _brew_dir)
    os.environ["PATH"] = os.pathsep.join(_path_parts)

BLUE = "\033[1;34m"
GREEN = "\033[1;32m"
YELLOW = "\033[1;33m"
RED = "\033[1;31m"
CYAN = "\033[1;36m"
RESET = "\033[0m"

LogFn = Callable[[str, str], None]  # (level, message)


def default_log(level: str, msg: str) -> None:
    colors = {"INFO": BLUE, "OK": GREEN, "WARN": YELLOW, "ERR": RED, "OUT": ""}
    prefix = f"{colors.get(level, '')}[{level}]{RESET} " if level != "OUT" else ""
    stream = sys.stderr if level == "ERR" else sys.stdout
    print(f"{prefix}{msg}", file=stream, flush=True)


class TaskCancelledError(Exception):
    """Raised when the user stops a running build task."""


def _terminate_proc_tree(proc: subprocess.Popen[str]) -> None:
    """Terminate a subprocess and all of its children (process group on POSIX)."""
    try:
        if proc.poll() is not None:
            return
        if SYSTEM == "Windows":
            subprocess.run(
                ["taskkill", "/F", "/T", "/PID", str(proc.pid)],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                check=False,
            )
            if proc.poll() is None:
                proc.kill()
        else:
            try:
                pgid = os.getpgid(proc.pid)
                os.killpg(pgid, signal.SIGTERM)
            except ProcessLookupError:
                return
            try:
                proc.wait(timeout=0.6)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(pgid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
    except Exception:
        try:
            proc.kill()
        except Exception:
            pass
    finally:
        if proc.stdout is not None:
            try:
                proc.stdout.close()
            except Exception:
                pass


def run_stream(
    cmd: list[str],
    cwd: Path | None = None,
    env: dict[str, str] | None = None,
    log: LogFn = default_log,
    proc_cb: Callable[[subprocess.Popen[str] | None], None] | None = None,
    check: bool = True,
) -> int:
    merged_env = os.environ.copy()
    if env:
        merged_env.update(env)
    proc = subprocess.Popen(
        cmd,
        cwd=str(cwd or ROOT_DIR),
        env=merged_env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
        bufsize=1,
        start_new_session=(SYSTEM != "Windows"),
    )
    try:
        if proc_cb:
            proc_cb(proc)
        assert proc.stdout is not None
        try:
            for line in proc.stdout:
                log("OUT", line.rstrip("\r\n"))
        except ValueError:
            pass
        rc = proc.wait()
    finally:
        if proc_cb:
            proc_cb(None)
    if check and rc != 0:
        raise subprocess.CalledProcessError(rc, cmd)
    return rc


def capture(cmd: list[str], cwd: Path | None = None) -> tuple[int, str, str]:
    proc = subprocess.run(cmd, cwd=str(cwd or ROOT_DIR), text=True, capture_output=True, encoding="utf-8", errors="replace")
    return proc.returncode, proc.stdout.strip(), proc.stderr.strip()


def resolve_android_env() -> dict[str, str]:
    env: dict[str, str] = {}
    if not os.environ.get("ANDROID_HOME"):
        candidates = [
            Path(os.environ.get("LOCALAPPDATA", "")) / "Android" / "Sdk",
            Path.home() / "Library" / "Android" / "sdk",
            Path.home() / "Android" / "Sdk",
        ]
        for cand in candidates:
            if cand.is_dir():
                env["ANDROID_HOME"] = str(cand)
                break

    if not os.environ.get("JAVA_HOME"):
        java_candidates = [
            Path("C:/Program Files/Android/Android Studio/jbr"),
            Path("/Applications/Android Studio.app/Contents/jbr/Contents/Home"),
            Path("/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"),
            Path("/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home"),
            Path("/opt/homebrew/opt/openjdk/libexec/openjdk.jdk/Contents/Home"),
            Path("/usr/lib/jvm/java-17-openjdk-amd64"),
        ]
        for cand in java_candidates:
            if cand.is_dir():
                env["JAVA_HOME"] = str(cand)
                break
        if "JAVA_HOME" not in env and SYSTEM == "Darwin" and Path("/usr/libexec/java_home").is_file():
            rc_jh, jh_out, _ = capture(["/usr/libexec/java_home"])
            if rc_jh == 0 and jh_out and Path(jh_out).is_dir():
                env["JAVA_HOME"] = jh_out
    return env


def resolve_adb(env: dict[str, str] | None = None) -> str | None:
    adb = shutil.which("adb")
    if adb:
        return adb
    sdk = (env or {}).get("ANDROID_HOME") or os.environ.get("ANDROID_HOME", "")
    if not sdk:
        sdk = resolve_android_env().get("ANDROID_HOME", "")
    if sdk:
        cand = Path(sdk) / "platform-tools" / ("adb.exe" if SYSTEM == "Windows" else "adb")
        if cand.is_file():
            return str(cand)
    return None


def _clean_dirs(targets: list[Path], label: str, log: LogFn = default_log) -> None:
    log("INFO", f"Cleaning {label}...")
    for path in targets:
        if path.exists():
            shutil.rmtree(path, ignore_errors=True)
            log("INFO", f"Removed {path.relative_to(ROOT_DIR)}")
    log("OK", f"Clean {label} complete.")


def clean_android(log: LogFn = default_log) -> None:
    _clean_dirs(
        [
            ROOT_DIR / "android-app" / "build",
            ROOT_DIR / "android-app" / "app" / "build",
            ROOT_DIR / "android-app" / ".gradle",
        ],
        "Android APK & Gradle caches",
        log,
    )


def clean_windows_exe(log: LogFn = default_log) -> None:
    _clean_dirs(
        [
            ROOT_DIR / "host-rs" / "target",
            ROOT_DIR / "host-rs" / "dist",
        ],
        "Windows/Rust host caches",
        log,
    )


def clean_macos_app(log: LogFn = default_log) -> None:
    _clean_dirs(
        [
            ROOT_DIR / "mac-host" / ".build",
            ROOT_DIR / "mac-host" / "dist",
            ROOT_DIR / "host-rs" / "target",
            ROOT_DIR / "host-rs" / "dist",
        ],
        "macOS .app & host caches",
        log,
    )


def clean_all(log: LogFn = default_log) -> None:
    _clean_dirs(
        [
            ROOT_DIR / "android-app" / "build",
            ROOT_DIR / "android-app" / "app" / "build",
            ROOT_DIR / "android-app" / ".gradle",
            ROOT_DIR / "host-rs" / "target",
            ROOT_DIR / "host-rs" / "dist",
            ROOT_DIR / "mac-host" / ".build",
            ROOT_DIR / "mac-host" / "dist",
        ],
        "all build caches and artifacts",
        log,
    )


def install_apk_on_device(
    apk_path: Path,
    uninstall_first: bool = True,
    adb_test: bool = True,
    env: dict[str, str] | None = None,
    log: LogFn = default_log,
    proc_cb: Callable[[subprocess.Popen[str] | None], None] | None = None,
) -> None:
    adb = resolve_adb(env)
    if not adb:
        raise RuntimeError("adb not found. Set ANDROID_HOME or add platform-tools to PATH.")
    if not apk_path.is_file():
        raise RuntimeError(f"APK not found: {apk_path}")

    if uninstall_first:
        log("INFO", "Uninstalling existing com.pokepad.remote from device...")
        run_stream([adb, "uninstall", "com.pokepad.remote"], log=log, proc_cb=proc_cb, check=False)

    log("INFO", f"Installing {apk_path.name} via adb...")
    install_cmd = [adb, "install"] if uninstall_first else [adb, "install", "-r"]
    run_stream([*install_cmd, str(apk_path)], log=log, proc_cb=proc_cb)
    if adb_test:
        run_stream([adb, "logcat", "-c"], log=log, check=False)
        run_stream([adb, "shell", "am", "force-stop", "com.pokepad.remote"], log=log, check=False)
        run_stream([adb, "shell", "am", "start", "-n", "com.pokepad.remote/.MainActivity"], log=log)
        time.sleep(3)
        _, pid, _ = capture([adb, "shell", "pidof", "com.pokepad.remote"])
        log("INFO", f"Running PID: {pid or 'none'}")
        run_stream([adb, "logcat", "-d", "-v", "time", "PokePadNet:V", "AndroidRuntime:E", "FATAL:E", "*:S"], log=log, check=False)
    log("OK", "Android install complete.")


def find_latest_apk() -> Path | None:
    apk_dir = ROOT_DIR / "android-app" / "app" / "build" / "outputs" / "apk"
    apks = [p for p in apk_dir.rglob("*.apk") if p.is_file()] if apk_dir.is_dir() else []
    if not apks:
        return None
    return max(apks, key=lambda p: p.stat().st_mtime)


def reinstall_latest_android(
    adb_test: bool = True,
    log: LogFn = default_log,
    proc_cb: Callable[[subprocess.Popen[str] | None], None] | None = None,
) -> None:
    apk = find_latest_apk()
    if apk is None:
        log("INFO", "No built APK found; building debug APK first...")
        build_android(release=False, install=True, adb_test=adb_test, uninstall_first=True, log=log, proc_cb=proc_cb)
        return
    log("INFO", f"Using latest APK: {apk.relative_to(ROOT_DIR)}")
    install_apk_on_device(apk, uninstall_first=True, adb_test=adb_test, env=resolve_android_env(), log=log, proc_cb=proc_cb)


def build_android(
    release: bool = False,
    install: bool = False,
    adb_test: bool = False,
    uninstall_first: bool = False,
    log: LogFn = default_log,
    proc_cb: Callable[[subprocess.Popen[str] | None], None] | None = None,
) -> None:
    android_dir = ROOT_DIR / "android-app"
    if not android_dir.is_dir():
        raise RuntimeError("android-app directory not found.")

    env = resolve_android_env()
    gradlew = str(android_dir / ("gradlew.bat" if SYSTEM == "Windows" else "gradlew"))
    if SYSTEM != "Windows":
        os.chmod(gradlew, 0o755)

    tasks = ["testDebugUnitTest", "assembleDebug"]
    if release:
        tasks.append("assembleRelease")

    log("INFO", f"Building Android APK ({', '.join(tasks)})...")
    run_stream([gradlew, *tasks], cwd=android_dir, env=env, log=log, proc_cb=proc_cb)
    log("OK", "Android build & tests passed.")

    if install or adb_test:
        apk_rel = Path("app/build/outputs/apk/release/app-release-unsigned.apk") if release else Path("app/build/outputs/apk/debug/app-debug.apk")
        install_apk_on_device(
            android_dir / apk_rel,
            uninstall_first=uninstall_first,
            adb_test=adb_test,
            env=env,
            log=log,
            proc_cb=proc_cb,
        )


def has_msvc_linker() -> bool:
    for base in [os.environ.get("ProgramFiles", ""), os.environ.get("ProgramFiles(x86)", "")]:
        if not base:
            continue
        vs_root = Path(base) / "Microsoft Visual Studio"
        if vs_root.is_dir():
            for _ in vs_root.rglob("Hostx64/x64/link.exe"):
                return True
    return False


def resolve_cargo_env() -> tuple[str, str, dict[str, str]]:
    cargo_bin = Path.home() / ".cargo" / "bin"
    path_parts: list[str] = []
    if cargo_bin.is_dir():
        path_parts.append(str(cargo_bin))
    if SYSTEM == "Windows":
        mingw_dirs = [
            Path("C:/msys64/mingw64/bin"),
            Path("C:/mingw64/bin"),
            Path("C:/Strawberry/c/bin"),
        ]
        winget_pkgs = Path(os.environ.get("LOCALAPPDATA", "")) / "Microsoft" / "WinGet" / "Packages"
        if winget_pkgs.is_dir():
            for pkg in winget_pkgs.glob("BrechtSanders.WinLibs*"):
                cand = pkg / "mingw64" / "bin"
                if cand.is_dir():
                    mingw_dirs.insert(0, cand)
            for pkg in winget_pkgs.glob("MartinStorsjo.LLVM-MinGW*"):
                for cand in pkg.glob("llvm-mingw-*/bin"):
                    if cand.is_dir():
                        mingw_dirs.append(cand)
        for mingw in mingw_dirs:
            if mingw.is_dir():
                path_parts.append(str(mingw))
                break
    env: dict[str, str] = {}
    if path_parts:
        env["PATH"] = f"{os.pathsep.join(path_parts)}{os.pathsep}{os.environ.get('PATH', '')}"
    cargo = shutil.which("cargo", path=env.get("PATH")) or str(cargo_bin / ("cargo.exe" if SYSTEM == "Windows" else "cargo"))
    rustup = shutil.which("rustup", path=env.get("PATH")) or str(cargo_bin / ("rustup.exe" if SYSTEM == "Windows" else "rustup"))
    if not Path(cargo).exists():
        raise RuntimeError("cargo not found. Install Rust from https://rustup.rs/")
    return cargo, rustup, env


def is_win_host_running() -> bool:
    if SYSTEM == "Windows":
        rc, out, _ = capture(["tasklist", "/FI", "IMAGENAME eq pokepad-host.exe", "/NH"])
        return rc == 0 and "pokepad-host.exe" in out.lower()
    for proc_name in ("PokePadHost", "pokepad-host"):
        rc, out, _ = capture(["pgrep", "-x", proc_name])
        if rc == 0 and out.strip():
            return True
    return False


def build_windows_exe(
    launch: bool = False,
    stop_running: bool = False,
    log: LogFn = default_log,
    proc_cb: Callable[[subprocess.Popen[str] | None], None] | None = None,
) -> None:
    if SYSTEM != "Windows":
        log("WARN", "Windows .exe build requires a Windows host.")
        return

    if is_win_host_running():
        if stop_running:
            log("WARN", "Stopping running pokepad-host.exe before build...")
            run_stream(["taskkill", "/F", "/IM", "pokepad-host.exe"], log=log, check=False)
            time.sleep(0.5)
        elif sys.stdin.isatty():
            ans = input("pokepad-host.exe is running and locks output. Stop it? [y/N]: ").strip().lower()
            if ans == "y":
                run_stream(["taskkill", "/F", "/IM", "pokepad-host.exe"], log=log, check=False)
                time.sleep(0.5)
        else:
            log("WARN", "pokepad-host.exe is running; release link may fail if file is locked.")

    host_dir = ROOT_DIR / "host-rs"
    cargo, rustup, env = resolve_cargo_env()

    toolchain_flag: list[str] = []
    if not has_msvc_linker():
        log("INFO", "MSVC linker not detected; using stable-x86_64-pc-windows-gnu.")
        _, installed, _ = capture([rustup, "toolchain", "list"])
        if "stable-x86_64-pc-windows-gnu" not in installed:
            log("INFO", "Installing Rust GNU toolchain...")
            run_stream([rustup, "toolchain", "install", "stable-x86_64-pc-windows-gnu"], env=env, log=log, proc_cb=proc_cb)
        toolchain_flag = ["+stable-x86_64-pc-windows-gnu"]

    log("INFO", "Running host-rs tests...")
    run_stream([cargo, *toolchain_flag, "test"], cwd=host_dir, env=env, log=log, proc_cb=proc_cb)
    log("INFO", "Building Windows .exe (release)...")
    run_stream([cargo, *toolchain_flag, "build", "--release"], cwd=host_dir, env=env, log=log, proc_cb=proc_cb)
    exe_path = host_dir / "target" / "release" / "pokepad-host.exe"
    log("OK", f"Windows .exe built: {exe_path}")

    if launch and exe_path.is_file():
        log("INFO", "Launching pokepad-host.exe...")
        subprocess.Popen([str(exe_path)], cwd=str(host_dir))


def build_macos_app(
    install: bool = False,
    log: LogFn = default_log,
    proc_cb: Callable[[subprocess.Popen[str] | None], None] | None = None,
) -> None:
    if SYSTEM != "Darwin":
        log("WARN", "macOS .app build requires macOS (Darwin).")
        return

    mac_dir = ROOT_DIR / "mac-host"
    log("INFO", "Building Swift mac-host .app...")
    run_stream(["swift", "test"], cwd=mac_dir, log=log, proc_cb=proc_cb)
    dmg_script = mac_dir / "scripts" / "build_dmg.sh"
    os.chmod(dmg_script, 0o755)
    run_stream([str(dmg_script)], cwd=mac_dir, log=log, proc_cb=proc_cb)

    host_dir = ROOT_DIR / "host-rs"
    if shutil.which("cargo") or (Path.home() / ".cargo" / "bin" / "cargo").is_file():
        cargo, _, env = resolve_cargo_env()
        log("INFO", f"Building Rust host-rs macOS ({ARCH}) .app...")
        run_stream([cargo, "test"], cwd=host_dir, env=env, log=log, proc_cb=proc_cb)
        run_stream([cargo, "build", "--release"], cwd=host_dir, env=env, log=log, proc_cb=proc_cb)
        app_bundle = host_dir / "dist" / "PokePadHost-RS.app"
        app_contents = app_bundle / "Contents"
        app_macos = app_contents / "MacOS"
        app_res = app_contents / "Resources"
        app_macos.mkdir(parents=True, exist_ok=True)
        app_res.mkdir(parents=True, exist_ok=True)
        dst_bin = app_macos / "pokepad-host"
        shutil.copy2(host_dir / "target" / "release" / "pokepad-host", dst_bin)
        os.chmod(dst_bin, 0o755)

        icon_png = host_dir / "assets" / "icon.png"
        if icon_png.is_file() and shutil.which("iconutil") and shutil.which("sips"):
            iconset = host_dir / "dist" / "AppIcon.iconset"
            iconset.mkdir(parents=True, exist_ok=True)
            for sz, name in [
                (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
                (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
                (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
                (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
            ]:
                run_stream(["sips", "-z", str(sz), str(sz), str(icon_png), "--out", str(iconset / name)], log=log, check=False)
            run_stream(["iconutil", "-c", "icns", str(iconset), "-o", str(app_res / "AppIcon.icns")], log=log, check=False)
            shutil.rmtree(iconset, ignore_errors=True)

        (app_contents / "Info.plist").write_text(
            """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>pokepad-host</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>com.pokepad.host.rs</string>
    <key>CFBundleName</key><string>PokePad Host RS</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>LSMinimumSystemVersion</key><string>12.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
""",
            encoding="utf-8",
        )
        if shutil.which("codesign"):
            run_stream(["codesign", "--force", "--deep", "--sign", "-", str(app_bundle)], log=log, check=False)

    log("OK", "macOS .app built.")
    if install:
        for src_app, dst_name in [
            (mac_dir / "dist" / "PokePadHost.app", "PokePadHost.app"),
            (host_dir / "dist" / "PokePadHost-RS.app", "PokePadHost-RS.app"),
        ]:
            if src_app.exists():
                dst_app = Path("/Applications") / dst_name
                if dst_app.exists():
                    shutil.rmtree(dst_app)
                shutil.copytree(src_app, dst_app, symlinks=True)
                log("OK", f"Installed {dst_app}")


build_macos_dmg = build_macos_app


def build_linux_host(
    launch: bool = False,
    log: LogFn = default_log,
    proc_cb: Callable[[subprocess.Popen[str] | None], None] | None = None,
) -> None:
    if SYSTEM != "Linux":
        log("WARN", "Linux host binary build requires a Linux host.")
        return
    host_dir = ROOT_DIR / "host-rs"
    cargo, _, env = resolve_cargo_env()
    log("INFO", f"Building Rust host-rs for Linux ({ARCH})...")
    run_stream([cargo, "test"], cwd=host_dir, env=env, log=log, proc_cb=proc_cb)
    run_stream([cargo, "build", "--release"], cwd=host_dir, env=env, log=log, proc_cb=proc_cb)
    bin_path = host_dir / "target" / "release" / "pokepad-host"
    log("OK", f"Linux host built: {bin_path}")
    if launch and bin_path.is_file():
        subprocess.Popen([str(bin_path)], cwd=str(host_dir))


def collect_artifacts() -> list[Path]:
    candidates = [
        ROOT_DIR / "android-app" / "app" / "build" / "outputs" / "apk" / "debug" / "app-debug.apk",
        ROOT_DIR / "android-app" / "app" / "build" / "outputs" / "apk" / "release" / "app-release-unsigned.apk",
        ROOT_DIR / "host-rs" / "target" / "release" / "pokepad-host.exe",
        ROOT_DIR / "host-rs" / "target" / "release" / "pokepad-host",
        ROOT_DIR / "mac-host" / "dist" / "PokePadHost.app",
        ROOT_DIR / "host-rs" / "dist" / "PokePadHost-RS.app",
    ]
    return [p for p in candidates if p.is_file() or (p.suffix == ".app" and p.is_dir())]


def artifact_size(path: Path) -> int:
    if path.is_file():
        return path.stat().st_size
    if path.is_dir():
        return sum(f.stat().st_size for f in path.rglob("*") if f.is_file())
    return 0


def package_release_artifacts(artifacts: list[Path]) -> list[Path]:
    packaged: list[Path] = []
    for art in artifacts:
        if art.is_dir() and art.suffix == ".app":
            zip_path = art.parent / f"{art.name}.zip"
            if zip_path.exists():
                zip_path.unlink()
            if SYSTEM == "Darwin" and shutil.which("ditto"):
                subprocess.run(["ditto", "-c", "-k", "--keepParent", str(art), str(zip_path)], check=True)
            else:
                shutil.make_archive(str(art), "zip", root_dir=str(art.parent), base_dir=art.name)
            packaged.append(zip_path)
        else:
            packaged.append(art)
    return packaged


def parse_github_repo(remote_url: str) -> str | None:
    m = re.search(r"github\.com[:/]([^/]+/[^/]+?)(?:\.git)?$", remote_url.strip())
    return m.group(1) if m else None


def suggest_next_tag() -> str:
    rc, tag, _ = capture(["git", "describe", "--tags", "--abbrev=0"])
    if rc != 0 or not tag:
        return "v0.1.0"
    m = re.match(r"^(v?\d+\.\d+\.)(\d+)$", tag)
    if m:
        return f"{m.group(1)}{int(m.group(2)) + 1}"
    return f"{tag}-1"


def create_github_release_via_api(
    repo: str, token: str, tag: str, title: str, notes: str, artifacts: list[Path], log: LogFn = default_log
) -> None:
    api_url = f"https://api.github.com/repos/{repo}/releases"
    payload = json.dumps({
        "tag_name": tag,
        "name": title,
        "body": notes,
        "draft": False,
        "prerelease": False,
    }).encode("utf-8")
    req = urllib.request.Request(
        api_url,
        data=payload,
        method="POST",
        headers={
            "Authorization": f"Bearer {token}",
            "Accept": "application/vnd.github+json",
            "Content-Type": "application/json",
            "User-Agent": "PokePlay-BuildScript",
        },
    )
    try:
        with urllib.request.urlopen(req) as resp:
            rel = json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", errors="ignore")
        raise RuntimeError(f"GitHub API release failed ({exc.code}): {body}") from exc

    upload_tmpl = rel["upload_url"].split("{")[0]
    log("OK", f"Created GitHub Release: {rel.get('html_url', tag)}")
    for art in artifacts:
        log("INFO", f"Uploading {art.name}...")
        up_req = urllib.request.Request(
            f"{upload_tmpl}?name={art.name}",
            data=art.read_bytes(),
            method="POST",
            headers={
                "Authorization": f"Bearer {token}",
                "Accept": "application/vnd.github+json",
                "Content-Type": "application/octet-stream",
                "User-Agent": "PokePlay-BuildScript",
            },
        )
        with urllib.request.urlopen(up_req) as up_resp:
            if up_resp.status in (200, 201):
                log("OK", f"Uploaded {art.name}")


def create_git_release(
    tag_arg: str | None = None,
    title_arg: str | None = None,
    notes_arg: str | None = None,
    interactive_confirm: bool = True,
    log: LogFn = default_log,
) -> None:
    _, status_out, _ = capture(["git", "status", "--porcelain"])
    if status_out and interactive_confirm and sys.stdin.isatty():
        log("WARN", "Uncommitted changes detected:")
        print(status_out)
        if input("Continue tagging current HEAD anyway? [y/N]: ").strip().lower() != "y":
            log("INFO", "Aborted release.")
            return

    default_tag = suggest_next_tag()
    if tag_arg:
        tag = tag_arg
    elif interactive_confirm and sys.stdin.isatty():
        tag = input(f"Release tag [{default_tag}]: ").strip() or default_tag
    else:
        tag = default_tag

    title = title_arg or (input(f"Release title [PokePad {tag}]: ").strip() if interactive_confirm and sys.stdin.isatty() else "") or f"PokePad {tag}"
    notes = notes_arg or (input("Release notes [Automated build release]: ").strip() if interactive_confirm and sys.stdin.isatty() else "") or "Automated build release"

    artifacts = collect_artifacts()
    log("INFO", f"Artifacts found ({len(artifacts)}):")
    for art in artifacts:
        log("INFO", f"  - {art.relative_to(ROOT_DIR)} ({artifact_size(art)} bytes)")
    upload_artifacts = package_release_artifacts(artifacts)

    rc_tag, _, _ = capture(["git", "rev-parse", "-q", "--verify", f"refs/tags/{tag}"])
    if rc_tag != 0:
        run_stream(["git", "tag", "-a", tag, "-m", title], log=log)
        log("OK", f"Created git tag {tag}")
    else:
        log("WARN", f"Tag {tag} already exists locally.")

    rc_rem, remote_url, _ = capture(["git", "remote", "get-url", "origin"])
    if rc_rem == 0 and remote_url:
        log("INFO", f"Pushing tag {tag} to origin...")
        run_stream(["git", "push", "origin", tag], log=log)
    else:
        log("WARN", "No git remote 'origin' configured; skipped git push.")

    gh_bin = shutil.which("gh")
    if gh_bin:
        cmd = [gh_bin, "release", "create", tag, *[str(a) for a in upload_artifacts], "--title", title, "--notes", notes]
        run_stream(cmd, log=log)
        log("OK", f"GitHub Release {tag} created via gh CLI.")
        return

    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    repo = parse_github_repo(remote_url) if rc_rem == 0 else None
    if token and repo:
        create_github_release_via_api(repo, token, tag, title, notes, upload_artifacts, log=log)
        return

    log("WARN", "gh CLI and GITHUB_TOKEN not found; git tag pushed, GitHub Release skipped.")
    if repo:
        log("INFO", f"Create release manually: https://github.com/{repo}/releases/new?tag={tag}")


# ==============================================================================
# App-Level Dark-Mode Qt6 Studio GUI (PySide6)
# ==============================================================================

def _bootstrap_venv_and_reexec() -> bool:
    """Ensure .venv has PySide6 and re-exec build.py inside it. Returns False on failure."""
    if os.environ.get("POKEPAD_NO_AUTO_VENV") == "1" or sys.prefix != sys.base_prefix:
        return False
    venv_dir = ROOT_DIR / ".venv"
    venv_py = venv_dir / ("Scripts/python.exe" if SYSTEM == "Windows" else "bin/python")
    try:
        if not venv_py.is_file():
            default_log("INFO", f"Creating {venv_dir.relative_to(ROOT_DIR)} for PySide6...")
            uv = shutil.which("uv")
            if uv:
                subprocess.run([uv, "venv", str(venv_dir), "--python", sys.executable], check=True)
            else:
                subprocess.run([sys.executable, "-m", "venv", str(venv_dir)], check=True)
        rc, _, _ = capture([str(venv_py), "-c", "import PySide6.QtWidgets"])
        if rc != 0:
            default_log("INFO", "Installing PySide6-Essentials into .venv...")
            uv = shutil.which("uv")
            if uv:
                subprocess.run([uv, "pip", "install", "--python", str(venv_py), "PySide6-Essentials"], check=True)
            else:
                subprocess.run([str(venv_py), "-m", "pip", "install", "PySide6-Essentials"], check=True)
        os.environ["POKEPAD_NO_AUTO_VENV"] = "1"
        os.execv(str(venv_py), [str(venv_py), str(Path(__file__).resolve()), *sys.argv[1:]])
    except Exception as exc:
        default_log("WARN", f"Auto-setup of .venv failed: {exc}")
        return False
    return False


def launch_gui() -> None:
    try:
        from PySide6.QtCore import QObject, QPointF, QRectF, Qt, QThread, QTimer, Signal, Slot
        from PySide6.QtGui import (
            QColor,
            QFont,
            QIcon,
            QPainter,
            QPen,
            QPixmap,
            QTextCharFormat,
            QTextCursor,
        )
        from PySide6.QtWidgets import (
            QApplication,
            QCheckBox,
            QComboBox,
            QFrame,
            QHBoxLayout,
            QHeaderView,
            QLabel,
            QLineEdit,
            QMainWindow,
            QMessageBox,
            QPlainTextEdit,
            QProgressBar,
            QPushButton,
            QScrollArea,
            QSplitter,
            QTableWidget,
            QTableWidgetItem,
            QTabWidget,
            QVBoxLayout,
            QWidget,
        )
    except ImportError:
        if _bootstrap_venv_and_reexec():
            return
        default_log("WARN", "PySide6 not installed; falling back to CLI menu.")
        interactive_cli_menu()
        return

    STUDIO_QSS = """
    QMainWindow, QWidget#Root {
        background-color: #0B0E14;
        color: #E6EAF2;
        font-family: "Segoe UI", ".AppleSystemUIFont", "Helvetica Neue", sans-serif;
        font-size: 13px;
    }
    QCheckBox {
        color: #E6EAF2;
        spacing: 6px;
    }
    QMessageBox {
        background-color: #161B26;
        color: #E6EAF2;
    }
    QFrame#Sidebar {
        background-color: #111520;
        border-right: 1px solid #1F2636;
    }
    QFrame#HeaderBar {
        background-color: #111520;
        border-bottom: 1px solid #1F2636;
    }
    QFrame#Card {
        background-color: #161B26;
        border: 1px solid #222A3B;
        border-radius: 10px;
    }
    QLabel#SectionTitle {
        color: #FFCA28;
        font-size: 10px;
        font-weight: 700;
        letter-spacing: 0.8px;
    }
    QLabel#Muted {
        color: #8B95AA;
        font-size: 12px;
    }
    QLabel#Pill {
        background-color: #1A202E;
        border: 1px solid #273044;
        border-radius: 11px;
        padding: 3px 10px;
        font-size: 11px;
        font-weight: 600;
    }
    QPushButton {
        background-color: #1A202E;
        color: #E6EAF2;
        border: 1px solid #262F42;
        border-radius: 7px;
        padding: 7px 12px;
        font-weight: 600;
        text-align: left;
    }
    QPushButton:hover {
        background-color: #232B3D;
        border-color: #36435E;
    }
    QPushButton:pressed {
        background-color: #141925;
    }
    QPushButton:disabled {
        color: #556078;
        background-color: #131722;
        border-color: #1C2230;
    }
    QPushButton#PrimaryBtn {
        background-color: #D32F2F;
        border: 1px solid #EF5350;
        color: #FFFFFF;
        text-align: center;
    }
    QPushButton#PrimaryBtn:hover {
        background-color: #E53935;
    }
    QPushButton#SuccessBtn {
        background-color: #1B4332;
        border: 1px solid #2D6A4F;
        color: #6EE7B7;
        text-align: center;
    }
    QPushButton#SuccessBtn:hover {
        background-color: #235741;
    }
    QPushButton#ToolBtn {
        text-align: center;
        padding: 5px 11px;
        font-size: 12px;
    }
    QLineEdit, QComboBox, QPlainTextEdit {
        background-color: #0D1017;
        color: #E6EAF2;
        border: 1px solid #232B3D;
        border-radius: 7px;
        padding: 6px 9px;
        selection-background-color: #D32F2F;
    }
    QLineEdit:focus, QComboBox:focus, QPlainTextEdit:focus {
        border-color: #EF5350;
    }
    QTabWidget::pane {
        border: 1px solid #1F2636;
        border-radius: 10px;
        background-color: #111520;
        top: -1px;
    }
    QTabBar::tab {
        background-color: transparent;
        color: #8B95AA;
        padding: 8px 16px;
        margin-right: 4px;
        font-weight: 600;
        border-bottom: 2px solid transparent;
    }
    QTabBar::tab:selected {
        color: #FFCA28;
        border-bottom: 2px solid #EF5350;
    }
    QTabBar::tab:hover:!selected {
        color: #E6EAF2;
    }
    QTableWidget {
        background-color: #0D1017;
        alternate-background-color: #121722;
        color: #E6EAF2;
        border: 1px solid #222A3B;
        border-radius: 8px;
        gridline-color: #1D2433;
    }
    QHeaderView::section {
        background-color: #161B26;
        color: #8B95AA;
        padding: 7px;
        border: none;
        border-bottom: 1px solid #222A3B;
        font-weight: 700;
        font-size: 11px;
    }
    QProgressBar {
        background-color: #0B0E14;
        border: none;
        max-height: 3px;
        min-height: 3px;
    }
    QProgressBar::chunk {
        background-color: #EF5350;
    }
    QScrollBar:vertical {
        background: #0D1017;
        width: 9px;
        border-radius: 4px;
    }
    QScrollBar::handle:vertical {
        background: #283145;
        border-radius: 4px;
        min-height: 28px;
    }
    QScrollBar::handle:vertical:hover {
        background: #3A4763;
    }
    QScrollBar::add-line:vertical, QScrollBar::sub-line:vertical {
        height: 0px;
    }
    QScrollArea {
        border: none;
        background: transparent;
    }
    """

    def make_pokeball_pixmap(size: int = 32) -> QPixmap:
        pm = QPixmap(size, size)
        pm.fill(Qt.GlobalColor.transparent)
        p = QPainter(pm)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        r = size * 0.44
        c = QPointF(size * 0.5, size * 0.5)
        rect = QRectF(c.x() - r, c.y() - r, r * 2, r * 2)
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(QColor("#EF5350"))
        p.drawPie(rect, 0, 180 * 16)
        p.setBrush(QColor("#F1F5F9"))
        p.drawPie(rect, 180 * 16, 180 * 16)
        p.setPen(QPen(QColor("#0B0E14"), max(2.0, size * 0.08)))
        p.setBrush(Qt.BrushStyle.NoBrush)
        p.drawEllipse(rect)
        p.drawLine(QPointF(c.x() - r, c.y()), QPointF(c.x() + r, c.y()))
        br = size * 0.14
        p.setBrush(QColor("#FFFFFF"))
        p.drawEllipse(c, br, br)
        p.end()
        return pm

    class BuildWorker(QObject):
        log_sig = Signal(str, str)
        finished_sig = Signal(bool, str)

        def __init__(self, name: str, fn: Callable[[LogFn, Callable[[subprocess.Popen[str] | None], None]], None]) -> None:
            super().__init__()
            self.name = name
            self.fn = fn
            self.proc: subprocess.Popen[str] | None = None
            self._proc_lock = threading.Lock()
            self._cancelled = threading.Event()

        def run(self) -> None:
            t0 = time.monotonic()
            self.log_sig.emit("INFO", f"=== Starting: {self.name} ===")
            try:
                self.fn(
                    lambda lvl, msg: self.log_sig.emit(lvl, msg),
                    self._set_proc,
                )
                dt = int(time.monotonic() - t0)
                if self._cancelled.is_set():
                    self.log_sig.emit("WARN", f"=== Stopped: {self.name} ({dt}s) ===")
                    self.finished_sig.emit(False, "Stopped")
                else:
                    self.log_sig.emit("OK", f"=== Finished: {self.name} ({dt}s) ===")
                    self.finished_sig.emit(True, f"Done ({dt}s)")
            except TaskCancelledError:
                dt = int(time.monotonic() - t0)
                self.log_sig.emit("WARN", f"=== Stopped: {self.name} ({dt}s) ===")
                self.finished_sig.emit(False, "Stopped")
            except Exception as exc:
                dt = int(time.monotonic() - t0)
                if self._cancelled.is_set():
                    self.log_sig.emit("WARN", f"=== Stopped: {self.name} ({dt}s) ===")
                    self.finished_sig.emit(False, "Stopped")
                else:
                    self.log_sig.emit("ERR", f"Failed: {exc}")
                    self.finished_sig.emit(False, "Failed")

        def _set_proc(self, proc: subprocess.Popen[str] | None) -> None:
            if proc is not None and self._cancelled.is_set():
                _terminate_proc_tree(proc)
                raise TaskCancelledError("Task stopped by user")
            with self._proc_lock:
                self.proc = proc

        def stop(self) -> None:
            self._cancelled.set()
            with self._proc_lock:
                proc = self.proc
            if proc is not None:
                threading.Thread(target=_terminate_proc_tree, args=(proc,), daemon=True).start()

    class LogcatWorker(QObject):
        line_sig = Signal(str, str)
        stopped_sig = Signal()

        def __init__(self, adb: str, pattern: str) -> None:
            super().__init__()
            self.adb = adb
            self.pattern = pattern
            self.proc: subprocess.Popen[str] | None = None
            self._stop = False

        def run(self) -> None:
            pat = re.compile(self.pattern, re.IGNORECASE) if self.pattern else None
            self.line_sig.emit("INFO", f"Live logcat attached (filter: {self.pattern or 'ALL'})")
            self.proc = subprocess.Popen(
                [self.adb, "logcat", "-v", "time"],
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                encoding="utf-8",
                errors="replace",
                bufsize=1,
            )
            assert self.proc.stdout is not None
            for raw in self.proc.stdout:
                if self._stop:
                    break
                line = raw.rstrip("\r\n")
                if pat and not pat.search(line):
                    continue
                lvl = "ERR" if (" E/" in line or "FATAL" in line) else (
                    "WARN" if " W/" in line else ("OK" if "PokePadNet" in line else "OUT")
                )
                self.line_sig.emit(lvl, line)
            self.proc.wait()
            self.stopped_sig.emit()

        def stop(self) -> None:
            self._stop = True
            if self.proc and self.proc.poll() is None:
                self.proc.terminate()

    class StudioWindow(QMainWindow):
        def __init__(self) -> None:
            super().__init__()
            self.setWindowTitle("PokePad Build & Release Studio")
            self.resize(1160, 720)
            self.setMinimumSize(720, 480)
            self.setWindowIcon(QIcon(make_pokeball_pixmap(64)))

            self.build_thread: QThread | None = None
            self.build_worker: BuildWorker | None = None
            self.logcat_thread: QThread | None = None
            self.logcat_worker: LogcatWorker | None = None
            self.action_buttons: list[QPushButton] = []

            self._build_ui()
            self._apply_win_dark_titlebar()
            self._refresh_devices()
            self._refresh_artifacts()
            self._refresh_git_info()

            self.poll_timer = QTimer(self)
            self.poll_timer.timeout.connect(self._refresh_devices)
            self.poll_timer.start(4000)

        def _apply_win_dark_titlebar(self) -> None:
            if SYSTEM != "Windows":
                return
            try:
                hwnd = int(self.winId())
                ctypes.windll.dwmapi.DwmSetWindowAttribute(hwnd, 20, ctypes.byref(ctypes.c_int(1)), 4)
            except Exception:
                pass

        def _build_ui(self) -> None:
            root = QWidget()
            root.setObjectName("Root")
            self.setCentralWidget(root)
            outer = QVBoxLayout(root)
            outer.setContentsMargins(0, 0, 0, 0)
            outer.setSpacing(0)

            # Header
            hdr = QFrame()
            hdr.setObjectName("HeaderBar")
            hl = QHBoxLayout(hdr)
            hl.setContentsMargins(16, 10, 16, 10)
            hl.setSpacing(10)

            logo = QLabel()
            logo.setPixmap(make_pokeball_pixmap(28))
            hl.addWidget(logo)

            title = QLabel("PokePad Studio")
            title.setFont(QFont("Segoe UI" if SYSTEM == "Windows" else ("Helvetica Neue" if SYSTEM == "Darwin" else "Sans Serif"), 13, QFont.Weight.Bold))
            hl.addWidget(title)

            _, branch, _ = capture(["git", "rev-parse", "--abbrev-ref", "HEAD"])
            env_pill = QLabel(f"{SYSTEM} {ARCH} · {branch or 'no-git'}")
            env_pill.setObjectName("Pill")
            env_pill.setStyleSheet("color: #96A0B4;")
            hl.addWidget(env_pill)

            hl.addStretch()

            self.adb_pill = QLabel("● ADB: scanning")
            self.adb_pill.setObjectName("Pill")
            hl.addWidget(self.adb_pill)

            host_label = "Host.exe" if SYSTEM == "Windows" else ("Mac Host" if SYSTEM == "Darwin" else "Linux Host")
            self.host_pill = QLabel(f"● {host_label}: checking")
            self.host_pill.setObjectName("Pill")
            hl.addWidget(self.host_pill)

            self.status_pill = QLabel("● Idle")
            self.status_pill.setObjectName("Pill")
            self.status_pill.setStyleSheet("color: #FFCA28;")
            hl.addWidget(self.status_pill)

            self.stop_btn = QPushButton("Stop Task")
            self.stop_btn.setObjectName("PrimaryBtn")
            self.stop_btn.setEnabled(False)
            self.stop_btn.clicked.connect(self._stop_build)
            hl.addWidget(self.stop_btn)
            outer.addWidget(hdr)

            self.progress = QProgressBar()
            self.progress.setRange(0, 1)
            self.progress.setValue(0)
            self.progress.setTextVisible(False)
            outer.addWidget(self.progress)

            # Body (resizable splitter)
            splitter = QSplitter(Qt.Orientation.Horizontal)
            splitter.setChildrenCollapsible(False)
            outer.addWidget(splitter, 1)

            # Left Sidebar
            sidebar = QFrame()
            sidebar.setObjectName("Sidebar")
            sidebar.setMinimumWidth(210)
            sidebar.setMaximumWidth(340)
            sb_wrap = QVBoxLayout(sidebar)
            sb_wrap.setContentsMargins(12, 12, 12, 12)

            scroll = QScrollArea()
            scroll.setWidgetResizable(True)
            sb_inner = QWidget()
            sb_inner.setStyleSheet("background: transparent;")
            sb_lay = QVBoxLayout(sb_inner)
            sb_lay.setContentsMargins(0, 0, 4, 0)
            sb_lay.setSpacing(10)

            if SYSTEM == "Darwin":
                self._add_action_card(sb_lay, "MACOS APP (.APP / .DMG)", [
                    ("Build macOS .app", lambda: self._start_task("macOS .app", lambda lg, p: build_macos_app(False, lg, p))),
                    ("Build & Install macOS .app", lambda: self._start_task("Install .app", lambda lg, p: build_macos_app(True, lg, p))),
                ])
                self._add_action_card(sb_lay, "CLEAN & WORKSPACE", [
                    ("Clean & Build macOS .app", lambda: self._start_task("Clean + Build macOS", self._task_clean_build_all)),
                    ("Clean macOS (.build / dist / target)", lambda: self._start_task("Clean macOS", lambda lg, _p: clean_macos_app(lg))),
                    ("Clean All Build Caches", lambda: self._start_task("Clean All", lambda lg, _p: clean_all(lg))),
                ])
            elif SYSTEM == "Windows":
                self._add_action_card(sb_lay, "ANDROID (GRADLE + ADB)", [
                    ("Build & Test Debug APK", lambda: self._start_task("Android Debug", lambda lg, p: build_android(False, False, False, False, lg, p))),
                    ("Build Debug + Release APK", lambda: self._start_task("Android Release", lambda lg, p: build_android(True, False, False, False, lg, p))),
                    ("Clean Install & ADB Test (Debug)", lambda: self._start_task("ADB Test Debug", lambda lg, p: build_android(False, True, True, True, lg, p))),
                    ("Clean Install & ADB Test (Release)", lambda: self._start_task("ADB Test Release", lambda lg, p: build_android(True, True, True, True, lg, p))),
                    ("Uninstall & Install Latest APK", lambda: self._start_task("Reinstall Latest APK", lambda lg, p: reinstall_latest_android(True, lg, p))),
                ])
                self._add_action_card(sb_lay, "WINDOWS HOST (.EXE)", [
                    ("Build Windows .exe", lambda: self._start_task("Windows .exe", lambda lg, p: build_windows_exe(False, True, lg, p))),
                    ("Build & Launch Windows .exe", lambda: self._start_task("Launch .exe", lambda lg, p: build_windows_exe(True, True, lg, p))),
                ])
                self._add_action_card(sb_lay, "CLEAN & WORKSPACE", [
                    ("Build APK + Windows .exe", lambda: self._start_task("Build All", self._task_build_all)),
                    ("Clean & Build All", lambda: self._start_task("Clean + Build All", self._task_clean_build_all)),
                    ("Clean Android (APK / Gradle)", lambda: self._start_task("Clean Android", lambda lg, _p: clean_android(lg))),
                    ("Clean Windows .exe (target / dist)", lambda: self._start_task("Clean Windows .exe", lambda lg, _p: clean_windows_exe(lg))),
                    ("Clean All Build Caches", lambda: self._start_task("Clean All", lambda lg, _p: clean_all(lg))),
                ])
            else:
                self._add_action_card(sb_lay, "ANDROID (GRADLE + ADB)", [
                    ("Build & Test Debug APK", lambda: self._start_task("Android Debug", lambda lg, p: build_android(False, False, False, False, lg, p))),
                    ("Build Debug + Release APK", lambda: self._start_task("Android Release", lambda lg, p: build_android(True, False, False, False, lg, p))),
                    ("Clean Install & ADB Test (Debug)", lambda: self._start_task("ADB Test Debug", lambda lg, p: build_android(False, True, True, True, lg, p))),
                    ("Clean Install & ADB Test (Release)", lambda: self._start_task("ADB Test Release", lambda lg, p: build_android(True, True, True, True, lg, p))),
                    ("Uninstall & Install Latest APK", lambda: self._start_task("Reinstall Latest APK", lambda lg, p: reinstall_latest_android(True, lg, p))),
                ])
                self._add_action_card(sb_lay, "LINUX HOST (RUST)", [
                    ("Build Linux Host (host-rs)", lambda: self._start_task("Linux Host", lambda lg, p: build_linux_host(False, lg, p))),
                ])
                self._add_action_card(sb_lay, "CLEAN & WORKSPACE", [
                    ("Build All Supported Targets", lambda: self._start_task("Build All", self._task_build_all)),
                    ("Clean & Build All", lambda: self._start_task("Clean + Build All", self._task_clean_build_all)),
                    ("Clean Android (APK / Gradle)", lambda: self._start_task("Clean Android", lambda lg, _p: clean_android(lg))),
                    ("Clean Linux Host (target / dist)", lambda: self._start_task("Clean Linux Host", lambda lg, _p: clean_windows_exe(lg))),
                    ("Clean All Build Caches", lambda: self._start_task("Clean All", lambda lg, _p: clean_all(lg))),
                ])
            sb_lay.addStretch()
            scroll.setWidget(sb_inner)
            sb_wrap.addWidget(scroll)
            splitter.addWidget(sidebar)

            # Right Tabs
            right = QWidget()
            right_lay = QVBoxLayout(right)
            right_lay.setContentsMargins(14, 12, 14, 14)
            right_lay.setSpacing(10)

            self.tabs = QTabWidget()
            right_lay.addWidget(self.tabs)
            splitter.addWidget(right)
            splitter.setStretchFactor(0, 0)
            splitter.setStretchFactor(1, 1)
            splitter.setSizes([270, 890])

            # Tab 1: Build Console
            t_con = QWidget()
            t_con_l = QVBoxLayout(t_con)
            t_con_l.setContentsMargins(12, 12, 12, 12)
            t_con_l.setSpacing(8)
            con_bar = QHBoxLayout()
            self.con_autoscroll = QCheckBox("Auto-scroll")
            self.con_autoscroll.setChecked(True)
            con_bar.addWidget(self.con_autoscroll)
            con_bar.addStretch()
            b_copy = QPushButton("Copy Log")
            b_copy.setObjectName("ToolBtn")
            b_copy.clicked.connect(lambda: QApplication.clipboard().setText(self.build_console.toPlainText()))
            b_clr = QPushButton("Clear")
            b_clr.setObjectName("ToolBtn")
            b_clr.clicked.connect(lambda: self.build_console.clear())
            con_bar.addWidget(b_copy)
            con_bar.addWidget(b_clr)
            t_con_l.addLayout(con_bar)
            self.build_console = self._make_console()
            t_con_l.addWidget(self.build_console, 1)
            self.tabs.addTab(t_con, "Build Console")

            # Tab 2: Live Device Log
            t_dev = QWidget()
            t_dev_l = QVBoxLayout(t_dev)
            t_dev_l.setContentsMargins(12, 12, 12, 12)
            t_dev_l.setSpacing(8)
            dev_bar = QHBoxLayout()
            self.logcat_btn = QPushButton("Start Live Logcat")
            self.logcat_btn.setObjectName("SuccessBtn")
            self.logcat_btn.clicked.connect(self._toggle_logcat)
            dev_bar.addWidget(self.logcat_btn)

            self.filter_combo = QComboBox()
            self.filter_combo.setEditable(True)
            self.filter_combo.addItems(["PokePadNet|AndroidRuntime|FATAL", "E/|FATAL", ""])
            self.filter_combo.setMinimumWidth(240)
            dev_bar.addWidget(QLabel("Filter:"))
            dev_bar.addWidget(self.filter_combo)

            for lbl, args in [
                ("Launch App", ["shell", "am", "start", "-n", "com.pokepad.remote/.MainActivity"]),
                ("Force Stop", ["shell", "am", "force-stop", "com.pokepad.remote"]),
                ("Clear ADB", ["logcat", "-c"]),
            ]:
                btn = QPushButton(lbl)
                btn.setObjectName("ToolBtn")
                btn.clicked.connect(lambda _=False, a=args: self._adb_quick(a))
                dev_bar.addWidget(btn)

            dev_bar.addStretch()
            self.dev_autoscroll = QCheckBox("Auto-scroll")
            self.dev_autoscroll.setChecked(True)
            dev_bar.addWidget(self.dev_autoscroll)
            b_dclr = QPushButton("Clear View")
            b_dclr.setObjectName("ToolBtn")
            b_dclr.clicked.connect(lambda: self.dev_console.clear())
            dev_bar.addWidget(b_dclr)
            t_dev_l.addLayout(dev_bar)
            self.dev_console = self._make_console()
            t_dev_l.addWidget(self.dev_console, 1)
            self.tabs.addTab(t_dev, "Live Device Log")

            # Tab 3: Artifacts
            t_art = QWidget()
            t_art_l = QVBoxLayout(t_art)
            t_art_l.setContentsMargins(12, 12, 12, 12)
            t_art_l.setSpacing(8)
            self.art_table = QTableWidget(0, 4)
            self.art_table.setHorizontalHeaderLabels(["Artifact", "Platform", "Size", "Path"])
            self.art_table.setAlternatingRowColors(True)
            self.art_table.setSelectionBehavior(QTableWidget.SelectionBehavior.SelectRows)
            self.art_table.setEditTriggers(QTableWidget.EditTrigger.NoEditTriggers)
            self.art_table.horizontalHeader().setSectionResizeMode(0, QHeaderView.ResizeMode.ResizeToContents)
            self.art_table.horizontalHeader().setSectionResizeMode(1, QHeaderView.ResizeMode.ResizeToContents)
            self.art_table.horizontalHeader().setSectionResizeMode(2, QHeaderView.ResizeMode.ResizeToContents)
            self.art_table.horizontalHeader().setSectionResizeMode(3, QHeaderView.ResizeMode.Stretch)
            t_art_l.addWidget(self.art_table, 1)
            art_bar = QHBoxLayout()
            b_ref = QPushButton("Refresh")
            b_ref.setObjectName("ToolBtn")
            b_ref.clicked.connect(self._refresh_artifacts)
            b_open = QPushButton("Open Folder")
            b_open.setObjectName("ToolBtn")
            b_open.clicked.connect(self._open_artifact_folder)
            art_bar.addWidget(b_ref)
            art_bar.addWidget(b_open)
            art_bar.addStretch()
            t_art_l.addLayout(art_bar)
            self.tabs.addTab(t_art, "Artifacts")

            # Tab 4: Git & GitHub Release
            t_rel = QWidget()
            t_rel_l = QVBoxLayout(t_rel)
            t_rel_l.setContentsMargins(16, 16, 16, 16)
            t_rel_l.setSpacing(12)

            rel_card = QFrame()
            rel_card.setObjectName("Card")
            rc_l = QVBoxLayout(rel_card)
            rc_l.setContentsMargins(16, 14, 16, 16)
            rc_l.setSpacing(10)

            self.git_state_lbl = QLabel("Checking git status...")
            self.git_state_lbl.setObjectName("Muted")
            rc_l.addWidget(self.git_state_lbl)

            row1 = QHBoxLayout()
            row1.addWidget(QLabel("Tag:"))
            self.tag_edit = QLineEdit(suggest_next_tag())
            self.tag_edit.setMaximumWidth(160)
            row1.addWidget(self.tag_edit)
            row1.addWidget(QLabel("Title:"))
            self.title_edit = QLineEdit(f"PokePad {self.tag_edit.text()}")
            row1.addWidget(self.title_edit, 1)
            rc_l.addLayout(row1)

            rc_l.addWidget(QLabel("Release Notes:"))
            self.notes_edit = QPlainTextEdit("Automated build release")
            self.notes_edit.setMaximumHeight(120)
            rc_l.addWidget(self.notes_edit)

            self.rel_arts_lbl = QLabel("Artifacts: checking...")
            self.rel_arts_lbl.setObjectName("Muted")
            rc_l.addWidget(self.rel_arts_lbl)

            rel_btns = QHBoxLayout()
            b_rel = QPushButton("Create Git Tag & GitHub Release")
            b_rel.setObjectName("PrimaryBtn")
            b_rel.clicked.connect(self._trigger_git_release)
            self.action_buttons.append(b_rel)
            b_gref = QPushButton("Refresh Git Info")
            b_gref.setObjectName("ToolBtn")
            b_gref.clicked.connect(self._refresh_git_info)
            rel_btns.addWidget(b_rel)
            rel_btns.addWidget(b_gref)
            rel_btns.addStretch()
            rc_l.addLayout(rel_btns)
            t_rel_l.addWidget(rel_card)
            t_rel_l.addStretch()
            self.tabs.addTab(t_rel, "Git & Release")

        def _add_action_card(self, parent: QVBoxLayout, title: str, actions: list[tuple[str, Callable[[], None]]]) -> None:
            card = QFrame()
            card.setObjectName("Card")
            lay = QVBoxLayout(card)
            lay.setContentsMargins(10, 10, 10, 10)
            lay.setSpacing(5)
            lbl = QLabel(title)
            lbl.setObjectName("SectionTitle")
            lay.addWidget(lbl)
            for text, fn in actions:
                btn = QPushButton(text)
                btn.clicked.connect(fn)
                self.action_buttons.append(btn)
                lay.addWidget(btn)
            parent.addWidget(card)

        def _make_console(self) -> QPlainTextEdit:
            ed = QPlainTextEdit()
            ed.setReadOnly(True)
            mono = "Consolas" if SYSTEM == "Windows" else ("Menlo" if SYSTEM == "Darwin" else "Monospace")
            ed.setFont(QFont(mono, 10 if SYSTEM == "Darwin" else 9))
            ed.setLineWrapMode(QPlainTextEdit.LineWrapMode.NoWrap)
            return ed

        @Slot(str, str)
        def _on_build_log(self, lvl: str, msg: str) -> None:
            self._append_log(self.build_console, self.con_autoscroll.isChecked(), lvl, msg)

        @Slot(str, str)
        def _on_dev_log(self, lvl: str, msg: str) -> None:
            self._append_log(self.dev_console, self.dev_autoscroll.isChecked(), lvl, msg)

        def _append_log(self, editor: QPlainTextEdit, autoscroll: bool, level: str, msg: str) -> None:
            palette = {
                "INFO": "#60A5FA",
                "OK": "#4ADE80",
                "WARN": "#FFCA28",
                "ERR": "#EF5350",
                "OUT": "#D8DEE9",
            }
            fmt = QTextCharFormat()
            fmt.setForeground(QColor(palette.get(level, "#D8DEE9")))
            cur = editor.textCursor()
            cur.movePosition(QTextCursor.MoveOperation.End)
            cur.insertText(msg + "\n", fmt)
            if autoscroll:
                editor.setTextCursor(cur)
                editor.ensureCursorVisible()

        def _task_build_all(self, log: LogFn, proc_cb: Callable[[subprocess.Popen[str] | None], None]) -> None:
            if SYSTEM == "Darwin":
                build_macos_app(False, log, proc_cb)
            elif SYSTEM == "Windows":
                build_android(False, False, False, False, log, proc_cb)
                build_windows_exe(False, True, log, proc_cb)
            else:
                build_android(False, False, False, False, log, proc_cb)
                if SYSTEM == "Linux":
                    build_linux_host(False, log, proc_cb)

        def _task_clean_build_all(self, log: LogFn, proc_cb: Callable[[subprocess.Popen[str] | None], None]) -> None:
            if SYSTEM == "Darwin":
                clean_macos_app(log)
            elif SYSTEM == "Windows":
                clean_android(log)
                clean_windows_exe(log)
            else:
                clean_all(log)
            self._task_build_all(log, proc_cb)

        def _start_task(self, name: str, fn: Callable[[LogFn, Callable[[subprocess.Popen[str] | None], None]], None]) -> None:
            if self.build_thread and self.build_thread.isRunning():
                QMessageBox.warning(self, "Busy", "A build task is already running.")
                return
            for b in self.action_buttons:
                b.setEnabled(False)
            self.stop_btn.setEnabled(True)
            self.tabs.setCurrentIndex(0)
            self.status_pill.setText(f"● {name}...")
            self.status_pill.setStyleSheet("color: #FFCA28;")
            self.progress.setRange(0, 0)

            self.build_thread = QThread(self)
            self.build_worker = BuildWorker(name, fn)
            self.build_worker.moveToThread(self.build_thread)
            self.build_thread.started.connect(self.build_worker.run)
            self.build_worker.log_sig.connect(self._on_build_log, Qt.ConnectionType.QueuedConnection)
            self.build_worker.finished_sig.connect(self._on_task_done, Qt.ConnectionType.QueuedConnection)
            self.build_worker.finished_sig.connect(self.build_thread.quit)
            self.build_thread.start()

        def _on_task_done(self, ok: bool, label: str) -> None:
            for b in self.action_buttons:
                b.setEnabled(True)
            self.stop_btn.setEnabled(False)
            self.progress.setRange(0, 1)
            self.progress.setValue(1 if ok else 0)
            self.status_pill.setText(f"● {label}")
            self.status_pill.setStyleSheet(f"color: {'#4ADE80' if ok else '#EF5350'};")
            self._refresh_devices()
            self._refresh_artifacts()
            self._refresh_git_info()

        def _stop_build(self) -> None:
            if self.build_worker:
                self.stop_btn.setEnabled(False)
                self.status_pill.setText("● Stopping...")
                self.status_pill.setStyleSheet("color: #FFCA28;")
                self.build_worker.stop()
                self._append_log(self.build_console, True, "WARN", "Stopping task and child processes...")

        def _refresh_devices(self) -> None:
            adb = resolve_adb()
            if not adb:
                self.adb_pill.setText("● ADB: not found")
                self.adb_pill.setStyleSheet("color: #8B95AA;")
            else:
                rc, out, _ = capture([adb, "devices", "-l"])
                lines = [ln for ln in out.splitlines()[1:] if ln.strip()] if rc == 0 else []
                if lines:
                    self.adb_pill.setText(f"● ADB: {lines[0].split()[0]}")
                    self.adb_pill.setStyleSheet("color: #4ADE80;")
                else:
                    self.adb_pill.setText("● ADB: 0 devices")
                    self.adb_pill.setStyleSheet("color: #FFCA28;")

            host_label = "Host.exe" if SYSTEM == "Windows" else ("Mac Host" if SYSTEM == "Darwin" else "Linux Host")
            if is_win_host_running():
                self.host_pill.setText(f"● {host_label}: running")
                self.host_pill.setStyleSheet("color: #4ADE80;")
            else:
                self.host_pill.setText(f"● {host_label}: stopped")
                self.host_pill.setStyleSheet("color: #8B95AA;")

        def _adb_quick(self, args: list[str]) -> None:
            adb = resolve_adb()
            if not adb:
                self._append_log(self.dev_console, True, "ERR", "adb not found.")
                return
            rc, out, err = capture([adb, *args])
            msg = out or err or f"adb {' '.join(args)} (exit {rc})"
            self._append_log(self.dev_console, self.dev_autoscroll.isChecked(), "INFO" if rc == 0 else "ERR", msg)

        def _toggle_logcat(self) -> None:
            if self.logcat_thread and self.logcat_thread.isRunning():
                if self.logcat_worker:
                    self.logcat_worker.stop()
                self.logcat_btn.setText("Start Live Logcat")
                self.logcat_btn.setObjectName("SuccessBtn")
                self.logcat_btn.style().unpolish(self.logcat_btn)
                self.logcat_btn.style().polish(self.logcat_btn)
                return

            adb = resolve_adb()
            if not adb:
                QMessageBox.critical(self, "ADB Missing", "adb not found. Set ANDROID_HOME.")
                return

            self.tabs.setCurrentIndex(1)
            self.logcat_btn.setText("Stop Live Logcat")
            self.logcat_btn.setObjectName("PrimaryBtn")
            self.logcat_btn.style().unpolish(self.logcat_btn)
            self.logcat_btn.style().polish(self.logcat_btn)

            self.logcat_thread = QThread(self)
            self.logcat_worker = LogcatWorker(adb, self.filter_combo.currentText().strip())
            self.logcat_worker.moveToThread(self.logcat_thread)
            self.logcat_thread.started.connect(self.logcat_worker.run)
            self.logcat_worker.line_sig.connect(self._on_dev_log, Qt.ConnectionType.QueuedConnection)
            self.logcat_worker.stopped_sig.connect(self.logcat_thread.quit)
            self.logcat_thread.start()

        def _refresh_artifacts(self) -> None:
            arts = collect_artifacts()
            self.art_table.setRowCount(len(arts))
            for i, art in enumerate(arts):
                plat = "Android" if art.suffix == ".apk" else ("Windows" if art.suffix == ".exe" else "macOS")
                mb = f"{artifact_size(art) / (1024 * 1024):.2f} MB"
                self.art_table.setItem(i, 0, QTableWidgetItem(art.name))
                self.art_table.setItem(i, 1, QTableWidgetItem(plat))
                self.art_table.setItem(i, 2, QTableWidgetItem(mb))
                self.art_table.setItem(i, 3, QTableWidgetItem(str(art.relative_to(ROOT_DIR))))

        def _open_artifact_folder(self) -> None:
            arts = collect_artifacts()
            if not arts:
                return
            row = self.art_table.currentRow()
            target = arts[row] if 0 <= row < len(arts) else arts[0]
            if SYSTEM == "Windows":
                os.startfile(str(target.parent))  # type: ignore[attr-defined]
            elif SYSTEM == "Darwin":
                subprocess.Popen(["open", str(target.parent)])
            else:
                subprocess.Popen(["xdg-open", str(target.parent)])

        def _refresh_git_info(self) -> None:
            _, branch, _ = capture(["git", "rev-parse", "--abbrev-ref", "HEAD"])
            _, status, _ = capture(["git", "status", "--porcelain"])
            _, remote, _ = capture(["git", "remote", "get-url", "origin"])
            dirty = len(status.splitlines()) if status else 0
            self.git_state_lbl.setText(
                f"Branch: {branch or 'none'}  |  Remote: {remote or 'none'}  |  Working tree: {dirty} change(s)"
            )
            arts = collect_artifacts()
            self.rel_arts_lbl.setText(
                "Attached artifacts: " + (", ".join(a.name for a in arts) if arts else "none built yet")
            )

        def _trigger_git_release(self) -> None:
            tag = self.tag_edit.text().strip()
            title = self.title_edit.text().strip()
            notes = self.notes_edit.toPlainText().strip()
            if not tag:
                QMessageBox.warning(self, "Missing Tag", "Enter a release tag (e.g. v0.1.0).")
                return
            self._start_task(f"Release {tag}", lambda lg, _p: create_git_release(tag, title, notes, False, lg))

        def closeEvent(self, event) -> None:  # type: ignore[override]
            if self.logcat_worker:
                self.logcat_worker.stop()
            if self.logcat_thread and self.logcat_thread.isRunning():
                self.logcat_thread.quit()
                self.logcat_thread.wait(1500)
            if self.build_worker:
                self.build_worker.stop()
            if self.build_thread and self.build_thread.isRunning():
                self.build_thread.quit()
                self.build_thread.wait(1500)
            super().closeEvent(event)

    app = QApplication(sys.argv)
    app.setStyle("Fusion")
    app.setApplicationName("PokePad Studio")
    app.setWindowIcon(QIcon(make_pokeball_pixmap(64)))
    app.setStyleSheet(STUDIO_QSS)
    win = StudioWindow()
    win.show()
    app.exec()


def interactive_cli_menu() -> None:
    while True:
        print(f"""
{CYAN}==============================================
        PokePad Remote Build & Release
=============================================={RESET}
  1) Build & Test Android APK (Debug)
  2) Build & Test Android APK (Debug + Release)
  3) Build, Install & ADB Test Android (Debug)
  4) Build, Install & ADB Test Android (Release)
  5) Build Windows .exe (host-rs)
  6) Build & Launch Windows .exe
  7) Build macOS .app
  8) Build & Install macOS .app
  9) Build All Supported Targets
 10) Clean & Build All
 11) Clean All Build Caches
 12) Create Git Release (Tag, Push & Artifacts)
 13) Uninstall & Install Latest APK
  0) Exit
{CYAN}=============================================={RESET}""")
        choice = input("Select option [0-13]: ").strip()
        start_ts = time.monotonic()
        if choice == "1":
            build_android(release=False)
        elif choice == "2":
            build_android(release=True)
        elif choice == "3":
            build_android(release=False, install=True, adb_test=True, uninstall_first=True)
        elif choice == "4":
            build_android(release=True, install=True, adb_test=True, uninstall_first=True)
        elif choice == "5":
            build_windows_exe(launch=False)
        elif choice == "6":
            build_windows_exe(launch=True)
        elif choice == "7":
            build_macos_app(install=False)
        elif choice == "8":
            build_macos_app(install=True)
        elif choice == "9":
            build_android()
            if SYSTEM == "Windows":
                build_windows_exe()
            elif SYSTEM == "Darwin":
                build_macos_app()
        elif choice == "10":
            clean_all()
            build_android()
            if SYSTEM == "Windows":
                build_windows_exe()
            elif SYSTEM == "Darwin":
                build_macos_app()
        elif choice == "11":
            clean_all()
        elif choice == "12":
            create_git_release()
        elif choice == "13":
            reinstall_latest_android(adb_test=True)
        elif choice == "0":
            return
        else:
            default_log("WARN", f"Invalid choice: {choice}")
            continue
        elapsed = int(time.monotonic() - start_ts)
        print(f"\n=== Build Summary ({elapsed}s) ===")
        for art in collect_artifacts():
            print(f"  {GREEN}[ARTIFACT]{RESET} {art} ({artifact_size(art)} bytes)")


def main() -> None:
    parser = argparse.ArgumentParser(description="PokePad Remote Build & Release Studio")
    parser.add_argument("--cli", action="store_true", help="Use terminal text menu instead of GUI")
    parser.add_argument("--android", action="store_true", help="Build & test Android APK")
    parser.add_argument("--exe", "--win", action="store_true", help="Build Windows .exe")
    parser.add_argument("--mac", "--app", "--dmg", action="store_true", help="Build macOS .app")
    parser.add_argument("--linux", action="store_true", help="Build Linux host binary (host-rs)")
    parser.add_argument("--all", action="store_true", help="Build all targets supported on this OS")
    parser.add_argument("--clean", action="store_true", help="Clean caches before building (or alone with no targets)")
    parser.add_argument("--release", action="store_true", help="Include Android release APK")
    parser.add_argument("--install", action="store_true", help="Install/launch built target")
    parser.add_argument("--adb-test", action="store_true", help="Install APK via adb and verify logcat")
    parser.add_argument("--uninstall", action="store_true", help="Uninstall existing app before installing APK")
    parser.add_argument("--reinstall-apk", action="store_true", help="Uninstall app and install latest built APK")
    parser.add_argument("--git-release", nargs="?", const="", default=None, help="Create git tag & GitHub release (optional tag)")
    args = parser.parse_args()

    if len(sys.argv) == 1:
        launch_gui()
        return
    if args.cli:
        interactive_cli_menu()
        return

    start_ts = time.monotonic()
    if args.clean:
        clean_all()
        if not any([args.android, args.exe, args.mac, args.linux, args.all, args.reinstall_apk, args.git_release is not None]):
            return

    if args.all or args.android:
        build_android(release=args.release, install=args.install or args.adb_test, adb_test=args.adb_test, uninstall_first=args.uninstall)
    if args.reinstall_apk:
        reinstall_latest_android(adb_test=True)
    if args.all or args.exe:
        build_windows_exe(launch=args.install)
    if args.all or args.mac:
        build_macos_app(install=args.install)
    if args.all or args.linux:
        build_linux_host(launch=args.install)
    if args.git_release is not None:
        create_git_release(tag_arg=args.git_release or None)

    elapsed = int(time.monotonic() - start_ts)
    print(f"\n=== Build Summary ({elapsed}s) ===")
    for art in collect_artifacts():
        print(f"  {GREEN}[ARTIFACT]{RESET} {art} ({artifact_size(art)} bytes)")


if __name__ == "__main__":
    main()
