#!/usr/bin/env python3
"""Cross-platform PokePad Remote build, test, live device log, and Git release studio."""

from __future__ import annotations

import argparse
import ctypes
import json
import os
import platform
import queue
import re
import shutil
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
    )
    if proc_cb:
        proc_cb(proc)
    assert proc.stdout is not None
    for line in proc.stdout:
        log("OUT", line.rstrip("\r\n"))
    rc = proc.wait()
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
            Path("/usr/lib/jvm/java-17-openjdk-amd64"),
        ]
        for cand in java_candidates:
            if cand.is_dir():
                env["JAVA_HOME"] = str(cand)
                break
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


def clean_all(log: LogFn = default_log) -> None:
    log("INFO", "Cleaning build caches and artifacts...")
    targets = [
        ROOT_DIR / "android-app" / "build",
        ROOT_DIR / "android-app" / "app" / "build",
        ROOT_DIR / "android-app" / ".gradle",
        ROOT_DIR / "host-rs" / "target",
        ROOT_DIR / "host-rs" / "dist",
        ROOT_DIR / "mac-host" / ".build",
        ROOT_DIR / "mac-host" / "dist",
    ]
    for path in targets:
        if path.exists():
            shutil.rmtree(path, ignore_errors=True)
            log("INFO", f"Removed {path.relative_to(ROOT_DIR)}")
    log("OK", "Clean complete.")


def build_android(
    release: bool = False,
    install: bool = False,
    adb_test: bool = False,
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
        adb = resolve_adb(env)
        if not adb:
            raise RuntimeError("adb not found. Set ANDROID_HOME or add platform-tools to PATH.")

        apk_rel = Path("app/build/outputs/apk/release/app-release-unsigned.apk") if release else Path("app/build/outputs/apk/debug/app-debug.apk")
        apk_path = android_dir / apk_rel
        log("INFO", f"Installing {apk_path.name} via adb...")
        run_stream([adb, "install", "-r", str(apk_path)], log=log, proc_cb=proc_cb)
        if adb_test:
            run_stream([adb, "logcat", "-c"], log=log, check=False)
            run_stream([adb, "shell", "am", "force-stop", "com.pokepad.remote"], log=log, check=False)
            run_stream([adb, "shell", "am", "start", "-n", "com.pokepad.remote/.MainActivity"], log=log)
            time.sleep(3)
            _, pid, _ = capture([adb, "shell", "pidof", "com.pokepad.remote"])
            log("INFO", f"Running PID: {pid or 'none'}")
            run_stream([adb, "logcat", "-d", "-v", "time", "PokePadNet:V", "AndroidRuntime:E", "FATAL:E", "*:S"], log=log, check=False)
        log("OK", "Android install complete.")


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
    env: dict[str, str] = {}
    if cargo_bin.is_dir():
        env["PATH"] = f"{cargo_bin}{os.pathsep}{os.environ.get('PATH', '')}"
    cargo = shutil.which("cargo", path=env.get("PATH")) or str(cargo_bin / ("cargo.exe" if SYSTEM == "Windows" else "cargo"))
    rustup = shutil.which("rustup", path=env.get("PATH")) or str(cargo_bin / ("rustup.exe" if SYSTEM == "Windows" else "rustup"))
    if not Path(cargo).exists():
        raise RuntimeError("cargo not found. Install Rust from https://rustup.rs/")
    return cargo, rustup, env


def is_win_host_running() -> bool:
    if SYSTEM != "Windows":
        return False
    rc, out, _ = capture(["tasklist", "/FI", "IMAGENAME eq pokepad-host.exe", "/NH"])
    return rc == 0 and "pokepad-host.exe" in out.lower()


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


def build_macos_dmg(
    install: bool = False,
    log: LogFn = default_log,
    proc_cb: Callable[[subprocess.Popen[str] | None], None] | None = None,
) -> None:
    if SYSTEM != "Darwin":
        log("WARN", "macOS .app/.dmg build requires macOS (Darwin).")
        return

    mac_dir = ROOT_DIR / "mac-host"
    log("INFO", "Building Swift mac-host .app & .dmg...")
    run_stream(["swift", "test"], cwd=mac_dir, log=log, proc_cb=proc_cb)
    dmg_script = mac_dir / "scripts" / "build_dmg.sh"
    os.chmod(dmg_script, 0o755)
    run_stream([str(dmg_script)], cwd=mac_dir, log=log, proc_cb=proc_cb)

    host_dir = ROOT_DIR / "host-rs"
    if shutil.which("cargo"):
        log("INFO", "Building Rust host-rs macOS .app & .dmg...")
        run_stream(["cargo", "test"], cwd=host_dir, log=log, proc_cb=proc_cb)
        run_stream(["cargo", "build", "--release"], cwd=host_dir, log=log, proc_cb=proc_cb)
        app_macos = host_dir / "dist" / "PokePadHost-RS.app" / "Contents" / "MacOS"
        app_res = host_dir / "dist" / "PokePadHost-RS.app" / "Contents" / "Resources"
        app_macos.mkdir(parents=True, exist_ok=True)
        app_res.mkdir(parents=True, exist_ok=True)
        shutil.copy2(host_dir / "target" / "release" / "pokepad-host", app_macos / "pokepad-host")
        run_stream([
            "hdiutil", "create", "-volname", "PokePad Host RS",
            "-srcfolder", str(host_dir / "dist" / "PokePadHost-RS.app"),
            "-ov", "-format", "UDZO",
            str(host_dir / "dist" / "PokePadHost-RS.dmg"),
        ], log=log, proc_cb=proc_cb)

    log("OK", "macOS .app / .dmg built.")
    if install:
        src_app = mac_dir / "dist" / "PokePadHost.app"
        dst_app = Path("/Applications/PokePadHost.app")
        if dst_app.exists():
            shutil.rmtree(dst_app)
        shutil.copytree(src_app, dst_app)
        log("OK", f"Installed {dst_app}")


def collect_artifacts() -> list[Path]:
    candidates = [
        ROOT_DIR / "android-app" / "app" / "build" / "outputs" / "apk" / "debug" / "app-debug.apk",
        ROOT_DIR / "android-app" / "app" / "build" / "outputs" / "apk" / "release" / "app-release-unsigned.apk",
        ROOT_DIR / "host-rs" / "target" / "release" / "pokepad-host.exe",
        ROOT_DIR / "mac-host" / "dist" / "PokePadHost.dmg",
        ROOT_DIR / "host-rs" / "dist" / "PokePadHost-RS.dmg",
    ]
    return [p for p in candidates if p.is_file()]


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
        log("INFO", f"  - {art.relative_to(ROOT_DIR)} ({art.stat().st_size} bytes)")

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
        cmd = [gh_bin, "release", "create", tag, *[str(a) for a in artifacts], "--title", title, "--notes", notes]
        run_stream(cmd, log=log)
        log("OK", f"GitHub Release {tag} created via gh CLI.")
        return

    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    repo = parse_github_repo(remote_url) if rc_rem == 0 else None
    if token and repo:
        create_github_release_via_api(repo, token, tag, title, notes, artifacts, log=log)
        return

    log("WARN", "gh CLI and GITHUB_TOKEN not found; git tag pushed, GitHub Release skipped.")
    if repo:
        log("INFO", f"Create release manually: https://github.com/{repo}/releases/new?tag={tag}")


# ==============================================================================
# Dark-Mode Poké-Themed Build & Live Device Studio GUI (tkinter)
# ==============================================================================

def launch_gui() -> None:
    import tkinter as tk
    from tkinter import messagebox, ttk

    BG_DEEP = "#0D0F14"
    CARD_BG = "#161A23"
    INSET_BG = "#0F1219"
    BORDER = "#2C3242"
    POKE_RED = "#EF5350"
    POKE_GOLD = "#FFCA28"
    GREEN_OK = "#66BB6A"
    TEXT_PRI = "#ECF0F6"
    TEXT_MUT = "#96A0B4"

    class BuildStudioApp:
        def __init__(self, root: tk.Tk) -> None:
            self.root = root
            self.root.title("PokePad Build & Release Studio")
            self.root.geometry("1120x720")
            self.root.minsize(920, 600)
            self.root.configure(bg=BG_DEEP)

            self._apply_win_dark_titlebar()
            self._load_icon()
            self._configure_styles()

            self.build_queue: queue.Queue[tuple[str, str]] = queue.Queue()
            self.device_queue: queue.Queue[tuple[str, str]] = queue.Queue()
            self.active_proc: subprocess.Popen[str] | None = None
            self.logcat_proc: subprocess.Popen[str] | None = None
            self.worker_running = False
            self.task_start: float | None = None

            self.status_var = tk.StringVar(value="● Idle")
            self.device_var = tk.StringVar(value="ADB: scanning...")
            self.win_proc_var = tk.StringVar(value="Host.exe: checking...")
            self.filter_var = tk.StringVar(value="PokePadNet|AndroidRuntime|FATAL")
            self.autoscroll_var = tk.BooleanVar(value=True)
            self.tag_var = tk.StringVar(value=suggest_next_tag())
            self.title_var = tk.StringVar(value=f"PokePad {self.tag_var.get()}")
            self.notes_var = tk.StringVar(value="Automated build release")

            self._build_layout()
            self._poll_queues()
            self._refresh_devices()
            self._refresh_artifacts()
            self.root.protocol("WM_DELETE_WINDOW", self._on_close)

        def _apply_win_dark_titlebar(self) -> None:
            if SYSTEM != "Windows":
                return
            try:
                self.root.update()
                hwnd = ctypes.windll.user32.GetParent(self.root.winfo_id())
                ctypes.windll.dwmapi.DwmSetWindowAttribute(hwnd, 20, ctypes.byref(ctypes.c_int(1)), 4)
            except Exception:
                pass

        def _load_icon(self) -> None:
            icon_png = ROOT_DIR / "host-rs" / "assets" / "icon.png"
            if icon_png.is_file():
                try:
                    self._icon_img = tk.PhotoImage(file=str(icon_png))
                    self.root.iconphoto(True, self._icon_img)
                except Exception:
                    pass

        def _configure_styles(self) -> None:
            style = ttk.Style(self.root)
            style.theme_use("clam")
            style.configure(".", background=BG_DEEP, foreground=TEXT_PRI, fieldbackground=INSET_BG)
            style.configure("Card.TFrame", background=CARD_BG, relief="flat")
            style.configure("TNotebook", background=BG_DEEP, borderwidth=0)
            style.configure("TNotebook.Tab", background=CARD_BG, foreground=TEXT_MUT, padding=(12, 6), borderwidth=0)
            style.map("TNotebook.Tab", background=[("selected", INSET_BG)], foreground=[("selected", POKE_GOLD)])
            style.configure("Poke.Horizontal.TProgressbar", troughcolor=INSET_BG, background=POKE_RED, borderwidth=0, thickness=6)

        def _make_btn(self, parent: tk.Widget, text: str, cmd: Callable[[], None], accent: str = BORDER, fg: str = TEXT_PRI) -> tk.Button:
            return tk.Button(
                parent,
                text=text,
                command=cmd,
                bg="#1E2430" if accent == BORDER else accent,
                fg=fg,
                activebackground="#2A3242",
                activeforeground=TEXT_PRI,
                relief="flat",
                bd=0,
                padx=10,
                pady=6,
                font=("Segoe UI", 9, "bold"),
                cursor="hand2",
                anchor="w",
            )

        def _make_card(self, parent: tk.Widget, title: str) -> tk.Frame:
            outer = tk.Frame(parent, bg=CARD_BG, highlightbackground=BORDER, highlightthickness=1, padx=10, pady=8)
            tk.Label(outer, text=title, bg=CARD_BG, fg=POKE_GOLD, font=("Segoe UI", 8, "bold")).pack(anchor="w", pady=(0, 6))
            return outer

        def _build_layout(self) -> None:
            # Header
            hdr = tk.Frame(self.root, bg=BG_DEEP, padx=14, pady=10)
            hdr.pack(fill="x")
            tk.Label(hdr, text="◉ PokePad Build & Release Studio", bg=BG_DEEP, fg=TEXT_PRI, font=("Segoe UI", 14, "bold")).pack(side="left")

            _, branch, _ = capture(["git", "rev-parse", "--abbrev-ref", "HEAD"])
            meta = f"{SYSTEM} · git:{branch or 'none'}"
            tk.Label(hdr, text=meta, bg=CARD_BG, fg=TEXT_MUT, padx=8, pady=3, font=("Segoe UI", 9)).pack(side="left", padx=10)

            self.stop_btn = self._make_btn(hdr, "■ Stop Task", self._stop_active_task, accent=POKE_RED, fg="#FFFFFF")
            self.stop_btn.pack(side="right", padx=(6, 0))
            self.stop_btn.configure(state="disabled")

            self.status_lbl = tk.Label(hdr, textvariable=self.status_var, bg=CARD_BG, fg=POKE_GOLD, padx=10, pady=4, font=("Segoe UI", 9, "bold"))
            self.status_lbl.pack(side="right")

            self.pbar = ttk.Progressbar(self.root, style="Poke.Horizontal.TProgressbar", mode="indeterminate")
            self.pbar.pack(fill="x", padx=14, pady=(0, 8))

            # Body split
            body = tk.Frame(self.root, bg=BG_DEEP, padx=14, pady=0)
            body.pack(fill="both", expand=True, pady=(0, 12))

            # Left Sidebar (scrollable-friendly compact cards)
            sidebar = tk.Frame(body, bg=BG_DEEP, width=290)
            sidebar.pack(side="left", fill="y", padx=(0, 12))
            sidebar.pack_propagate(False)

            c_android = self._make_card(sidebar, "ANDROID APK")
            c_android.pack(fill="x", pady=(0, 8))
            for label, fn in [
                ("Build & Test (Debug)", lambda: self._run_task("Android Debug", lambda: build_android(False, False, False, self._q_log, self._set_proc))),
                ("Build & Test (Debug + Release)", lambda: self._run_task("Android Release", lambda: build_android(True, False, False, self._q_log, self._set_proc))),
                ("Install & ADB Test (Debug)", lambda: self._run_task("ADB Test Debug", lambda: build_android(False, True, True, self._q_log, self._set_proc))),
                ("Install & ADB Test (Release)", lambda: self._run_task("ADB Test Release", lambda: build_android(True, True, True, self._q_log, self._set_proc))),
            ]:
                self._make_btn(c_android, label, fn).pack(fill="x", pady=2)

            c_desk = self._make_card(sidebar, "DESKTOP HOSTS")
            c_desk.pack(fill="x", pady=(0, 8))
            for label, fn in [
                ("Build Windows .exe", lambda: self._run_task("Windows .exe", lambda: build_windows_exe(False, True, self._q_log, self._set_proc))),
                ("Build & Launch Windows .exe", lambda: self._run_task("Launch .exe", lambda: build_windows_exe(True, True, self._q_log, self._set_proc))),
                ("Build macOS .app / .dmg", lambda: self._run_task("macOS .dmg", lambda: build_macos_dmg(False, self._q_log, self._set_proc))),
                ("Build & Install macOS .app", lambda: self._run_task("Install .app", lambda: build_macos_dmg(True, self._q_log, self._set_proc))),
            ]:
                self._make_btn(c_desk, label, fn).pack(fill="x", pady=2)

            c_all = self._make_card(sidebar, "ALL & MAINTENANCE")
            c_all.pack(fill="x", pady=(0, 8))
            self._make_btn(c_all, "Build All Supported", lambda: self._run_task("Build All", self._build_all_supported)).pack(fill="x", pady=2)
            self._make_btn(c_all, "Clean & Build All", lambda: self._run_task("Clean + Build All", self._clean_and_build_all)).pack(fill="x", pady=2)
            self._make_btn(c_all, "Clean All Caches", lambda: self._run_task("Clean All", lambda: clean_all(self._q_log))).pack(fill="x", pady=2)

            c_rel = self._make_card(sidebar, "GIT & GITHUB RELEASE")
            c_rel.pack(fill="x")
            for lbl, var in [("Tag:", self.tag_var), ("Title:", self.title_var), ("Notes:", self.notes_var)]:
                row = tk.Frame(c_rel, bg=CARD_BG)
                row.pack(fill="x", pady=2)
                tk.Label(row, text=lbl, width=6, anchor="w", bg=CARD_BG, fg=TEXT_MUT, font=("Segoe UI", 8)).pack(side="left")
                tk.Entry(row, textvariable=var, bg=INSET_BG, fg=TEXT_PRI, insertbackground=TEXT_PRI, relief="flat", font=("Consolas", 9)).pack(side="left", fill="x", expand=True, ipady=3)
            self._make_btn(c_rel, "Create Git Release", self._trigger_git_release, accent=POKE_RED, fg="#FFFFFF").pack(fill="x", pady=(6, 0))

            # Right Main Area
            right = tk.Frame(body, bg=BG_DEEP)
            right.pack(side="left", fill="both", expand=True)

            # Live Device & Host Bar
            dev_bar = self._make_card(right, "CONNECTED DEVICES & LIVE TESTING")
            dev_bar.pack(fill="x", pady=(0, 8))
            top_row = tk.Frame(dev_bar, bg=CARD_BG)
            top_row.pack(fill="x")
            tk.Label(top_row, textvariable=self.device_var, bg=INSET_BG, fg=GREEN_OK, padx=8, pady=4, font=("Consolas", 9)).pack(side="left")
            tk.Label(top_row, textvariable=self.win_proc_var, bg=INSET_BG, fg=TEXT_MUT, padx=8, pady=4, font=("Consolas", 9)).pack(side="left", padx=6)
            self._make_btn(top_row, "Refresh", self._refresh_devices).pack(side="right")
            self._make_btn(top_row, "Launch App", lambda: self._adb_quick(["shell", "am", "start", "-n", "com.pokepad.remote/.MainActivity"])).pack(side="right", padx=4)
            self._make_btn(top_row, "Force Stop", lambda: self._adb_quick(["shell", "am", "force-stop", "com.pokepad.remote"])).pack(side="right")

            flt_row = tk.Frame(dev_bar, bg=CARD_BG)
            flt_row.pack(fill="x", pady=(6, 0))
            tk.Label(flt_row, text="Logcat Filter:", bg=CARD_BG, fg=TEXT_MUT, font=("Segoe UI", 8)).pack(side="left")
            tk.Entry(flt_row, textvariable=self.filter_var, bg=INSET_BG, fg=TEXT_PRI, insertbackground=TEXT_PRI, relief="flat", font=("Consolas", 9), width=32).pack(side="left", padx=6, ipady=3)
            self.logcat_btn = self._make_btn(flt_row, "▶ Start Live Logcat", self._toggle_logcat, accent="#1F4D36", fg=GREEN_OK)
            self.logcat_btn.pack(side="left", padx=4)
            self._make_btn(flt_row, "Clear Logcat", lambda: self._adb_quick(["logcat", "-c"])).pack(side="left")
            tk.Checkbutton(
                flt_row, text="Auto-scroll", variable=self.autoscroll_var,
                bg=CARD_BG, fg=TEXT_MUT, selectcolor=INSET_BG, activebackground=CARD_BG, activeforeground=TEXT_PRI,
            ).pack(side="right")

            # Tabs
            self.tabs = ttk.Notebook(right)
            self.tabs.pack(fill="both", expand=True)

            # Tab 1: Build Console
            t_build = tk.Frame(self.tabs, bg=INSET_BG)
            self.tabs.add(t_build, text="  Build Console  ")
            self.build_text = self._make_log_widget(t_build)
            self._make_btn(t_build, "Clear Console", lambda: self.build_text.delete("1.0", "end")).pack(anchor="e", padx=6, pady=4)

            # Tab 2: Live Device Log
            t_dev = tk.Frame(self.tabs, bg=INSET_BG)
            self.tabs.add(t_dev, text="  Live Device Log  ")
            self.dev_text = self._make_log_widget(t_dev)
            self._make_btn(t_dev, "Clear Device Log", lambda: self.dev_text.delete("1.0", "end")).pack(anchor="e", padx=6, pady=4)

            # Tab 3: Artifacts
            t_art = tk.Frame(self.tabs, bg=INSET_BG, padx=10, pady=10)
            self.tabs.add(t_art, text="  Artifacts  ")
            self.art_list = tk.Listbox(t_art, bg=CARD_BG, fg=TEXT_PRI, selectbackground=POKE_RED, relief="flat", font=("Consolas", 10))
            self.art_list.pack(fill="both", expand=True)
            art_btns = tk.Frame(t_art, bg=INSET_BG)
            art_btns.pack(fill="x", pady=(6, 0))
            self._make_btn(art_btns, "Refresh Artifacts", self._refresh_artifacts).pack(side="left")
            self._make_btn(art_btns, "Open Folder", self._open_selected_artifact_dir).pack(side="left", padx=6)

        def _make_log_widget(self, parent: tk.Widget) -> tk.Text:
            frame = tk.Frame(parent, bg=INSET_BG)
            frame.pack(fill="both", expand=True)
            txt = tk.Text(
                frame, bg=INSET_BG, fg=TEXT_PRI, insertbackground=TEXT_PRI,
                relief="flat", font=("Consolas", 9), wrap="none", padx=8, pady=6,
            )
            sb_y = tk.Scrollbar(frame, command=txt.yview)
            sb_x = tk.Scrollbar(frame, orient="horizontal", command=txt.xview)
            txt.configure(yscrollcommand=sb_y.set, xscrollcommand=sb_x.set)
            sb_y.pack(side="right", fill="y")
            sb_x.pack(side="bottom", fill="x")
            txt.pack(side="left", fill="both", expand=True)
            txt.tag_config("INFO", foreground="#64B5F6")
            txt.tag_config("OK", foreground=GREEN_OK)
            txt.tag_config("WARN", foreground=POKE_GOLD)
            txt.tag_config("ERR", foreground=POKE_RED)
            txt.tag_config("OUT", foreground=TEXT_PRI)
            return txt

        def _q_log(self, level: str, msg: str) -> None:
            self.build_queue.put((level, msg))

        def _set_proc(self, proc: subprocess.Popen[str] | None) -> None:
            self.active_proc = proc

        def _build_all_supported(self) -> None:
            build_android(False, False, False, self._q_log, self._set_proc)
            if SYSTEM == "Windows":
                build_windows_exe(False, True, self._q_log, self._set_proc)
            elif SYSTEM == "Darwin":
                build_macos_dmg(False, self._q_log, self._set_proc)

        def _clean_and_build_all(self) -> None:
            clean_all(self._q_log)
            self._build_all_supported()

        def _trigger_git_release(self) -> None:
            tag = self.tag_var.get().strip()
            title = self.title_var.get().strip()
            notes = self.notes_var.get().strip()
            if not tag:
                messagebox.showerror("Missing Tag", "Enter a release tag (e.g. v0.1.0).")
                return
            self._run_task(f"Release {tag}", lambda: create_git_release(tag, title, notes, False, self._q_log))

        def _run_task(self, name: str, fn: Callable[[], None]) -> None:
            if self.worker_running:
                messagebox.showwarning("Task Running", "Wait for the current task or click Stop Task.")
                return
            self.worker_running = True
            self.task_start = time.monotonic()
            self.tabs.select(0)
            self.status_var.set(f"● {name}...")
            self.status_lbl.configure(fg=POKE_GOLD)
            self.stop_btn.configure(state="normal")
            self.pbar.start(12)
            self._q_log("INFO", f"=== Starting: {name} ===")

            def worker() -> None:
                try:
                    fn()
                    elapsed = int(time.monotonic() - (self.task_start or time.monotonic()))
                    self._q_log("OK", f"=== Finished {name} ({elapsed}s) ===")
                    self.root.after(0, lambda: self._finish_task(True, f"● Done ({elapsed}s)"))
                except Exception as exc:
                    self._q_log("ERR", f"Failed: {exc}")
                    self.root.after(0, lambda: self._finish_task(False, "● Failed"))

            threading.Thread(target=worker, daemon=True).start()

        def _finish_task(self, ok: bool, status_text: str) -> None:
            self.worker_running = False
            self.pbar.stop()
            self.stop_btn.configure(state="disabled")
            self.status_var.set(status_text)
            self.status_lbl.configure(fg=GREEN_OK if ok else POKE_RED)
            self._refresh_devices()
            self._refresh_artifacts()

        def _stop_active_task(self) -> None:
            if self.active_proc and self.active_proc.poll() is None:
                self.active_proc.terminate()
                self._q_log("WARN", "Terminated active build process.")

        def _refresh_devices(self) -> None:
            def check() -> None:
                adb = resolve_adb()
                if not adb:
                    dev_txt = "ADB: not found"
                else:
                    rc, out, _ = capture([adb, "devices", "-l"])
                    lines = [ln for ln in out.splitlines()[1:] if ln.strip()] if rc == 0 else []
                    dev_txt = f"ADB: {len(lines)} device(s)" + (f" ({lines[0].split()[0]})" if lines else "")
                host_txt = "pokepad-host.exe: running" if is_win_host_running() else "pokepad-host.exe: stopped"
                self.root.after(0, lambda: (self.device_var.set(dev_txt), self.win_proc_var.set(host_txt)))

            threading.Thread(target=check, daemon=True).start()

        def _adb_quick(self, args: list[str]) -> None:
            adb = resolve_adb()
            if not adb:
                self.device_queue.put(("ERR", "adb not found."))
                return
            threading.Thread(target=lambda: run_stream([adb, *args], log=lambda lvl, m: self.device_queue.put((lvl, m)), check=False), daemon=True).start()

        def _toggle_logcat(self) -> None:
            if self.logcat_proc and self.logcat_proc.poll() is None:
                self.logcat_proc.terminate()
                self.logcat_proc = None
                self.logcat_btn.configure(text="▶ Start Live Logcat", bg="#1F4D36", fg=GREEN_OK)
                self.device_queue.put(("WARN", "Live logcat stopped."))
                return

            adb = resolve_adb()
            if not adb:
                messagebox.showerror("ADB Missing", "adb not found. Set ANDROID_HOME.")
                return

            self.tabs.select(1)
            self.logcat_btn.configure(text="■ Stop Logcat", bg=POKE_RED, fg="#FFFFFF")
            flt = self.filter_var.get().strip()

            def stream() -> None:
                proc = subprocess.Popen(
                    [adb, "logcat", "-v", "time"],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                    bufsize=1,
                )
                self.logcat_proc = proc
                self.device_queue.put(("INFO", f"Live logcat started (filter: {flt or 'ALL'})"))
                pat = re.compile(flt, re.IGNORECASE) if flt else None
                assert proc.stdout is not None
                for line in proc.stdout:
                    clean = line.rstrip("\r\n")
                    if pat and not pat.search(clean):
                        continue
                    lvl = "ERR" if (" E/" in clean or "FATAL" in clean) else ("WARN" if " W/" in clean else ("OK" if "PokePadNet" in clean else "OUT"))
                    self.device_queue.put((lvl, clean))
                proc.wait()

            threading.Thread(target=stream, daemon=True).start()

        def _refresh_artifacts(self) -> None:
            self.art_list.delete(0, "end")
            for art in collect_artifacts():
                mb = art.stat().st_size / (1024 * 1024)
                self.art_list.insert("end", f"{art.relative_to(ROOT_DIR)}  ({mb:.2f} MB)")

        def _open_selected_artifact_dir(self) -> None:
            arts = collect_artifacts()
            if not arts:
                return
            sel = self.art_list.curselection()
            target = arts[sel[0]] if sel else arts[0]
            if SYSTEM == "Windows":
                os.startfile(str(target.parent))  # type: ignore[attr-defined]
            elif SYSTEM == "Darwin":
                subprocess.Popen(["open", str(target.parent)])
            else:
                subprocess.Popen(["xdg-open", str(target.parent)])

        def _poll_queues(self) -> None:
            self._drain_queue(self.build_queue, self.build_text)
            self._drain_queue(self.device_queue, self.dev_text)
            self.root.after(60, self._poll_queues)

        def _drain_queue(self, q: queue.Queue[tuple[str, str]], widget: tk.Text) -> None:
            updated = False
            for _ in range(100):
                try:
                    lvl, msg = q.get_nowait()
                except queue.Empty:
                    break
                widget.insert("end", msg + "\n", lvl)
                updated = True
            if updated and self.autoscroll_var.get():
                widget.see("end")

        def _on_close(self) -> None:
            if self.logcat_proc and self.logcat_proc.poll() is None:
                self.logcat_proc.terminate()
            if self.active_proc and self.active_proc.poll() is None:
                self.active_proc.terminate()
            self.root.destroy()

    root = tk.Tk()
    BuildStudioApp(root)
    root.mainloop()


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
  7) Build macOS .app / .dmg
  8) Build & Install macOS .app
  9) Build All Supported Targets
 10) Clean & Build All
 11) Clean All Build Caches
 12) Create Git Release (Tag, Push & Artifacts)
  0) Exit
{CYAN}=============================================={RESET}""")
        choice = input("Select option [0-12]: ").strip()
        start_ts = time.monotonic()
        if choice == "1":
            build_android(release=False)
        elif choice == "2":
            build_android(release=True)
        elif choice == "3":
            build_android(release=False, install=True, adb_test=True)
        elif choice == "4":
            build_android(release=True, install=True, adb_test=True)
        elif choice == "5":
            build_windows_exe(launch=False)
        elif choice == "6":
            build_windows_exe(launch=True)
        elif choice == "7":
            build_macos_dmg(install=False)
        elif choice == "8":
            build_macos_dmg(install=True)
        elif choice == "9":
            build_android()
            if SYSTEM == "Windows":
                build_windows_exe()
            elif SYSTEM == "Darwin":
                build_macos_dmg()
        elif choice == "10":
            clean_all()
            build_android()
            if SYSTEM == "Windows":
                build_windows_exe()
            elif SYSTEM == "Darwin":
                build_macos_dmg()
        elif choice == "11":
            clean_all()
        elif choice == "12":
            create_git_release()
        elif choice == "0":
            return
        else:
            default_log("WARN", f"Invalid choice: {choice}")
            continue
        elapsed = int(time.monotonic() - start_ts)
        print(f"\n=== Build Summary ({elapsed}s) ===")
        for art in collect_artifacts():
            print(f"  {GREEN}[ARTIFACT]{RESET} {art} ({art.stat().st_size} bytes)")


def main() -> None:
    parser = argparse.ArgumentParser(description="PokePad Remote Build & Release Studio")
    parser.add_argument("--cli", action="store_true", help="Use terminal text menu instead of GUI")
    parser.add_argument("--android", action="store_true", help="Build & test Android APK")
    parser.add_argument("--exe", "--win", action="store_true", help="Build Windows .exe")
    parser.add_argument("--dmg", "--mac", action="store_true", help="Build macOS .app + .dmg")
    parser.add_argument("--all", action="store_true", help="Build all targets supported on this OS")
    parser.add_argument("--clean", action="store_true", help="Clean caches before building (or alone with no targets)")
    parser.add_argument("--release", action="store_true", help="Include Android release APK")
    parser.add_argument("--install", action="store_true", help="Install/launch built target")
    parser.add_argument("--adb-test", action="store_true", help="Install APK via adb and verify logcat")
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
        if not any([args.android, args.exe, args.dmg, args.all, args.git_release is not None]):
            return

    if args.all or args.android:
        build_android(release=args.release, install=args.install or args.adb_test, adb_test=args.adb_test)
    if args.all or args.exe:
        build_windows_exe(launch=args.install)
    if args.all or args.dmg:
        build_macos_dmg(install=args.install)
    if args.git_release is not None:
        create_git_release(tag_arg=args.git_release or None)

    elapsed = int(time.monotonic() - start_ts)
    print(f"\n=== Build Summary ({elapsed}s) ===")
    for art in collect_artifacts():
        print(f"  {GREEN}[ARTIFACT]{RESET} {art} ({art.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
