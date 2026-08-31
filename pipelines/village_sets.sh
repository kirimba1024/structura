#!/bin/bash
source "$(dirname "$0")/_env.sh"

$PY -m structura_core.village_set structura:village_ground \
  structura:davegr_house_structure:1 structura:half_timbered_house_structure:1 \
  --spacing 40 --separation 16 --salt 918290

$PY -m structura_core.village_set structura:village_underwater \
  structura:davegr_house_underwater_village_structure:1 structura:half_timbered_house_underwater_village_structure:1 \
  --spacing 40 --separation 16 --salt 918291

$PY -m structura_core.village_set structura:village_sky \
  structura:davegr_house_sky_structure:1 structura:half_timbered_house_sky_structure:1 \
  --spacing 36 --separation 14 --salt 918292
