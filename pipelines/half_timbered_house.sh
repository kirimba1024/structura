#!/bin/bash
source "$(dirname "$0")/_env.sh"
SRC="canonical/schematics-structpro/Village/MedivalTown/Stone/[Otium]HalfTimberedHouse.nbt"
NAME=half_timbered_house

$PY tools/prepare_build.py

$PY -m structura_structures.chest_loot "$SRC" build/debug/${NAME}_chests.nbt
$PY -m structura_structures.default_loot build/debug/${NAME}_chests.nbt build/debug/${NAME}_loot.nbt
$PY -m structura_structures.envelope build/debug/${NAME}_loot.nbt build/debug/${NAME}_enveloped.nbt \
  --aura-radius 0 --cavern-aura-radius 0 --masks build/debug/${NAME}_envelope.npz
$PY -m structura_structures.terrain_pod build/debug/${NAME}_enveloped.nbt build/debug/${NAME}_final.nbt \
  --envelope-masks build/debug/${NAME}_envelope.npz --masks build/debug/${NAME}_pod.npz \
  --top-radius 2 --bulge 1.8 --max-depth 13 --curve-amount 11 --curve-angle 25 \
  --curve-twist 65 --rounding 2.2 --roundness 0.12 --torch-density 0.08
cp build/debug/${NAME}_final.nbt build/data/structura/structure/${NAME}.nbt

$PY -m structura_structures.biome_tags
$PY -m structura_structures.processor_list structura:aged_stone
$PY -m structura_structures.house_pool structura:${NAME} structura:${NAME}_pool --processors structura:aged_stone
$PY -m structura_structures.worldgen structura:${NAME}_structure structura:${NAME}_pool \
  --spacing 34 --separation 8 --salt 918278 --start-height -12 --biomes "#structura:surface_land"

$PY -m structura_rendering.projections build/debug/${NAME}_final.nbt \
  "build/renders/[Otium]HalfTimberedHouse_projections.png" \
  --envelope-masks build/debug/${NAME}_envelope.npz --pod-masks build/debug/${NAME}_pod.npz
$PY -m structura_rendering.hero build/data/structura/structure/${NAME}.nbt \
  "build/renders/[Otium]HalfTimberedHouse_hero.png" --allow-skip
