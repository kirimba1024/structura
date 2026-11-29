import gzip
import hashlib

from server_sequence import roots
from server_semantics import block_state, edit
from world_contracts import decode


WORLD_VERSIONS = {"1.20.4": 3700, "1.20.5": 3837, "1.21.1": 3955}


def plant(block, soil="dirt", paired=False, water=False, attachment=None):
    return {"block": block, "soil": soil, "paired": paired, "water": water, "attachment": attachment}


CASES = [
    *[plant(name + "[half=lower]", paired=True) for name in
      ["sunflower", "lilac", "rose_bush", "peony", "tall_grass", "large_fern", "pitcher_plant"]],
    plant("small_dripleaf[half=lower,facing=north]", "clay", paired=True),
    *[plant(f"pitcher_crop[age={age},half=lower]", "farmland[moisture=7]", paired=age >= 3) for age in [0, 3, 4]],
    *[plant(name + f"[age={age}]", "farmland[moisture=7]") for name, age in
      [("wheat", 7), ("carrots", 7), ("potatoes", 7), ("beetroots", 3)]],
    plant("sweet_berry_bush[age=3]"), plant("nether_wart[age=3]", "soul_sand"),
    plant("seagrass", water=True), plant("kelp[age=25]", water=True),
    plant("sugar_cane[age=0]", "sand", attachment="water"), plant("cactus[age=0]", "sand"),
    plant("lily_pad", "water[level=0]"), plant("bamboo[age=0,leaves=none,stage=0]"),
    plant("red_mushroom", "mycelium"), plant("crimson_fungus", "crimson_nylium"), plant("warped_fungus", "warped_nylium"),
    plant("vine[east=true]", attachment="east"), plant("glow_lichen[up=true]", attachment="ceiling"),
    plant("hanging_roots", attachment="dirt_ceiling"), plant("torch", "stone"),
    plant("wall_torch[facing=west]", "stone", attachment="east"), plant("lantern[hanging=true]", "stone", attachment="ceiling"),
]
for index, case in enumerate(CASES):
    case["point"] = (499 + 6 * (index % 5), 64 + 16 * (index // 25), 3 + 6 * ((index // 5) % 5))

EDITS = [edit((526, 64, 30), "glass")] + [edit(case["point"], case["block"], True) for case in CASES]
SCENARIO = {"columns": [[31, 0], [32, 0], [31, 1], [32, 1]], "block": [526, 64, 30],
            "parentTag": "unused", "offset": [0, 0, 0], "edits": EDITS}


def placed_states():
    for case in CASES:
        yield case["point"], case["block"]
        if case["paired"]:
            x, y, z = case["point"]
            yield (x, y + 1, z), case["block"].replace("half=lower", "half=upper")


def pulse():
    commands = []
    for case in CASES:
        x, y, z = case["point"]
        commands += [f"setblock {x - 1} {y} {z} minecraft:structure_void",
                     f"setblock {x - 1} {y} {z} minecraft:" + ("stone" if case["water"] else "air")]
    return commands


def preparation(load, dimension):
    return load, [f"execute if loaded {x * 16} 64 {z * 16}" for x, z in SCENARIO["columns"]]


def console(action, dimension="overworld"):
    if dimension != "overworld":
        raise ValueError("The plant/support corpus requires the Overworld")
    load = ["forceload add 496 0 527 31", "gamerule randomTickSpeed 0", "gamerule doMobSpawning false",
            "gamerule doWeatherCycle false", "gamerule doDaylightCycle false", "weather clear", "time set day"]
    seed = ["kill @e", "fill 496 63 0 527 63 31 minecraft:stone", "fill 496 64 0 527 79 31 minecraft:air",
            "fill 496 80 0 527 95 31 minecraft:air"]
    for case in CASES:
        x, y, z = case["point"]
        seed += [f"setblock {x} {y - 2} {z} minecraft:stone", f"setblock {x} {y - 1} {z} minecraft:" + case["soil"]]
        if case["water"]:
            seed += [f"fill {x - 1} {y} {z - 1} {x + 1} {y + 2} {z + 1} minecraft:stone",
                     f"fill {x} {y} {z} {x} {y + 2} {z} minecraft:water[level=0]"]
        if case["attachment"] == "water":
            seed.append(f"setblock {x + 1} {y - 1} {z} minecraft:water[level=0]")
        if case["attachment"] == "east":
            seed.append(f"setblock {x + 1} {y} {z} minecraft:stone")
        if case["attachment"] in ["ceiling", "dirt_ceiling"]:
            block = "dirt" if case["attachment"] == "dirt_ceiling" else "stone"
            seed.append(f"setblock {x} {y + 1} {z} minecraft:{block}")
    seed.append("setblock 526 64 30 minecraft:stone")
    conditions = ["execute if block 526 64 30 minecraft:" + ("stone" if action == "create" else "glass")]
    if action == "create":
        for case in CASES:
            x, y, z = case["point"]
            conditions.append(f"execute if block {x} {y - 1} {z} minecraft:" + case["soil"])
    else:
        conditions += ["execute if block " + " ".join(map(str, point)) + " minecraft:" + block for point, block in placed_states()]
    return load, seed if action == "create" else pulse(), conditions


def reference_commands(dimension="overworld"):
    commands = ["setblock 526 64 30 minecraft:glass"]
    commands += ["setblock " + " ".join(map(str, point)) + " minecraft:" + block for point, block in placed_states()]
    return commands + pulse()


def verify_version(world, version):
    expected = (3, WORLD_VERSIONS[version])
    with gzip.open(world / "level.dat", "rb") as file:
        data = file.read((16 << 20) + 1)
    if len(data) > 16 << 20:
        raise ValueError("Plant corpus level.dat exceeds the decoded metadata limit")
    metadata = decode(data).get("Data")
    if metadata is None or metadata[0] != 10 or metadata[1].get("DataVersion") != expected:
        raise ValueError(f"Plant corpus level.dat must use DataVersion {expected[1]} for Java {version}")
    terrain = roots(world, "region", SCENARIO["columns"])
    columns = {tuple(column) for column in SCENARIO["columns"]}
    if set(terrain) != columns or any(root.get("DataVersion") != expected for root in terrain.values()):
        raise ValueError(f"Every plant corpus column must use DataVersion {expected[1]} for Java {version}")
    return {"data_version": expected[1], "columns": len(columns)}


def verify_before_ticks(world):
    terrain = roots(world, "region")
    cache = {}
    digest = hashlib.sha256()
    count = 0
    for point, block in placed_states():
        name, _, raw = block.partition("[")
        properties = dict(value.split("=") for value in raw.rstrip("]").split(",")) if raw else {}
        actual = block_state(terrain, point, cache)
        if actual[0] != "minecraft:" + name or any(dict(actual[1]).get(key) != value for key, value in properties.items()):
            raise ValueError(f"Plant/support state differs before ticking at {point}: {actual}; expected {block}")
        digest.update(f"{point}:{actual!r}\n".encode())
        count += 1
    return {"plant_states_checked": count, "cases": len(CASES), "states_sha256": digest.hexdigest(), "reader": "independent Python Anvil/NBT"}


def compare(edited, reference):
    actual, expected = roots(edited, "region"), roots(reference, "region")
    cache_a, cache_b = {}, {}
    checked = 0
    for y in range(61, 84):
        for z in range(32):
            for x in range(496, 528):
                point = (x, y, z)
                a, b = block_state(actual, point, cache_a), block_state(expected, point, cache_b)
                if a != b:
                    raise ValueError(f"Plant/support game result differs at {point}: Structura {a}; vanilla {b}")
                checked += 1
    retained = verify_before_ticks(reference)
    return {"blocks_checked": checked, "retained_plants": retained, "reader": "independent Python Anvil/NBT",
            "reference": "vanilla setblock, neutral west-neighbor pulse, at least 200 game ticks; random ticks disabled"}
