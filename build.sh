#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV_DIR="$ROOT_DIR/.venv"
VENV_PY="$VENV_DIR/bin/python"

# Ensure Homebrew / local binaries are on PATH when launched from Finder or minimal shells
if [[ "$(uname -s)" == "Darwin" ]]; then
  for p in /opt/homebrew/bin /usr/local/bin; do
    if [[ -d "$p" ]] && [[ ":$PATH:" != *":$p:"* ]]; then
      export PATH="$p:$PATH"
    fi
  done
fi

find_python() {
  local cand
  for cand in \
    "${PYTHON_BIN:-}" \
    "$(command -v python3 2>/dev/null || true)" \
    /opt/homebrew/bin/python3 \
    /usr/local/bin/python3 \
    "$(command -v python 2>/dev/null || true)"; do
    [[ -n "$cand" && -x "$cand" ]] || continue
    if "$cand" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null; then
      echo "$cand"
      return 0
    fi
  done
  return 1
}

needs_gui=1
for arg in "$@"; do
  case "$arg" in
    --cli|--android|--exe|--win|--dmg|--mac|--linux|--all|--clean|--git-release|-h|--help)
      needs_gui=0
      break
      ;;
  esac
done

if [[ -x "$VENV_PY" ]]; then
  if [[ "$needs_gui" -eq 0 ]] || "$VENV_PY" -c "import PySide6.QtWidgets" >/dev/null 2>&1; then
    exec "$VENV_PY" "$ROOT_DIR/build.py" "$@"
  fi
fi

PY_BIN="$(find_python || true)"
if [[ -z "$PY_BIN" ]]; then
  if command -v py >/dev/null 2>&1; then
    exec py -3 "$ROOT_DIR/build.py" "$@"
  fi
  echo "[ERR ] Python 3.10+ not found." >&2
  exit 1
fi

if [[ "$needs_gui" -eq 1 ]] && ! "$PY_BIN" -c "import PySide6.QtWidgets" >/dev/null 2>&1; then
  echo "[INFO] PySide6 not found; setting up .venv for Studio GUI..."
  if command -v uv >/dev/null 2>&1; then
    uv venv "$VENV_DIR" --python "$PY_BIN"
    uv pip install --python "$VENV_PY" PySide6-Essentials
  else
    "$PY_BIN" -m venv "$VENV_DIR"
    "$VENV_PY" -m pip install --upgrade pip
    "$VENV_PY" -m pip install PySide6-Essentials
  fi
  exec "$VENV_PY" "$ROOT_DIR/build.py" "$@"
fi

exec "$PY_BIN" "$ROOT_DIR/build.py" "$@"
