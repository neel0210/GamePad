#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IOS_APP_DIR="$(dirname "$SCRIPT_DIR")"
ROOT_DIR="$(dirname "$IOS_APP_DIR")"

if [[ -f "$ROOT_DIR/.env.local" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$ROOT_DIR/.env.local"
  set +a
fi

PROJECT="$IOS_APP_DIR/GamePadIOS.xcodeproj"
DERIVED="$IOS_APP_DIR/DerivedData"
SCHEME="GamePad"
CONFIG="Release"
DEVICE_FILTER=""

usage() {
  cat <<USAGE
Unified GamePad seamless installer & updater (iPhone, iPad, Mac)

Usage:
  $(basename "$0") mac [--debug]                  Build & update /Applications/GamePadHost.app seamlessly
  $(basename "$0") ios [--debug] [--device ID]    Build & update connected iPhone(s) & iPad(s) in-place
  $(basename "$0") sim [--debug]                  Build & update booted iPhone/iPad Simulator
  $(basename "$0") all [--debug]                  Seamlessly update Mac + all connected iPhones & iPads
  $(basename "$0") dmg                            Build drag-to-Applications DMG + auto-updater ZIP
USAGE
}

CMD="${1:-}"
if [[ -z "$CMD" || "$CMD" == "-h" || "$CMD" == "--help" ]]; then
  usage
  exit 0
fi
shift || true

while [[ $# -gt 0 ]]; do
  case "$1" in
    --debug) CONFIG="Debug"; shift ;;
    --release) CONFIG="Release"; shift ;;
    --device) DEVICE_FILTER="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown flag: $1" >&2; exit 1 ;;
  esac
done

BUILD_SHA="${GAMEPAD_BUILD_SHA:-${GITHUB_SHA:-$(git -C "$IOS_APP_DIR" rev-parse --short HEAD 2>/dev/null || echo dev)}}"
BUILD_SHA="${BUILD_SHA:0:7}"
APP_VERSION="${GAMEPAD_VERSION_NAME:-0.97.4}"
APP_VERSION="${APP_VERSION#v}"
BUILD_NUMBER="${GAMEPAD_BUILD_NUMBER:-$(echo "$APP_VERSION" | awk -F. '{printf "%d", ($1*10000)+($2*100)+$3}')}"
[[ "$BUILD_NUMBER" -gt 0 ]] 2>/dev/null || BUILD_NUMBER="9704"
if [[ -z "${GAMEPAD_LICENSE_URL:-}" ]]; then
  for _envf in "$IOS_APP_DIR/../.env.local" "$IOS_APP_DIR/../.env" "$IOS_APP_DIR/.env.local" "$IOS_APP_DIR/.env"; do
    if [[ -f "$_envf" ]]; then
      _val="$(grep -E '^[[:space:]]*(export[[:space:]]+)?GAMEPAD_LICENSE_URL=' "$_envf" | tail -n 1 | sed -E 's/^[[:space:]]*(export[[:space:]]+)?GAMEPAD_LICENSE_URL=//; s/^[[:space:]]*["'\'']?//; s/["'\'']?[[:space:]]*$//')"
      if [[ -n "$_val" ]]; then GAMEPAD_LICENSE_URL="$_val"; break; fi
    fi
  done
fi
LICENSE_URL="${GAMEPAD_LICENSE_URL:-}"

COMMON_XCODE_VARS=(
  "MARKETING_VERSION=$APP_VERSION"
  "CURRENT_PROJECT_VERSION=$BUILD_NUMBER"
  "GAMEPAD_BUILD_SHA=$BUILD_SHA"
  "GAMEPAD_LICENSE_URL=$LICENSE_URL"
)

ensure_xcodeproj() {
  if [[ ! -d "$PROJECT" ]] || [[ "$IOS_APP_DIR/project.yml" -nt "$PROJECT/project.pbxproj" ]]; then
    local xcodegen_bin
    xcodegen_bin="$(command -v xcodegen || echo /opt/homebrew/bin/xcodegen)"
    if [[ -x "$xcodegen_bin" ]]; then
      (cd "$IOS_APP_DIR" && "$xcodegen_bin" generate >/dev/null)
    fi
  fi
}

detect_team_id() {
  if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
    echo "$DEVELOPMENT_TEAM"
    return 0
  fi
  security find-certificate -a -p -c "Apple Development" 2>/dev/null \
    | openssl x509 -noout -subject 2>/dev/null \
    | sed -n 's/.*OU=\([A-Z0-9]\{10\}\).*/\1/p' \
    | head -n 1 || true
}

install_mac() {
  ensure_xcodeproj
  local team_id
  team_id="$(detect_team_id)"
  local sign_args=()
  if [[ -n "$team_id" ]]; then
    sign_args+=(DEVELOPMENT_TEAM="$team_id")
  else
    sign_args+=(CODE_SIGNING_ALLOWED=NO)
  fi

  echo "==> Building unified GamePad (macOS · $CONFIG · v$APP_VERSION · $BUILD_SHA)"
  xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -configuration "$CONFIG" \
    -sdk macosx \
    -destination 'platform=macOS' \
    -derivedDataPath "$DERIVED" \
    "${sign_args[@]}" \
    "${COMMON_XCODE_VARS[@]}" \
    build

  local built_app="$DERIVED/Build/Products/$CONFIG/GamePadHost.app"
  if [[ ! -d "$built_app" ]]; then
    echo "Error: built app not found at $built_app" >&2
    exit 1
  fi

  local sign_id="${SIGNING_IDENTITY:-${DEVELOPER_ID_APP:-}}"
  if [[ -z "$sign_id" ]] && command -v security >/dev/null 2>&1; then
    sign_id="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application|Apple Development/{print $2; exit}')"
  fi

  local target="/Applications/GamePadHost.app"
  if [[ ! -w "/Applications" ]]; then
    mkdir -p "$HOME/Applications"
    target="$HOME/Applications/GamePadHost.app"
  fi
  local parent staged backup
  parent="$(dirname "$target")"
  staged="$parent/.GamePadHost.app.new-$$"
  backup="$parent/.GamePadHost.app.old-$$"

  rm -rf "$staged" "$backup"
  ditto "$built_app" "$staged"
  if [[ "$sign_id" == Developer\ ID\ Application* ]]; then
    codesign --force --options runtime --deep --sign "$sign_id" "$staged"
  elif [[ -n "$sign_id" ]]; then
    codesign --force --deep --sign "$sign_id" "$staged"
  fi
  xattr -dr com.apple.quarantine "$staged" 2>/dev/null || true

  pkill -x GamePadHost 2>/dev/null || true
  sleep 0.3

  if [[ -e "$target" ]]; then
    mv "$target" "$backup"
  fi
  if mv "$staged" "$target"; then
    rm -rf "$backup"
  else
    [[ -e "$backup" ]] && mv "$backup" "$target"
    rm -rf "$staged"
    exit 1
  fi
  for sibling in "/Applications/GamePadHost.app" "$HOME/Applications/GamePadHost.app"; do
    if [[ "$sibling" != "$target" && -e "$sibling" ]]; then
      rm -rf "$sibling"
    fi
  done

  local lsreg="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
  [[ -x "$lsreg" ]] && "$lsreg" -f "$target" >/dev/null 2>&1 || true

  echo "==> Installed seamlessly (encrypted license & paired devices preserved): $target"
  open -n "$target"
}

discover_ios_devices() {
  local json_tmp
  json_tmp="$(mktemp /tmp/gamepad-devices.XXXXXX.json)"
  trap 'rm -f "$json_tmp"' RETURN
  xcrun devicectl list devices --json-output "$json_tmp" >/dev/null 2>&1 || return 0
  python3 - "$json_tmp" "$DEVICE_FILTER" <<'PY'
import json, sys

path, filt = sys.argv[1], sys.argv[2].lower()
with open(path, "r", encoding="utf-8") as f:
    data = json.load(f)

devices = data.get("result", {}).get("devices", [])
for d in devices:
    hw = d.get("hardwareProperties", {})
    platform = (hw.get("platform") or "").lower()
    if platform not in ("ios", "ipados"):
        continue
    conn = d.get("connectionProperties", {})
    tunnel = (conn.get("tunnelState") or "").lower()
    transport = (conn.get("transportType") or "").lower()
    if tunnel == "unavailable" and not transport:
        continue
    udid = d.get("identifier") or hw.get("udid") or ""
    name = (d.get("deviceProperties", {}).get("name") or udid)
    if not udid:
        continue
    if filt and filt not in udid.lower() and filt not in name.lower():
        continue
    print(f"{udid}\t{name}")
PY
}

install_ios() {
  ensure_xcodeproj
  local devices=()
  while IFS= read -r line; do
    [[ -n "$line" ]] && devices+=("$line")
  done < <(discover_ios_devices)

  if [[ ${#devices[@]} -eq 0 ]]; then
    echo "No connected iPhone or iPad found via devicectl." >&2
    echo "Connect via USB or Wi-Fi in Xcode, or run: $(basename "$0") sim" >&2
    exit 1
  fi

  local team_id
  team_id="$(detect_team_id)"
  local team_args=()
  [[ -n "$team_id" ]] && team_args+=(DEVELOPMENT_TEAM="$team_id")

  echo "==> Building unified GamePad (iPhone/iPad · $CONFIG · v$APP_VERSION · $BUILD_SHA)"
  xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -configuration "$CONFIG" \
    -sdk iphoneos \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$DERIVED" \
    -allowProvisioningUpdates \
    "${team_args[@]}" \
    "${COMMON_XCODE_VARS[@]}" \
    build

  local built_app="$DERIVED/Build/Products/$CONFIG-iphoneos/GamePad.app"
  if [[ ! -d "$built_app" ]]; then
    echo "Error: built iOS app not found at $built_app" >&2
    exit 1
  fi

  for entry in "${devices[@]}"; do
    local udid="${entry%%$'\t'*}"
    local name="${entry#*$'\t'}"
    echo "==> Updating $name ($udid) in-place (preserving Keychain license & trusted hosts)"
    xcrun devicectl device install app --device "$udid" "$built_app"
    xcrun devicectl device process launch --device "$udid" com.gamepad.remote.ios >/dev/null 2>&1 || true
  done
  echo "==> Updated ${#devices[@]} iOS/iPadOS device(s) seamlessly."
}

install_sim() {
  ensure_xcodeproj
  echo "==> Building unified GamePad (iOS/iPadOS Simulator · $CONFIG · v$APP_VERSION · $BUILD_SHA)"
  xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -configuration "$CONFIG" \
    -sdk iphonesimulator \
    -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$DERIVED" \
    CODE_SIGNING_ALLOWED=NO \
    "${COMMON_XCODE_VARS[@]}" \
    build

  local built_app="$DERIVED/Build/Products/$CONFIG-iphonesimulator/GamePad.app"
  if xcrun simctl list devices booted | grep -q "Booted"; then
    xcrun simctl install booted "$built_app"
    xcrun simctl launch booted com.gamepad.remote.ios >/dev/null 2>&1 || true
    echo "==> Installed & launched on booted Simulator."
  else
    echo "==> Built simulator app: $built_app (no booted Simulator found)"
  fi
}

case "$CMD" in
  mac) install_mac ;;
  ios) install_ios ;;
  sim) install_sim ;;
  all)
    install_mac
    if [[ -n "$(discover_ios_devices)" ]]; then
      install_ios
    else
      echo "==> Skipping iPhone/iPad (none connected)."
    fi
    ;;
  dmg)
    exec "$SCRIPT_DIR/build_dmg.sh" --all
    ;;
  *)
    usage
    exit 1
    ;;
esac
