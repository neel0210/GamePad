#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV_DIR="$ROOT_DIR/.venv"

resolve_venv_python() {
  if [[ -x "$VENV_DIR/bin/python" ]]; then
    echo "$VENV_DIR/bin/python"
  elif [[ -x "$VENV_DIR/Scripts/python.exe" ]]; then
    echo "$VENV_DIR/Scripts/python.exe"
  elif [[ -x "$VENV_DIR/Scripts/python" ]]; then
    echo "$VENV_DIR/Scripts/python"
  fi
}

VENV_PY="$(resolve_venv_python || true)"

# Ensure Homebrew / local binaries are on PATH when launched from Finder or minimal shells
if [[ "$(uname -s)" == "Darwin" ]]; then
  for p in /opt/homebrew/bin /usr/local/bin; do
    if [[ -d "$p" ]] && [[ ":$PATH:" != *":$p:"* ]]; then
      export PATH="$p:$PATH"
    fi
  done
fi

find_python() {
  local cand py3_exe
  py3_exe=""
  if command -v py >/dev/null 2>&1; then
    py3_exe="$(py -3 -c 'import sys; print(sys.executable)' 2>/dev/null || true)"
  fi
  for cand in \
    "${PYTHON_BIN:-}" \
    "$(command -v python3 2>/dev/null || true)" \
    "$(command -v python 2>/dev/null || true)" \
    "$py3_exe" \
    /opt/homebrew/bin/python3 \
    /local/bin/python3 \
    /usr/local/bin/python3; do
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
    --cli|--android|--exe|--win|--dmg|--mac|--app|--linux|--all|--clean|--reinstall-apk|--uninstall|--git-release|-h|--help)
      needs_gui=0
      break
      ;;
  esac
done

if [[ -n "$VENV_PY" && -x "$VENV_PY" ]]; then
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
    VENV_PY="$(resolve_venv_python)"
    uv pip install --python "$VENV_PY" PySide6-Essentials
  else
    "$PY_BIN" -m venv "$VENV_DIR"
    VENV_PY="$(resolve_venv_python)"
    "$VENV_PY" -m pip install --upgrade pip
    "$VENV_PY" -m pip install PySide6-Essentials
  fi
  exec "$VENV_PY" "$ROOT_DIR/build.py" "$@"
fi

exec "$PY_BIN" "$ROOT_DIR/build.py" "$@"
