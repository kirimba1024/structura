#!/bin/bash
source "$(dirname "$0")/_env.sh"
SRC="canonical/schematics-structpro/Village/MedivalTown/Stone/[DaveGR]FantasyMedieval.nbt"
NAME=davegr_house
VARIANT=${NAME}_underwater

$PY tools/prepare_build.py

$PY -m structura_core.chest_loot "$SRC" build/debug/${NAME}_chests.nbt
$PY -m structura_core.default_loot build/debug/${NAME}_chests.nbt build/debug/${NAME}_loot.nbt
$PY -m structura_core.envelope build/debug/${NAME}_loot.nbt build/debug/${VARIANT}_enveloped.nbt \
  --aura-radius 0 --cavern-aura-radius 0 --glass-dome --glass-layers 1 --masks build/debug/${VARIANT}_envelope.npz
$PY -m structura_core.stone_pad build/debug/${VARIANT}_enveloped.nbt build/debug/${VARIANT}_final.nbt \
  --envelope-masks build/debug/${VARIANT}_envelope.npz --footprint dome \
  --masks build/debug/${VARIANT}_pad.npz
cp build/debug/${VARIANT}_final.nbt build/data/structura/structure/${VARIANT}.nbt

$PY -m structura_core.house_port build/debug/${VARIANT}_final.nbt build/debug/${VARIANT}_village.nbt \
  --door-x 15 --door-y 3 --door-z 23 --facing west --pool structura:connectors/underwater
cp build/debug/${VARIANT}_village.nbt build/data/structura/structure/${VARIANT}_village.nbt

$PY -m structura_core.biome_tags
$PY -m structura_core.processor_list structura:aged_stone
$PY -m structura_core.house_pool structura:${VARIANT} structura:${VARIANT}_pool --processors structura:aged_stone
$PY -m structura_core.worldgen structura:${VARIANT}_structure structura:${VARIANT}_pool \
  --spacing 34 --separation 8 --salt 918286 --start-height -3 --heightmap OCEAN_FLOOR_WG \
  --biomes "#structura:ocean"

$PY -m structura_core.house_pool structura:${VARIANT}_village structura:${VARIANT}_village_pool --processors structura:aged_stone
$PY -m structura_core.worldgen structura:${VARIANT}_village_structure structura:${VARIANT}_village_pool \
  --spacing 34 --separation 8 --salt 918287 --start-height -3 --heightmap OCEAN_FLOOR_WG \
  --biomes "#structura:ocean"
rm -f build/data/structura/worldgen/structure_set/${VARIANT}_village_structure_set.json

$PY -m structura_render.projections build/debug/${VARIANT}_final.nbt \
  "build/renders/[DaveGR]FantasyMedieval_underwater_projections.png" \
  --envelope-masks build/debug/${VARIANT}_envelope.npz --pod-masks build/debug/${VARIANT}_pad.npz
$PY -m structura_render.hero build/data/structura/structure/${VARIANT}.nbt \
  "build/renders/[DaveGR]FantasyMedieval_underwater_hero.png" --allow-skip
