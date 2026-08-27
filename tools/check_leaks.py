#!/usr/bin/env python3
"""
Broader diagnostic than check_doors.py: scan the WHOLE structure for
"untouched" cells (not placed at all -- real terrain will show through)
that form a modest, wall-bounded pocket. Those look like real rooms that
the interior/exterior classification in convert_legacy.py still missed,
anywhere in the building, not just near a door.
"""
import sys
from collections import deque

from structlib import Structure


def main(path):
    s = Structure(path)
    sx, sy, sz = s.size

    # untouched cells strictly inside the bounding box (border cells are
    # legitimately open padding, not part of any room)
    untouched = {
        (x, y, z)
        for x in range(1, sx - 1) for y in range(1, sy - 1) for z in range(1, sz - 1)
        if (x, y, z) not in s.present
    }
    print(f"untouched interior-region cells (excluding border): {len(untouched)}")

    visited = set()
    suspicious = []
    for start in untouched:
        if start in visited:
            continue
        comp = []
        q = deque([start])
        visited.add(start)
        while q:
            cur = q.popleft()
            comp.append(cur)
            x, y, z = cur
            for dx, dy, dz in ((1,0,0),(-1,0,0),(0,1,0),(0,-1,0),(0,0,1),(0,0,-1)):
                nb = (x + dx, y + dy, z + dz)
                if nb in untouched and nb not in visited:
                    visited.add(nb)
                    q.append(nb)
        # A pocket that just pokes one cell past the border into open
        # padding tends to be huge; a real missed room tends to be modest.
        if len(comp) <= 200:
            suspicious.append(comp)

    suspicious.sort(key=len, reverse=True)
    print(f"suspicious wall-bounded pockets (<=200 cells): {len(suspicious)}")
    for comp in suspicious[:15]:
        xs = [p[0] for p in comp]; ys = [p[1] for p in comp]; zs = [p[2] for p in comp]
        print(f"  size={len(comp):4d}  bbox x[{min(xs)},{max(xs)}] "
              f"y[{min(ys)},{max(ys)}] z[{min(zs)},{max(zs)}]  sample={comp[0]}")


if __name__ == "__main__":
    main(sys.argv[1])
