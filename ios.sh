#!/usr/bin/env bash
# ==============================================================================
# GamePad iOS / iPadOS / macOS Builder & Helper Script
#
# Usage:
#   ./ios.sh            # Run core tests, generate Xcode project, build Simulator
#   ./ios.sh --test     # Run GamePadCore + GamePadHost Swift unit tests only
#   ./ios.sh --sim      # Generate Xcode project & build for iOS Simulator
#   ./ios.sh --device   # Generate Xcode project & build for physical iPhone/iPad
#   ./ios.sh --ipa      # Build unsigned .ipa into ios_app/dist/GamePad.ipa
#   ./ios.sh --mac      # Generate Xcode project & build macOS GamePadHost.app
#   ./ios.sh --mac-dmg  # Build universal macOS GamePadHost.app + .dmg
#   ./ios.sh --install  # Seamlessly install on Mac + all connected iPhones/iPads
#   ./ios.sh --open     # Generate Xcode project & open in Xcode
#   ./ios.sh --clean    # Remove generated Xcode project & build artifacts
# ==============================================================================
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "${ROOT_DIR}/.env.local" ]]; then
    set -a
    # shellcheck disable=SC1091
    source "${ROOT_DIR}/.env.local"
    set +a
fi

IOS_DIR="${ROOT_DIR}/ios_app"
PROJECT="${IOS_DIR}/GamePadIOS.xcodeproj"
SCHEME="GamePad"
DERIVED="${IOS_DIR}/DerivedData"
DIST_DIR="${IOS_DIR}/dist"

BUILD_SHA="${GAMEPAD_BUILD_SHA:-${GITHUB_SHA:-$(git -C "${ROOT_DIR}" rev-parse --short=7 HEAD 2>/dev/null || echo dev)}}"
BUILD_SHA="${BUILD_SHA:0:7}"
APP_VERSION="${GAMEPAD_VERSION_NAME:-0.97.4}"
APP_VERSION="${APP_VERSION#v}"
BUILD_NUMBER="${GAMEPAD_BUILD_NUMBER:-$(echo "$APP_VERSION" | awk -F. '{printf "%d", ($1*10000)+($2*100)+$3}')}"
[[ "$BUILD_NUMBER" -gt 0 ]] 2>/dev/null || BUILD_NUMBER="9704"
if [[ -z "${GAMEPAD_LICENSE_URL:-}" ]]; then
    for _envf in "${ROOT_DIR}/.env.local" "${ROOT_DIR}/.env" "${IOS_DIR}/.env.local" "${IOS_DIR}/.env"; do
        if [[ -f "$_envf" ]]; then
            _val="$(grep -E '^[[:space:]]*(export[[:space:]]+)?GAMEPAD_LICENSE_URL=' "$_envf" | tail -n 1 | sed -E 's/^[[:space:]]*(export[[:space:]]+)?GAMEPAD_LICENSE_URL=//; s/^[[:space:]]*["''']?//; s/["''']?[[:space:]]*$//')"
            if [[ -n "$_val" ]]; then GAMEPAD_LICENSE_URL="$_val"; break; fi
        fi
    done
fi
LICENSE_URL="${GAMEPAD_LICENSE_URL:-}"

COMMON_XCODE_VARS=(
    "MARKETING_VERSION=${APP_VERSION}"
    "CURRENT_PROJECT_VERSION=${BUILD_NUMBER}"
    "GAMEPAD_BUILD_SHA=${BUILD_SHA}"
    "GAMEPAD_LICENSE_URL=${LICENSE_URL}"
)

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
    log "Running Swift unit tests (GamePadCore + GamePadHost)..."
    (cd "${IOS_DIR}" && swift test)
    ok "Swift unit tests passed."
}

generate_project() {
    require_cmd xcodegen
    log "Generating Xcode project via xcodegen..."
    (cd "${IOS_DIR}" && xcodegen generate)
    ok "Generated ${PROJECT}"
}

build_sim() {
    require_cmd xcodebuild
    log "Building ${SCHEME} for iOS/iPadOS Simulator (v${APP_VERSION} · ${BUILD_SHA})..."
    xcodebuild \
        -project "${PROJECT}" \
        -scheme "${SCHEME}" \
        -sdk iphonesimulator \
        -destination 'generic/platform=iOS Simulator' \
        -derivedDataPath "${DERIVED}" \
        CODE_SIGNING_ALLOWED=NO \
        "${COMMON_XCODE_VARS[@]}" \
        build
    ok "Simulator build succeeded."
}

build_device() {
    require_cmd xcodebuild
    log "Building ${SCHEME} for physical iPhone/iPad (Release · v${APP_VERSION})..."
    xcodebuild \
        -project "${PROJECT}" \
        -scheme "${SCHEME}" \
        -configuration Release \
        -sdk iphoneos \
        -destination 'generic/platform=iOS' \
        -derivedDataPath "${DERIVED}" \
        "${COMMON_XCODE_VARS[@]}" \
        build
    ok "Device build succeeded."
}

build_ipa() {
    require_cmd xcodebuild
    log "Building unsigned .ipa for sideloading (AltStore / Sideloadly · v${APP_VERSION})..."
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
        "${COMMON_XCODE_VARS[@]}" \
        build

    local app_path="${DERIVED}/Build/Products/Release-iphoneos/GamePad.app"
    [ -d "${app_path}" ] || fail "Built app not found at ${app_path}"

    mkdir -p "${DIST_DIR}"
    rm -rf "${DIST_DIR}/Payload" "${DIST_DIR}/GamePad.ipa" "${DIST_DIR}/GamePad-iOS.ipa"
    mkdir -p "${DIST_DIR}/Payload"
    ditto "${app_path}" "${DIST_DIR}/Payload/GamePad.app"
    (cd "${DIST_DIR}" && zip -qr "GamePad.ipa" "Payload" && cp -f "GamePad.ipa" "GamePad-iOS.ipa" && rm -rf "Payload")
    ok "Created ${DIST_DIR}/GamePad.ipa (${DIST_DIR}/GamePad-iOS.ipa)"
}

clean() {
    log "Cleaning ios_app build artifacts..."
    rm -rf "${IOS_DIR}/.build" "${IOS_DIR}/.swiftpm" "${DERIVED}" "${IOS_DIR}/build" "${DIST_DIR}" "${PROJECT}"
    ok "Clean complete."
}

usage() {
    sed -n '4,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

echo ""
echo -e "${CYAN}${BOLD}━━━ GamePad Apple Builder ━━━${RESET}"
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
        log "Building GamePadHost for macOS (v${APP_VERSION} · ${BUILD_SHA})..."
        xcodebuild \
            -project "${PROJECT}" \
            -scheme "${SCHEME}" \
            -sdk macosx \
            -destination 'platform=macOS' \
            -derivedDataPath "${DERIVED}" \
            CODE_SIGNING_ALLOWED=NO \
            "${COMMON_XCODE_VARS[@]}" \
            build
        ok "macOS GamePadHost build succeeded."
        ;;
    --mac-dmg)
        require_macos
        log "Building universal macOS GamePadHost.app & .dmg..."
        GAMEPAD_VERSION_NAME="${APP_VERSION}" GAMEPAD_BUILD_SHA="${BUILD_SHA}" GAMEPAD_LICENSE_URL="${LICENSE_URL}" \
            "${IOS_DIR}/scripts/build_dmg.sh" --all
        ok "macOS DMG & ZIP build succeeded."
        ;;
    --install)
        require_macos
        shift || true
        GAMEPAD_VERSION_NAME="${APP_VERSION}" GAMEPAD_BUILD_SHA="${BUILD_SHA}" GAMEPAD_LICENSE_URL="${LICENSE_URL}" \
            "${IOS_DIR}/scripts/install.sh" all "$@"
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
