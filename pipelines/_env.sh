#!/bin/bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
PY=.venv/bin/python
export PYTHONPATH="$PWD/libs/structura-core/src:$PWD/libs/structura-render/src${PYTHONPATH:+:$PYTHONPATH}"
export MPLCONFIGDIR="${MPLCONFIGDIR:-/tmp/structura-matplotlib}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-/tmp/structura-cache}"
if [ -z "${STRUCTURA_MINECRAFT_ASSETS:-}" ]; then
  default_jar="$HOME/Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar"
  if [ -f "$default_jar" ]; then
    export STRUCTURA_MINECRAFT_ASSETS="$default_jar"
  fi
fi
