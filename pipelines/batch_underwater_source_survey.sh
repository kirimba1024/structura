#!/bin/bash
# Underwater-source structures: already dome/temple-shaped, built to sit
# on the seabed -- unlike the underwater VARIANT of a house (which grows a
# synthetic glass dome for a piece that started as a surface building),
# these bring their own shape. Envelope only, anchored on OCEAN_FLOOR_WG.
# Unverified in a live world yet; first pass, see info.txt.
source "$(dirname "$0")/_env.sh"
source "$(dirname "$0")/_house_recipe.sh"
source "$(dirname "$0")/_batch_common.sh"

SRC_DIR="sources/schematics-structpro/Underwater"
CANON_DIR="canonical/schematics-structpro/Underwater"
OUT_DIR="renders/schematics-structpro/Underwater"

process_seabed() {
  local schem="$1" base="$2" name="$3" salt="$4" canon_dir="$5" out_dir="$6"
  local canon="$canon_dir/${base}.nbt"
  local dir="$out_dir/${base}"
  batch_convert_and_check "$schem" "$base" "$canon"
  house_loot "$canon" "$name"
  house_variant_seabed "$name" "$base" "$salt"
  house_collage_and_usdz_single "$name" "$base" "$dir"
}

batch_run "$SRC_DIR" "$CANON_DIR" "$OUT_DIR" "" ".usdz" process_seabed
