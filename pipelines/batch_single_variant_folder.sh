#!/bin/bash
# Generic batch for every "self-contained, one variant" recipe (water,
# seabed, underground, ...): convert+tiny-cleanup+quality-check, loot, one
# house_variant_* call, single-usdz collage. house_variant_water/seabed/
# underground all share this exact shape; only which variant function
# runs (and its own optional extra args, if it has any beyond
# name/display/salt) differs.
#
# Usage: batch_single_variant_folder.sh <src_dir> <canon_dir> <out_dir> \
#          <variant_fn> <skip_csv> [extra args appended after name/display/salt]
source "$(dirname "$0")/_env.sh"
source "$(dirname "$0")/_house_recipe.sh"
source "$(dirname "$0")/_batch_common.sh"

SRC_DIR="${1:?usage: batch_single_variant_folder.sh <src_dir> <canon_dir> <out_dir> <variant_fn> <skip_csv> [extra args...]}"
CANON_DIR="${2:?}"
OUT_DIR="${3:?}"
VARIANT_FN="${4:?}"
SKIP_CSV="${5:-}"
shift 5
EXTRA_ARGS=("$@")
COLLAGE_LABEL=$(echo "${VARIANT_FN#house_variant_}" | tr 'a-z' 'A-Z')

process_single() {
  local schem="$1" base="$2" name="$3" salt="$4" canon_dir="$5" out_dir="$6"
  local canon="$canon_dir/${base}.nbt"
  local dir="$out_dir/${base}"
  batch_convert_and_check "$schem" "$base" "$canon"
  house_loot "$canon" "$name"
  "$VARIANT_FN" "$name" "$base" "$salt" "${EXTRA_ARGS[@]:+"${EXTRA_ARGS[@]}"}"
  house_collage_and_usdz_single "$name" "$base" "$dir" "$COLLAGE_LABEL"
}

batch_run "$SRC_DIR" "$CANON_DIR" "$OUT_DIR" "$SKIP_CSV" ".usdz" process_single
