#!/usr/bin/env python3
"""
Milestone 1, step 7: two tiny hand-authored structure NBTs to prove the
jigsaw connector mechanism, independent of the legacy-converted house.

start_room  -- 5x4x5 box, one jigsaw connector on its +Z (south) wall,
               pool points at "structura:corridor_pool".
corridor    -- 3x3x5 tunnel, one jigsaw connector on its -Z (north) wall
               facing back at the room. No further jigsaw blocks inside it,
               so it is automatically a dead end once placed.
"""
from amulet_nbt import CompoundTag, ListTag, IntTag, StringTag, NamedTag

from structura_structures.version import DATA_VERSION


def box(size_x, size_y, size_z, wall="minecraft:cobblestone",
        floor="minecraft:stone", ceiling="minecraft:cobblestone"):
    """size_x*size_y*size_z grid of block ids: 0=air,1=wall,2=floor,3=ceiling."""
    grid = {}
    for x in range(size_x):
        for y in range(size_y):
            for z in range(size_z):
                if y == 0:
                    grid[(x, y, z)] = 2
                elif y == size_y - 1:
                    grid[(x, y, z)] = 3
                elif x in (0, size_x - 1) or z in (0, size_z - 1):
                    grid[(x, y, z)] = 1
                else:
                    grid[(x, y, z)] = 0
    return grid, {0: "minecraft:air", 1: wall, 2: floor, 3: ceiling}


def write_structure(path, size_x, size_y, size_z, grid, names,
                     jigsaw_pos=None, jigsaw_orientation=None,
                     jigsaw_name=None, jigsaw_target=None, jigsaw_pool=None):
    palette_index = {}
    palette_list = []
    blocks = []

    def get_index(state_key, compound_builder):
        idx = palette_index.get(state_key)
        if idx is None:
            idx = len(palette_list)
            palette_index[state_key] = idx
            palette_list.append(compound_builder())
        return idx

    for (x, y, z), code in grid.items():
        name = names[code]
        if jigsaw_pos == (x, y, z):
            state_key = f"jigsaw:{jigsaw_orientation}"
            idx = get_index(state_key, lambda: CompoundTag({
                "Name": StringTag("minecraft:jigsaw"),
                "Properties": CompoundTag({"orientation": StringTag(jigsaw_orientation)}),
            }))
            entry = CompoundTag()
            entry["pos"] = ListTag([IntTag(x), IntTag(y), IntTag(z)])
            entry["state"] = IntTag(idx)
            entry["nbt"] = CompoundTag({
                "id": StringTag("minecraft:jigsaw"),
                "name": StringTag(jigsaw_name),
                "target": StringTag(jigsaw_target),
                "pool": StringTag(jigsaw_pool),
                "final_state": StringTag("minecraft:air"),
                "joint": StringTag("aligned"),
            })
            blocks.append(entry)
            continue

        idx = get_index(name, lambda n=name: CompoundTag({"Name": StringTag(n)}))
        entry = CompoundTag()
        entry["pos"] = ListTag([IntTag(x), IntTag(y), IntTag(z)])
        entry["state"] = IntTag(idx)
        blocks.append(entry)

    root = CompoundTag()
    root["DataVersion"] = IntTag(DATA_VERSION)
    root["size"] = ListTag([IntTag(size_x), IntTag(size_y), IntTag(size_z)])
    root["palette"] = ListTag(palette_list)
    root["blocks"] = ListTag(blocks)
    root["entities"] = ListTag()
    NamedTag(root, "").save_to(path)
    print(f"wrote {path}  ({size_x}x{size_y}x{size_z}, {len(blocks)} blocks, {len(palette_list)} palette)")


if __name__ == "__main__":
    import os
    out_dir = "build/data/structura/structure"
    os.makedirs(out_dir, exist_ok=True)

    # --- start room: 5x4x5, door on +Z wall (south), 2 tall ---
    sx, sy, sz = 5, 4, 5
    grid, names = box(sx, sy, sz)
    mx = sx // 2
    grid[(mx, 1, sz - 1)] = 0  # doorway lower (becomes the jigsaw cell)
    grid[(mx, 2, sz - 1)] = 0  # doorway upper (plain air)
    write_structure(
        f"{out_dir}/jigsaw_start.nbt", sx, sy, sz, grid, names,
        jigsaw_pos=(mx, 1, sz - 1), jigsaw_orientation="south_up",
        jigsaw_name="structura:start_out", jigsaw_target="structura:corridor_in",
        jigsaw_pool="structura:corridor_pool",
    )

    # --- corridor: 3x3x5 tunnel, connector on -Z wall (north), dead end at +Z ---
    cx, cy, cz = 3, 3, 5
    grid, names = box(cx, cy, cz)
    mx = cx // 2
    grid[(mx, 1, 0)] = 0  # doorway lower (jigsaw cell)
    grid[(mx, 2, 0)] = 0  # doorway upper
    write_structure(
        f"{out_dir}/jigsaw_corridor.nbt", cx, cy, cz, grid, names,
        jigsaw_pos=(mx, 1, 0), jigsaw_orientation="north_up",
        jigsaw_name="structura:corridor_in", jigsaw_target="structura:start_out",
        jigsaw_pool="minecraft:empty",
    )
