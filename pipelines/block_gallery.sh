#!/bin/bash
source "$(dirname "$0")/_env.sh"
NAME=block_gallery
SRC="sources/block_gallery/${NAME}.nbt"

$PY tools/prepare_build.py

$PY tools/build_block_gallery.py "$SRC"
mkdir -p build/data/structura/structure
cp "$SRC" build/data/structura/structure/${NAME}.nbt

$PY -m structura_structures.house_pool structura:${NAME} structura:${NAME}_pool

mkdir -p renders/block_gallery
$PY -m structura_rendering.projections "$SRC" "renders/block_gallery/${NAME}_projections.png"
$PY -m structura_rendering.hero build/data/structura/structure/${NAME}.nbt \
  "renders/block_gallery/${NAME}_hero.png" --azimuth 35 --elevation 45 --zoom 1.3 --allow-skip
