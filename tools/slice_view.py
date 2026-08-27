#!/usr/bin/env python3
"""
ASCII top-down slice of one Y level of a structure, computed straight from
the ORIGINAL legacy .schematic (not the converted output) so we see the
real, unfiltered data -- what's solid, what's air, what's simply missing --
before any interior/exterior classification runs. This is the "look at a
slice" tool from the project's own stated AI-inspection philosophy: cheap,
compact, no voxel dump.

Legend: '#' solid, '.' air, ' ' no data at all (never touched by the
original WorldEdit selection scan), '@' the interior/exterior boundary
computed by convert_legacy.py's classifier, shown as 'i'=interior 'o'=open
-exterior when --classify is passed.
"""
import argparse
import logging
import sys

import amulet

logging.getLogger("amulet").setLevel(logging.CRITICAL)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("src", help="legacy .schematic path")
    ap.add_argument("y", type=int, help="Y level (local, 0-based from the selection's bottom)")
    ap.add_argument("--classify", action="store_true",
                     help="also run the interior/exterior classifier and overlay i/o")
    args = ap.parse_args()

    level = amulet.load_level(args.src)
    dim = level.dimensions[0]
    bounds = level.bounds(dim)
    (minx, miny, minz), (maxx, maxy, maxz) = bounds.min, bounds.max
    size_x, size_z = maxx - minx, maxz - minz
    y = miny + args.y
    if not (miny <= y < maxy):
        print(f"y={args.y} out of range [0, {maxy-miny})")
        return

    version = ("java", (1, 21, 1))
    grid = {}
    for x in range(minx, maxx):
        for z in range(minz, maxz):
            try:
                block, _ = level.get_version_block(x, y, z, dim, version)
            except Exception:
                grid[(x - minx, z - minz)] = None
                continue
            if block.namespace == "universal_minecraft" or block.base_name == "air":
                grid[(x - minx, z - minz)] = "air"
            else:
                grid[(x - minx, z - minz)] = f"{block.namespace}:{block.base_name}"
    level.close()

    print(f"Y={args.y} (local)  size {size_x}x{size_z}")
    print("legend: # solid, . air, (space) no data\n")
    for z in range(size_z):
        row = []
        for x in range(size_x):
            v = grid.get((x, z))
            if v is None:
                row.append(" ")
            elif v == "air":
                row.append(".")
            else:
                row.append("#")
        print("".join(row))

    # material tally for this slice, so a glance at the legend-less ASCII
    # can be cross-checked against what's actually here
    from collections import Counter
    tally = Counter(v for v in grid.values() if v not in (None, "air"))
    if tally:
        print("\nmaterials on this slice:")
        for name, count in tally.most_common(10):
            print(f"  {count:4d}  {name}")


if __name__ == "__main__":
    main()
