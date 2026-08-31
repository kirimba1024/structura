#!/bin/bash
source "$(dirname "$0")/_env.sh"

SRC_DIR="sources/schematics-structpro/Village/MedivalTown/Stone"
CANON_DIR="canonical/schematics-structpro/Village/MedivalTown/Stone"
OUT_DIR="renders/schematics-structpro/Village/MedivalTown/Stone"
FAIL_LOG="build/batch_stone_survey_failures.txt"
DEBRIS_LOG="build/batch_stone_survey_debris.txt"
SKIP=("[Otium]HalfTimberedHouse" "[DaveGR]FantasyMedieval")

$PY tools/prepare_build.py
$PY -m structura_core.biome_tags
$PY -m structura_core.processor_list structura:aged_stone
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
  $PY -m structura_core.chest_loot "$canon" "build/debug/${name}_chests.nbt"
  $PY -m structura_core.default_loot "build/debug/${name}_chests.nbt" "build/debug/${name}_loot.nbt"

  $PY -m structura_core.envelope "build/debug/${name}_loot.nbt" "build/debug/${name}_enveloped.nbt" \
    --aura-radius 0 --cavern-aura-radius 0 --masks "build/debug/${name}_envelope.npz"
  POD_OUT=$($PY -m structura_core.terrain_pod "build/debug/${name}_enveloped.nbt" "build/debug/${name}_final.nbt" \
    --envelope-masks "build/debug/${name}_envelope.npz" --masks "build/debug/${name}_pod.npz" \
    --top-radius 2 --bulge 4 --max-depth 20 --curve-amount 11 --curve-angle 25 \
    --curve-twist 65 --rounding 4.0 --roundness 0.2 --smoothing 2.2 \
    --geoid-amount 10 --geoid-cell 10 --pit-count 5 --pit-min-radius 2 --pit-max-radius 4)
  POD_DEPTH=$(echo "$POD_OUT" | grep -oE 'depth=[0-9]+' | grep -oE '[0-9]+')
  mkdir -p "build/data/structura/structure"
  cp "build/debug/${name}_final.nbt" "build/data/structura/structure/${name}.nbt"
  $PY -m structura_core.house_pool "structura:${name}" "structura:${name}_pool" --processors structura:aged_stone
  $PY -m structura_core.worldgen "structura:${name}_structure" "structura:${name}_pool" \
    --spacing 34 --separation 8 --salt "$((salt + 1))" --start-height "$(( -(POD_DEPTH - 1) ))" \
    --biomes "#structura:surface_land"
  $PY -m structura_render.projections "build/debug/${name}_final.nbt" \
    "build/renders/${base}_projections.png" \
    --envelope-masks "build/debug/${name}_envelope.npz" --pod-masks "build/debug/${name}_pod.npz"
  $PY tools/hero_multi.py "build/data/structura/structure/${name}.nbt" \
    "build/renders/${base}_hero.png" --allow-skip

  local sky="${name}_sky"
  $PY -m structura_core.envelope "build/debug/${name}_loot.nbt" "build/debug/${sky}_enveloped.nbt" \
    --aura-radius 0 --cavern-aura-radius 0 --masks "build/debug/${sky}_envelope.npz"
  $PY -m structura_core.terrain_pod "build/debug/${sky}_enveloped.nbt" "build/debug/${sky}_final.nbt" \
    --envelope-masks "build/debug/${sky}_envelope.npz" --masks "build/debug/${sky}_pod.npz" \
    --top-radius 2 --bulge 4 --max-depth 20 --curve-amount 11 --curve-angle 25 \
    --curve-twist 65 --rounding 4.0 --roundness 0.2 --vine-density 0.12 --vine-length 4 \
    --smoothing 2.2 --geoid-amount 10 --geoid-cell 10 --pit-count 5 --pit-min-radius 2 --pit-max-radius 4
  cp "build/debug/${sky}_final.nbt" "build/data/structura/structure/${sky}.nbt"
  $PY -m structura_core.house_pool "structura:${sky}" "structura:${sky}_pool" --processors structura:aged_stone
  $PY -m structura_core.worldgen "structura:${sky}_structure" "structura:${sky}_pool" \
    --spacing 34 --separation 8 --salt "$((salt + 2))" --start-height 170 --heightmap none \
    --biomes "#structura:sky_anywhere"
  $PY -m structura_render.projections "build/debug/${sky}_final.nbt" \
    "build/renders/${base}_sky_projections.png" \
    --envelope-masks "build/debug/${sky}_envelope.npz" --pod-masks "build/debug/${sky}_pod.npz"
  $PY tools/hero_multi.py "build/data/structura/structure/${sky}.nbt" \
    "build/renders/${base}_sky_hero.png" --allow-skip

  local uw="${name}_underwater"
  $PY -m structura_core.envelope "build/debug/${name}_loot.nbt" "build/debug/${uw}_enveloped.nbt" \
    --aura-radius 0 --cavern-aura-radius 0 --glass-dome --glass-layers 1 --masks "build/debug/${uw}_envelope.npz"
  $PY -m structura_core.terrain_pod "build/debug/${uw}_enveloped.nbt" "build/debug/${uw}_pre_port.nbt" \
    --envelope-masks "build/debug/${uw}_envelope.npz" --masks "build/debug/${uw}_pad.npz" \
    --top-radius 0 --bulge 0 --max-depth 10 --rounding 1.5 --roundness 0.1 --no-hidden-top
  $PY -m structura_core.dome_doors "build/debug/${uw}_pre_port.nbt" "build/debug/${uw}_final.nbt" \
    --pod-masks "build/debug/${uw}_pad.npz"
  cp "build/debug/${uw}_final.nbt" "build/data/structura/structure/${uw}.nbt"
  $PY -m structura_core.house_pool "structura:${uw}" "structura:${uw}_pool" --processors structura:aged_stone
  $PY -m structura_core.worldgen "structura:${uw}_structure" "structura:${uw}_pool" \
    --spacing 34 --separation 8 --salt "$((salt + 3))" --start-height -3 --heightmap OCEAN_FLOOR_WG \
    --biomes "#structura:ocean"
  $PY -m structura_render.projections "build/debug/${uw}_final.nbt" \
    "build/renders/${base}_underwater_projections.png" \
    --envelope-masks "build/debug/${uw}_envelope.npz" --pod-masks "build/debug/${uw}_pad.npz"
  $PY tools/hero_multi.py "build/data/structura/structure/${uw}.nbt" \
    "build/renders/${base}_underwater_hero.png" --allow-skip

  local cave="${name}_cave"
  $PY -m structura_core.envelope "build/debug/${name}_loot.nbt" "build/debug/${cave}_enveloped.nbt" \
    --aura-radius 1.0 --masks "build/debug/${cave}_envelope.npz"
  $PY -m structura_core.terrain_pod "build/debug/${cave}_enveloped.nbt" "build/debug/${cave}_final.nbt" \
    --envelope-masks "build/debug/${cave}_envelope.npz" --masks "build/debug/${cave}_pod.npz" \
    --top-radius 2 --bulge 4 --max-depth 20 --soil-depth 0 --curve-amount 11 --curve-angle 25 \
    --curve-twist 65 --rounding 4.0 --roundness 0.2 --smoothing 2.2 \
    --geoid-amount 10 --geoid-cell 10 --pit-count 5 --pit-min-radius 2 --pit-max-radius 4 \
    --grass minecraft:mossy_cobblestone
  cp "build/debug/${cave}_final.nbt" "build/data/structura/structure/${cave}.nbt"
  $PY -m structura_render.projections "build/debug/${cave}_final.nbt" \
    "build/renders/${base}_cave_projections.png" \
    --envelope-masks "build/debug/${cave}_envelope.npz" --pod-masks "build/debug/${cave}_pod.npz"
  $PY tools/hero_multi.py "build/data/structura/structure/${cave}.nbt" \
    "build/renders/${base}_cave_hero.png" --allow-skip

  mkdir -p "$dir"
  $PY tools/build_variant_collage.py "build/renders/${base}" "$dir/${base}_collage.png"
  $PY -m structura_render.usdz "build/data/structura/structure/${name}.nbt" "$dir/${base}.usdz"
  $PY -m structura_render.usdz "build/data/structura/structure/${sky}.nbt" "$dir/${base}_sky.usdz"
  $PY -m structura_render.usdz "build/data/structura/structure/${uw}.nbt" "$dir/${base}_underwater.usdz"
  $PY -m structura_render.usdz "build/data/structura/structure/${cave}.nbt" "$dir/${base}_cave.usdz"
}

index=0
for schem in "$SRC_DIR"/*.schematic; do
  base=$(basename "$schem" .schematic)
  if should_skip "$base"; then
    continue
  fi
  index=$((index + 1))
  if [ -n "${BATCH_LIMIT:-}" ] && [ "$index" -gt "$BATCH_LIMIT" ]; then
    break
  fi
  name=$(slugify "$base")
  salt=$((920000 + index * 10))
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
