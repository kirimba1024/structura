#!/bin/bash
# Shared scaffolding for a batch/*.sh runner: walk every .schematic in a
# source folder, skip already-built and explicitly-excluded ones, derive a
# stable per-house salt, log failures/debris/quality. The actual per-asset
# recipe (which _house_recipe.sh functions to call, in what order) is the
# caller's process_fn -- this file only owns the loop, not what happens
# inside it.

should_skip() {
  local base="$1"
  [ "${#SKIP[@]}" -eq 0 ] && return 1
  for skip in "${SKIP[@]}"; do
    [ "$base" = "$skip" ] && return 0
  done
  return 1
}

slugify() {
  echo "$1" | tr -d '[]' | tr -c 'A-Za-z0-9' '_' | tr 'A-Z' 'a-z' | sed 's/_\+/_/g; s/^_//; s/_$//'
}

# Salt derived from the slug itself, not loop position, so it survives
# adding/removing/reordering files in SRC_DIR without reshuffling every
# already-processed asset's worldgen salt. 900,000,000-wide bucket space
# (not the original 90,000 -- found via architecture review to be a real
# collision risk at archive scale: same salt+spacing+separation means two
# structure_sets pick the exact same candidate chunk, spawning stacked at
# the same location every time. Base offset keeps this range clear of the
# small hand-picked salts (~918274-918290) the two original per-house
# scripts still use.
salt_for() {
  local name="$1"
  echo $(( 10000000 + $(printf '%s' "$name" | cksum | awk '{print $1}') % 900000000 ))
}

batch_convert_and_check() {
  local schem="$1" base="$2" canon="$3"
  $PY -m structura_core.convert_legacy "$schem" "$canon"

  local tiny_out
  tiny_out=$($PY -m structura_core.largest_component "$canon" "$canon" --mode tiny --max-size 6)
  echo "tiny-cleanup ${base}: ${tiny_out}" | tee -a "$DEBRIS_LOG"
  if [[ "$tiny_out" != "mode=tiny removed=0"* ]]; then
    local notes_md="${canon/canonical\//notes/}"
    notes_md="${notes_md%.nbt}.md"
    if ! grep -qF -- "${tiny_out#mode=tiny }" "$notes_md" 2>/dev/null; then
      mkdir -p "$(dirname "$notes_md")"
      if [ ! -f "$notes_md" ]; then
        echo "Source: $schem" >> "$notes_md"
      fi
      {
        echo ""
        echo "## Auto-cleanup ($(date +%Y-%m-%d), batch, not human-reviewed)"
        echo "${tiny_out#mode=tiny }"
        echo "Each fragment was <=6 blocks and disconnected from the main structure"
        echo "(largest_component.py --mode tiny). Confidently noise by size, but"
        echo "nobody has looked -- flag here if this turns out to have removed"
        echo "something intentional."
      } >> "$notes_md"
    fi
  fi

  $PY -m structura_core.largest_component "$canon" --report-only | sed "s/^/debris-check ${base}: /" | tee -a "$DEBRIS_LOG"

  local report_json
  report_json=$($PY -m structura_core.analyze "$canon" --json)
  echo "$report_json" | $PY -c "
import json, sys
d = json.load(sys.stdin)
for w in d['warnings']:
    print(f'{sys.argv[1]}: {w}')
" "$base" | tee -a "$QUALITY_LOG"
  echo "$report_json" | $PY -c "
import json, sys
d = json.load(sys.stdin)
d['base'] = sys.argv[1]
print(json.dumps(d))
" "$base" >> build/structures_index.ndjson
}

# args: src_dir canon_dir out_dir skip_csv done_marker_suffix process_fn
batch_run() {
  local SRC_DIR="$1" CANON_DIR="$2" OUT_DIR="$3" skip_csv="$4" done_suffix="$5" process_fn="$6"
  IFS=',' read -ra SKIP <<< "$skip_csv"
  local tag
  tag=$(echo "$SRC_DIR" | tr -c 'A-Za-z0-9' '_' | tr 'A-Z' 'a-z' | sed 's/_\+/_/g; s/^_//; s/_$//')
  FAIL_LOG="build/batch_${tag}_failures.txt"
  DEBRIS_LOG="build/batch_${tag}_debris.txt"
  QUALITY_LOG="build/batch_${tag}_quality.txt"
  $PY tools/prepare_build.py
  mkdir -p "$CANON_DIR" "$OUT_DIR"
  : > "$FAIL_LOG"
  : > "$DEBRIS_LOG"
  : > "$QUALITY_LOG"

  local index=0 processed=0
  for schem in "$SRC_DIR"/*.schematic; do
    [ -e "$schem" ] || continue
    local base name salt
    base=$(basename "$schem" .schematic)
    should_skip "$base" && continue
    index=$((index + 1))
    name=$(slugify "$base")
    salt=$(salt_for "$name")
    if [ -f "$OUT_DIR/${base}/${base}${done_suffix}" ] && [ -z "${BATCH_FORCE:-}" ]; then
      echo "=== [$index] $base -> already built, skip (BATCH_FORCE=1 to redo) ==="
      continue
    fi
    processed=$((processed + 1))
    if [ -n "${BATCH_LIMIT:-}" ] && [ "$processed" -gt "$BATCH_LIMIT" ]; then
      break
    fi
    echo "=== [$index] $base -> $name (salt=$salt) ==="
    if ( "$process_fn" "$schem" "$base" "$name" "$salt" "$CANON_DIR" "$OUT_DIR" ); then
      echo "OK: $base"
    else
      echo "FAILED: $base" | tee -a "$FAIL_LOG"
    fi
  done

  echo "done. failures:"
  cat "$FAIL_LOG"
  echo "possible debris (human review, not auto-removed):"
  grep -v "removed=0 " "$DEBRIS_LOG"
  echo "quality warnings (human review, nothing auto-cleaned):"
  cat "$QUALITY_LOG"
}
