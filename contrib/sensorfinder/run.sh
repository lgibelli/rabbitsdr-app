#!/bin/bash
# Installs what is missing, then starts the dashboard. Options are passed on, see: ./run.sh --help
set -e
cd "$(dirname "$0")"
if ! command -v rtl_433 >/dev/null; then
  command -v brew >/dev/null || { echo "Install Homebrew first: https://brew.sh"; exit 1; }
  brew install rtl_433
fi
if [ ! -x .venv/bin/python ]; then
  python3 -m venv .venv
fi
.venv/bin/python -c "import numpy" 2>/dev/null || .venv/bin/pip install -q -r requirements.txt
exec .venv/bin/python -m sensorfinder "$@"
