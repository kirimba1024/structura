#!/bin/bash
set -e
cd "$(dirname "$0")/.."
PY=.venv/bin/python
SRC="canonical/schematics-structpro/Village/MedivalTown/Stone/[Otium]HalfTimberedHouse.nbt"
NAME=half_timbered_house
VARIANT=${NAME}_underwater

$PY tools/add_chest_loot.py "$SRC" build/debug/${NAME}_chests.nbt
$PY tools/add_default_loot.py build/debug/${NAME}_chests.nbt build/debug/${NAME}_loot.nbt
$PY tools/build_envelope.py build/debug/${NAME}_loot.nbt build/debug/${VARIANT}_enveloped.nbt \
  --aura-radius 0 --cavern-aura-radius 0 --glass-dome --masks build/debug/${VARIANT}_envelope.npz
$PY tools/build_stone_pad.py build/debug/${VARIANT}_enveloped.nbt build/debug/${VARIANT}_final.nbt \
  --envelope-masks build/debug/${VARIANT}_envelope.npz --footprint dome \
  --masks build/debug/${VARIANT}_pad.npz
cp build/debug/${VARIANT}_final.nbt build/data/structura/structure/${VARIANT}.nbt

$PY tools/build_biome_tags.py
$PY tools/build_processor_list.py structura:aged_stone
$PY tools/make_house_pool.py structura:${VARIANT} structura:${VARIANT}_pool --processors structura:aged_stone
$PY tools/build_worldgen_structure.py structura:${VARIANT}_structure structura:${VARIANT}_pool \
  --spacing 34 --separation 8 --salt 918280 --start-height 0 --heightmap OCEAN_FLOOR_WG \
  --biomes "#structura:ocean"

$PY tools/render_projections.py build/debug/${VARIANT}_final.nbt \
  "renders/schematics-structpro/Village/MedivalTown/Stone/[Otium]HalfTimberedHouse_underwater_projections.png" \
  --envelope-masks build/debug/${VARIANT}_envelope.npz --pod-masks build/debug/${VARIANT}_pad.npz
$PY tools/render_hero.py build/data/structura/structure/${VARIANT}.nbt \
  "renders/schematics-structpro/Village/MedivalTown/Stone/[Otium]HalfTimberedHouse_underwater_hero.png"

if [ -n "$1" ]; then
  DP="$HOME/Library/Application Support/minecraft/saves/$1/datapacks/structura-dev"
  mkdir -p "$DP"
  rsync -a build/data "$DP/"
  cp build/pack.mcmeta "$DP/pack.mcmeta"
  echo "deployed -> $1"
fi
