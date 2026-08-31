#!/bin/bash
source "$(dirname "$0")/_env.sh"
SRC="canonical/schematics-structpro/Village/MedivalTown/Stone/[Otium]HalfTimberedHouse.nbt"
NAME=half_timbered_house

$PY tools/prepare_build.py

$PY -m structura_core.chest_loot "$SRC" build/debug/${NAME}_chests.nbt
$PY -m structura_core.default_loot build/debug/${NAME}_chests.nbt build/debug/${NAME}_loot.nbt
$PY -m structura_core.envelope build/debug/${NAME}_loot.nbt build/debug/${NAME}_enveloped.nbt \
  --aura-radius 0 --cavern-aura-radius 0 --masks build/debug/${NAME}_envelope.npz
$PY -m structura_core.terrain_pod build/debug/${NAME}_enveloped.nbt build/debug/${NAME}_pre_network.nbt \
  --envelope-masks build/debug/${NAME}_envelope.npz --masks build/debug/${NAME}_pod.npz \
  --top-radius 2 --bulge 4 --max-depth 20 --curve-amount 11 --curve-angle 25 \
  --curve-twist 65 --rounding 4.0 --roundness 0.2 \
  --geoid-amount 10 --geoid-cell 6 --pit-count 5 --pit-min-radius 2 --pit-max-radius 4
$PY -m structura_core.house_port build/debug/${NAME}_pre_network.nbt build/debug/${NAME}_final.nbt \
  --auto-network --no-ports --pod-masks build/debug/${NAME}_pod.npz \
  --torch minecraft:torch --salt 918278
cp build/debug/${NAME}_final.nbt build/data/structura/structure/${NAME}.nbt

$PY -m structura_core.biome_tags
$PY -m structura_core.processor_list structura:aged_stone
$PY -m structura_core.house_pool structura:${NAME} structura:${NAME}_pool --processors structura:aged_stone
$PY -m structura_core.worldgen structura:${NAME}_structure structura:${NAME}_pool \
  --spacing 34 --separation 8 --salt 918278 --start-height -12 --biomes "#structura:surface_land"

$PY -m structura_render.projections build/debug/${NAME}_final.nbt \
  "build/renders/[Otium]HalfTimberedHouse_projections.png" \
  --envelope-masks build/debug/${NAME}_envelope.npz --pod-masks build/debug/${NAME}_pod.npz
$PY -m structura_render.hero build/data/structura/structure/${NAME}.nbt \
  "build/renders/[Otium]HalfTimberedHouse_hero.png" --allow-skip

$PY tools/pod_variant_collage.py build/debug/${NAME}_enveloped.nbt build/debug/${NAME}_envelope.npz \
  "build/renders/[Otium]HalfTimberedHouse_geoid_collage.png" \
  --variant 8:5 --variant 8:6 --variant 8:8 --variant 12:5 --variant 12:6 --variant 12:8 \
  --base-args "--top-radius 2 --bulge 4 --max-depth 20 --curve-amount 11 --curve-angle 25 --curve-twist 65 --rounding 4.0 --roundness 0.2" \
  --work-dir build/debug/${NAME}_pod_variants
