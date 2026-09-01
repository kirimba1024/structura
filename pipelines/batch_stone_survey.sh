#!/bin/bash
source "$(dirname "$0")/_env.sh"
source "$(dirname "$0")/_house_recipe.sh"

SRC_DIR="sources/schematics-structpro/Village/MedivalTown/Stone"
CANON_DIR="canonical/schematics-structpro/Village/MedivalTown/Stone"
OUT_DIR="renders/schematics-structpro/Village/MedivalTown/Stone"
FAIL_LOG="build/batch_stone_survey_failures.txt"
DEBRIS_LOG="build/batch_stone_survey_debris.txt"
MAX_DEPTH=20
SKIP=("[Otium]HalfTimberedHouse" "[DaveGR]FantasyMedieval")

$PY tools/prepare_build.py
mkdir -p "$CANON_DIR" "$OUT_DIR"
: > "$FAIL_LOG"
: > "$DEBRIS_LOG"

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

process_one() {
  local schem="$1" base="$2" name="$3" salt="$4"
  local canon="$CANON_DIR/${base}.nbt"
  local dir="$OUT_DIR/${base}"

  $PY -m structura_core.convert_legacy "$schem" "$canon"
  $PY -m structura_core.largest_component "$canon" --report-only | sed "s/^/debris-check ${base}: /" | tee -a "$DEBRIS_LOG"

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
  base=$(basename "$schem" .schematic)
  if should_skip "$base"; then
    continue
  fi
  index=$((index + 1))
  name=$(slugify "$base")
  salt=$((920000 + index * 10))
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
