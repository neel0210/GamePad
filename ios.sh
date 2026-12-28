#!/bin/bash
# ==============================================================================
# GamePad iOS / iPadOS Builder & Helper Script
#
# Usage:
#   ./ios.sh            # Run core tests, generate Xcode project, build Simulator
#   ./ios.sh --test     # Run GamePadCore Swift unit tests only
#   ./ios.sh --sim      # Generate Xcode project & build for iOS Simulator
#   ./ios.sh --device   # Generate Xcode project & build for physical iPhone/iPad
#   ./ios.sh --ipa      # Build unsigned .ipa into ios_app/dist/GamePad.ipa
#   ./ios.sh --mac      # Generate Xcode project & build macOS GamePadHost.app
#   ./ios.sh --mac-dmg  # Build universal macOS GamePadHost.app + .dmg
#   ./ios.sh --open     # Generate Xcode project & open in Xcode
#   ./ios.sh --clean    # Remove generated Xcode project & build artifacts
# ==============================================================================
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IOS_DIR="${ROOT_DIR}/ios_app"
PROJECT="${IOS_DIR}/GamePadIOS.xcodeproj"
SCHEME="GamePadIOS"
DERIVED="${IOS_DIR}/DerivedData"
DIST_DIR="${IOS_DIR}/dist"

BOLD='\033[1m'
CYAN='\033[0;36m'
GREEN='\033[0;32m'
RED='\033[0;31m'
RESET='\033[0m'

log()  { echo -e "${CYAN}▸${RESET} $1"; }
ok()   { echo -e "${GREEN}✔${RESET} $1"; }
fail() { echo -e "${RED}✖ $1${RESET}" >&2; exit 1; }

require_macos() {
    [ "$(uname -s)" = "Darwin" ] || fail "macOS with Xcode is required."
}

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || fail "Missing required tool: $1"
}

run_tests() {
    log "Running GamePadCore unit tests..."
    (cd "${IOS_DIR}" && swift test)
    ok "GamePadCore tests passed."
}

generate_project() {
    require_cmd xcodegen
    log "Generating Xcode project via xcodegen..."
    (cd "${IOS_DIR}" && xcodegen generate)
    ok "Generated ${PROJECT}"
}

build_sim() {
    require_cmd xcodebuild
    log "Building ${SCHEME} for iOS/iPadOS Simulator..."
    xcodebuild \
        -project "${PROJECT}" \
        -scheme "${SCHEME}" \
        -sdk iphonesimulator \
        -destination 'generic/platform=iOS Simulator' \
        -derivedDataPath "${DERIVED}" \
        CODE_SIGNING_ALLOWED=NO \
        build
    ok "Simulator build succeeded."
}

build_device() {
    require_cmd xcodebuild
    log "Building ${SCHEME} for physical iPhone/iPad (Release)..."
    xcodebuild \
        -project "${PROJECT}" \
        -scheme "${SCHEME}" \
        -configuration Release \
        -sdk iphoneos \
        -destination 'generic/platform=iOS' \
        -derivedDataPath "${DERIVED}" \
        build
    ok "Device build succeeded."
}

build_ipa() {
    require_cmd xcodebuild
    log "Building unsigned .ipa for sideloading (AltStore / Sideloadly)..."
    xcodebuild \
        -project "${PROJECT}" \
        -scheme "${SCHEME}" \
        -configuration Release \
        -sdk iphoneos \
        -destination 'generic/platform=iOS' \
        -derivedDataPath "${DERIVED}" \
        CODE_SIGNING_ALLOWED=NO \
        CODE_SIGNING_REQUIRED=NO \
        CODE_SIGN_IDENTITY="" \
        build

    local app_path="${DERIVED}/Build/Products/Release-iphoneos/GamePad.app"
    [ -d "${app_path}" ] || fail "Built app not found at ${app_path}"

    rm -rf "${DIST_DIR}"
    mkdir -p "${DIST_DIR}/Payload"
    cp -R "${app_path}" "${DIST_DIR}/Payload/"
    (cd "${DIST_DIR}" && zip -qr "GamePad.ipa" "Payload" && rm -rf "Payload")
    ok "Created ${DIST_DIR}/GamePad.ipa"
}

clean() {
    log "Cleaning ios_app build artifacts..."
    rm -rf "${IOS_DIR}/.build" "${IOS_DIR}/.swiftpm" "${DERIVED}" "${IOS_DIR}/build" "${DIST_DIR}" "${PROJECT}"
    ok "Clean complete."
}

usage() {
    sed -n '4,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

echo ""
echo -e "${CYAN}${BOLD}━━━ GamePad iOS / iPadOS Builder ━━━${RESET}"
echo ""

MODE="${1:-all}"
case "${MODE}" in
    all)
        require_macos
        run_tests
        generate_project
        build_sim
        ;;
    --test)
        require_macos
        run_tests
        ;;
    --sim)
        require_macos
        generate_project
        build_sim
        ;;
    --device)
        require_macos
        generate_project
        build_device
        ;;
    --ipa)
        require_macos
        generate_project
        build_ipa
        ;;
    --mac)
        require_macos
        generate_project
        log "Building GamePadHost for macOS..."
        xcodebuild \
            -project "${PROJECT}" \
            -scheme "GamePadHost" \
            -sdk macosx \
            -destination 'platform=macOS' \
            -derivedDataPath "${DERIVED}" \
            CODE_SIGNING_ALLOWED=NO \
            build
        ok "macOS GamePadHost build succeeded."
        ;;
    --mac-dmg)
        require_macos
        log "Building universal macOS GamePadHost.app & .dmg..."
        "${IOS_DIR}/scripts/build_dmg.sh" --dmg
        ok "macOS DMG build succeeded."
        ;;
    --open)
        require_macos
        generate_project
        log "Opening Xcode..."
        open "${PROJECT}"
        ;;
    --clean)
        clean
        ;;
    -h|--help)
        usage
        ;;
    *)
        usage
        fail "Unknown option: ${MODE}"
        ;;
esac
