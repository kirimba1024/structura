#!/usr/bin/env python3
import argparse
import sys
from pathlib import Path

from amulet_nbt import ByteTag, CompoundTag, IntTag, ListTag, StringTag

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from structura_render.entities import (
    LEGACY_COMPAT_ENTITY_TYPES,
    SUPPORTED_ENTITY_TYPES,
    VANILLA_CREATURE_RIG_TYPES_26_2,
    painting_size,
)
from structura_render.assets import ASSETS, DATA
from structura_render.entity_models import BABY_LAYERS
from structure_builder import (
    StructureBuilder as Builder,
    item_stack,
    message,
    sign_nbt,
)

FLOOR = "minecraft:stone"
WALL = "minecraft:smooth_stone"
WOODS = ("oak", "spruce", "birch", "dark_oak")
LINES = (
    ("plain ascii", "second line", "", "fourth"),
    ("Привет мир", "ЁЖИК щука", "Ångström", "mixed ЖЖ"),
    ("colour", "and glow", "", ""),
)

TRANSPORT = frozenset(
    kind for kind in SUPPORTED_ENTITY_TYPES
    if kind.endswith(("_boat", "_raft", "_minecart")) or kind in {"boat", "minecart"}
)
PROJECTILES = frozenset({
    "arrow", "breeze_wind_charge", "dragon_fireball", "egg", "ender_pearl",
    "evoker_fangs", "experience_bottle", "experience_orb", "eye_of_ender",
    "fireball", "firework_rocket", "fishing_bobber", "llama_spit", "potion",
    "lingering_potion", "shulker_bullet", "small_fireball", "snowball",
    "spectral_arrow", "splash_potion", "trident", "wind_charge", "wither_skull",
})
DECORATIONS = frozenset({
    "armor_stand", "block_display", "falling_block", "glow_item_frame", "item",
    "item_display", "item_frame", "mannequin", "painting", "player", "text_display",
})
PAD_BY_GROUP = {
    "creature": "minecraft:smooth_quartz",
    "transport": "minecraft:waxed_copper_block",
    "projectile": "minecraft:polished_blackstone",
    "decoration": "minecraft:prismarine_bricks",
    "technical": "minecraft:stone_bricks",
    "legacy": "minecraft:red_nether_bricks",
}


def entity_group(kind):
    if kind in LEGACY_COMPAT_ENTITY_TYPES:
        return "legacy"
    if kind in VANILLA_CREATURE_RIG_TYPES_26_2:
        return "creature"
    if kind in TRANSPORT:
        return "transport"
    if kind in PROJECTILES:
        return "projectile"
    if kind in DECORATIONS:
        return "decoration"
    return "technical"


def entity_fixture(kind):
    if kind in {"item", "item_display"}:
        return {"Item" if kind == "item" else "item": item_stack("diamond_sword")}
    if kind in {"item_frame", "glow_item_frame"}:
        return {"Item": item_stack("apple"), "ItemRotation": IntTag(1)}
    if kind == "painting":
        return {"variant": StringTag("minecraft:aztec")}
    if kind in {"block_display", "falling_block"}:
        return {"block_state": CompoundTag({"Name": StringTag("minecraft:emerald_block")})}
    if kind == "armor_stand":
        return {"ShowArms": ByteTag(1), "HandItems": ListTag([item_stack("apple"), item_stack("air", 0)])}
    if kind in {"boat", "chest_boat"}:
        return {"Type": StringTag("spruce")}
    return {}


def label_lines(kind):
    words = kind.split("_")
    if len(words) <= 4:
        return tuple(words)
    return tuple(words[:3] + ["_".join(words[3:])])


def banner_nbt(layers):
    return CompoundTag({"patterns": ListTag([
        CompoundTag({
            "pattern": StringTag(f"minecraft:{pattern}"),
            "color": StringTag(colour),
        })
        for pattern, colour in layers
    ])})


def painting_variants():
    if DATA is None:
        raise RuntimeError(
            "painting registry unavailable; point STRUCTURA_MINECRAFT_ASSETS at an "
            "extracted assets/minecraft directory with adjacent data/minecraft"
        )
    registry = DATA / "painting_variant"
    if not registry.is_dir():
        raise RuntimeError(f"painting registry is missing: {registry}")
    found = []
    for path in sorted(registry.glob("*.json")):
        size = painting_size(path.stem)
        if size is not None:
            found.append((size[1], size[0], path.stem))
    if not found:
        raise RuntimeError(f"painting registry contains no renderable variants: {registry}")
    return [(name, wide, tall) for tall, wide, name in sorted(found, reverse=True)]


def build_features(builder):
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

    framed = (("item_frame", "diamond_sword", 1), ("glow_item_frame", "apple", 7))
    for column, (kind, item, rotation) in enumerate(framed):
        builder.entity(f"minecraft:{kind}", (24 + column * 2, 2, wall_z), 0, {
            "Item": CompoundTag({"id": StringTag(f"minecraft:{item}"), "count": IntTag(1)}),
            "ItemRotation": IntTag(rotation),
        })

    heads = ("skeleton", "wither_skeleton", "zombie", "creeper", "piglin", "player")
    for column, head in enumerate(heads):
        x = 2 + column * 2
        suffix = 'skull' if head in {'skeleton', 'wither_skeleton'} else 'head'
        builder.put((x, 1, 16), f"minecraft:{head}_{suffix}", {"rotation": 0})

    furniture = [
        ("minecraft:chest", {"facing": "south"}),
        ("minecraft:trapped_chest", {"facing": "south"}),
        ("minecraft:bell", {"facing": "south", "attachment": "floor"}),
        ("minecraft:decorated_pot", {}),
        ("minecraft:conduit", {}),
        ("minecraft:red_shulker_box", {"facing": "up"}),
        ("minecraft:enchanting_table", {}),
    ]
    for column, (name, props) in enumerate(furniture):
        nbt = None
        if name == "minecraft:decorated_pot":
            nbt = CompoundTag({"sherds": ListTag([
                StringTag("minecraft:angler_pottery_sherd"), StringTag("minecraft:brick"),
                StringTag("minecraft:archer_pottery_sherd"), StringTag("minecraft:brick"),
            ])})
        builder.put((16 + column * 2, 1, 16), name, props, nbt)

    builder.put((2, 1, 19), "minecraft:red_bed", {"facing": "south", "part": "head"})
    builder.put((2, 1, 18), "minecraft:red_bed", {"facing": "south", "part": "foot"})

    builder.entity("minecraft:armor_stand", (8, 1, 21), extra={
        "ShowArms": ByteTag(1),
        "HandItems": ListTag([item_stack("diamond_sword"), item_stack("apple")]),
        "ArmorItems": ListTag([
            item_stack("diamond_boots"), item_stack("diamond_leggings"),
            item_stack("diamond_chestplate"), item_stack("diamond_helmet"),
        ]),
    }, exact=True)
    builder.entity(
        "minecraft:item", (12, 1, 20), extra={"Item": item_stack("apple")}, exact=True,
    )
    builder.entity(
        "minecraft:item_frame", (34, 1, 18),
        extra={"Facing": ByteTag(1), "Item": item_stack("filled_map")},
    )
    builder.put((37, 6, 18), "minecraft:smooth_stone")
    builder.entity(
        "minecraft:glow_item_frame", (37, 5, 18),
        extra={"Facing": ByteTag(0), "Item": item_stack("diamond")},
    )


def build_catalog(builder):
    for index, (group, pad) in enumerate(PAD_BY_GROUP.items()):
        x = 18 + index * 7
        builder.put((x, 1, 20), pad)
        builder.put(
            (x, 2, 20), "minecraft:oak_sign", {"rotation": 0},
            sign_nbt(message((group,), "black")),
        )

    oversized = {"ender_dragon", "giant"}
    group_order = {name: index for index, name in enumerate(PAD_BY_GROUP)}
    catalog = sorted(
        SUPPORTED_ENTITY_TYPES - oversized,
        key=lambda kind: (group_order[entity_group(kind)], kind),
    )
    placed = set()
    for index, kind in enumerate(catalog):
        cell_x, cell_z = 1 + index % 16 * 4, 23 + index // 16 * 4
        pad = PAD_BY_GROUP[entity_group(kind)]
        for x in range(cell_x, cell_x + 3):
            for z in range(cell_z, cell_z + 3):
                builder.put((x, 1, z), pad)
        builder.put(
            (cell_x + 1, 2, cell_z + 2), "minecraft:oak_sign",
            {"rotation": 0}, sign_nbt(message(label_lines(kind), "black")),
        )
        builder.entity(
            f"minecraft:{kind}", (cell_x + 1.5, 2, cell_z + .85),
            extra=entity_fixture(kind), exact=True,
        )
        placed.add(kind)

    for kind, center_x in (("ender_dragon", 15), ("giant", 35)):
        half_width = 6 if kind == "ender_dragon" else 4
        for x in range(center_x - half_width, center_x + half_width + 1):
            for z in range(65, 74):
                builder.put((x, 1, z), PAD_BY_GROUP["creature"])
        builder.put(
            (center_x, 2, 73), "minecraft:oak_sign", {"rotation": 0},
            sign_nbt(message(label_lines(kind), "black")),
        )
        builder.entity(
            f"minecraft:{kind}", (center_x + .5, 2, 68.5),
            extra=entity_fixture(kind), exact=True,
        )
        placed.add(kind)

    assert placed == SUPPORTED_ENTITY_TYPES


def build(builder):
    build_features(builder)
    build_catalog(builder)


def chunks(values, size):
    values = list(values)
    return [values[index:index + size] for index in range(0, len(values), size)]


def build_entity_page(entries, *, columns=6, height=8):
    rows = max(1, -(-len(entries) // columns))
    builder = Builder((columns * 4 + 2, height, rows * 4 + 2))
    for x in range(builder.size[0]):
        for z in range(builder.size[2]):
            builder.put((x, 0, z), FLOOR)
    for index, (label, kind, extra) in enumerate(entries):
        cell_x, cell_z = 1 + index % columns * 4, 1 + index // columns * 4
        pad = PAD_BY_GROUP[entity_group(kind)]
        for x in range(cell_x, cell_x + 3):
            for z in range(cell_z, cell_z + 3):
                builder.put((x, 1, z), pad)
        builder.put(
            (cell_x + 1, 2, cell_z + 2), "minecraft:oak_sign", {"rotation": 0},
            sign_nbt(message(label_lines(label), "black")),
        )
        fixture = {**entity_fixture(kind), **extra}
        builder.entity(
            f"minecraft:{kind}", (cell_x + 1.5, 2, cell_z + .8),
            extra=fixture, exact=True,
        )
    return builder


def mob_variant_entries():
    entries = [
        (f"{kind}_baby", kind, {"Age": IntTag(-24000)})
        for kind in sorted(BABY_LAYERS & VANILLA_CREATURE_RIG_TYPES_26_2)
    ]
    numeric = {
        "axolotl": ("Variant", range(1, 5)),
        "cat": ("CatType", range(1, 11)),
        "horse": ("Variant", range(1, 7)),
        "llama": ("Variant", range(1, 4)),
        "parrot": ("Variant", range(1, 5)),
        "rabbit": ("RabbitType", (*range(1, 6), 99)),
        "trader_llama": ("Variant", range(1, 4)),
    }
    for kind, (key, values) in numeric.items():
        entries.extend(
            (f"{kind}_{value}", kind, {key: IntTag(value)}) for value in values
        )
    named = {
        "chicken": ("cold", "warm"),
        "cow": ("cold", "warm"),
        "fox": ("snow",),
        "frog": ("cold", "warm"),
        "mooshroom": ("brown",),
        "pig": ("cold", "warm"),
        "wolf": ("ashen", "black", "chestnut", "rusty", "snowy", "spotted", "striped", "woods"),
        "zombie_nautilus": ("coral",),
    }
    for kind, variants in named.items():
        key = "Type" if kind == "mooshroom" else "variant"
        entries.extend(
            (f"{kind}_{variant}", kind, {key: StringTag(f"minecraft:{variant}")})
            for variant in variants
        )
    return entries


def object_variant_entries():
    entries = [
        (f"frame_rot_{rotation}", "item_frame", {
            "Facing": ByteTag(3), "Item": item_stack("diamond_sword"),
            "ItemRotation": IntTag(rotation),
        })
        for rotation in range(8)
    ]
    entries.extend(
        (f"glow_frame_face_{facing}", "glow_item_frame", {
            "Facing": ByteTag(facing), "Item": item_stack("apple"),
        })
        for facing in range(6)
    )
    entries.extend((
        ("armor_stand_plain", "armor_stand", {}),
        ("armor_stand_arms", "armor_stand", {"ShowArms": ByteTag(1)}),
        ("armor_stand_small", "armor_stand", {
            "Small": ByteTag(1), "ShowArms": ByteTag(1),
        }),
        ("armor_stand_no_base", "armor_stand", {
            "NoBasePlate": ByteTag(1), "ShowArms": ByteTag(1),
        }),
    ))
    return entries


def build_pattern_page(entries, *, banner):
    columns = 6
    rows = max(1, -(-len(entries) // columns))
    builder = Builder((columns * 4 + 2, 5, rows * 4 + 2))
    for x in range(builder.size[0]):
        for z in range(builder.size[2]):
            builder.put((x, 0, z), FLOOR)
    for index, name in enumerate(entries):
        x, z = 2 + index % columns * 4, 1 + index // columns * 4
        for px in range(x - 1, x + 2):
            for pz in range(z, z + 3):
                builder.put((px, 1, pz), "minecraft:waxed_copper_block")
        if banner:
            builder.put(
                (x, 2, z), "minecraft:white_banner", {"rotation": 0},
                banner_nbt([(name, "red")]),
            )
        else:
            sherd = StringTag(f"minecraft:{name}_pottery_sherd")
            builder.put(
                (x, 2, z), "minecraft:decorated_pot", {},
                CompoundTag({"sherds": ListTag([sherd, sherd, sherd, sherd])}),
            )
        builder.put(
            (x, 2, z + 2), "minecraft:oak_sign", {"rotation": 0},
            sign_nbt(message(label_lines(name), "black")),
        )
    return builder


def build_painting_page(entries):
    columns = 4
    rows = max(1, -(-len(entries) // columns))
    builder = Builder((columns * 8, 8, rows * 7 + 1))
    for x in range(builder.size[0]):
        for z in range(builder.size[2]):
            builder.put((x, 0, z), FLOOR)
    for index, (variant, wide, tall) in enumerate(entries):
        center_x = 4 + index % columns * 8
        wall_z = 2 + index // columns * 7
        for x in range(center_x - 3, center_x + 4):
            for y in range(1, 7):
                builder.put((x, y, wall_z), WALL)
        builder.entity(
            "minecraft:painting", (center_x, 3, wall_z), 0,
            {"variant": StringTag(f"minecraft:{variant}")},
        )
        builder.put(
            (center_x, 1, wall_z + 2), "minecraft:oak_sign", {"rotation": 0},
            sign_nbt(message(label_lines(variant), "black")),
        )
    return builder


def build_large_entity_page(kind):
    size = (24, 18, 24) if kind == "giant" else (28, 12, 28)
    builder = Builder(size)
    center = (size[0] // 2, 2 if kind == "giant" else 4, size[2] // 2)
    for x in range(2, size[0] - 2):
        for z in range(2, size[2] - 2):
            builder.put((x, 0, z), FLOOR)
    builder.put(
        (size[0] // 2, 1, size[2] - 3), "minecraft:oak_sign", {"rotation": 0},
        sign_nbt(message(label_lines(kind), "black")),
    )
    builder.entity(f"minecraft:{kind}", center, extra=entity_fixture(kind), exact=True)
    return builder


def write_pages(directory):
    directory.mkdir(parents=True, exist_ok=True)
    pages = [("01_features", Builder((64, 26, 24)))]
    build_features(pages[0][1])

    oversized = {"ender_dragon", "giant"}
    covered = set()
    number = 2
    for group in PAD_BY_GROUP:
        kinds = sorted(
            kind for kind in SUPPORTED_ENTITY_TYPES - oversized
            if entity_group(kind) == group
        )
        page_size = 18 if group == "creature" else 24
        for page_index, subset in enumerate(chunks(kinds, page_size), start=1):
            entries = [(kind, kind, {}) for kind in subset]
            pages.append((f"{number:02d}_{group}_{page_index}", build_entity_page(entries)))
            number += 1
            covered.update(subset)

    for page_index, subset in enumerate(chunks(mob_variant_entries(), 24), start=1):
        pages.append((f"{number:02d}_mob_variants_{page_index}", build_entity_page(subset)))
        number += 1
    pages.append((f"{number:02d}_object_variants", build_entity_page(object_variant_entries())))
    number += 1

    banner_patterns = sorted(
        path.stem for path in (ASSETS / "textures/entity/banner").glob("*.png")
        if path.stem not in {"base", "banner_base"}
    )
    for page_index, subset in enumerate(chunks(banner_patterns, 24), start=1):
        pages.append((
            f"{number:02d}_banner_patterns_{page_index}",
            build_pattern_page(subset, banner=True),
        ))
        number += 1

    sherds = sorted(
        path.stem.removesuffix("_pottery_pattern")
        for path in (ASSETS / "textures/entity/decorated_pot").glob("*_pottery_pattern.png")
    )
    pages.append((f"{number:02d}_pottery_sherds", build_pattern_page(sherds, banner=False)))
    number += 1

    for page_index, subset in enumerate(chunks(painting_variants(), 12), start=1):
        pages.append((
            f"{number:02d}_paintings_{page_index}", build_painting_page(subset),
        ))
        number += 1

    for kind in ("giant", "ender_dragon"):
        pages.append((f"{number:02d}_{kind}", build_large_entity_page(kind)))
        number += 1
        covered.add(kind)

    assert covered == SUPPORTED_ENTITY_TYPES
    for slug, builder in pages:
        path = directory / f"{slug}.nbt"
        builder.save(path)
        print(f"{path}: {len(builder.blocks)} blocks, {len(builder.entities)} entities")
    return [slug for slug, _ in pages]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("destination", nargs="?", type=Path)
    parser.add_argument("--pages", type=Path)
    args = parser.parse_args()
    destination = args.destination or (
        ROOT / "sources" / "render_probe" / "render_probe.nbt"
    )
    builder = Builder((64, 26, 76))
    build(builder)
    builder.save(destination)
    print(f"{destination}: {len(builder.blocks)} blocks, "
          f"{len(builder.entities)} entities, {len(builder.palette)} palette entries")
    if args.pages:
        write_pages(args.pages)


if __name__ == "__main__":
    main()
