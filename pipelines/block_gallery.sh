#!/bin/bash
set -e
cd "$(dirname "$0")/.."
PY=.venv/bin/python
NAME=block_gallery
SRC="sources/block_gallery/${NAME}.nbt"

$PY tools/build_block_gallery.py "$SRC"
mkdir -p build/data/structura/structure
cp "$SRC" build/data/structura/structure/${NAME}.nbt

$PY tools/make_house_pool.py structura:${NAME} structura:${NAME}_pool

mkdir -p renders/block_gallery
$PY tools/render_projections.py "$SRC" "renders/block_gallery/${NAME}_projections.png"
$PY tools/render_hero.py build/data/structura/structure/${NAME}.nbt \
  "renders/block_gallery/${NAME}_hero.png" --azimuth 35 --elevation 45 --zoom 1.3

if [ -n "$1" ]; then
  DP="$HOME/Library/Application Support/minecraft/saves/$1/datapacks/structura-dev"
  mkdir -p "$DP"
  rsync -a build/data "$DP/"
  cp build/pack.mcmeta "$DP/pack.mcmeta"
  echo "deployed -> $1"
fi
