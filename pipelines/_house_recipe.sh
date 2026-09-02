#!/bin/bash
# One shared recipe for turning a canonical house NBT into every environment
# variant: loot, envelope, (pod, for the buried family), worldgen deploy,
# 2D projections + USDZ. Sourced by per-house pipeline scripts and by every
# batch_*.sh so this logic exists in exactly one place instead of one
# hand-copied version per house or per source folder.
#
# Two variant families:
#   - Buried (terrain/sky/underwater/cave): envelope + terrain_pod grows a
#     synthetic ground/dome skin around a piece that started with no
#     footing of its own.
#   - Flush (water/seabed/underground): envelope only, no pod -- the piece
#     already has its own island/hull/dome/cave-appropriate shape, it just
#     gets anchored at the right heightmap.
#
# Every variant function takes name (structure id, e.g. half_timbered_house)
# and display (bracketed render label, e.g. "[Otium]HalfTimberedHouse")
# plus whatever salt/max-depth/start-height that variant needs -- the only
# knobs that differ per house or per asset today. Cave never calls
# house_deploy: it's built and rendered for comparison but not deployed to
# house_pool/worldgen (see info.txt).

# ---- shared primitives ----------------------------------------------

house_loot() {
  local src="$1" name="$2"
  $PY -m structura_core.chest_loot "$src" "build/debug/${name}_chests.nbt"
  $PY -m structura_core.default_loot "build/debug/${name}_chests.nbt" "build/debug/${name}_loot.nbt"
}

house_deploy() {
  local variant="$1" salt="$2" start_height="$3" heightmap="$4" biomes="$5"
  $PY -m structura_core.biome_tags
  $PY -m structura_core.processor_list structura:aged_stone
  $PY -m structura_core.house_pool "structura:${variant}" "structura:${variant}_pool" --processors structura:aged_stone
  $PY -m structura_core.worldgen "structura:${variant}_structure" "structura:${variant}_pool" \
    --spacing 34 --separation 8 --salt "$salt" --start-height "$start_height" \
    --heightmap "$heightmap" --biomes "$biomes"
}

# 2D projections only -- deliberate. tools/hero_multi.py (PyVista 3D
# screenshot) still exists and works standalone, but the pipeline stopped
# calling it: USDZ already covers 3D, and a hero PNG per variant plus the
# collage recombining them was most of build/'s and renders/'s bulk for a
# view USDZ makes redundant.
house_render() {
  local final_nbt="$1" label="$2" envelope_masks="$3" pod_masks="$4"
  $PY -m structura_render.projections "$final_nbt" "build/renders/${label}_projections.png" \
    --envelope-masks "$envelope_masks" --pod-masks "$pod_masks"
}

# cp + deploy + projections for a variant with no pod -- the envelope
# step's own output is already the final NBT. Shared tail of every "flush"
# variant below; only the envelope call and heightmap/biomes differ between
# them.
house_deploy_and_render_flush() {
  local variant="$1" display="$2" salt="$3" start_height="$4" heightmap="$5" biomes="$6"
  cp "build/debug/${variant}_final.nbt" "build/data/structura/structure/${variant}.nbt"
  house_deploy "$variant" "$salt" "$start_height" "$heightmap" "$biomes"
  $PY -m structura_render.projections "build/debug/${variant}_final.nbt" \
    "build/renders/${display}_projections.png" --envelope-masks "build/debug/${variant}_envelope.npz"
}

# ---- buried family: envelope + terrain_pod --------------------------

house_variant_terrain() {
  local name="$1" display="$2" salt="$3" max_depth="$4"
  local variant="$name"
  $PY -m structura_core.envelope "build/debug/${name}_loot.nbt" "build/debug/${variant}_enveloped.nbt" \
    --aura-radius 0 --cavern-aura-radius 0 --masks "build/debug/${variant}_envelope.npz"
  local pod_out pod_depth start_height
  pod_out=$($PY -m structura_core.terrain_pod "build/debug/${variant}_enveloped.nbt" "build/debug/${variant}_final.nbt" \
    --envelope-masks "build/debug/${variant}_envelope.npz" --masks "build/debug/${variant}_pod.npz" \
    --top-radius 2 --bulge 4 --max-depth "$max_depth" --curve-amount 11 --curve-angle 25 \
    --curve-twist 65 --rounding 4.0 --roundness 0.2 --smoothing 2.2 \
    --geoid-amount 10 --geoid-cell 10 --pit-count 5 --pit-min-radius 2 --pit-max-radius 4 \
    --wrap-radius 5.0 --wrap-smoothing 2.0)
  echo "$pod_out"
  pod_depth=$(echo "$pod_out" | grep -oE 'depth=[0-9]+' | grep -oE '[0-9]+')
  start_height=$(( -(pod_depth - 1) ))
  echo "pod depth=${pod_depth} -> start-height=${start_height} (pod's own top layer = ground level)"
  cp "build/debug/${variant}_final.nbt" "build/data/structura/structure/${variant}.nbt"
  house_deploy "$variant" "$salt" "$start_height" WORLD_SURFACE_WG "#structura:surface_land"
  house_render "build/debug/${variant}_final.nbt" \
    "$display" "build/debug/${variant}_envelope.npz" "build/debug/${variant}_pod.npz"
}

house_variant_sky() {
  local name="$1" display="$2" salt="$3" max_depth="$4"
  local variant="${name}_sky"
  $PY -m structura_core.envelope "build/debug/${name}_loot.nbt" "build/debug/${variant}_enveloped.nbt" \
    --aura-radius 0 --cavern-aura-radius 0 --masks "build/debug/${variant}_envelope.npz"
  $PY -m structura_core.terrain_pod "build/debug/${variant}_enveloped.nbt" "build/debug/${variant}_final.nbt" \
    --envelope-masks "build/debug/${variant}_envelope.npz" --masks "build/debug/${variant}_pod.npz" \
    --top-radius 2 --bulge 4 --max-depth "$max_depth" --curve-amount 11 --curve-angle 25 \
    --curve-twist 65 --rounding 4.0 --roundness 0.2 --vine-density 0.12 --vine-length 4 \
    --smoothing 2.2 --geoid-amount 10 --geoid-cell 10 --pit-count 5 --pit-min-radius 2 --pit-max-radius 4 \
    --wrap-radius 5.0 --wrap-smoothing 2.0
  cp "build/debug/${variant}_final.nbt" "build/data/structura/structure/${variant}.nbt"
  house_deploy "$variant" "$salt" 170 none "#structura:sky_anywhere"
  house_render "build/debug/${variant}_final.nbt" \
    "${display}_sky" "build/debug/${variant}_envelope.npz" "build/debug/${variant}_pod.npz"
}

house_variant_underwater() {
  local name="$1" display="$2" salt="$3"
  local variant="${name}_underwater"
  $PY -m structura_core.envelope "build/debug/${name}_loot.nbt" "build/debug/${variant}_enveloped.nbt" \
    --aura-radius 0 --cavern-aura-radius 0 --glass-dome --glass-layers 1 --masks "build/debug/${variant}_envelope.npz"
  $PY -m structura_core.terrain_pod "build/debug/${variant}_enveloped.nbt" "build/debug/${variant}_pre_port.nbt" \
    --envelope-masks "build/debug/${variant}_envelope.npz" --masks "build/debug/${variant}_pad.npz" \
    --top-radius 0 --bulge 0 --max-depth 10 --rounding 1.5 --roundness 0.1 --no-hidden-top
  $PY -m structura_core.dome_doors "build/debug/${variant}_pre_port.nbt" "build/debug/${variant}_final.nbt" \
    --pod-masks "build/debug/${variant}_pad.npz"
  cp "build/debug/${variant}_final.nbt" "build/data/structura/structure/${variant}.nbt"
  house_deploy "$variant" "$salt" -3 OCEAN_FLOOR_WG "#structura:ocean"
  house_render "build/debug/${variant}_final.nbt" \
    "${display}_underwater" "build/debug/${variant}_envelope.npz" "build/debug/${variant}_pad.npz"
}

house_variant_cave() {
  local name="$1" display="$2" max_depth="$3"
  local variant="${name}_cave"
  $PY -m structura_core.envelope "build/debug/${name}_loot.nbt" "build/debug/${variant}_enveloped.nbt" \
    --aura-radius 1.0 --masks "build/debug/${variant}_envelope.npz"
  $PY -m structura_core.terrain_pod "build/debug/${variant}_enveloped.nbt" "build/debug/${variant}_final.nbt" \
    --envelope-masks "build/debug/${variant}_envelope.npz" --masks "build/debug/${variant}_pod.npz" \
    --top-radius 2 --bulge 4 --max-depth "$max_depth" --soil-depth 0 --curve-amount 11 --curve-angle 25 \
    --curve-twist 65 --rounding 4.0 --roundness 0.2 --smoothing 2.2 \
    --geoid-amount 10 --geoid-cell 10 --pit-count 5 --pit-min-radius 2 --pit-max-radius 4 \
    --wrap-radius 5.0 --wrap-smoothing 2.0 \
    --grass minecraft:mossy_cobblestone
  cp "build/debug/${variant}_final.nbt" "build/data/structura/structure/${variant}.nbt"
  house_render "build/debug/${variant}_final.nbt" \
    "${display}_cave" "build/debug/${variant}_envelope.npz" "build/debug/${variant}_pod.npz"
}

# ---- flush family: envelope only, no pod -----------------------------

house_variant_ground() {
  local name="$1" display="$2" salt="$3"
  local variant="$name"
  $PY -m structura_core.envelope "build/debug/${name}_loot.nbt" "build/debug/${variant}_final.nbt" \
    --aura-radius 0 --cavern-aura-radius 0 --masks "build/debug/${variant}_envelope.npz"
  house_deploy_and_render_flush "$variant" "$display" "$salt" 0 WORLD_SURFACE_WG "#structura:surface_land"
}

house_variant_water() {
  local name="$1" display="$2" salt="$3"
  local variant="$name"
  $PY -m structura_core.envelope "build/debug/${name}_loot.nbt" "build/debug/${variant}_final.nbt" \
    --aura-radius 0 --cavern-aura-radius 0 --masks "build/debug/${variant}_envelope.npz"
  house_deploy_and_render_flush "$variant" "$display" "$salt" 0 WORLD_SURFACE_WG "#structura:ocean"
}

house_variant_seabed() {
  local name="$1" display="$2" salt="$3"
  local variant="$name"
  $PY -m structura_core.envelope "build/debug/${name}_loot.nbt" "build/debug/${variant}_final.nbt" \
    --aura-radius 0 --cavern-aura-radius 0 --masks "build/debug/${variant}_envelope.npz"
  house_deploy_and_render_flush "$variant" "$display" "$salt" 0 OCEAN_FLOOR_WG "#structura:ocean"
}

house_variant_underground() {
  local name="$1" display="$2" salt="$3" start_height="${4:--20}"
  local variant="$name"
  $PY -m structura_core.envelope "build/debug/${name}_loot.nbt" "build/debug/${variant}_final.nbt" \
    --aura-radius 1.0 --masks "build/debug/${variant}_envelope.npz"
  house_deploy_and_render_flush "$variant" "$display" "$salt" "$start_height" none "#structura:surface_land"
}

# WORLD_SURFACE_WG is known to behave badly in the Nether (no reliable
# "ground" under an open cave/lava column, can resolve to the underside
# of the bedrock ceiling) -- fixed absolute height instead, same
# heightmap=none approach as sky/underground. start_height=64 is a first
# guess at typical open-air Nether elevation, unverified live, same as
# underground's -20.
house_variant_nether() {
  local name="$1" display="$2" salt="$3" start_height="${4:-64}"
  local variant="$name"
  $PY -m structura_core.envelope "build/debug/${name}_loot.nbt" "build/debug/${variant}_final.nbt" \
    --aura-radius 0 --cavern-aura-radius 0 --masks "build/debug/${variant}_envelope.npz"
  house_deploy_and_render_flush "$variant" "$display" "$salt" "$start_height" none "#structura:nether"
}

# ---- finish: land everything for this structure in one renders/ dir --
#
# dir is the structure's own finished folder (renders/<source path>/<base>,
# no extension -- also the resume marker batch_run checks for) -- no more
# pngs/ vs usdz/ split. Holds the 2D projections (one per variant, already
# built by house_render/house_deploy_and_render_flush into build/renders/,
# plus Original here) and the one final USDZ; every raw per-variant USDZ
# that goes into the combined one is scratch, stays in build/debug/.
#
# Projections inside dir drop the ${display} prefix (a bracketed-author
# name repeated on every one of 5 files was most of the annoyance -- the
# folder already says which structure this is) and are just
# <variant>_projections.png. The one final USDZ keeps ${display}.usdz --
# it's a single file, no repetition to cut, and its name is also the
# literal path batch_run's resume marker checks for.
#
# Original is the loot-filled canonical structure with no envelope/pod
# treatment at all -- not an environment variant, just the cleaned building
# as authored. house_loot already built it (build/debug/${name}_loot.nbt);
# every recipe gets it added as a USDZ variant, listed first so
# usdz_variants.package() picks it as the default (variants[0] wins unless
# --default overrides) -- opening the USDZ shows the real building before
# any generated ground/dome. It never goes through house_deploy, so it
# never reaches worldgen/house_pool -- viewing only.

# A showcase piece (see is_showcase in batch_house_folder.sh): no
# environment variant makes sense for it, Original is the only thing to
# show. No usdz_variants wrapper needed -- there's nothing to switch
# between -- and no house_deploy, so it's viewing-only same as every
# Original.
house_finish_showcase() {
  local name="$1" display="$2" dir="$3"
  mkdir -p "$dir"
  $PY -m structura_render.projections "build/debug/${name}_loot.nbt" \
    "$dir/original_projections.png"
  $PY -m structura_render.usdz "build/debug/${name}_loot.nbt" "$dir/${display}.usdz"
}

house_finish_single() {
  local name="$1" display="$2" dir="$3" label="${4:-Variant}"
  local slug
  slug=$(echo "$label" | tr 'A-Z' 'a-z')
  mkdir -p "$dir"
  $PY -m structura_render.projections "build/debug/${name}_loot.nbt" \
    "$dir/original_projections.png"
  cp "build/renders/${display}_projections.png" "$dir/${slug}_projections.png"
  $PY -m structura_render.usdz "build/debug/${name}_loot.nbt" "build/debug/${display}_original.usdz"
  $PY -m structura_render.usdz "build/data/structura/structure/${name}.nbt" "build/debug/${display}_variant.usdz"
  $PY -m structura_render.usdz_variants "$dir/${display}.usdz" \
    Original="build/debug/${display}_original.usdz" \
    "${label}=build/debug/${display}_variant.usdz"
}

house_finish() {
  local name="$1" display="$2" dir="$3"
  mkdir -p "$dir"
  $PY -m structura_render.projections "build/debug/${name}_loot.nbt" \
    "$dir/original_projections.png"
  cp "build/renders/${display}_projections.png" "$dir/terrain_projections.png"
  cp "build/renders/${display}_sky_projections.png" "$dir/sky_projections.png"
  cp "build/renders/${display}_underwater_projections.png" "$dir/underwater_projections.png"
  cp "build/renders/${display}_cave_projections.png" "$dir/cave_projections.png"
  $PY -m structura_render.usdz "build/debug/${name}_loot.nbt" "build/debug/${display}_original.usdz"
  $PY -m structura_render.usdz "build/data/structura/structure/${name}.nbt" "build/debug/${display}.usdz"
  $PY -m structura_render.usdz "build/data/structura/structure/${name}_sky.nbt" "build/debug/${display}_sky.usdz"
  $PY -m structura_render.usdz "build/data/structura/structure/${name}_underwater.nbt" "build/debug/${display}_underwater.usdz"
  $PY -m structura_render.usdz "build/data/structura/structure/${name}_cave.nbt" "build/debug/${display}_cave.usdz"
  $PY -m structura_render.usdz_variants "$dir/${display}.usdz" \
    Original="build/debug/${display}_original.usdz" \
    Surface="build/debug/${display}.usdz" Sky="build/debug/${display}_sky.usdz" \
    Underwater="build/debug/${display}_underwater.usdz" Cave="build/debug/${display}_cave.usdz"
}

# ---- top-level orchestrator --------------------------------------------

house_build_all() {
  local name="$1" src="$2" display="$3" dir="$4"
  local salt_terrain="$5" salt_sky="$6" salt_underwater="$7" max_depth="$8"
  $PY tools/prepare_build.py
  house_loot "$src" "$name"
  house_variant_terrain "$name" "$display" "$salt_terrain" "$max_depth"
  house_variant_sky "$name" "$display" "$salt_sky" "$max_depth"
  house_variant_underwater "$name" "$display" "$salt_underwater"
  house_variant_cave "$name" "$display" "$max_depth"
  house_finish "$name" "$display" "$dir"
}
