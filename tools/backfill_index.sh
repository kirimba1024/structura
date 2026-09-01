#!/bin/bash
source "$(dirname "$0")/../pipelines/_env.sh"
INDEX="build/structures_index.ndjson"
touch "$INDEX"
for f in $(find canonical -iname '*.nbt'); do
  base=$(basename "$f" .nbt)
  grep -qF "\"base\": \"${base}\"" "$INDEX" && continue
  $PY -m structura_core.analyze "$f" --json 2>/dev/null | $PY -c "
import json, sys
d = json.load(sys.stdin)
d['base'] = sys.argv[1]
print(json.dumps(d))
" "$base" >> "$INDEX"
  echo "done: $base"
done
