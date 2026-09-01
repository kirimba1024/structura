#!/usr/bin/env python3
"""Inspect one 3D box of a canonical Structure NBT: block frequency, block
entities, a literal per-cell block+state listing for genuinely small boxes,
and an ASCII per-Y slice for boxes small enough to stay legible -- so a
specific finding from analyze.py or largest_component.py can be checked by
coordinate range without opening a render. Same AI-inspection philosophy as
slice_view.py (cheap, compact, no voxel dump), bounded to a region instead
of a full Y-level, and on the canonical NBT (what actually ships) instead
of the raw legacy .schematic."""
import argparse
from collections import Counter

from structura_core.nbt import AIR_NAMES, Structure

ASCII_VOLUME_LIMIT = 4000  # total box volume (x*y*z) where ascii stays readable
BLOCK_LIST_LIMIT = 150  # total box volume where a literal per-cell block+state listing stays readable


def parse_range(spec, size):
    if spec is None:
        return 0, size
    if ":" in spec:
        lo, hi = spec.split(":", 1)
        return int(lo), int(hi) + 1
    value = int(spec)
    return value, value + 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("src", help="canonical Structure NBT path")
    ap.add_argument("--x", help="single value or lo:hi (inclusive), default whole axis")
    ap.add_argument("--y", help="single value or lo:hi (inclusive), default whole axis")
    ap.add_argument("--z", help="single value or lo:hi (inclusive), default whole axis")
    ap.add_argument("--top", type=int, default=20, help="block-frequency rows to print")
    args = ap.parse_args()

    src = Structure(args.src)
    sx, sy, sz = src.size
    x0, x1 = parse_range(args.x, sx)
    y0, y1 = parse_range(args.y, sy)
    z0, z1 = parse_range(args.z, sz)

    tally = Counter()
    entities = []
    occupied = []
    cell_count = 0
    for pos, index in src.present.items():
        x, y, z = pos
        if not (x0 <= x < x1 and y0 <= y < y1 and z0 <= z < z1):
            continue
        cell_count += 1
        name = src.palette[index]
        tally[name] += 1
        occupied.append((pos, index))
        nbt = src.block_nbt.get(pos)
        if nbt is not None:
            entities.append((pos, name, nbt))

    print(f"box: x[{x0},{x1}) y[{y0},{y1}) z[{z0},{z1}) cells={cell_count}")
    print("block frequency:")
    for name, count in tally.most_common(args.top):
        percent = 100 * count / cell_count if cell_count else 0.0
        print(f"  {count:6d}  {percent:5.1f}%  {name}")

    if entities:
        print("block entities:")
        for pos, name, nbt in entities:
            print(f"  {pos}  {name}  {nbt}")

    span_x, span_y, span_z = x1 - x0, y1 - y0, z1 - z0
    volume = span_x * span_y * span_z

    if volume <= BLOCK_LIST_LIMIT:
        print(f"\nliteral blocks (cells={cell_count}):")
        for pos, index in sorted(occupied):
            name = src.palette[index]
            if name in AIR_NAMES:
                continue
            props = src.palette_raw[index].get("Properties")
            suffix = f"  {dict(props)}" if props else ""
            print(f"  {pos}  {name}{suffix}")

    if volume > ASCII_VOLUME_LIMIT:
        print(f"\nbox too large for ascii ({span_x}x{span_y}x{span_z}={volume} cells) -- summary only")
        return

    print("\nper-Y ascii slices (legend: # solid, . air, ' ' no data):")
    for y in range(y0, y1):
        rows = []
        for z in range(z0, z1):
            row = []
            for x in range(x0, x1):
                index = src.present.get((x, y, z))
                if index is None:
                    row.append(" ")
                elif src.palette[index] in AIR_NAMES:
                    row.append(".")
                else:
                    row.append("#")
            rows.append("".join(row))
        print(f"y={y}")
        for row in rows:
            print(f"  {row}")


if __name__ == "__main__":
    main()
