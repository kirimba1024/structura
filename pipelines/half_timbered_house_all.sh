#!/bin/bash
source "$(dirname "$0")/_env.sh"
DIR="renders/schematics-structpro/Village/MedivalTown/Stone/[Otium]HalfTimberedHouse"
NAME="[Otium]HalfTimberedHouse"

bash pipelines/half_timbered_house.sh
bash pipelines/half_timbered_house_sky.sh
bash pipelines/half_timbered_house_underwater.sh
bash pipelines/half_timbered_house_cave.sh

mkdir -p "$DIR"
$PY tools/build_variant_collage.py "build/renders/${NAME}" "$DIR/${NAME}_collage.png"
$PY -m structura_render.usdz build/data/structura/structure/half_timbered_house.nbt "$DIR/${NAME}.usdz"
$PY -m structura_render.usdz build/data/structura/structure/half_timbered_house_sky.nbt "$DIR/${NAME}_sky.usdz"
$PY -m structura_render.usdz build/data/structura/structure/half_timbered_house_underwater.nbt "$DIR/${NAME}_underwater.usdz"
$PY -m structura_render.usdz build/data/structura/structure/half_timbered_house_cave.nbt "$DIR/${NAME}_cave.usdz"
