#!/bin/bash
source "$(dirname "$0")/_env.sh"
$PY tools/prepare_build.py --clean

bash pipelines/davegr_house_all.sh
bash pipelines/half_timbered_house_all.sh
bash pipelines/village_sets.sh

if [ -n "${1:-}" ]; then
  DP="$HOME/Library/Application Support/minecraft/saves/$1/datapacks/structura-dev"
  mkdir -p "$DP/data"
  rsync -a --delete build/data/ "$DP/data/"
  cp build/pack.mcmeta "$DP/pack.mcmeta"
  echo "deployed clean pack -> $1"
fi
