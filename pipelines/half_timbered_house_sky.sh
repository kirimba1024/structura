#!/bin/bash
source "$(dirname "$0")/_env.sh"
SRC="canonical/schematics-structpro/Village/MedivalTown/Stone/[Otium]HalfTimberedHouse.nbt"
NAME=half_timbered_house
VARIANT=${NAME}_sky

$PY tools/prepare_build.py

$PY -m structura_core.chest_loot "$SRC" build/debug/${NAME}_chests.nbt
$PY -m structura_core.default_loot build/debug/${NAME}_chests.nbt build/debug/${NAME}_loot.nbt
$PY -m structura_core.envelope build/debug/${NAME}_loot.nbt build/debug/${VARIANT}_enveloped.nbt \
  --aura-radius 0 --cavern-aura-radius 0 --masks build/debug/${VARIANT}_envelope.npz
$PY -m structura_core.terrain_pod build/debug/${VARIANT}_enveloped.nbt build/debug/${VARIANT}_pre_port.nbt \
  --envelope-masks build/debug/${VARIANT}_envelope.npz --masks build/debug/${VARIANT}_pod.npz \
  --top-radius 2 --bulge 1.8 --max-depth 13 --curve-amount 11 --curve-angle 25 \
  --curve-twist 65 --rounding 2.2 --roundness 0.12 --vine-density 0.12 --vine-length 4 \
  --torch-density 0.08 --torch-rim-depth 4
$PY -m structura_core.house_port build/debug/${VARIANT}_pre_port.nbt build/debug/${VARIANT}_final.nbt \
  --door-x 25 --door-y 14 --door-z 13 --facing south --pool structura:connectors/sky
cp build/debug/${VARIANT}_final.nbt build/data/structura/structure/${VARIANT}.nbt

$PY -m structura_core.biome_tags
$PY -m structura_core.processor_list structura:aged_stone
$PY -m structura_core.house_pool structura:${VARIANT} structura:${VARIANT}_pool --processors structura:aged_stone
$PY -m structura_core.worldgen structura:${VARIANT}_structure structura:${VARIANT}_pool \
  --spacing 34 --separation 8 --salt 918282 --start-height 170 --heightmap none \
  --size 20 --max-distance 120 --biomes "#structura:sky_anywhere"

$PY -m structura_render.projections build/debug/${VARIANT}_final.nbt \
  "build/renders/[Otium]HalfTimberedHouse_sky_projections.png" \
  --envelope-masks build/debug/${VARIANT}_envelope.npz --pod-masks build/debug/${VARIANT}_pod.npz
$PY -m structura_render.hero build/data/structura/structure/${VARIANT}.nbt \
  "build/renders/[Otium]HalfTimberedHouse_sky_hero.png" --allow-skip
