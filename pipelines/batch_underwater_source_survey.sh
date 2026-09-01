#!/bin/bash
exec "$(dirname "$0")/batch_single_variant_folder.sh" \
  "sources/schematics-structpro/Underwater" \
  "canonical/schematics-structpro/Underwater" \
  "renders/schematics-structpro/Underwater" \
  house_variant_seabed \
  ""
