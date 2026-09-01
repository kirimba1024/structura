#!/bin/bash
# Underground-source structures: already dungeon/cave-themed, so no pod
# skin -- envelope + aura carve a compact cavern pocket (adaptive radius,
# same mechanism the regular cave variant already uses) and the piece
# drops straight into existing stone at a fixed depth. Unverified in a
# live world yet; first pass, see info.txt.
source "$(dirname "$0")/_env.sh"
source "$(dirname "$0")/_house_recipe.sh"
source "$(dirname "$0")/_batch_common.sh"

SRC_DIR="sources/schematics-structpro/Underground"
CANON_DIR="canonical/schematics-structpro/Underground"
OUT_DIR="renders/schematics-structpro/Underground"
START_HEIGHT="${UNDERGROUND_START_HEIGHT:--20}"

process_underground() {
  local schem="$1" base="$2" name="$3" salt="$4" canon_dir="$5" out_dir="$6"
  local canon="$canon_dir/${base}.nbt"
  local dir="$out_dir/${base}"
  batch_convert_and_check "$schem" "$base" "$canon"
  house_loot "$canon" "$name"
  house_variant_underground "$name" "$base" "$salt" "$START_HEIGHT"
  house_collage_and_usdz_single "$name" "$base" "$dir"
}

batch_run "$SRC_DIR" "$CANON_DIR" "$OUT_DIR" "" ".usdz" process_underground
