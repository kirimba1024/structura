#!/bin/bash
source "$(dirname "$0")/_env.sh"
source "$(dirname "$0")/_house_recipe.sh"
DIR="renders/schematics-structpro/Village/MedivalTown/Stone/[Otium]HalfTimberedHouse"

bash pipelines/half_timbered_house.sh
bash pipelines/half_timbered_house_sky.sh
bash pipelines/half_timbered_house_underwater.sh
bash pipelines/half_timbered_house_cave.sh

house_collage_and_usdz half_timbered_house "[Otium]HalfTimberedHouse" "$DIR"
