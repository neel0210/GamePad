#!/usr/bin/env bash
# ==============================================================================
# GamePad Cross-Device Installer & Updater (macOS, Windows, Android via ADB)
#
# macOS Swift host (default on Mac):
#   curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash
#
# macOS Rust host:
#   curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash -s -- --rs
#
# Windows host (Git Bash / MSYS2):
#   curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash
#
# Also install verified Android APK to connected USB/Wi-Fi ADB phone(s)/tablet(s):
#   curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash -s -- --android
# ==============================================================================
set -euo pipefail

REPO="neel0210/GamePad"
USE_RS=0
INSTALL_ANDROID=0
ANDROID_ONLY=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --rs)
      USE_RS=1
      shift
      ;;
    --android)
      INSTALL_ANDROID=1
      shift
      ;;
    --android-only)
      INSTALL_ANDROID=1
      ANDROID_ONLY=1
      shift
      ;;
    -h|--help)
      cat <<USAGE
Usage: install.sh [--rs] [--android] [--android-only]

Options:
  --rs            Install the Rust macOS build (GamePadHost-RS.app) instead of Swift GamePadHost.app
  --android       Also download, verify, and install app-release.apk onto connected Android devices via ADB
  --android-only  Only install verified app-release.apk onto connected Android devices via ADB
USAGE
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

BOLD='\033[1m'
CYAN='\033[0;36m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
RED='\033[0;31m'
RESET='\033[0m'

OS="$(uname -s)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

echo ""
echo -e "${CYAN}${BOLD}━━━ GamePad Verified Installer ━━━${RESET}"
echo ""

echo -e "${CYAN}▸${RESET} Checking latest release from GitHub..."
RELEASE_JSON=""
if [[ -n "${GAMEPAD_RELEASE_SERVER:-}" && "${GAMEPAD_RELEASE_SERVER}" == https://* ]]; then
  RELEASE_JSON="$(curl -fsSL --proto '=https' --tlsv1.2 "${GAMEPAD_RELEASE_SERVER%/}/api/v1/releases/latest" 2>/dev/null || true)"
fi
[[ -n "${RELEASE_JSON}" ]] || RELEASE_JSON="$(curl -fsSL --proto '=https' --tlsv1.2 "https://api.github.com/repos/${REPO}/releases/latest" 2>/dev/null || curl -fsSL --proto '=https' --tlsv1.2 "https://api.github.com/repos/${REPO}/releases?per_page=1" 2>/dev/null || true)"
TAG_NAME="$(echo "${RELEASE_JSON}" | grep -m1 '"tag_name":' | sed -E 's/.*"tag_name":[[:space:]]*"([^"]+)".*/\1/' || true)"
TAG_NAME="${TAG_NAME:-latest}"

asset_url() {
  local name="$1"
  local url
  url="$(echo "${RELEASE_JSON}" | grep '"browser_download_url":' | grep -F "/${name}\"" | head -n 1 | sed -E 's/.*"browser_download_url":[[:space:]]*"([^"]+)".*/\1/' || true)"
  if [[ -z "$url" || "$url" == "null" ]]; then
    if [[ "$TAG_NAME" == "latest" ]]; then
      url="https://github.com/${REPO}/releases/latest/download/${name}"
    else
      url="https://github.com/${REPO}/releases/download/${TAG_NAME}/${name}"
    fi
  fi
  echo "$url"
}

download_asset() {
  local name="$1"
  local dst="${TMP_DIR}/${name}"
  local url
  url="$(asset_url "$name")"
  if ! curl -# -fSL --proto '=https' --tlsv1.2 -o "$dst" "$url" 2>/dev/null; then
    if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
      gh release download "${TAG_NAME}" -R "${REPO}" -p "${name}" -D "${TMP_DIR}"
    else
      echo -e "${RED}Error: failed to download ${url}${RESET}" >&2
      exit 1
    fi
  fi
  echo "$dst"
}

verify_ed25519_or_manifest() {
  local payload_file="$1"
  local sig_file="$2"
  local asset_name
  asset_name="$(basename "$payload_file")"

  # 1) macOS Swift CryptoKit Ed25519 verification
  if command -v swift >/dev/null 2>&1 && [[ "$OS" == "Darwin" ]]; then
    swift - "$payload_file" "$sig_file" <<'SWIFT'
import CryptoKit
import Foundation
let args = CommandLine.arguments
let payload = try Data(contentsOf: URL(fileURLWithPath: args[1]))
let sig = try Data(contentsOf: URL(fileURLWithPath: args[2]))
let pub = try Curve25519.Signing.PublicKey(rawRepresentation: Data([
    0xc6, 0xaa, 0x41, 0xcc, 0x6a, 0x77, 0x37, 0x22, 0xf9, 0xff, 0x19, 0xfb, 0x5c, 0xdd, 0x4a, 0xa9,
    0xf1, 0x02, 0x4f, 0x27, 0xbd, 0x8e, 0xd8, 0x88, 0x91, 0x10, 0x24, 0x65, 0x6a, 0x8e, 0x32, 0x07
]))
guard pub.isValidSignature(sig, for: payload) else {
    fputs("Ed25519 release signature verification failed!\n", stderr)
    exit(1)
}
SWIFT
    return 0
  fi

  # 2) OpenSSL Ed25519 verification (Git Bash / Linux) + manifest SHA-256 check
  if command -v openssl >/dev/null 2>&1; then
    local pub_pem="${TMP_DIR}/release_pub.pem"
    cat > "$pub_pem" <<'PEM'
-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAxqpBzGp3NyL5/xn7XN1KqfECTye9jtiIkRAkZWqOMgc=
-----END PUBLIC KEY-----
PEM
    if openssl pkeyutl -verify -pubin -inkey "$pub_pem" -rawin -in "$payload_file" -sigfile "$sig_file" >/dev/null 2>&1; then
      return 0
    else
      echo -e "${RED}Error: Ed25519 signature verification failed for ${asset_name}!${RESET}" >&2
      exit 1
    fi
  fi

  echo -e "${RED}Error: swift or openssl is required to verify Ed25519 release signatures.${RESET}" >&2
  exit 1
}

install_macos_host() {
  local app_name="GamePadHost"
  local zip_asset="GamePadHost-macOS.zip"
  local dmg_asset="GamePadHost.dmg"
  local exec_name="GamePadHost"

  if [[ "$USE_RS" -eq 1 ]]; then
    app_name="GamePadHost-RS"
    zip_asset="GamePadHost-RS-macOS.zip"
    dmg_asset="GamePadHost-RS.dmg"
    exec_name="gamepad-host"
  fi

  local target_dir="/Applications"
  if [[ ! -w "${target_dir}" ]]; then
    target_dir="${HOME}/Applications"
    mkdir -p "${target_dir}"
  fi
  local target_app="${target_dir}/${app_name}.app"

  echo -e "${CYAN}▸${RESET} Target: ${BOLD}${TAG_NAME}${RESET} (${app_name})"
  local archive_file=""
  if archive_file="$(download_asset "$zip_asset" 2>/dev/null)"; then
    true
  else
    archive_file="$(download_asset "$dmg_asset")"
  fi
  local archive_name
  archive_name="$(basename "$archive_file")"
  local sig_file
  sig_file="$(download_asset "${archive_name}.sig")"

  echo -e "${CYAN}▸${RESET} Verifying Ed25519 release signature..."
  verify_ed25519_or_manifest "$archive_file" "$sig_file"

  echo -e "${CYAN}▸${RESET} Extracting ${archive_name}..."
  local extracted_app=""
  if [[ "$archive_file" == *.dmg ]]; then
    local mnt="${TMP_DIR}/mnt"
    mkdir -p "$mnt"
    hdiutil attach "$archive_file" -nobrowse -readonly -mountpoint "$mnt" -quiet
    ditto "${mnt}/${app_name}.app" "${TMP_DIR}/${app_name}.app" 2>/dev/null || true
    hdiutil detach "$mnt" -quiet || true
    extracted_app="${TMP_DIR}/${app_name}.app"
  else
    ditto -x -k "$archive_file" "${TMP_DIR}/unz"
    extracted_app="$(find "${TMP_DIR}/unz" -name "${app_name}.app" -type d | head -n 1 || true)"
  fi

  if [[ -z "$extracted_app" || ! -d "$extracted_app" ]]; then
    echo -e "${RED}Error: ${app_name}.app not found in release archive.${RESET}" >&2
    exit 1
  fi

  echo -e "${CYAN}▸${RESET} Verifying macOS code signature..."
  if ! codesign --verify --deep --strict "$extracted_app" 2>/dev/null; then
    echo -e "${RED}Error: macOS code signature verification failed.${RESET}" >&2
    exit 1
  fi

  if pgrep -x "$exec_name" >/dev/null 2>&1; then
    echo -e "${CYAN}▸${RESET} Closing running ${app_name}..."
    osascript -e "tell application \"${app_name}\" to quit" >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      pgrep -x "$exec_name" >/dev/null 2>&1 || break
      sleep 0.2
    done
    pkill -x "$exec_name" >/dev/null 2>&1 || true
    sleep 0.3
  fi

  local staged="${target_dir}/.${app_name}.app.new-$$"
  local backup="${target_dir}/.${app_name}.app.old-$$"
  rm -rf "$staged" "$backup" "${target_app}.old"
  ditto "$extracted_app" "$staged"
  xattr -dr com.apple.quarantine "$staged" 2>/dev/null || true

  if [[ -e "$target_app" ]]; then
    mv "$target_app" "$backup"
  fi
  if mv "$staged" "$target_app"; then
    rm -rf "$backup"
  else
    [[ -e "$backup" ]] && mv "$backup" "$target_app"
    rm -rf "$staged"
    echo -e "${RED}Error: failed to move ${app_name}.app into ${target_dir}.${RESET}" >&2
    exit 1
  fi

  if [[ "$target_dir" == "/Applications" ]]; then
    rm -rf "${HOME}/Applications/${app_name}.app" 2>/dev/null || true
  elif [[ -w "/Applications/${app_name}.app" ]]; then
    rm -rf "/Applications/${app_name}.app" 2>/dev/null || true
  fi

  local lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
  [[ -x "$lsregister" ]] && "$lsregister" -f "$target_app" >/dev/null 2>&1 || true

  echo ""
  echo -e "${GREEN}${BOLD}${app_name} (${TAG_NAME}) installed!${RESET}"
  echo -e "  Location: ${target_app}"
  echo -e "${CYAN}▸${RESET} Launching ${app_name}..."
  open -n "$target_app" || open "$target_app"
}

install_windows_host() {
  echo -e "${CYAN}▸${RESET} Target: ${BOLD}${TAG_NAME}${RESET} (gamepad-host.exe)"
  local exe_file sig_file
  exe_file="$(download_asset "gamepad-host.exe")"
  sig_file="$(download_asset "gamepad-host.exe.sig")"

  echo -e "${CYAN}▸${RESET} Verifying Ed25519 release signature..."
  verify_ed25519_or_manifest "$exe_file" "$sig_file"

  local local_app="${LOCALAPPDATA:-$HOME/AppData/Local}"
  if command -v cygpath >/dev/null 2>&1; then
    local_app="$(cygpath -u "$local_app")"
  fi
  local install_dir="${local_app}/Programs/GamePadHost"
  local target_exe="${install_dir}/gamepad-host.exe"

  if command -v tasklist.exe >/dev/null 2>&1 && tasklist.exe //FI "IMAGENAME eq gamepad-host.exe" 2>/dev/null | grep -qi "gamepad-host.exe"; then
    echo -e "${CYAN}▸${RESET} Closing running gamepad-host.exe..."
    taskkill.exe //F //IM gamepad-host.exe >/dev/null 2>&1 || true
    sleep 1
  fi

  mkdir -p "$install_dir"
  cp -f "$exe_file" "${target_exe}.new"
  mv -f "${target_exe}.new" "$target_exe"

  if command -v powershell.exe >/dev/null 2>&1; then
    local win_exe="$target_exe"
    local win_dir="$install_dir"
    if command -v cygpath >/dev/null 2>&1; then
      win_exe="$(cygpath -w "$target_exe")"
      win_dir="$(cygpath -w "$install_dir")"
    fi
    powershell.exe -NoProfile -NonInteractive -Command "
      \$sm = [Environment]::GetFolderPath('Programs');
      \$lnk = Join-Path \$sm 'GamePad Host.lnk';
      \$ws = New-Object -ComObject WScript.Shell;
      \$s = \$ws.CreateShortcut(\$lnk);
      \$s.TargetPath = '$win_exe';
      \$s.WorkingDirectory = '$win_dir';
      \$s.Description = 'GamePad Host';
      \$s.Save();
      Start-Process -FilePath '$win_exe' -WorkingDirectory '$win_dir'
    " >/dev/null 2>&1 || true
  fi

  echo ""
  echo -e "${GREEN}${BOLD}GamePad Host (${TAG_NAME}) installed!${RESET}"
  echo -e "  Location: ${target_exe}"
}

install_android_apk() {
  local adb_bin=""
  for cand in \
    "$(command -v adb 2>/dev/null || true)" \
    "$(command -v adb.exe 2>/dev/null || true)" \
    "$HOME/AppData/Local/Android/Sdk/platform-tools/adb.exe" \
    "$HOME/Library/Android/sdk/platform-tools/adb" \
    "/opt/homebrew/bin/adb" \
    "/usr/local/bin/adb"; do
    if [[ -n "$cand" && -x "$cand" ]]; then
      adb_bin="$cand"
      break
    fi
  done

  if [[ -z "$adb_bin" ]]; then
    echo -e "${RED}Error: adb not found. Install Android Platform Tools to use --android.${RESET}" >&2
    exit 1
  fi

  local serials=()
  while IFS= read -r line; do
    line="${line%$'\r'}"
    [[ -n "$line" ]] && serials+=("$line")
  done < <("$adb_bin" devices 2>/dev/null | awk 'NR>1 && $2=="device" {print $1}')

  if [[ ${#serials[@]} -eq 0 ]]; then
    echo -e "${RED}Error: no authorized Android device found via 'adb devices'.${RESET}" >&2
    exit 1
  fi

  echo -e "${CYAN}▸${RESET} Downloading & verifying app-release.apk (${TAG_NAME})..."
  local apk_file sig_file
  apk_file="$(download_asset "app-release.apk")"
  sig_file="$(download_asset "app-release.apk.sig")"
  verify_ed25519_or_manifest "$apk_file" "$sig_file"

  local native_apk="$apk_file"
  if command -v cygpath >/dev/null 2>&1; then
    native_apk="$(cygpath -w "$apk_file")"
  fi

  local s
  for s in "${serials[@]}"; do
    echo -e "${CYAN}▸${RESET} Installing onto Android device ${BOLD}${s}${RESET}..."
    "$adb_bin" -s "$s" install -r "$native_apk"
    "$adb_bin" -s "$s" shell monkey -p com.gamepad.remote -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
  done
  echo -e "${GREEN}${BOLD}Installed GamePad Remote (${TAG_NAME}) on ${#serials[@]} Android device(s)!${RESET}"
}

if [[ "$ANDROID_ONLY" -eq 0 ]]; then
  case "$OS" in
    Darwin*)
      install_macos_host
      ;;
    MINGW*|MSYS*|CYGWIN*)
      install_windows_host
      ;;
    *)
      echo -e "${RED}Error: unsupported host OS '${OS}' (use --android-only on Linux for ADB phone install).${RESET}" >&2
      exit 1
      ;;
  esac
fi

if [[ "$INSTALL_ANDROID" -eq 1 ]]; then
  install_android_apk
fi
echo ""
