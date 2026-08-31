#!/bin/bash
source "$(dirname "$0")/_env.sh"
SRC="canonical/schematics-structpro/Village/MedivalTown/Stone/[Otium]HalfTimberedHouse.nbt"
NAME=half_timbered_house
VARIANT=${NAME}_cave

$PY tools/prepare_build.py

$PY -m structura_core.chest_loot "$SRC" build/debug/${NAME}_chests.nbt
$PY -m structura_core.default_loot build/debug/${NAME}_chests.nbt build/debug/${NAME}_loot.nbt
$PY -m structura_core.envelope build/debug/${NAME}_loot.nbt build/debug/${VARIANT}_enveloped.nbt \
  --aura-radius 1.0 --masks build/debug/${VARIANT}_envelope.npz
$PY -m structura_core.terrain_pod build/debug/${VARIANT}_enveloped.nbt build/debug/${VARIANT}_pre_port.nbt \
  --envelope-masks build/debug/${VARIANT}_envelope.npz --masks build/debug/${VARIANT}_pod.npz \
  --top-radius 2 --bulge 4 --max-depth 20 --soil-depth 0 --curve-amount 11 --curve-angle 25 \
  --curve-twist 65 --rounding 4.0 --roundness 0.2 \
  --geoid-amount 10 --geoid-cell 6 --pit-count 5 --pit-min-radius 2 --pit-max-radius 4 \
  --grass minecraft:mossy_cobblestone --no-auto-ground
$PY -m structura_core.house_port build/debug/${VARIANT}_pre_port.nbt build/debug/${VARIANT}_final.nbt \
  --auto-network --pod-masks build/debug/${VARIANT}_pod.npz --pool structura:connectors/cave \
  --floor minecraft:polished_deepslate --torch minecraft:torch --salt 918296
cp build/debug/${VARIANT}_final.nbt build/data/structura/structure/${VARIANT}.nbt

$PY -m structura_core.biome_tags
$PY -m structura_core.processor_list structura:aged_stone
$PY -m structura_core.house_pool structura:${VARIANT} structura:${VARIANT}_pool --processors structura:aged_stone
$PY -m structura_core.worldgen structura:${VARIANT}_structure structura:${VARIANT}_pool \
  --spacing 34 --separation 8 --salt 918296 --start-height -30 --heightmap none \
  --size 20 --max-distance 120 --biomes "#structura:surface_land"

$PY -m structura_render.projections build/debug/${VARIANT}_final.nbt \
  "build/renders/[Otium]HalfTimberedHouse_cave_projections.png" \
  --envelope-masks build/debug/${VARIANT}_envelope.npz --pod-masks build/debug/${VARIANT}_pod.npz
$PY -m structura_render.hero build/data/structura/structure/${VARIANT}.nbt \
  "build/renders/[Otium]HalfTimberedHouse_cave_hero.png" --allow-skip

$PY tools/pod_variant_collage.py build/debug/${VARIANT}_enveloped.nbt build/debug/${VARIANT}_envelope.npz \
  "build/renders/[Otium]HalfTimberedHouse_cave_geoid_collage.png" \
  --variant 8:5 --variant 8:6 --variant 8:8 --variant 12:5 --variant 12:6 --variant 12:8 \
  --base-args "--top-radius 2 --bulge 4 --max-depth 20 --soil-depth 0 --curve-amount 11 --curve-angle 25 --curve-twist 65 --rounding 4.0 --roundness 0.2 --grass minecraft:mossy_cobblestone --no-auto-ground" \
  --work-dir build/debug/${VARIANT}_pod_variants
