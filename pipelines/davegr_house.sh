#!/bin/bash
set -e
cd "$(dirname "$0")/.."
PY=.venv/bin/python
SRC="canonical/schematics-structpro/Village/MedivalTown/Stone/[DaveGR]FantasyMedieval.nbt"
NAME=davegr_house
FROZEN=build/debug/final_surface.nbt

$PY tools/add_chest_loot.py "$SRC" build/debug/${NAME}_chests.nbt
$PY tools/add_default_loot.py build/debug/${NAME}_chests.nbt build/debug/${NAME}_loot.nbt
$PY tools/build_envelope.py build/debug/${NAME}_loot.nbt build/debug/${NAME}_enveloped.nbt \
  --aura-radius 0 --cavern-aura-radius 0 --masks build/debug/${NAME}_envelope.npz

if [ -f "$FROZEN" ]; then
  cp "$FROZEN" build/data/structura/structure/${NAME}.nbt
else
  echo "MISSING $FROZEN -- terrain_pod flags for this asset are lost, see notes/" >&2
  exit 1
fi

$PY tools/build_biome_tags.py
$PY tools/build_processor_list.py structura:aged_stone
$PY tools/make_house_pool.py structura:${NAME} structura:${NAME}_pool --processors structura:aged_stone
$PY tools/build_worldgen_structure.py structura:${NAME}_structure structura:${NAME}_pool \
  --spacing 34 --separation 8 --salt 918274 --start-height -27 --biomes "#structura:surface_land"

$PY tools/render_hero.py build/data/structura/structure/${NAME}.nbt \
  "renders/schematics-structpro/Village/MedivalTown/Stone/[DaveGR]FantasyMedieval_hero.png"

if [ -n "$1" ]; then
  DP="$HOME/Library/Application Support/minecraft/saves/$1/datapacks/structura-dev"
  mkdir -p "$DP"
  rsync -a build/data "$DP/"
  cp build/pack.mcmeta "$DP/pack.mcmeta"
  echo "deployed -> $1"
fi
