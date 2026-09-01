#!/bin/bash
# Batch: run every .schematic in SRC_DIR through the standard house recipe
# (terrain/sky/underwater/cave, via _house_recipe.sh) -- the recipe proven
# on Village/MedivalTown/Stone, for any other source folder where a "house"
# treatment is the right fit (see info.txt: not arenas, not generators/
# farms, not anything without a normal building silhouette).
#
# Usage: batch_house_folder.sh <src_dir> <canon_dir> <out_dir> [max_depth] [skip_csv]
source "$(dirname "$0")/_env.sh"
source "$(dirname "$0")/_house_recipe.sh"
source "$(dirname "$0")/_batch_common.sh"

SRC_DIR="${1:?usage: batch_house_folder.sh <src_dir> <canon_dir> <out_dir> [max_depth] [skip_csv]}"
CANON_DIR="${2:?}"
OUT_DIR="${3:?}"
MAX_DEPTH="${4:-20}"

process_house() {
  local schem="$1" base="$2" name="$3" salt="$4" canon_dir="$5" out_dir="$6"
  local canon="$canon_dir/${base}.nbt"
  local dir="$out_dir/${base}"
  batch_convert_and_check "$schem" "$base" "$canon"
  house_loot "$canon" "$name"
  house_variant_terrain "$name" "$base" "$((salt + 1))" "$MAX_DEPTH"
  house_variant_sky "$name" "$base" "$((salt + 2))" "$MAX_DEPTH"
  house_variant_underwater "$name" "$base" "$((salt + 3))"
  house_variant_cave "$name" "$base" "$MAX_DEPTH"
  house_collage_and_usdz "$name" "$base" "$dir"
}

batch_run "$SRC_DIR" "$CANON_DIR" "$OUT_DIR" "${5:-}" "_4in1.usdz" process_house
