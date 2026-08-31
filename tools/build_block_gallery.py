#!/usr/bin/env python3
"""Grid of blocks, each repeated a few times in height, for visually
spot-checking render_hero.py's texturing/geometry without hunting through
a real structure. Every real (non-air) vanilla block appears at least once --
CURATED below pins specific property combinations worth testing on purpose
(a facing, a stair corner shape...); every other block is auto-appended
plain, just to confirm it resolves to something at all."""
import argparse
import json

from structura_core import save_structure
from structura_core.version import DATA_VERSION
from structura_render.assets import ASSETS

BLOCKSTATES = ASSETS / "blockstates"
EXCLUDED = {"air", "cave_air", "void_air"}

CURATED = [
    "minecraft:oak_planks", "minecraft:stone_bricks", "minecraft:cobblestone",
    "minecraft:grass_block", "minecraft:dirt_path", "minecraft:oak_log",
    "minecraft:oak_leaves", "minecraft:glass", "minecraft:white_wool",
    "minecraft:oak_slab[type=bottom]", "minecraft:oak_slab[type=top]",
    "minecraft:oak_slab[type=double]",
    "minecraft:cobblestone_stairs[facing=east,half=bottom,shape=straight]",
    "minecraft:cobblestone_stairs[facing=west,half=bottom,shape=straight]",
    "minecraft:cobblestone_stairs[facing=north,half=bottom,shape=straight]",
    "minecraft:cobblestone_stairs[facing=south,half=bottom,shape=straight]",
    "minecraft:cobblestone_stairs[facing=east,half=top,shape=straight]",
    "minecraft:cobblestone_stairs[facing=east,half=bottom,shape=inner_left]",
    "minecraft:cobblestone_stairs[facing=east,half=bottom,shape=outer_right]",
    "minecraft:furnace[facing=east,lit=false]", "minecraft:furnace[facing=south,lit=false]",
    "minecraft:chest[facing=north,type=single]",
    "minecraft:skeleton_skull[rotation=0]",
    "minecraft:red_bed[facing=north,part=head]",
    "minecraft:white_banner[rotation=0]",
    "minecraft:potted_dandelion", "minecraft:tube_coral_wall_fan[facing=north]",
    "minecraft:decorated_pot[facing=north]",
    "minecraft:oak_sign[rotation=0,waterlogged=false]",
    "minecraft:oak_wall_sign[facing=north,waterlogged=false]",
    "minecraft:oak_hanging_sign[attached=false,facing=north,rotation=0,waterlogged=false]",
    "minecraft:chiseled_bookshelf[facing=north,slot_0_occupied=false,slot_1_occupied=false,slot_2_occupied=false,slot_3_occupied=false,slot_4_occupied=false,slot_5_occupied=false]",
    "minecraft:oak_door[facing=east,half=lower,hinge=left,open=false,powered=false]",
    "minecraft:oak_trapdoor[facing=north,half=bottom,open=false,powered=false,waterlogged=false]",
    "minecraft:sweet_berry_bush[age=3]",
    "minecraft:brown_shulker_box[facing=up]",
    "minecraft:short_grass", "minecraft:fern", "minecraft:poppy",
    "minecraft:dandelion", "minecraft:oak_sapling", "minecraft:lilac[half=lower]",
    "minecraft:lilac[half=upper]", "minecraft:dead_bush",
    "minecraft:torch",
    "minecraft:wall_torch[facing=east]", "minecraft:wall_torch[facing=west]",
    "minecraft:wall_torch[facing=north]", "minecraft:wall_torch[facing=south]",
    "minecraft:oak_fence", "minecraft:glass_pane", "minecraft:iron_bars",
    "minecraft:cobblestone_wall", "minecraft:mossy_cobblestone_wall",
    "minecraft:fire[age=0,east=false,north=false,south=false,up=false,west=false]",
    "minecraft:redstone_wire[east=none,north=none,power=0,south=none,west=none]",
]


def condition_props(condition):
    if "OR" in condition:
        return condition_props(condition["OR"][0])
    if "AND" in condition:
        return {
            key: value
            for part in condition["AND"]
            for key, value in condition_props(part).items()
        }
    return {key: str(value).split("|")[0] for key, value in condition.items()}


def representative(path):
    state = json.loads(path.read_text())
    if "variants" in state:
        key = next(iter(state["variants"]))
        props = dict(pair.split("=", 1) for pair in key.split(",")) if key else {}
    else:
        props = {}
        for part in state.get("multipart", ()):
            for key, value in condition_props(part.get("when", {})).items():
                props.setdefault(key, value)
    suffix = ",".join(f"{key}={value}" for key, value in props.items())
    return f"minecraft:{path.stem}" + (f"[{suffix}]" if suffix else "")


def all_blocks():
    curated_names = {entry.split("[")[0] for entry in CURATED}
    remaining = sorted(
        representative(path)
        for path in BLOCKSTATES.glob("*.json")
        if path.stem not in EXCLUDED and f"minecraft:{path.stem}" not in curated_names
    )
    return CURATED + remaining


BLOCKS = all_blocks()


class BlankSource:
    def __init__(self):
        self.data_version = DATA_VERSION
        self.palette_raw = []
        self.palette = []
        self.present = {}
        self.block_nbt = {}
        self.entities = []


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("dst")
    parser.add_argument("--repeats", type=int, default=1)
    parser.add_argument("--gap", type=int, default=1)
    parser.add_argument("--cols", type=int, default=32)
    parser.add_argument("--spacing", type=int, default=3)
    args = parser.parse_args()

    rows = -(-len(BLOCKS) // args.cols)
    size = (args.cols * args.spacing, args.repeats * (1 + args.gap), rows * args.spacing)

    additions = []
    for i, block in enumerate(BLOCKS):
        x = (i % args.cols) * args.spacing
        z = (i // args.cols) * args.spacing
        for r in range(args.repeats):
            additions.append(((x, r * (1 + args.gap), z), block))

    block_count = save_structure(BlankSource(), args.dst, size, (0, 0, 0), additions)
    print(f"size={size} blocks={block_count} types={len(BLOCKS)}")


if __name__ == "__main__":
    main()
