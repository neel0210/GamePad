#!/bin/bash
# ==============================================================================
# GamePad Host Installer & Updater for macOS
#
# One-liner to install / update (verifies Ed25519 + macOS code signature):
#   curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash
#
# Pass --rs for the Rust macOS build instead of the native Swift app:
#   curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash -s -- --rs
# ==============================================================================
set -euo pipefail

REPO="neel0210/GamePad"
APP_NAME="GamePadHost"
ZIP_ASSET="GamePadHost-macOS.zip"
DMG_ASSET="GamePadHost.dmg"
PROC_NAME="GamePadHost"

if [[ "${1:-}" == "--rs" ]]; then
    APP_NAME="GamePadHost-RS"
    ZIP_ASSET="GamePadHost-RS-macOS.zip"
    DMG_ASSET="GamePadHost-RS.dmg"
    PROC_NAME="gamepad-host"
fi

TARGET_DIR="/Applications"
BOLD='\033[1m'
CYAN='\033[0;36m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
RED='\033[0;31m'
RESET='\033[0m'

echo ""
echo -e "${CYAN}${BOLD}━━━ GamePad Host macOS Installer ━━━${RESET}"
echo ""

if [ "$(uname -s)" != "Darwin" ]; then
    echo -e "${RED}Error: macOS only.${RESET}"
    exit 1
fi

if [ ! -w "${TARGET_DIR}" ]; then
    TARGET_DIR="${HOME}/Applications"
    mkdir -p "${TARGET_DIR}"
fi
TARGET_APP="${TARGET_DIR}/${APP_NAME}.app"

if pgrep -x "${PROC_NAME}" &>/dev/null; then
    echo -e "${CYAN}▸${RESET} Closing running ${APP_NAME}..."
    pkill -x "${PROC_NAME}" 2>/dev/null || true
    sleep 0.5
fi

echo -e "${CYAN}▸${RESET} Checking latest release from GitHub..."
RELEASE_JSON=$(curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" 2>/dev/null || curl -fsSL "https://api.github.com/repos/${REPO}/releases?per_page=1" 2>/dev/null || true)
TAG_NAME=$(echo "${RELEASE_JSON}" | grep -m1 '"tag_name":' | sed -E 's/.*"tag_name":[[:space:]]*"([^"]+)".*/\1/' || true)

DOWNLOAD_URL=$(echo "${RELEASE_JSON}" | grep '"browser_download_url":' | grep -F "${ZIP_ASSET}" | head -n 1 | sed -E 's/.*"browser_download_url":[[:space:]]*"([^"]+)".*/\1/' || true)
if [ -z "${DOWNLOAD_URL}" ]; then
    DOWNLOAD_URL=$(echo "${RELEASE_JSON}" | grep '"browser_download_url":' | grep -F "${DMG_ASSET}" | head -n 1 | sed -E 's/.*"browser_download_url":[[:space:]]*"([^"]+)".*/\1/' || true)
fi

if [ -z "${DOWNLOAD_URL}" ] || [ "${DOWNLOAD_URL}" = "null" ]; then
    TAG_NAME="${TAG_NAME:-latest}"
    DOWNLOAD_URL="https://github.com/${REPO}/releases/latest/download/${ZIP_ASSET}"
fi

echo -e "${CYAN}▸${RESET} Target: ${BOLD}${TAG_NAME}${RESET} (${APP_NAME})"

TMP_DIR=$(mktemp -d)
trap 'rm -rf "${TMP_DIR}"' EXIT

ARCHIVE_NAME=$(basename "${DOWNLOAD_URL}")
TMP_FILE="${TMP_DIR}/${ARCHIVE_NAME}"
echo -e "${CYAN}▸${RESET} Downloading ${ARCHIVE_NAME}..."
if ! curl -# -fSL -o "${TMP_FILE}" "${DOWNLOAD_URL}" 2>/dev/null; then
    if command -v gh &>/dev/null && gh auth status &>/dev/null; then
        echo -e "${YELLOW}▸${RESET} Retrying via authenticated GitHub CLI..."
        gh release download "${TAG_NAME}" -R "${REPO}" -p "${ZIP_ASSET}" -D "${TMP_DIR}" || \
            gh release download "${TAG_NAME}" -R "${REPO}" -p "${DMG_ASSET}" -D "${TMP_DIR}"
        TMP_FILE=$(find "${TMP_DIR}" -maxdepth 1 \( -name "*.zip" -o -name "*.dmg" \) | head -n 1)
    else
        echo -e "${RED}Error: failed to download ${DOWNLOAD_URL}${RESET}"
        exit 1
    fi
fi

echo -e "${CYAN}▸${RESET} Extracting into ${TARGET_DIR}..."
EXTRACTED_APP=""

if [[ "${TMP_FILE}" == *.dmg ]]; then
    MNT="${TMP_DIR}/mnt"
    mkdir -p "${MNT}"
    hdiutil attach "${TMP_FILE}" -nobrowse -readonly -mountpoint "${MNT}" -quiet
    cp -R "${MNT}/${APP_NAME}.app" "${TMP_DIR}/" 2>/dev/null || true
    hdiutil detach "${MNT}" -quiet || true
    EXTRACTED_APP="${TMP_DIR}/${APP_NAME}.app"
else
    if command -v ditto &>/dev/null; then
        ditto -x -k "${TMP_FILE}" "${TMP_DIR}"
    else
        unzip -q -o "${TMP_FILE}" -d "${TMP_DIR}"
    fi
    EXTRACTED_APP="${TMP_DIR}/${APP_NAME}.app"
    if [ ! -d "${EXTRACTED_APP}" ]; then
        EXTRACTED_APP=$(find "${TMP_DIR}" -name "${APP_NAME}.app" -type d | head -n 1 || true)
    fi
fi

if [ -z "${EXTRACTED_APP}" ] || [ ! -d "${EXTRACTED_APP}" ]; then
    echo -e "${RED}Error: ${APP_NAME}.app not found in release archive.${RESET}"
    exit 1
fi

echo -e "${CYAN}▸${RESET} Verifying Ed25519 release signature & code signature..."
SIG_URL=$(echo "${RELEASE_JSON}" | grep '"browser_download_url":' | grep -F "${ARCHIVE_NAME}.sig" | head -n 1 | sed -E 's/.*"browser_download_url":[[:space:]]*"([^"]+)".*/\1/' || true)
if [ -n "${SIG_URL}" ]; then
    SIG_FILE="${TMP_DIR}/${ARCHIVE_NAME}.sig"
    curl -fsSL -o "${SIG_FILE}" "${SIG_URL}"
    swift - "${TMP_FILE}" "${SIG_FILE}" <<'SWIFT'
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
else
    echo -e "${RED}Error: missing ${ARCHIVE_NAME}.sig in release.${RESET}"
    exit 1
fi

if ! codesign --verify --deep --strict "${EXTRACTED_APP}" 2>/dev/null; then
    echo -e "${RED}Error: macOS code signature verification failed.${RESET}"
    exit 1
fi

EXEC_NAME="GamePadHost"
if [ "${APP_NAME}" = "GamePadHost-RS" ]; then
    EXEC_NAME="gamepad-host"
fi

if pgrep -x "${EXEC_NAME}" >/dev/null 2>&1; then
    echo -e "${CYAN}▸${RESET} Closing running ${APP_NAME}..."
    osascript -e "tell application \"${APP_NAME}\" to quit" >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -x "${EXEC_NAME}" >/dev/null 2>&1 || break
        sleep 0.2
    done
    pkill -x "${EXEC_NAME}" >/dev/null 2>&1 || true
    sleep 0.3
fi

rm -rf "${TARGET_APP}" "${TARGET_APP}.old"
if [ "${TARGET_DIR}" = "/Applications" ]; then
    rm -rf "${HOME}/Applications/${APP_NAME}.app" 2>/dev/null || true
elif [ -w "/Applications/${APP_NAME}.app" ]; then
    rm -rf "/Applications/${APP_NAME}.app" 2>/dev/null || true
fi
ditto "${EXTRACTED_APP}" "${TARGET_APP}"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [ -x "${LSREGISTER}" ]; then
    "${LSREGISTER}" -f "${TARGET_APP}" >/dev/null 2>&1 || true
fi

echo ""
echo -e "${GREEN}${BOLD}${APP_NAME} (${TAG_NAME}) installed!${RESET}"
echo -e "  Location: ${TARGET_APP}"
echo ""
echo -e "${CYAN}▸${RESET} Launching ${APP_NAME}..."
open -n "${TARGET_APP}" || open "${TARGET_APP}"
echo ""
