#!/bin/bash
# ==============================================================================
# PokePad Host Installer & Updater for macOS
#
# One-liner to install / update (bypasses macOS Gatekeeper quarantine):
#   curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash
#
# Pass --rs for the Rust macOS build instead of the native Swift app:
#   curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash -s -- --rs
# ==============================================================================
set -euo pipefail

REPO="neel0210/GamePad"
APP_NAME="PokePadHost"
ZIP_ASSET="PokePadHost-macOS.zip"
DMG_ASSET="PokePadHost.dmg"
PROC_NAME="PokePadHost"

if [[ "${1:-}" == "--rs" ]]; then
    APP_NAME="PokePadHost-RS"
    ZIP_ASSET="PokePadHost-RS-macOS.zip"
    DMG_ASSET="PokePadHost-RS.dmg"
    PROC_NAME="pokepad-host"
fi

TARGET_DIR="/Applications"
BOLD='\033[1m'
CYAN='\033[0;36m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
RED='\033[0;31m'
RESET='\033[0m'

echo ""
echo -e "${CYAN}${BOLD}━━━ PokePad Host macOS Installer ━━━${RESET}"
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

rm -rf "${TARGET_APP}"
cp -R "${EXTRACTED_APP}" "${TARGET_APP}"

echo -e "${CYAN}▸${RESET} Clearing macOS Gatekeeper quarantine..."
xattr -cr "${TARGET_APP}" 2>/dev/null || true

echo ""
echo -e "${GREEN}${BOLD}${APP_NAME} (${TAG_NAME}) installed!${RESET}"
echo -e "  Location: ${TARGET_APP}"
echo ""
echo -e "${CYAN}▸${RESET} Launching ${APP_NAME}..."
open "${TARGET_APP}"
echo ""
