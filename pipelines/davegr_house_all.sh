#!/bin/bash
source "$(dirname "$0")/_env.sh"
source "$(dirname "$0")/_house_recipe.sh"
DIR="renders/schematics-structpro/Village/MedivalTown/Stone/[DaveGR]FantasyMedieval"

bash pipelines/davegr_house.sh
bash pipelines/davegr_house_sky.sh
bash pipelines/davegr_house_underwater.sh
bash pipelines/davegr_house_cave.sh

house_collage_and_usdz davegr_house "[DaveGR]FantasyMedieval" "$DIR"
