#!/usr/bin/env bash
# Install the GR00T policy server into a local virtualenv (./.venv).
#
#   ./install.sh                 # exact versions from requirements-lock.txt (tested)
#   ./install.sh --unpinned      # lerobot[async,groot]==0.6.1, let pip resolve the rest
#   ./install.sh --aliases       # also add start-/stop-policy-server aliases to ~/.bash_aliases
#
# Env vars:
#   PYTHON=/path/to/python3.12   interpreter used to create the venv (default: python3.12)
#   TORCH_INDEX_URL=...          extra index for a torch build matching an older driver,
#                                e.g. https://download.pytorch.org/whl/cu128
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV="$REPO/.venv"
PYTHON="${PYTHON:-python3.12}"
PINNED=1
ALIASES=0
for arg in "$@"; do
  case "$arg" in
    --unpinned) PINNED=0 ;;
    --aliases)  ALIASES=1 ;;
    -h|--help)  sed -n '2,13p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg"; exit 1 ;;
  esac
done

# Create ./.venv with Python 3.12. Tries, in order: $PYTHON -m venv, uv, conda.
# (Ubuntu's system python3.12 often lacks the venv module -> falls through to uv/conda.)
make_venv() {
  if command -v "$PYTHON" >/dev/null 2>&1 \
     && "$PYTHON" -c 'import sys, venv, ensurepip; sys.exit(sys.version_info[:2] != (3, 12))' 2>/dev/null; then
    echo ">> Creating virtualenv with $PYTHON"
    "$PYTHON" -m venv "$VENV" && return 0
    rm -rf "$VENV"
  fi
  if command -v uv >/dev/null 2>&1; then
    echo ">> Creating virtualenv with uv (Python 3.12)"
    uv venv --seed --python 3.12 "$VENV" && return 0
    rm -rf "$VENV"
  fi
  if command -v conda >/dev/null 2>&1; then
    echo ">> Creating conda env (Python 3.12) at $VENV"
    conda create -y -q -p "$VENV" python=3.12 pip && return 0
    rm -rf "$VENV"
  fi
  echo "ERROR: could not create a Python 3.12 environment. Do one of:"
  echo "  - sudo apt install python3.12-venv"
  echo "  - install uv (https://docs.astral.sh/uv/) or miniconda, then re-run"
  echo "  - PYTHON=/path/to/python3.12 ./install.sh"
  return 1
}

if [ ! -x "$VENV/bin/python" ]; then
  make_venv
fi
PYVER="$("$VENV/bin/python" -c 'import sys; print(f"{sys.version_info[0]}.{sys.version_info[1]}")')"
[ "$PYVER" = "3.12" ] || echo "WARNING: venv has Python $PYVER; this setup was tested with 3.12."
"$VENV/bin/python" -m pip install --upgrade pip

EXTRA=()
[ -n "${TORCH_INDEX_URL:-}" ] && EXTRA=(--extra-index-url "$TORCH_INDEX_URL")

if [ "$PINNED" = 1 ]; then
  echo ">> Installing pinned versions (requirements-lock.txt)"
  "$VENV/bin/python" -m pip install "${EXTRA[@]}" -r "$REPO/requirements-lock.txt"
else
  echo ">> Installing lerobot[async,groot]==0.6.1 (unpinned dependencies)"
  "$VENV/bin/python" -m pip install "${EXTRA[@]}" -r "$REPO/requirements.txt"
fi

echo ">> Checking install"
"$VENV/bin/python" - <<'EOF'
import torch
from lerobot.async_inference.policy_server import PolicyServer  # noqa: F401
import lerobot
print(f"lerobot {lerobot.__version__} | torch {torch.__version__} | CUDA available: {torch.cuda.is_available()}")
if torch.cuda.is_available():
    for i in range(torch.cuda.device_count()):
        p = torch.cuda.get_device_properties(i)
        print(f"  GPU {i}: {p.name}, {p.total_memory / 2**30:.1f} GiB")
else:
    print("  WARNING: no CUDA GPU visible -- the server needs one to run GR00T at a usable speed.")
EOF

[ -f "$REPO/server.env" ] || cp "$REPO/server.env.example" "$REPO/server.env"

if [ "$ALIASES" = 1 ]; then
  "$REPO/scripts/install-aliases.sh"
fi

echo
echo "Done. Start with:  $REPO/start.sh      (settings: $REPO/server.env)"
