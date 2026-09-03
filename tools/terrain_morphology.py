#!/usr/bin/env python3
"""Report a structure's own reconstructed natural-terrain shape: base_y,
GROUND_MARKERS coverage, and the per-column height field terrain_pod's
--terrain-drape shapes a pod against -- numbers and a coarse ASCII
heightmap, not a render, same AI-inspection philosophy as region_report.py
and slice_view.py. Answers "what does this structure's own ground look
like" without opening build/renders/*.png."""
import argparse
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent / "datapack"))
from envelope import GROUND_MARKERS, _topmost_per_column, detect_base_y, terrain_height_field
from structura_core import AIR_NAMES, Structure

RAMP = ".:-=+*#%@"


def ascii_heightmap(height, known, columns=64):
    x, z = height.shape
    stride = max(1, round(x / columns))
    lo, hi = float(height.min()), float(height.max())
    span = max(hi - lo, 1e-6)
    for xi in range(0, x, stride):
        row = []
        for zi in range(0, z, stride):
            block = height[xi:xi + stride, zi:zi + stride]
            block_known = known[xi:xi + stride, zi:zi + stride]
            level = (float(block.mean()) - lo) / span
            char = RAMP[min(len(RAMP) - 1, int(level * len(RAMP)))]
            row.append(char if block_known.any() else " ")
        print("  " + "".join(row))
    print(f"  (low={lo:.1f} '{RAMP[0]}' .. high={hi:.1f} '{RAMP[-1]}', blank=no GROUND_MARKERS nearby)")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("src", help="canonical Structure NBT path")
    ap.add_argument("--heightmap-columns", type=int, default=64)
    args = ap.parse_args()

    src = Structure(args.src)
    solid = np.zeros(src.size, dtype=bool)
    for pos, idx in src.present.items():
        if src.palette[idx] not in AIR_NAMES:
            solid[pos] = True
    if not solid.any():
        raise SystemExit("structure has no solid blocks")

    margin = 0
    base_y = detect_base_y(src, solid, margin)
    by_column = _topmost_per_column(src, lambda name: name in GROUND_MARKERS)
    footprint_columns = len({(x, z) for x, y, z in src.present})
    print(f"size={src.size} base_y={base_y}")
    print(
        f"GROUND_MARKERS: {len(by_column)}/{footprint_columns} columns "
        f"({100 * len(by_column) / max(footprint_columns, 1):.0f}%)"
    )

    field = terrain_height_field(src, (solid.shape[0], solid.shape[2]), margin)
    if field is None:
        print("no GROUND_MARKERS at all -- no per-column height field, terrain_pod falls back to flat base_y")
        return

    known = np.zeros((solid.shape[0], solid.shape[2]), dtype=bool)
    for x, z in by_column:
        known[x, z] = True

    percentiles = np.percentile(field, [0, 5, 25, 50, 75, 95, 100])
    labels = ("min", "p5", "p25", "median", "p75", "p95", "max")
    print("height_field: " + "  ".join(f"{l}={v:.1f}" for l, v in zip(labels, percentiles)))
    dx = np.abs(np.diff(field, axis=0))
    dz = np.abs(np.diff(field, axis=1))
    print(f"roughness: mean|dH|={0.5 * (dx.mean() + dz.mean()):.2f}  max|dH|={max(dx.max(), dz.max()):.2f} blocks/column")
    print(f"spread vs base_y: {field.min() - base_y:+.1f} .. {field.max() - base_y:+.1f}")

    print(f"\nheightmap (X down, Z across, {args.heightmap_columns} cols wide):")
    ascii_heightmap(field, known, args.heightmap_columns)


if __name__ == "__main__":
    main()
