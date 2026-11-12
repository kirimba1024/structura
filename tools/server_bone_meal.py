from collections import Counter
import hashlib
from itertools import product


def bone_meal_cases():
    farmland = "farmland[moisture=7]"
    specs = [(name, f"{name}[age=0]", farmland, [f"{name}[age={age}]"], False)
             for name, age in (("wheat", 7), ("carrots", 7), ("potatoes", 7), ("beetroots", 3))]
    specs += [
        ("sweet_berry_bush", "sweet_berry_bush[age=0]", "dirt", ["sweet_berry_bush[age=3]"], False),
        ("torchflower", "torchflower_crop[age=0]", farmland, ["torchflower"], False),
        ("pitcher", "pitcher_crop[age=0,half=lower]", farmland,
         ["pitcher_crop[age=4,half=lower]", "pitcher_crop[age=4,half=upper]"], False),
        ("cocoa", "cocoa[age=0,facing=east]", "dirt", ["cocoa[age=2,facing=east]"], False),
        ("grass", "short_grass", "dirt", ["tall_grass[half=lower]", "tall_grass[half=upper]"], False),
        ("fern", "fern", "dirt", ["large_fern[half=lower]", "large_fern[half=upper]"], False),
        ("cave_vines", "cave_vines[age=0,berries=false]", "dirt", ["cave_vines[age=0,berries=true]"], False),
        ("nether_wart", "nether_wart[age=0]", "soul_sand", ["nether_wart[age=0]"], True),
        ("sugar_cane", "sugar_cane[age=0]", "sand", ["sugar_cane[age=0]"], True),
        ("mature_wheat", "wheat[age=7]", farmland, ["wheat[age=7]"], True),
    ]
    cases = [{"id": name, "point": [511, 112 + index * 6, 16], "block": block, "soil": soil,
              "result": result, "stopped": stopped, "seeds": [[511, 112 + index * 6, 16]]}
             for index, (name, block, soil, result, stopped) in enumerate(specs)]
    for name, y, width, soil, stem, crown, top in (
        ("oak", -48, 1, "dirt", "oak_log", "oak_leaves", -24),
        ("dark_oak", -16, 2, "dirt", "dark_oak_log", "dark_oak_leaves", 12),
        ("red_mushroom", 16, 1, "mycelium", "mushroom_stem", "red_mushroom_block", 48),
        ("crimson_fungus", 208, 1, "crimson_nylium", "crimson_stem", "nether_wart_block", 246),
        ("warped_fungus", 256, 1, "warped_nylium", "warped_stem", "warped_wart_block", 309),
    ):
        block = name + "_sapling[stage=0]" if name in {"oak", "dark_oak"} else name
        cases.append({"id": name, "point": [511, y, 16], "block": block, "soil": soil,
                      "seeds": [[511 + dx, y, 16 + dz] for dx in range(width) for dz in range(width)],
                      "stem": "minecraft:" + stem, "crown": "minecraft:" + crown,
                      "bounds": [504, y, 9, 519, top, 24], "stopped": False})
    return cases


def bone_meal_edits(case):
    x, y, z = case["point"]
    edits = []

    def put(lower, upper, block, paint=False):
        edits.append({"lower": lower, "upper": upper, "block": "minecraft:" + block, "paint": paint})

    if case["soil"] == "sand":
        put([x - 2, y - 2, z - 2], [x + 2, y - 2, z + 2], "stone")
    put([x - 2, y - 1, z - 2], [x + 2, y - 1, z + 2], case["soil"])
    if case["id"] != "red_mushroom":
        for dx, dz in ((4, 0), (0, 4)):
            put([x + dx, y - 1, z + dz], [x + dx, y - 1, z + dz], "sea_lantern")
    if case["id"] == "cocoa":
        put([x + 1, y, z], [x + 1, y, z], "jungle_log")
    if case["id"] == "cave_vines":
        put([x, y + 1, z], [x, y + 1, z], "stone")
    if case["id"] == "sugar_cane":
        put([x + 1, y - 1, z], [x + 1, y - 1, z], "water[level=0]")
    for point in case["seeds"]:
        put(point, point, case["block"], paint=True)
    for dx, block in ((-3, "observer[facing=east,powered=false]"), (-2, "observer[facing=west,powered=false]"),
                      (-1, "dispenser[facing=east,triggered=false]")):
        point = [x + dx, y, z]
        put(point, point, block, paint=True)
    return edits


def bone_meal_commands(cases):
    setup, ready, pulse = [], [], []
    for case in cases:
        x, y, z = case["point"]
        setup += [f"setblock {x - 3} {y} {z} minecraft:air",
                  f"item replace block {x - 1} {y} {z} container.0 with minecraft:bone_meal 64"]
        ready += [f'execute if data block {x - 1} {y} {z} {{Items:[{{Slot:0b,id:"minecraft:bone_meal",count:64}}]}}']
        ready += [f"execute if block {px} {py} {pz} minecraft:{case['block']}" for px, py, pz in case["seeds"]]
        if case["id"] in {"wheat", "carrots", "potatoes", "beetroots", "torchflower", "pitcher", "mature_wheat", "oak", "dark_oak"}:
            ready += [f"execute positioned {px} {py} {pz} if predicate " +
                      '{condition:"minecraft:location_check",predicate:{light:{light:{min:9}}}}' for px, py, pz in case["seeds"]]
        pulse.append(f"setblock {x - 3} {y} {z} minecraft:observer[facing=east,powered=false]")
    return setup, ready, pulse


def inspect_bone_meal(cases, read, catalog, terrain, grown=False):
    objects = {tuple(node[axis][1] for axis in ("x", "y", "z")): node
               for root in terrain.values() for node in root.get("block_entities", (9, (10, [])))[1][1]}
    ticks = [node for root in terrain.values() for node in root.get("block_ticks", (9, (10, [])))[1][1]]
    reports, validated = [], set()

    def state(point):
        value = read(tuple(point))
        if value not in validated:
            definition = catalog[value[0]]["properties"]
            values = dict(value[1])
            if set(values) != set(definition) or any(v not in definition[k] for k, v in values.items()):
                raise ValueError(f"Invalid bone meal state at {point}: {value}")
            validated.add(value)
        return value

    def expected(block):
        name, _, raw = block.partition("[")
        name = "minecraft:" + name
        values = dict(catalog[name]["defaults"])
        if raw: values.update(item.split("=") for item in raw.rstrip("]").split(","))
        return name, tuple(sorted(values.items()))

    for case in cases:
        x, y, z = case["point"]
        counts, digest, visited = Counter(), hashlib.sha256(), set()

        def inspect(point):
            point = tuple(point)
            value = state(point)
            if point not in visited:
                visited.add(point)
                counts[value[0]] += 1
                digest.update(f"{point}:{value!r}\n".encode())
            return value

        seeds = [inspect(point) for point in case["seeds"]]
        if not grown and any(value != expected(case["block"]) for value in seeds):
            raise ValueError("Bone meal input changed: " + case["id"])
        if "bounds" in case:
            x0, y0, z0, x1, y1, z1 = case["bounds"]
            for point in product(range(x0, x1 + 1), range(y0, y1 + 1), range(z0, z1 + 1)):
                inspect(point)
            if not grown and (counts[case["stem"]] or counts[case["crown"]]):
                raise ValueError("Bone meal input already contains growth: " + case["id"])
            if grown and (counts[case["stem"]] < 4 or counts[case["crown"]] < 4
                          or any(value[0] != case["stem"] for value in seeds)):
                raise ValueError("Bone meal did not produce a complete structure: " + case["id"])
        else:
            for dy, block in enumerate(case["result"]):
                value = inspect((x, y + dy, z))
                wanted = expected(block if grown else case["block"] if dy == 0 else "air")
                if value != wanted:
                    raise ValueError(f"Bone meal differs: {case['id']}, {value}, expected {wanted}")
        machines = [inspect((x + dx, y, z)) for dx in (-3, -2, -1)]
        if any(value[0] != "minecraft:observer" or dict(value[1])["facing"] != facing
               for value, facing in zip(machines[:2], ("east", "west"))):
            raise ValueError("Bone meal clock is disconnected: " + case["id"])
        if machines[2][0] != "minecraft:dispenser" or dict(machines[2][1])["facing"] != "east":
            raise ValueError("Bone meal dispenser points away from its input: " + case["id"])
        if grown and dict(machines[2][1])["triggered"] != dict(machines[1][1])["powered"]:
            raise ValueError("Bone meal dispenser is not powered by its clock: " + case["id"])
        remaining, clock_ticks = None, []
        if grown:
            clock_ticks = [node["t"][1] for node in ticks if node.get("i") == (8, "minecraft:observer")
                           and tuple(node[axis][1] for axis in ("x", "y", "z")) in {(x - 3, y, z), (x - 2, y, z)}]
            if not clock_ticks or any(not 0 <= delay <= 4 for delay in clock_ticks):
                raise ValueError("Bone meal clock did not keep ticking: " + case["id"])
            container = objects.get((x - 1, y, z))
            if container is None or container.get("id") != (8, "minecraft:dispenser"):
                raise ValueError("Bone meal dispenser lost its block data: " + case["id"])
            items = container.get("Items", (9, (10, [])))[1][1]
            if len(items) > 1 or items and (items[0].get("Slot") != (1, 0) or items[0].get("id") != (8, "minecraft:bone_meal")):
                raise ValueError("Bone meal inventory changed its slot or item: " + case["id"])
            count = items[0].get("count") if items else (3, 0)
            if count is None or count[0] != 3 or not 0 <= count[1] <= 64:
                raise ValueError("Bone meal inventory has an invalid typed count: " + case["id"])
            remaining = count[1]
            if not case["stopped"] and remaining == 64:
                raise ValueError("Growth did not consume the supplied bone meal: " + case["id"])
        reports.append({"id": case["id"], "point": case["point"], "stopped": case["stopped"],
                        "cells_checked": sum(counts.values()), "counts": dict(sorted(counts.items())),
                        "states_sha256": digest.hexdigest(), "bone_meal_remaining": remaining, "clock_ticks": clock_ticks})
    return reports
