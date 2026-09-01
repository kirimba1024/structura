#!/bin/bash
# Water-surface structures: one variant only (no burial, no dome -- the
# schematic sits at whatever WORLD_SURFACE_WG finds, i.e. the water's own
# surface). Unverified in a live world yet; first pass, see info.txt.
source "$(dirname "$0")/_env.sh"
source "$(dirname "$0")/_house_recipe.sh"
source "$(dirname "$0")/_batch_common.sh"

SRC_DIR="sources/schematics-structpro/Water"
CANON_DIR="canonical/schematics-structpro/Water"
OUT_DIR="renders/schematics-structpro/Water"

process_water() {
  local schem="$1" base="$2" name="$3" salt="$4" canon_dir="$5" out_dir="$6"
  local canon="$canon_dir/${base}.nbt"
  local dir="$out_dir/${base}"
  batch_convert_and_check "$schem" "$base" "$canon"
  house_loot "$canon" "$name"
  house_variant_water "$name" "$base" "$salt"
  house_collage_and_usdz_single "$name" "$base" "$dir"
}

batch_run "$SRC_DIR" "$CANON_DIR" "$OUT_DIR" "" ".usdz" process_water
