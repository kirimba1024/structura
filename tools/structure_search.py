#!/usr/bin/env python3
"""Query build/structures_index.ndjson -- the "fleet" ledger every batch
run appends one analyze.py report to. Standard feature-vector + nearest-
neighbor approach (z-score standardize, then L2 distance) for exactly the
job voxel-model similarity search always uses it for. Answers in one
command what would otherwise mean opening N renders side by side:
"what else looks like this one", "what's the outlier in this batch",
"what's the typical range for this metric across everything analyzed
so far"."""
import argparse
import json
import math
from pathlib import Path

FEATURES = (
    "density", "debris_fraction", "floating_fraction", "palette_entropy_bits",
    "compression_ratio", "mirror_symmetry_x", "mirror_symmetry_z",
    "natural_terrain_fraction", "room_count", "footprint_elongation",
    "floor_count", "door_count", "light_source_count", "light_coverage",
)
MATERIAL_FEATURES = ("wood", "stone", "glass", "metal", "nature", "functional", "other")


def load_rows(path):
    rows = []
    with open(path) as f:
        for line in f:
            line = line.strip()
            if line:
                rows.append(json.loads(line))
    return rows


def vector(row):
    v = [row.get(f) or 0 for f in FEATURES]
    v.append(math.log1p(row.get("block_count") or 0))
    families = row.get("material_families") or {}
    v.extend(families.get(f, 0.0) for f in MATERIAL_FEATURES)
    return v


def standardize(vectors):
    n = len(vectors)
    dims = len(vectors[0])
    means = [sum(v[i] for v in vectors) / n for i in range(dims)]
    stds = []
    for i in range(dims):
        var = sum((v[i] - means[i]) ** 2 for v in vectors) / n
        stds.append(math.sqrt(var) or 1.0)
    return [[(v[i] - means[i]) / stds[i] for i in range(dims)] for v in vectors]


def distance(a, b):
    return math.sqrt(sum((x - y) ** 2 for x, y in zip(a, b)))


def label(row):
    return row.get("base") or Path(row.get("path", "?")).stem


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--index", default="build/structures_index.ndjson")
    ap.add_argument("--similar-to", help="base name (or substring) to find neighbors of")
    ap.add_argument("--outliers", action="store_true", help="rank by distance from the fleet centroid")
    ap.add_argument("--stats", action="store_true", help="min/mean/max per feature across the fleet")
    ap.add_argument("-n", type=int, default=10)
    args = ap.parse_args()

    rows = load_rows(args.index)
    if len(rows) < 2:
        print(f"only {len(rows)} row(s) in {args.index} -- need at least 2 to compare")
        return

    vectors = standardize([vector(r) for r in rows])

    if args.stats:
        dims = FEATURES + ("log_block_count",) + MATERIAL_FEATURES
        raw = [vector(r) for r in rows]
        for i, name in enumerate(dims):
            col = [v[i] for v in raw]
            print(f"{name:24s} min={min(col):8.3f}  mean={sum(col)/len(col):8.3f}  max={max(col):8.3f}")
        return

    if args.similar_to:
        idx = next((i for i, r in enumerate(rows) if args.similar_to in label(r)), None)
        if idx is None:
            print(f"no row matches {args.similar_to!r}")
            return
        target = label(rows[idx])
        dists = sorted(
            ((distance(vectors[idx], vectors[j]), j) for j in range(len(rows)) if j != idx),
        )
        print(f"most similar to {target}:")
        for d, j in dists[: args.n]:
            print(f"  {d:6.3f}  {label(rows[j])}")
        return

    if args.outliers:
        dims = len(vectors[0])
        centroid = [sum(v[i] for v in vectors) / len(vectors) for i in range(dims)]
        dists = sorted(((distance(v, centroid), i) for i, v in enumerate(vectors)), reverse=True)
        print("furthest from the fleet centroid:")
        for d, i in dists[: args.n]:
            print(f"  {d:6.3f}  {label(rows[i])}")
        return

    ap.error("pass one of --similar-to / --outliers / --stats")


if __name__ == "__main__":
    main()
