#!/usr/bin/env python3
"""
Milestone 1: convert a legacy .schematic into a vanilla Structure NBT
(data/<ns>/structure/*.nbt) for a target Java Edition version.

Uses amulet-core purely for its legacy numeric-id+meta -> modern blockstate
translation table (PyMCTranslate). We do NOT use amulet's own save/format
wrappers, because amulet-core has no writer for the vanilla Java structure
NBT format (only schematic/sponge_schem/construction/mcstructure) -- so we
serialize the palette/blocks/entities ourselves, by hand, matching the
format documented in docs/milestone-1-plan.md.
"""
import argparse
import logging

import amulet
from amulet_nbt import CompoundTag, ListTag, IntTag, StringTag, NamedTag

# Target DataVersion for 1.21.1 (Java Edition release). Update if you target
# a different patch version.
DATA_VERSION = 3955


def block_to_state_compound(block):
    """amulet Block -> {Name, Properties?} compound for the palette."""
    comp = CompoundTag()
    comp["Name"] = StringTag(f"{block.namespace}:{block.base_name}")
    if block.properties:
        props = CompoundTag()
        for k, v in block.properties.items():
            # amulet stores property values as amulet_nbt string/byte/int tags;
            # structure NBT palette properties are always strings.
            props[k] = StringTag(str(v.py_data if hasattr(v, "py_data") else v))
        comp["Properties"] = props
    return comp


def _keep_largest_component(blocks):
    """blocks: list of (pos, idx, entry_nbt). Returns (filtered_blocks, dropped_count)."""
    from collections import deque

    by_pos = {pos: i for i, (pos, _, _) in enumerate(blocks)}
    visited = set()
    components = []
    for start in by_pos:
        if start in visited:
            continue
        comp = []
        q = deque([start])
        visited.add(start)
        while q:
            x, y, z = q.popleft()
            comp.append((x, y, z))
            for dx, dy, dz in ((1,0,0),(-1,0,0),(0,1,0),(0,-1,0),(0,0,1),(0,0,-1)):
                np_ = (x + dx, y + dy, z + dz)
                if np_ in by_pos and np_ not in visited:
                    visited.add(np_)
                    q.append(np_)
        components.append(comp)

    if len(components) <= 1:
        return blocks, 0

    largest = max(components, key=len)
    keep_positions = set(largest)
    filtered = [b for b in blocks if b[0] in keep_positions]
    dropped = len(blocks) - len(filtered)
    return filtered, dropped


def _split_exterior_interior_air(air_positions, solid_positions, size_x, size_y, size_z):
    """Classify each air cell as "exterior" (open padding -- omit, so it
    doesn't carve craters into destination terrain) or "interior" (a real
    room -- place explicitly so it's hollowed out even when embedded in a
    hill).

    Standard image-processing recipe, not hand-rolled: binary_closing seals
    narrow gaps (a 1-block window or door) in the solid shell, then
    binary_fill_holes floods in from the array border and marks everything
    it can't reach as an enclosed hole. A real wide opening (an archway or
    balcony, >= ~3 blocks) survives the closing and stays connected to the
    border, so it's correctly left as exterior; a window-sized slit gets
    sealed first and the room behind it is correctly filled.

    binary_closing = dilate then erode. scipy's erosion treats everything
    OUTSIDE the array as background (border_value=0) by default -- which
    means a wall of solid blocks sitting flush against ANY face of the
    array (not just Y=0: any schematic selected tight against the actual
    building on some side) can get eaten away by the erosion half of
    closing before fill_holes ever runs, since erosion only survives where
    the FULL structuring element fits, and near an edge with border=0 part
    of that neighborhood is "outside" and counts as empty. An earlier fix
    tried to patch this by manually padding a solid layer below Y=0, but
    that padding was itself only 1 block thick -- thinner than the closing
    radius -- so the erosion step ate straight through it too.

    The correct, library-native fix: `border_value=1` tells binary_closing
    to treat the space outside the array as solid for its internal erosion
    step, so real walls touching the array border survive closing intact,
    on every face, not just the one we happened to catch by testing.
    fill_holes runs afterwards and still correctly treats the array border
    as true exterior for classification purposes (that part was never
    wrong) -- only the closing step needed the border-is-solid assumption.
    """
    import numpy as np
    from scipy import ndimage

    solid = np.zeros((size_x, size_y, size_z), dtype=bool)
    for pos in solid_positions:
        solid[pos] = True

    closed = ndimage.binary_closing(
        solid, structure=np.ones((7, 7, 7), dtype=bool), border_value=1
    )
    filled = ndimage.binary_fill_holes(closed)
    interior_mask = filled & ~solid

    interior = {tuple(p) for p in np.argwhere(interior_mask)} & air_positions
    exterior = air_positions - interior
    return exterior, interior


def convert(src_path: str, dst_path: str, data_version: int, quiet_errors: bool = True):
    if quiet_errors:
        logging.getLogger("amulet").setLevel(logging.CRITICAL)

    level = amulet.load_level(src_path)
    try:
        dim = level.dimensions[0]
        bounds = level.bounds(dim)
        (minx, miny, minz), (maxx, maxy, maxz) = bounds.min, bounds.max
        size_x, size_y, size_z = maxx - minx, maxy - miny, maxz - minz

        version = ("java", (1, 21, 1))

        palette_index = {}  # blockstate-string -> index
        palette_list = []   # CompoundTag list, in index order
        blocks = []          # list of (pos, state_index, nbt_or_None)
        air_positions = set()
        block_entities_count = 0
        skipped_air_edge_cases = 0

        for x in range(minx, maxx):
            for y in range(miny, maxy):
                for z in range(minz, maxz):
                    try:
                        block, block_entity = level.get_version_block(
                            x, y, z, dim, version
                        )
                    except Exception:
                        skipped_air_edge_cases += 1
                        continue

                    pos = (x - minx, y - miny, z - minz)

                    # universal air with stray legacy block_data properties
                    # (WorldEdit metadata leftovers) collapses to plain air.
                    if block.namespace == "universal_minecraft" or block.base_name == "air":
                        air_positions.add(pos)
                        continue

                    state_key = f"{block.namespace}:{block.base_name}" + (
                        "[" + ",".join(f"{k}={v}" for k, v in sorted(
                            (k, (v.py_data if hasattr(v, 'py_data') else v))
                            for k, v in block.properties.items()
                        )) + "]" if block.properties else ""
                    )

                    idx = palette_index.get(state_key)
                    if idx is None:
                        idx = len(palette_list)
                        palette_index[state_key] = idx
                        palette_list.append(block_to_state_compound(block))

                    entry_nbt = None
                    if block_entity is not None:
                        entry_nbt = block_entity.nbt.compound.copy()
                        block_entities_count += 1

                    blocks.append((pos, idx, entry_nbt))

        # Drop debris: legacy .schematic archives frequently carry stray
        # single blocks left over from the original builder's WorldEdit
        # selection corners (a wool/marker block dropped to eyeball the
        # bounding box). Keep only the largest 6-connected component of
        # actual building volume.
        blocks, dropped = _keep_largest_component(blocks)
        if dropped:
            print(f"    dropped {dropped} disconnected debris block(s)")

        # Trim the bounding box to the actual building. The source
        # .schematic's WorldEdit selection is usually padded well beyond the
        # real structure (the original builder eyeballing a region), and
        # `size` isn't just cosmetic -- terrain_adaptation's skirt and
        # dimension_padding both operate over the full declared footprint,
        # so a loose bounding box drags the terrain-blending staircase out
        # across empty margin where there's no building at all.
        bx = [p[0] for p, _, _ in blocks]
        by = [p[1] for p, _, _ in blocks]
        bz = [p[2] for p, _, _ in blocks]
        ox, oy, oz = min(bx), min(by), min(bz)
        new_size_x, new_size_y, new_size_z = max(bx) - ox + 1, max(by) - oy + 1, max(bz) - oz + 1
        if (ox, oy, oz) != (0, 0, 0) or (new_size_x, new_size_y, new_size_z) != (size_x, size_y, size_z):
            print(f"    trimmed bounding box: {size_x}x{size_y}x{size_z} -> "
                  f"{new_size_x}x{new_size_y}x{new_size_z} (offset {ox},{oy},{oz})")
            blocks = [((x - ox, y - oy, z - oz), idx, nbt) for (x, y, z), idx, nbt in blocks]
            air_positions = {
                (x - ox, y - oy, z - oz) for (x, y, z) in air_positions
                if ox <= x <= ox + new_size_x - 1 and oy <= y <= oy + new_size_y - 1
                and oz <= z <= oz + new_size_z - 1
            }
            size_x, size_y, size_z = new_size_x, new_size_y, new_size_z

        # Air: exterior (open padding around the building) is omitted so it
        # doesn't carve a crater into destination terrain; interior (fully
        # enclosed pockets -- real rooms) is placed explicitly so those
        # rooms get hollowed out even when the piece lands partway inside a
        # hill and would otherwise show raw terrain poking through.
        solid_positions = {pos for pos, _, _ in blocks}
        exterior_air, interior_air = _split_exterior_interior_air(
            air_positions, solid_positions, size_x, size_y, size_z
        )

        air_to_place = interior_air
        if air_to_place:
            air_idx = palette_index.get("minecraft:air")
            if air_idx is None:
                air_idx = len(palette_list)
                palette_index["minecraft:air"] = air_idx
                comp = CompoundTag()
                comp["Name"] = StringTag("minecraft:air")
                palette_list.append(comp)
            for pos in air_to_place:
                blocks.append((pos, air_idx, None))
        print(f"    air: {len(exterior_air)} exterior (omitted), "
              f"{len(interior_air)} interior (placed explicitly)")

        # Build the structure NBT root compound.
        root = CompoundTag()
        root["DataVersion"] = IntTag(data_version)
        root["size"] = ListTag([IntTag(size_x), IntTag(size_y), IntTag(size_z)])
        root["palette"] = ListTag(palette_list)

        blocks_tag = ListTag()
        for (bx, by, bz), idx, entry_nbt in blocks:
            comp = CompoundTag()
            comp["pos"] = ListTag([IntTag(bx), IntTag(by), IntTag(bz)])
            comp["state"] = IntTag(idx)
            if entry_nbt is not None:
                comp["nbt"] = entry_nbt
            blocks_tag.append(comp)
        root["blocks"] = blocks_tag

        root["entities"] = ListTag()  # milestone 1: no entity migration yet

        NamedTag(root, "").save_to(dst_path)

        print(f"OK  {src_path}")
        print(f"    -> {dst_path}")
        print(f"    size: {size_x}x{size_y}x{size_z}")
        print(f"    palette entries: {len(palette_list)}")
        print(f"    blocks written: {len(blocks)}")
        print(f"    block entities: {block_entities_count}")
        if skipped_air_edge_cases:
            print(f"    skipped translation edge-cases (filled as air): {skipped_air_edge_cases}")
    finally:
        level.close()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("src", help="legacy .schematic path")
    ap.add_argument("dst", help="output vanilla structure .nbt path")
    ap.add_argument("--data-version", type=int, default=DATA_VERSION)
    args = ap.parse_args()
    convert(args.src, args.dst, args.data_version)
