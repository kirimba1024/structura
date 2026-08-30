#!/bin/bash
set -e
cd "$(dirname "$0")/.."
PY=.venv/bin/python
DIR="renders/schematics-structpro/Village/MedivalTown/Stone/[DaveGR]FantasyMedieval"
NAME="[DaveGR]FantasyMedieval"

bash pipelines/davegr_house.sh
bash pipelines/davegr_house_sky.sh
bash pipelines/davegr_house_underwater.sh

mkdir -p "$DIR"
$PY tools/build_variant_collage.py "build/renders/${NAME}" "$DIR/${NAME}_collage.png"
$PY tools/export_usdz.py build/data/structura/structure/davegr_house.nbt "$DIR/${NAME}.usdz"
$PY tools/export_usdz.py build/data/structura/structure/davegr_house_sky.nbt "$DIR/${NAME}_sky.usdz"
$PY tools/export_usdz.py build/data/structura/structure/davegr_house_underwater.nbt "$DIR/${NAME}_underwater.usdz"

if [ -n "$1" ]; then
  DP="$HOME/Library/Application Support/minecraft/saves/$1/datapacks/structura-dev"
  mkdir -p "$DP"
  rsync -a build/data "$DP/"
  cp build/pack.mcmeta "$DP/pack.mcmeta"
  echo "deployed -> $1"
fi
