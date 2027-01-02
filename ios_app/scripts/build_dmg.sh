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

DIST_DIR="$IOS_APP_DIR/dist"
APP_BUNDLE="$DIST_DIR/GamePadHost.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

MAKE_DMG=0
MAKE_ZIP=0
DO_INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --dmg) MAKE_DMG=1 ;;
    --zip) MAKE_ZIP=1 ;;
    --all) MAKE_DMG=1; MAKE_ZIP=1 ;;
    --install) DO_INSTALL=1 ;;
    -h|--help)
      echo "Usage: $(basename "$0") [--dmg] [--zip] [--all] [--install]"
      exit 0
      ;;
  esac
done

cd "$IOS_APP_DIR"
swift build -c release --product GamePadHost --arch arm64 --arch x86_64

BIN_PATH="$(swift build -c release --product GamePadHost --arch arm64 --arch x86_64 --show-bin-path)/GamePadHost"

rm -rf "$APP_BUNDLE" "$DIST_DIR/GamePadHost.dmg" "$DIST_DIR/GamePadHost-macOS.zip"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/GamePadHost"
chmod +x "$MACOS_DIR/GamePadHost"
strip -x "$MACOS_DIR/GamePadHost" 2>/dev/null || true

ICON_PNG="$IOS_APP_DIR/App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
if [[ ! -f "$ICON_PNG" ]]; then
  ICON_PNG="$ROOT_DIR/host-rs/assets/icon.png"
fi
if [[ -f "$ICON_PNG" ]] && command -v iconutil >/dev/null 2>&1; then
  ICONSET_DIR="$DIST_DIR/AppIcon.iconset"
  rm -rf "$ICONSET_DIR"
  mkdir -p "$ICONSET_DIR"
  sips -z 16 16 "$ICON_PNG" --out "$ICONSET_DIR/icon_16x16.png" >/dev/null
  sips -z 32 32 "$ICON_PNG" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null
  sips -z 32 32 "$ICON_PNG" --out "$ICONSET_DIR/icon_32x32.png" >/dev/null
  sips -z 64 64 "$ICON_PNG" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null
  sips -z 128 128 "$ICON_PNG" --out "$ICONSET_DIR/icon_128x128.png" >/dev/null
  sips -z 256 256 "$ICON_PNG" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
  sips -z 256 256 "$ICON_PNG" --out "$ICONSET_DIR/icon_256x256.png" >/dev/null
  sips -z 512 512 "$ICON_PNG" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null
  iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
  rm -rf "$ICONSET_DIR"
fi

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

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>GamePadHost</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.gamepad.host</string>
    <key>CFBundleName</key>
    <string>GamePad Host</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>CFBundleURLName</key>
            <string>com.gamepad.activate</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>gpp</string>
            </array>
        </dict>
    </array>
    <key>GamePadBuildSHA</key>
    <string>${BUILD_SHA}</string>
    <key>GamePadLicenseURL</key>
    <string>${LICENSE_URL}</string>
    <key>ITSAppUsesNonExemptEncryption</key>
    <false/>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <false/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>GamePad Host advertises via Bonjour and receives low-latency encrypted input on your local Wi-Fi network.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_gamepad._tcp</string>
    </array>
</dict>
</plist>
PLIST

SIGN_IDENTITY="${SIGNING_IDENTITY:-${DEVELOPER_ID_APP:-}}"
if [[ -z "$SIGN_IDENTITY" ]] && command -v security >/dev/null 2>&1; then
  if security find-identity -v -p codesigning 2>/dev/null | grep -q "GamePad Local Sign"; then
    SIGN_IDENTITY="GamePad Local Sign"
  else
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application|Apple Development/{print $2; exit}')"
  fi
fi

if [[ "$SIGN_IDENTITY" == Developer\ ID\ Application* ]]; then
  codesign --force --options runtime --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
elif [[ -n "$SIGN_IDENTITY" ]]; then
  codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "Built .app: $APP_BUNDLE"

if [[ "$MAKE_ZIP" -eq 1 ]]; then
  ZIP_PATH="$DIST_DIR/GamePadHost-macOS.zip"
  ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"
  echo "Built .zip: $ZIP_PATH"
fi

if [[ "$MAKE_DMG" -eq 1 ]] && command -v hdiutil >/dev/null 2>&1; then
  DMG_PATH="$DIST_DIR/GamePadHost.dmg"
  DMG_STAGE="$DIST_DIR/.dmg-stage"
  rm -rf "$DMG_STAGE"
  mkdir -p "$DMG_STAGE"
  ditto "$APP_BUNDLE" "$DMG_STAGE/GamePadHost.app"
  ln -s /Applications "$DMG_STAGE/Applications"
  hdiutil create -volname "GamePad Host" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH"
  rm -rf "$DMG_STAGE"
  echo "Built .dmg: $DMG_PATH"
fi

if [[ "$DO_INSTALL" -eq 1 ]]; then
  TARGET="/Applications/GamePadHost.app"
  if [[ ! -w "/Applications" ]]; then
    mkdir -p "$HOME/Applications"
    TARGET="$HOME/Applications/GamePadHost.app"
  fi
  PARENT="$(dirname "$TARGET")"
  STAGED="$PARENT/.GamePadHost.app.new-$$"
  BACKUP="$PARENT/.GamePadHost.app.old-$$"
  rm -rf "$STAGED" "$BACKUP"
  ditto "$APP_BUNDLE" "$STAGED"
  xattr -dr com.apple.quarantine "$STAGED" 2>/dev/null || true
  pkill -x GamePadHost 2>/dev/null || true
  sleep 0.3
  [[ -e "$TARGET" ]] && mv "$TARGET" "$BACKUP"
  if mv "$STAGED" "$TARGET"; then
    rm -rf "$BACKUP"
  else
    [[ -e "$BACKUP" ]] && mv "$BACKUP" "$TARGET"
    rm -rf "$STAGED"
    exit 1
  fi
  for sibling in "/Applications/GamePadHost.app" "$HOME/Applications/GamePadHost.app"; do
    if [[ "$sibling" != "$TARGET" && -e "$sibling" && -w "$sibling" ]]; then
      rm -rf "$sibling"
    fi
  done
  LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
  [[ -x "$LSREG" ]] && "$LSREG" -f "$TARGET" >/dev/null 2>&1 || true
  open -n "$TARGET"
  echo "Installed & launched: $TARGET"
fi
