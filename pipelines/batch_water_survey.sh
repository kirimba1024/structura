#!/bin/bash
exec "$(dirname "$0")/batch_single_variant_folder.sh" \
  "sources/schematics-structpro/Water" \
  "canonical/schematics-structpro/Water" \
  "renders/schematics-structpro/Water" \
  house_variant_water \
  ""
