#!/bin/bash
source "$(dirname "$0")/_env.sh"
source "$(dirname "$0")/_house_recipe.sh"
SRC="canonical/schematics-structpro/Village/MedivalTown/Stone/[Otium]HalfTimberedHouse.nbt"
NAME=half_timbered_house

$PY tools/prepare_build.py
house_loot "$SRC" "$NAME"
house_variant_terrain "$NAME" "[Otium]HalfTimberedHouse" 918278 40
