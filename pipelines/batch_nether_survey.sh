#!/bin/bash
# Common/Nether: mixed bag confirmed by directory listing -- livable bases,
# decorative statues/props (kept, per user 2026-09-01), and Nether Fortress
# replicas (skipped, per user 2026-09-01 -- vanilla already generates real
# ones, one replica is even named "unfinished"). Nether biome/height are
# first-pass guesses, unverified live -- see house_variant_nether.
exec "$(dirname "$0")/batch_single_variant_folder.sh" \
  "sources/schematics-structpro/Common/Nether" \
  "canonical/schematics-structpro/Common/Nether" \
  "renders/schematics-structpro/Common/Nether" \
  house_variant_nether \
  "[Bibi]NetherFortress,[Eposnix]NetherFortress,[Gayman]BetterNetherfortressunfinished,[MegaConcombre]NetherFortress2.0,[Smally2189]Netherfortress"
