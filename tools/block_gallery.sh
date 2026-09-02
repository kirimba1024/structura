#!/bin/bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
PY=.venv/bin/python
export MPLCONFIGDIR="${MPLCONFIGDIR:-/tmp/structura-matplotlib}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-/tmp/structura-cache}"
if [ -z "${STRUCTURA_MINECRAFT_ASSETS:-}" ]; then
  default_jar="$HOME/Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar"
  if [ -f "$default_jar" ]; then
    export STRUCTURA_MINECRAFT_ASSETS="$default_jar"
  fi
fi

NAME=block_gallery
SRC="sources/block_gallery/${NAME}.nbt"

$PY tools/prepare_build.py

$PY tools/build_block_gallery.py "$SRC"
mkdir -p build/data/structura/structure
cp "$SRC" build/data/structura/structure/${NAME}.nbt

$PY -m structura_core.house_pool structura:${NAME} structura:${NAME}_pool

mkdir -p renders/block_gallery
$PY -m structura_render.projections "$SRC" "renders/block_gallery/${NAME}_projections.png"
$PY -m structura_render.hero build/data/structura/structure/${NAME}.nbt \
  "renders/block_gallery/${NAME}_hero.png" --azimuth 35 --elevation 45 --zoom 1.3 --allow-skip
