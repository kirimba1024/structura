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
$PY -m structura_render.usdz build/data/structura/structure/davegr_house.nbt "$DIR/${NAME}.usdz"
$PY -m structura_render.usdz build/data/structura/structure/davegr_house_sky.nbt "$DIR/${NAME}_sky.usdz"
$PY -m structura_render.usdz build/data/structura/structure/davegr_house_underwater.nbt "$DIR/${NAME}_underwater.usdz"
$PY -m structura_render.usdz build/data/structura/structure/davegr_house_cave.nbt "$DIR/${NAME}_cave.usdz"
