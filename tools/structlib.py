#!/usr/bin/env python3
"""Read and write vanilla Structure NBT files."""
from amulet_nbt import (
    CompoundTag, DoubleTag, IntTag, ListTag, NamedTag, StringTag,
    load as load_nbt,
)

AIR_NAMES = {"minecraft:air", "minecraft:cave_air", "minecraft:void_air"}


class Structure:
    def __init__(self, path):
        nbt = load_nbt(path, compressed=True)
        root = nbt.compound
        self.data_version = int(root["DataVersion"].py_data)
        self.size = tuple(int(v.py_data) for v in root["size"])
        self.palette = [str(p["Name"]) for p in root["palette"]]
        self.palette_raw = list(root["palette"])
        self.entities = list(root.get("entities", []))
        self.present = {}
        self.block_nbt = {}
        for b in root["blocks"]:
            p = b["pos"]
            pos = (int(p[0].py_data), int(p[1].py_data), int(p[2].py_data))
            self.present[pos] = int(b["state"].py_data)
            if "nbt" in b:
                self.block_nbt[pos] = b["nbt"]

    def name_at(self, pos):
        idx = self.present.get(pos)
        return None if idx is None else self.palette[idx]

    def is_air(self, pos):
        name = self.name_at(pos)
        return name in AIR_NAMES if name is not None else False

    def solid_positions(self):
        return {pos for pos, idx in self.present.items() if self.palette[idx] not in AIR_NAMES}


def save_structure(src, dst, size, shift=(0, 0, 0), additions=()):
    palette = ListTag([CompoundTag(dict(item.items())) for item in src.palette_raw])
    palette_index = {}
    for index, name in enumerate(src.palette):
        palette_index.setdefault(name, index)

    def state_index(state):
        if isinstance(state, int):
            return state
        if state not in palette_index:
            name, properties = state, None
            if "[" in state:
                name, props = state[:-1].split("[", 1)
                properties = CompoundTag({
                    k: StringTag(v)
                    for k, v in (pair.split("=") for pair in props.split(","))
                })
            entry = {"Name": StringTag(name)}
            if properties is not None:
                entry["Properties"] = properties
            palette_index[state] = len(palette)
            palette.append(CompoundTag(entry))
        return palette_index[state]

    addition_map = {}
    for pos, state in additions:
        pos = tuple(int(value) for value in pos)
        addition_map.setdefault(pos, state)

    blocks = ListTag()
    written = set()
    for pos, index in src.present.items():
        target = tuple(value + delta for value, delta in zip(pos, shift))
        if target in addition_map and src.palette[index] in AIR_NAMES:
            continue
        block = CompoundTag({
            "pos": ListTag([IntTag(int(value)) for value in target]),
            "state": IntTag(index),
        })
        if pos in src.block_nbt:
            block["nbt"] = CompoundTag(dict(src.block_nbt[pos].items()))
        blocks.append(block)
        written.add(target)

    for pos, state in addition_map.items():
        if pos in written:
            continue
        blocks.append(CompoundTag({
            "pos": ListTag([IntTag(value) for value in pos]),
            "state": IntTag(state_index(state)),
        }))
        written.add(pos)

    entities = ListTag()
    for raw in src.entities:
        entity = CompoundTag(dict(raw.items()))
        if "blockPos" in entity:
            entity["blockPos"] = ListTag([
                IntTag(int(value.py_data) + delta)
                for value, delta in zip(entity["blockPos"], shift)
            ])
        if "pos" in entity:
            entity["pos"] = ListTag([
                DoubleTag(float(value.py_data) + delta)
                for value, delta in zip(entity["pos"], shift)
            ])
        entities.append(entity)

    root = CompoundTag({
        "DataVersion": IntTag(src.data_version),
        "size": ListTag([IntTag(int(value)) for value in size]),
        "palette": palette,
        "blocks": blocks,
        "entities": entities,
    })
    NamedTag(root, "").save_to(dst)
    return len(blocks)
