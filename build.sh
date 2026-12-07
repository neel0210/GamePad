#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if command -v python3 >/dev/null 2>&1; then
  exec python3 "$ROOT_DIR/build.py" "$@"
elif command -v python >/dev/null 2>&1; then
  exec python "$ROOT_DIR/build.py" "$@"
elif command -v py >/dev/null 2>&1; then
  exec py -3 "$ROOT_DIR/build.py" "$@"
else
  echo "[ERR ] Python 3 not found." >&2
  exit 1
fi
