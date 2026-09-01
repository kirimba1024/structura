#!/bin/bash
source "$(dirname "$0")/_env.sh"
source "$(dirname "$0")/_house_recipe.sh"
SRC="canonical/schematics-structpro/Village/MedivalTown/Stone/[DaveGR]FantasyMedieval.nbt"
NAME=davegr_house

$PY tools/prepare_build.py
house_loot "$SRC" "$NAME"
house_variant_terrain "$NAME" "[DaveGR]FantasyMedieval" 918274 20
