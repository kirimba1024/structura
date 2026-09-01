#!/bin/bash
exec "$(dirname "$0")/batch_house_folder.sh" \
  "sources/schematics-structpro/Common/Castle/Normal" \
  "canonical/schematics-structpro/Common/Castle/Normal" \
  "renders/schematics-structpro/Common/Castle/Normal" \
  20 \
  ""
