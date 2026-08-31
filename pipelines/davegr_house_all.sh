#!/bin/bash
source "$(dirname "$0")/_env.sh"
DIR="renders/schematics-structpro/Village/MedivalTown/Stone/[DaveGR]FantasyMedieval"
NAME="[DaveGR]FantasyMedieval"

bash pipelines/davegr_house.sh
bash pipelines/davegr_house_sky.sh
bash pipelines/davegr_house_underwater.sh
bash pipelines/davegr_house_cave.sh

mkdir -p "$DIR"
$PY tools/build_variant_collage.py "build/renders/${NAME}" "$DIR/${NAME}_collage.png"
$PY -m structura_render.usdz build/data/structura/structure/davegr_house.nbt "build/renders/${NAME}.usdz"
$PY -m structura_render.usdz build/data/structura/structure/davegr_house_sky.nbt "build/renders/${NAME}_sky.usdz"
$PY -m structura_render.usdz build/data/structura/structure/davegr_house_underwater.nbt "build/renders/${NAME}_underwater.usdz"
$PY -m structura_render.usdz build/data/structura/structure/davegr_house_cave.nbt "build/renders/${NAME}_cave.usdz"
$PY -m structura_render.usdz_variants "$DIR/${NAME}_4in1.usdz" \
  Surface="build/renders/${NAME}.usdz" Sky="build/renders/${NAME}_sky.usdz" \
  Underwater="build/renders/${NAME}_underwater.usdz" Cave="build/renders/${NAME}_cave.usdz"
