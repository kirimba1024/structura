#!/bin/bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
PY=.venv/bin/python
export PYTHONPATH="$PWD/libs/structura-structures/src:$PWD/libs/structura-rendering/src${PYTHONPATH:+:$PYTHONPATH}"
export MPLCONFIGDIR="${MPLCONFIGDIR:-/tmp/structura-matplotlib}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-/tmp/structura-cache}"
