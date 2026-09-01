#!/bin/bash
exec "$(dirname "$0")/batch_single_variant_folder.sh" \
  "sources/schematics-structpro/Underground" \
  "canonical/schematics-structpro/Underground" \
  "renders/schematics-structpro/Underground" \
  house_variant_underground \
  "" \
  "${UNDERGROUND_START_HEIGHT:--20}"
