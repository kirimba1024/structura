#!/bin/bash
exec "$(dirname "$0")/batch_single_variant_folder.sh" \
  "sources/schematics-structpro/Common/Generator" \
  "canonical/schematics-structpro/Common/Generator" \
  "renders/schematics-structpro/Common/Generator" \
  house_variant_ground \
  ""
