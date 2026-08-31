#!/bin/bash
source "$(dirname "$0")/_env.sh"

$PY -m structura_core.route_house_link build/data/structura/worldgen/template_pool/routes/underwater.json \
  structura:davegr_house_underwater:1 structura:half_timbered_house_underwater:1

$PY -m structura_core.route_house_link build/data/structura/worldgen/template_pool/routes/sky.json \
  structura:davegr_house_sky:1 structura:half_timbered_house_sky:1

$PY -m structura_core.route_house_link build/data/structura/worldgen/template_pool/routes/cave.json \
  structura:davegr_house_cave:1 structura:half_timbered_house_cave:1

$PY -m structura_core.village_set structura:village_cave \
  structura:davegr_house_cave_structure:1 structura:half_timbered_house_cave_structure:1 \
  --spacing 40 --separation 16 --salt 918297

$PY -m structura_core.village_set structura:village_ground \
  structura:davegr_house_structure:1 structura:half_timbered_house_structure:1 \
  --spacing 40 --separation 16 --salt 918290

$PY -m structura_core.village_set structura:village_underwater \
  structura:davegr_house_underwater_structure:1 structura:half_timbered_house_underwater_structure:1 \
  --spacing 40 --separation 16 --salt 918291

$PY -m structura_core.village_set structura:village_sky \
  structura:davegr_house_sky_structure:1 structura:half_timbered_house_sky_structure:1 \
  --spacing 36 --separation 14 --salt 918292
