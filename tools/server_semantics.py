import hashlib

from server_sequence import roots, state


DIMENSIONS = {"overworld": ("minecraft:overworld", ""), "nether": ("minecraft:the_nether", "DIM-1"), "end": ("minecraft:the_end", "DIM1")}


def dimension_storage(world, dimension):
    return world / DIMENSIONS[dimension][1]


def in_dimension(commands, dimension):
    if dimension == "overworld":
        return commands
    return ["execute in " + DIMENSIONS[dimension][0] + " run " + command for command in commands]


def preparation(load, dimension):
    if dimension == "overworld":
        return None
    return load, in_dimension([f"execute if loaded {x * 16} 64 {z * 16}" for x, z in SCENARIO["columns"]], dimension)


def edit(point, block, paint=False, upper=None):
    return {"lower": list(point), "upper": list(upper or point), "block": "minecraft:" + block, "paint": paint}


EDITS = [
    edit((503, 42, 15), "air"),
    edit((503, 46, 15), "air"),
    edit((512, 21, 4), "oak_fence", True),
    edit((512, 21, 6), "glass_pane", True),
    edit((512, 21, 8), "cobblestone_wall", True),
    edit((512, 21, 10), "oak_stairs[facing=north]", True),
    edit((512, 21, 12), "rail", True),
    edit((511, 25, 3), "tall_seagrass[half=lower]", True),
    edit((511, 30, 5), "pitcher_crop[age=4,half=lower]", True),
    edit((511, 33, 8), "water[level=0]"),
    edit((510, 64, 4), "glass"),
]
FLUID_BLOCKS = list(dict.fromkeys(["lava[level=0]", "water[level=3]", "lava[level=4]"]
                                + [f"{kind}[level={level}]" for kind in ("water", "lava") for level in range(16)]))
FLUID_CASES = [(500 + 6 * (index % 3), 52 + 20 * (index // 9), 4 + 6 * ((index // 3) % 3), block)
               for index, block in enumerate(FLUID_BLOCKS)]
for x, y, z, block in FLUID_CASES:
    EDITS += [edit((x, y, z), "stone", upper=(x + 4, y + 3, z + 4)),
              edit((x + 1, y + 1, z + 1), "air", upper=(x + 3, y + 3, z + 3)),
              edit((x + 2, y + 1, z + 2), block)]
SCENARIO = {"columns": [[31, 0], [32, 0], [31, 1], [32, 1]], "block": [510, 64, 4],
            "parentTag": "unused", "offset": [0, 0, 0], "edits": EDITS}


def console(action, dimension="overworld"):
    load = ["forceload add 496 0 527 31", "gamerule randomTickSpeed 0", "gamerule doMobSpawning false",
            "gamerule doWeatherCycle false", "gamerule doDaylightCycle false", "weather clear", "time set day"]
    seed = ["kill @e", "fill 500 40 10 507 46 21 minecraft:stone", "fill 501 41 11 506 45 20 minecraft:air",
            "setblock 503 42 15 minecraft:glowstone", "fill 508 20 2 516 20 14 minecraft:stone",
            "setblock 511 21 4 minecraft:oak_fence", "setblock 511 21 6 minecraft:glass_pane",
            "setblock 511 21 8 minecraft:cobblestone_wall", "setblock 511 21 10 minecraft:oak_stairs[facing=east]",
            "setblock 511 21 12 minecraft:rail", "fill 509 24 2 514 27 4 minecraft:stone",
            "fill 510 25 3 513 26 3 minecraft:water[level=0]", "setblock 511 29 5 minecraft:farmland[moisture=7]",
            "fill 509 32 6 516 34 10 minecraft:stone", "fill 510 33 7 515 34 9 minecraft:air",
            "setblock 510 64 4 minecraft:stone"]
    if dimension != "overworld":
        enclosure = ["fill 496 0 0 496 127 31 minecraft:stone", "fill 527 0 0 527 127 31 minecraft:stone",
                     "fill 496 0 0 527 127 0 minecraft:stone", "fill 496 0 31 527 127 31 minecraft:stone",
                     "fill 496 0 0 527 0 31 minecraft:stone", "fill 496 127 0 527 127 31 minecraft:stone"]
        enclosure += [f"fill 497 {y} 1 526 {min(y + 31, 126)} 30 minecraft:air" for y in range(1, 127, 32)]
        seed = enclosure + ["setblock 511 28 5 minecraft:glowstone"] + seed
    conditions = ["execute if block 510 64 4 minecraft:" + ("stone" if action == "create" else "glass")]
    if action == "check":
        conditions.append("execute if block 510 33 7 minecraft:water")
        for x, y, z, block in FLUID_CASES:
            point = (x + 1, y + 1, z + 1) if block.endswith("[level=0]") else (x + 2, y + 1, z + 2)
            settled = block.split("[")[0] if block.endswith("[level=0]") else "air"
            conditions.append("execute if block " + " ".join(map(str, point)) + " minecraft:" + settled)
    return in_dimension(load, dimension), in_dimension(seed, dimension), in_dimension(conditions, dimension)


def reference_commands(dimension="overworld"):
    commands = []
    for item in EDITS:
        area = item["lower"] if item["lower"] == item["upper"] else item["lower"] + item["upper"]
        command = "setblock" if item["lower"] == item["upper"] else "fill"
        commands.append(command + " " + " ".join(map(str, area)) + " " + item["block"])
    commands += ["setblock 511 26 3 minecraft:tall_seagrass[half=upper]",
                 "setblock 511 31 5 minecraft:pitcher_crop[age=4,half=upper]"]
    return in_dimension(commands, dimension)


def verify_before_ticks(world):
    terrain = roots(world, "region")
    cache = {}
    digest = hashlib.sha256()
    for x, y, z, block in FLUID_CASES:
        point = (x + 2, y + 1, z + 2)
        kind, level = block[:-1].split("[level=")
        expected = ("minecraft:" + kind, (("level", level),))
        actual = block_state(terrain, point, cache)
        if actual != expected:
            raise ValueError(f"Saved fluid differs before ticking at {point}: {actual}; expected {expected}")
        digest.update(f"{point}:{actual!r}\n".encode())
    return {"fluid_states_checked": len(FLUID_CASES), "states_sha256": digest.hexdigest(), "reader": "independent Python Anvil/NBT"}


def compare(edited, reference):
    actual, expected = roots(edited, "region"), roots(reference, "region")
    cache_a, cache_b = {}, {}
    checked = 0
    for y in range(20, 116):
        for z in range(2, 22):
            for x in range(500, 517):
                point = (x, y, z)
                a, b = block_state(actual, point, cache_a), block_state(expected, point, cache_b)
                if a != b:
                    raise ValueError(f"Game semantics differ at {point}: Structura {a}; vanilla {b}")
                checked += 1
    channels = 0
    digest = hashlib.sha256()
    for address in map(tuple, SCENARIO["columns"]):
        a, b = actual[address], expected[address]
        if a.get("isLightOn") != (1, 1) or b.get("isLightOn") != (1, 1):
            raise ValueError(f"Minecraft did not complete lighting at {address}")
        sections_a = {section["Y"][1]: section for section in a["sections"][1][1]}
        sections_b = {section["Y"][1]: section for section in b["sections"][1][1]}
        for y in sorted(sections_a.keys() | sections_b.keys()):
            for name in ("SkyLight", "BlockLight"):
                light_a = bytes(value & 255 for value in sections_a.get(y, {}).get(name, (7, bytes(2048)))[1])
                light_b = bytes(value & 255 for value in sections_b.get(y, {}).get(name, (7, bytes(2048)))[1])
                if len(light_a) != 2048 or light_a != light_b:
                    raise ValueError(f"Physical relight differs at {address}, section {y}, {name}")
                channels += 1
                digest.update(light_a)
    fluids = []
    for x, y, z, block in FLUID_CASES:
        point = (x + 2, y + 1, z + 2)
        name, properties = block_state(expected, point, cache_b)
        occupied = sum(block_state(expected, (cx, y + 1, cz), cache_b)[0] in {"minecraft:water", "minecraft:lava"}
                       for cx in range(x + 1, x + 4) for cz in range(z + 1, z + 4))
        if block.endswith("[level=0]"):
            if name != "minecraft:" + block.split("[")[0] or dict(properties).get("level") != "0" or occupied <= 1:
                raise ValueError("The native source fluid did not spread through its isolated tray: " + block)
        elif name != "minecraft:air" or occupied:
            raise ValueError("The native flowing fluid did not drain from its isolated tray: " + block)
        fluids.append({"placed": "minecraft:" + block, "center": point, "settled": name,
                       "properties": dict(properties), "occupied_cells": occupied})
    return {"blocks_checked": checked, "light_channels_checked": channels, "light_sha256": digest.hexdigest(), "fluid_cases": fluids,
            "reader": "independent Python Anvil/NBT", "reference": "vanilla setblock and game ticks"}


def block_state(terrain, point, cache):
    root = terrain[(point[0] // 16, point[2] // 16)]
    if not any(section["Y"][1] == point[1] // 16 for section in root["sections"][1][1]):
        return "minecraft:air", ()
    return state(terrain, point, cache)


