#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MAC_HOST_DIR="$(dirname "$SCRIPT_DIR")"
DIST_DIR="$MAC_HOST_DIR/dist"
APP_BUNDLE="$DIST_DIR/GamePadHost.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

cd "$MAC_HOST_DIR"
swift build -c release --arch arm64 --arch x86_64

BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/GamePadHost"

rm -rf "$DIST_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/GamePadHost"
chmod +x "$MACOS_DIR/GamePadHost"
strip -x "$MACOS_DIR/GamePadHost" 2>/dev/null || true

ICON_PNG="$(dirname "$MAC_HOST_DIR")/host-rs/assets/icon.png"
if [[ -f "$ICON_PNG" ]] && command -v iconutil >/dev/null 2>&1; then
  ICONSET_DIR="$DIST_DIR/AppIcon.iconset"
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

BUILD_SHA="${GAMEPAD_BUILD_SHA:-${GITHUB_SHA:-$(git -C "$MAC_HOST_DIR" rev-parse --short HEAD 2>/dev/null || echo dev)}}"
BUILD_SHA="${BUILD_SHA:0:7}"
APP_VERSION="${GAMEPAD_VERSION_NAME:-0.10}"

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
    <key>GamePadBuildSHA</key>
    <string>${BUILD_SHA}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <false/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>GamePad Host advertises via Bonjour and receives low-latency encrypted input on your local WiFi network.</string>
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
if [[ "${1:-}" == "--dmg" ]] && command -v hdiutil >/dev/null 2>&1; then
  DMG_PATH="$DIST_DIR/GamePadHost.dmg"
  hdiutil create -volname "GamePad Host" -srcfolder "$APP_BUNDLE" -ov -format UDZO "$DMG_PATH"
  echo "Built .dmg: $DMG_PATH"
fi
