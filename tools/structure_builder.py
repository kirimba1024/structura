"""Small deterministic writer shared by repository render showcases."""

import json

from amulet_nbt import (
    ByteTag,
    CompoundTag,
    DoubleTag,
    IntTag,
    ListTag,
    NamedTag,
    StringTag,
)


class StructureBuilder:
    def __init__(self, size, *, data_version=3955):
        self.size = tuple(size)
        self.data_version = data_version
        self.palette = []
        self.index = {}
        self.blocks = {}
        self.entities = []

    def state(self, name, props=None):
        key = (name, tuple(sorted((props or {}).items())))
        if key not in self.index:
            entry = {"Name": StringTag(name)}
            if props:
                entry["Properties"] = CompoundTag(
                    {key: StringTag(str(value)) for key, value in props.items()},
                )
            self.index[key] = len(self.palette)
            self.palette.append(CompoundTag(entry))
        return self.index[key]

    def put(self, pos, name, props=None, nbt=None):
        self.blocks[tuple(pos)] = (self.state(name, props), nbt)

    def entity(self, entity_id, anchor, facing=0, extra=None, *, exact=False):
        block_pos = tuple(int(value) for value in anchor)
        nbt = {
            "id": StringTag(entity_id),
            "TileX": IntTag(block_pos[0]),
            "TileY": IntTag(block_pos[1]),
            "TileZ": IntTag(block_pos[2]),
        }
        nbt.update(extra or {})
        if not any(key in nbt for key in ("facing", "Facing", "Direction")):
            nbt["facing"] = ByteTag(facing)
        self.entities.append(CompoundTag({
            "pos": ListTag([
                DoubleTag(value if exact else value + 0.5) for value in anchor
            ]),
            "blockPos": ListTag([IntTag(value) for value in block_pos]),
            "nbt": CompoundTag(nbt),
        }))

    def save(self, path):
        blocks = ListTag([
            CompoundTag({
                "pos": ListTag([IntTag(value) for value in pos]),
                "state": IntTag(index),
                **({"nbt": nbt} if nbt is not None else {}),
            })
            for pos, (index, nbt) in sorted(self.blocks.items())
        ])
        root = CompoundTag({
            "DataVersion": IntTag(self.data_version),
            "size": ListTag([IntTag(value) for value in self.size]),
            "palette": ListTag(self.palette),
            "blocks": blocks,
            "entities": ListTag(self.entities),
        })
        path.parent.mkdir(parents=True, exist_ok=True)
        NamedTag(root, "").save_to(str(path), compressed=True)


def message(lines, colour="black", glowing=False):
    return CompoundTag({
        "messages": ListTag([
            StringTag(json.dumps({"text": line}, ensure_ascii=False)) for line in lines
        ]),
        "color": StringTag(colour),
        "has_glowing_text": ByteTag(1 if glowing else 0),
    })


def sign_nbt(front, back=None):
    payload = {"front_text": front, "is_waxed": ByteTag(0)}
    if back is not None:
        payload["back_text"] = back
    return CompoundTag(payload)


def item_stack(name, count=1):
    identifier = name if ":" in name else f"minecraft:{name}"
    return CompoundTag({"id": StringTag(identifier), "count": IntTag(count)})
