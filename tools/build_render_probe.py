#!/usr/bin/env python3
"""Write a structure that exercises everything the renderer draws by hand.

Most of a build is cubes, and cubes are resolved from the pack's own block
models -- if those break, everything breaks at once and it is obvious. The
parts that fail quietly are the ones with no block model: sign text, banner
patterns, mob heads, and the entities a capture carries. Each of those was
verified on a throwaway fixture at some point and then had nothing real to
draw, which is exactly how sign text stayed blank for the whole archive
without anyone noticing.

So this is a permanent one. It is a showcase like the block gallery: built
from this script rather than captured, rendered by the normal pipeline, and
committed, so a regression in any of it shows up as a picture rather than as
silence.
"""

import json
import sys
from pathlib import Path

from amulet_nbt import (
    ByteTag, CompoundTag, DoubleTag, IntTag, ListTag, NamedTag, StringTag,
)

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from structura_render.entities import painting_size  # noqa: E402
from structura_render.assets import DATA  # noqa: E402

FLOOR = "minecraft:stone"
WALL = "minecraft:smooth_stone"
WOODS = ("oak", "spruce", "birch", "dark_oak")
LINES = (
    ("plain ascii", "second line", "", "fourth"),
    ("Привет мир", "ЁЖИК щука", "Ångström", "mixed ЖЖ"),
    ("colour", "and glow", "", ""),
)


class Builder:
    def __init__(self, size):
        self.size = size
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
                    {k: StringTag(str(v)) for k, v in props.items()},
                )
            self.index[key] = len(self.palette)
            self.palette.append(CompoundTag(entry))
        return self.index[key]

    def put(self, pos, name, props=None, nbt=None):
        self.blocks[tuple(pos)] = (self.state(name, props), nbt)

    def entity(self, eid, anchor, facing, extra=None):
        nbt = {
            "id": StringTag(eid),
            "facing": ByteTag(facing),
            "TileX": IntTag(anchor[0]),
            "TileY": IntTag(anchor[1]),
            "TileZ": IntTag(anchor[2]),
        }
        nbt.update(extra or {})
        self.entities.append(CompoundTag({
            "pos": ListTag([DoubleTag(v + 0.5) for v in anchor]),
            "blockPos": ListTag([IntTag(v) for v in anchor]),
            "nbt": CompoundTag(nbt),
        }))

    def save(self, path):
        blocks = ListTag([
            CompoundTag({
                "pos": ListTag([IntTag(v) for v in pos]),
                "state": IntTag(index),
                **({"nbt": nbt} if nbt is not None else {}),
            })
            for pos, (index, nbt) in sorted(self.blocks.items())
        ])
        root = CompoundTag({
            "DataVersion": IntTag(3955),
            "size": ListTag([IntTag(v) for v in self.size]),
            "palette": ListTag(self.palette),
            "blocks": blocks,
            "entities": ListTag(self.entities),
        })
        path.parent.mkdir(parents=True, exist_ok=True)
        NamedTag(root, "").save_to(str(path), compressed=True)


def message(lines, colour="black", glowing=False):
    return CompoundTag({
        "messages": ListTag([StringTag(json.dumps({"text": line})) for line in lines]),
        "color": StringTag(colour),
        "has_glowing_text": ByteTag(1 if glowing else 0),
    })


def sign_nbt(front, back=None):
    payload = {"front_text": front, "is_waxed": ByteTag(0)}
    if back is not None:
        payload["back_text"] = back
    return CompoundTag(payload)


def banner_nbt(layers):
    return CompoundTag({"patterns": ListTag([
        CompoundTag({
            "pattern": StringTag(f"minecraft:{pattern}"),
            "color": StringTag(colour),
        })
        for pattern, colour in layers
    ])})


def painting_variants():
    """Every variant the pack defines, tallest first.

    Not one per size: a painting can be wrong in ways its size does not
    predict -- a missing texture, a name the registry spells differently
    from its asset -- so all of them get hung. Tallest first so the rows
    pack without leaving ragged gaps.
    """
    if DATA is None:
        return []
    found = []
    for path in sorted((DATA / "painting_variant").glob("*.json")):
        size = painting_size(path.stem)
        if size is not None:
            found.append((size[1], size[0], path.stem))
    return [(name, wide, tall) for tall, wide, name in sorted(found, reverse=True)]


def build(builder):
    width, height, depth = builder.size
    for x in range(width):
        for z in range(depth):
            builder.put((x, 0, z), FLOOR)

    wall_z = 1
    for x in range(width):
        for y in range(1, height):
            builder.put((x, y, wall_z), WALL)

    for row, lines in enumerate(LINES):
        for column, wood in enumerate(WOODS):
            x = 2 + column * 3
            z = 6 + row * 2
            colour, glowing = ("red", True) if row == 2 else ("black", False)
            builder.put(
                (x, 1, z), f"minecraft:{wood}_sign", {"rotation": column * 4},
                sign_nbt(message(lines, colour, glowing), message(("back side",), "lime")),
            )

    for column, wood in enumerate(WOODS):
        x = 2 + column * 3
        builder.put((x, 1, 9), f"minecraft:{wood}_hanging_sign",
                    {"rotation": 0, "attached": "false"},
                    sign_nbt(message(("hanging", "two lines"), "purple")))

    for column, wood in enumerate(WOODS[:3]):
        x = 2 + column * 3
        builder.put((x, 2, wall_z + 1), f"minecraft:{wood}_wall_sign", {"facing": "south"},
                    sign_nbt(message(("wall sign", wood), "yellow")))
    builder.put((11, 2, wall_z + 1), "minecraft:oak_wall_hanging_sign",
                {"facing": "south", "attached": "false"},
                sign_nbt(message(("wall", "hanging"), "cyan")))

    stacks = [
        ("white", [("stripe_bottom", "red"), ("cross", "blue")]),
        ("white", [("border", "yellow")]),
        ("blue", []),
        ("black", [("gradient", "white"), ("skull", "white")]),
        # A Claude banner: warm base, pale field, dark mark.
        ("orange", [("stripe_center", "white"), ("triangles_top", "white"),
                    ("circle", "black")]),
        ("lime", [("stripe_downright", "green"), ("stripe_downleft", "green")]),
        ("magenta", [("half_horizontal", "pink"), ("rhombus", "white")]),
        ("cyan", [("bricks", "light_blue"), ("border", "blue")]),
    ]
    for column, (base_colour, layers) in enumerate(stacks):
        x = 14 + column * 2
        builder.put((x, 1, 4), f"minecraft:{base_colour}_banner", {"rotation": column * 2},
                    banner_nbt(layers) if layers else None)
    for column, (base_colour, layers) in enumerate(stacks):
        builder.put((18 + column * 3, 3, wall_z + 1), f"minecraft:{base_colour}_wall_banner",
                    {"facing": "south"}, banner_nbt(layers) if layers else None)

    cursor, row_top, row_tall = 1, height - 2, 0
    for variant, wide, tall in painting_variants():
        if cursor + wide > width - 1:
            cursor, row_top, row_tall = 1, row_top - row_tall - 1, 0
        row_tall = max(row_tall, tall)
        builder.entity(
            "minecraft:painting",
            (cursor + (wide - 1) // 2, row_top - tall + 1 + (tall - 1) // 2, wall_z), 0,
            {"variant": StringTag(f"minecraft:{variant}")},
        )
        cursor += wide + 1

    for column, kind in enumerate(("item_frame", "glow_item_frame")):
        builder.entity(f"minecraft:{kind}", (24 + column * 2, 2, wall_z), 0)

    heads = ("skeleton", "wither_skeleton", "zombie", "creeper", "piglin", "player")
    for column, head in enumerate(heads):
        x = 2 + column * 2
        builder.put((x, 1, 16), f"minecraft:{head}_head" if head != "skeleton"
                    else "minecraft:skeleton_skull", {"rotation": 0})

    furniture = [
        ("minecraft:chest", {"facing": "south"}),
        ("minecraft:trapped_chest", {"facing": "south"}),
        ("minecraft:bell", {"facing": "south", "attachment": "floor"}),
        ("minecraft:decorated_pot", {}),
        ("minecraft:red_shulker_box", {"facing": "up"}),
        ("minecraft:enchanting_table", {}),
    ]
    for column, (name, props) in enumerate(furniture):
        builder.put((16 + column * 2, 1, 16), name, props)

    builder.put((2, 1, 19), "minecraft:red_bed", {"facing": "south", "part": "head"})
    builder.put((2, 1, 18), "minecraft:red_bed", {"facing": "south", "part": "foot"})


def main():
    destination = Path(sys.argv[1]) if len(sys.argv) > 1 else (
        ROOT / "sources" / "render_probe" / "render_probe.nbt"
    )
    builder = Builder((64, 26, 20))
    build(builder)
    builder.save(destination)
    print(f"{destination}: {len(builder.blocks)} blocks, "
          f"{len(builder.entities)} entities, {len(builder.palette)} palette entries")


if __name__ == "__main__":
    main()
