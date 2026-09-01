#!/bin/bash
# Generic batch: run every .schematic in SRC_DIR through the standard house
# recipe (terrain/sky/underwater/cave, via _house_recipe.sh) -- the recipe
# proven on Village/MedivalTown/Stone, for any other source folder where a
# "house" treatment is the right fit (see info.txt: not arenas, not
# generators/farms, not anything without a normal building silhouette).
#
# Usage: batch_house_folder.sh <src_dir> <canon_dir> <out_dir> [max_depth] [skip_csv]
source "$(dirname "$0")/_env.sh"
source "$(dirname "$0")/_house_recipe.sh"

SRC_DIR="${1:?usage: batch_house_folder.sh <src_dir> <canon_dir> <out_dir> [max_depth] [skip_csv]}"
CANON_DIR="${2:?}"
OUT_DIR="${3:?}"
MAX_DEPTH="${4:-20}"
IFS=',' read -ra SKIP <<< "${5:-}"
FAIL_LOG="build/batch_failures.txt"
DEBRIS_LOG="build/batch_debris.txt"
QUALITY_LOG="build/batch_quality.txt"

$PY tools/prepare_build.py
mkdir -p "$CANON_DIR" "$OUT_DIR"
: > "$FAIL_LOG"
: > "$DEBRIS_LOG"
: > "$QUALITY_LOG"

should_skip() {
  local base="$1"
  for skip in "${SKIP[@]}"; do
    [ "$base" = "$skip" ] && return 0
  done
  return 1
}

slugify() {
  echo "$1" | tr -d '[]' | tr -c 'A-Za-z0-9' '_' | tr 'A-Z' 'a-z' | sed 's/_\+/_/g; s/^_//; s/_$//'
}

# Salt derived from the slug itself, not loop position, so it survives
# adding/removing/reordering files in SRC_DIR without reshuffling every
# already-processed house's world placement.
salt_for() {
  local name="$1"
  echo $(( 900000 + $(printf '%s' "$name" | cksum | awk '{print $1}') % 90000 ))
}

process_one() {
  local schem="$1" base="$2" name="$3" salt="$4"
  local canon="$CANON_DIR/${base}.nbt"
  local dir="$OUT_DIR/${base}"

  $PY -m structura_core.convert_legacy "$schem" "$canon"
  $PY -m structura_core.largest_component "$canon" --report-only | sed "s/^/debris-check ${base}: /" | tee -a "$DEBRIS_LOG"
  $PY -m structura_core.analyze "$canon" --json | $PY -c "
import json, sys
d = json.load(sys.stdin)
for w in d['warnings']:
    print(f'{sys.argv[1]}: {w}')
" "$base" | tee -a "$QUALITY_LOG"

  house_loot "$canon" "$name"
  house_variant_terrain "$name" "$base" "$((salt + 1))" "$MAX_DEPTH"
  house_variant_sky "$name" "$base" "$((salt + 2))" "$MAX_DEPTH"
  house_variant_underwater "$name" "$base" "$((salt + 3))"
  house_variant_cave "$name" "$base" "$MAX_DEPTH"
  house_collage_and_usdz "$name" "$base" "$dir"
}

index=0
processed=0
for schem in "$SRC_DIR"/*.schematic; do
  [ -e "$schem" ] || continue
  base=$(basename "$schem" .schematic)
  if should_skip "$base"; then
    continue
  fi
  index=$((index + 1))
  name=$(slugify "$base")
  salt=$(salt_for "$name")
  if [ -f "$OUT_DIR/${base}/${base}_4in1.usdz" ] && [ -z "${BATCH_FORCE:-}" ]; then
    echo "=== [$index] $base -> already built, skip (BATCH_FORCE=1 to redo) ==="
    continue
  fi
  processed=$((processed + 1))
  if [ -n "${BATCH_LIMIT:-}" ] && [ "$processed" -gt "$BATCH_LIMIT" ]; then
    break
  fi
  echo "=== [$index] $base -> $name (salt=$salt) ==="
  if ( process_one "$schem" "$base" "$name" "$salt" ); then
    echo "OK: $base"
  else
    echo "FAILED: $base" | tee -a "$FAIL_LOG"
  fi
done

echo "done. failures:"
cat "$FAIL_LOG"
echo "possible debris (human review, not auto-removed):"
grep -v "removed=0 " "$DEBRIS_LOG"
echo "quality warnings (human review, nothing auto-cleaned):"
cat "$QUALITY_LOG"
