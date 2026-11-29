from collections import Counter
import gzip
import hashlib
from itertools import product
import math
import struct

from dev_runs import write_json
from server_growth_client import FACE_OFFSETS
from server_sequence import inventory_count_field
from world_contracts import decode, encode


GIANT_PROFILES = {
    "bone-meal-giant-spruce": ("spruce", 12),
    "bone-meal-giant-jungle": ("jungle", 9),
    "bone-meal-giant-dark-oak": ("dark_oak", 3),
}
DISPENSER_PROFILES = ("bone-meal", "bone-meal-plants", "bone-meal-trees")
OLDER_LIGHT_PACK_FORMATS = {"1.20.4": 26, "1.20.5": 41}
SEED_LIGHT_MINIMUM = 9


def bone_meal_cases(profile="bone-meal"):
    if profile in GIANT_PROFILES:
        return giant_cases(*GIANT_PROFILES[profile])
    if profile == "bone-meal-plants":
        return plant_cases()
    if profile == "bone-meal-trees":
        return tree_cases()
    if profile != "bone-meal":
        raise ValueError("Unknown bone meal profile: " + profile)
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


def tree_cases():
    cases = []
    for name, y, top in (("spruce", -48, -24), ("birch", -16, 8), ("jungle", 16, 44),
                         ("acacia", 96, 123), ("cherry", 128, 151), ("mangrove", 160, 207),
                         ("brown_mushroom", 220, 249), ("azalea", 256, 279), ("flowering_azalea", 288, 317)):
        mushroom = name == "brown_mushroom"
        azalea = name in {"azalea", "flowering_azalea"}
        block = name + "_sapling[stage=0]"
        if mushroom or azalea:
            block = name
        elif name == "mangrove":
            block = "mangrove_propagule[age=4,hanging=false,stage=0]"
        stem = "mushroom_stem" if mushroom else "oak_log" if azalea else name + "_log"
        crown = "brown_mushroom_block" if mushroom else "azalea_leaves" if azalea else name + "_leaves"
        cases.append({"id": name, "point": [511, y, 16], "block": block, "soil": "mycelium" if mushroom else "dirt",
                      "seeds": [[511, y, 16]], "stem": "minecraft:" + stem, "crown": "minecraft:" + crown,
                      "bounds": [504, y, 9, 519, top, 24], "stem_at_seed": not azalea and name != "mangrove",
                      "stopped": False})
    return cases


def giant_cases(kind, minimum):
    cases = []
    for corner, y in enumerate((-48, 0, 160, 240)):
        seeds = [[511 + dx, y, 15 + dz] for dz in (0, 1) for dx in (0, 1)]
        cases.append({"id": f"giant_{kind}_{corner}", "point": seeds[corner], "block": kind + "_sapling[stage=0]",
                      "soil": "dirt", "soil_radius": 7, "light_distance": 2, "seeds": seeds, "stopped": False,
                      "stem": "minecraft:" + kind + "_log", "crown": "minecraft:" + kind + "_leaves",
                      "bounds": [496, y, 0, 527, y + 47, 31], "minimum_trunk_layers": minimum,
                      "ground_decoration": "minecraft:podzol" if kind == "spruce" else None,
                      "vines": kind == "jungle"})
    return cases


def dark_oak_trunk_layers(seeds, inspect):
    x, y, z = map(min, zip(*seeds))

    def layer(offset, dx, dz):
        for a, b in product(range(2), repeat=2):
            name, properties = inspect((x + dx + a, y + offset, z + dz + b))
            if name != "minecraft:dark_oak_log" or dict(properties).get("axis") != "y":
                return False
        return True

    directions = ((-1, 0), (1, 0), (0, -1), (0, 1))
    for height in range(9, 5, -1):
        for (dx, dz), bend, steps in product(directions, range(height - 3, height + 1), range(3)):
            shifts = [min(max(0, offset - bend + 1), steps) for offset in range(height)]
            if all(layer(offset, dx * shift, dz * shift) for offset, shift in enumerate(shifts)):
                return height
    return 0


def plant_cases():
    cases = []

    def add(name, block, soil="dirt", **detail):
        point = [511, 112 + len(cases) * 7, 16]
        case = {"id": name, "point": point, "block": block, "soil": soil,
                "seeds": [point], "stopped": False, **detail}
        cases.append(case)
        return case

    add("rooted_dirt", "rooted_dirt", None, result=["rooted_dirt", "hanging_roots"], result_step=-1)
    add("weeping_vines", "weeping_vines[age=0]", None, column={"stem": "weeping_vines_plant", "head": "weeping_vines", "step": -1})
    add("glow_lichen", "glow_lichen[east=true]", None, spread=["glow_lichen"], minimum=2)
    add("moss", "moss_block", "stone", spread=["moss_block"], minimum=2, surface=True)
    add("grass_block", "grass_block", "grass_block", spread=["short_grass", "tall_grass", "dandelion", "poppy", "azure_bluet", "oxeye_daisy", "cornflower"], surface=True)
    for kind in ("crimson", "warped"):
        add(kind + "_nylium", kind + "_nylium", kind + "_nylium",
            spread=["crimson_roots", "warped_roots", "nether_sprouts", "crimson_fungus", "warped_fungus"], surface=True)
    for kind in ("crimson", "warped"):
        add("netherrack_" + kind, "netherrack", "netherrack", result=[kind + "_nylium"], neighbor=kind + "_nylium")
    add("seagrass", "seagrass", "stone", water=True, result=["tall_seagrass[half=lower]", "tall_seagrass[half=upper]"], initial=["seagrass", "water[level=0]"])
    add("sea_pickle", "sea_pickle[pickles=1]", "tube_coral_block", water=True, spread=["sea_pickle"], minimum=2, source_result="sea_pickle[pickles=4]")
    add("kelp", "kelp[age=0]", "stone", water=True, column={"stem": "kelp_plant", "head": "kelp", "step": 1})
    for name in ("bamboo", "bamboo_sapling"):
        add(name, name, column={"stem": "bamboo", "head": "bamboo", "step": 1})
    add("twisting_vines", "twisting_vines[age=0]", "warped_nylium", column={"stem": "twisting_vines_plant", "head": "twisting_vines", "step": 1})
    add("big_dripleaf", "big_dripleaf[facing=north]", "clay", column={"stem": "big_dripleaf_stem", "head": "big_dripleaf", "step": 1})
    add("small_dripleaf", "small_dripleaf[half=lower,facing=north]", "clay", initial=["small_dripleaf[half=lower,facing=north]", "small_dripleaf[half=upper,facing=north]"], column={"stem": "big_dripleaf_stem", "head": "big_dripleaf", "step": 1})
    add("hanging_propagule", "mangrove_propagule[age=0,hanging=true]", None, result=["mangrove_propagule[age=4,hanging=true]"])
    for fruit in ("melon", "pumpkin"):
        add(fruit + "_stem", fruit + "_stem[age=0]", "farmland[moisture=7]", fruit=fruit)
    add("mycelium", "mycelium", result=["mycelium"], stopped=True)
    add("dead_bush", "dead_bush", "sand", result=["dead_bush"], stopped=True)
    for flower in ("sunflower", "lilac", "rose_bush", "peony"):
        pair = [flower + "[half=lower]", flower + "[half=upper]"]
        add(flower, pair[0], result=pair, initial=pair, drops="minecraft:" + flower)
    return cases


def bone_meal_edits(case, dispenser=True):
    x, y, z = case["point"]
    edits = []

    def put(lower, upper, block, paint=False):
        edits.append({"lower": lower, "upper": upper, "block": "minecraft:" + block, "paint": paint})

    if case.get("minimum_trunk_layers"):
        x0, y0, z0, x1, y1, z1 = case["bounds"]
        for start in range(y0, y1 + 1, 32):
            put([x0, start, z0], [x1, min(start + 31, y1), z1], "air")
    if case["soil"] == "sand":
        put([x - 2, y - 2, z - 2], [x + 2, y - 2, z + 2], "stone")
    if case["soil"] is not None:
        floor = y if case.get("surface") else y - 1
        radius = case.get("soil_radius", 4 if case["id"] == "mangrove" else 2)
        put([x - radius, floor, z - radius], [x + radius, floor, z + radius], case["soil"])
    if case["id"] not in {"red_mushroom", "brown_mushroom"}:
        light = case.get("light_distance", 4)
        for dx, dz in ((light, 0), (0, light)):
            put([x + dx, y - 1, z + dz], [x + dx, y - 1, z + dz], "sea_lantern")
    if case["id"] == "cocoa":
        put([x + 1, y, z], [x + 1, y, z], "jungle_log")
    if case["id"] == "cave_vines":
        put([x, y + 1, z], [x, y + 1, z], "stone")
    if case["id"] == "sugar_cane":
        put([x + 1, y - 1, z], [x + 1, y - 1, z], "water[level=0]")
    if case.get("water"):
        for lower, upper in (([x - 3, y, z - 3], [x + 3, y + 5, z - 3]),
                             ([x - 3, y, z + 3], [x + 3, y + 5, z + 3]),
                             ([x - 3, y, z - 2], [x - 3, y + 5, z + 2]),
                             ([x + 3, y, z - 2], [x + 3, y + 5, z + 2]),
                             ([x - 2, y + 5, z - 2], [x + 2, y + 5, z + 2])):
            put(lower, upper, "glass")
        put([x - 2, y, z - 2], [x + 2, y + 4, z + 2], "water[level=0]")
    if case.get("column"):
        step = case["column"]["step"]
        put([x, y + step * 5, z], [x, y + step * 5, z], "stone")
    if case["id"] == "weeping_vines":
        put([x, y + 1, z], [x, y + 1, z], "nether_wart_block")
    if case["id"] == "hanging_propagule":
        put([x, y + 1, z], [x, y + 1, z], "mangrove_leaves[persistent=true]")
    if case["id"] == "glow_lichen":
        put([x + 1, y - 2, z - 2], [x + 1, y + 2, z + 2], "stone")
    if case.get("neighbor"):
        put([x + 1, y, z], [x + 1, y, z], case["neighbor"])
    if case.get("fruit"):
        for dz in (-1, 1):
            put([x, y, z + dz], [x, y, z + dz], "stone")
        put([x + 1, y - 1, z], [x + 1, y - 1, z], "dirt")
    for point in case["seeds"]:
        put(point, point, case["block"], paint=True)
    if dispenser:
        for dx, block in ((-3, "observer[facing=east,powered=false]"), (-2, "observer[facing=west,powered=false]"),
                          (-1, "dispenser[facing=east,triggered=false]")):
            point = [x + dx, y, z]
            put(point, point, block, paint=True)
    return edits


def light_requirement(dark):
    return ("dark_growth_light", "max", 0) if dark else ("bone_meal_light", "min", SEED_LIGHT_MINIMUM)


def light_predicate(version, dark=False):
    name, bound, value = light_requirement(dark)
    if version in OLDER_LIGHT_PACK_FORMATS:
        return "structura:" + name
    return '{condition:"minecraft:location_check",predicate:{light:{light:{%s:%d}}}}' % (bound, value)


def prepare_seed_light(world, version, dark=False):
    predicate_name, bound, value = light_requirement(dark)
    name = "structura-" + predicate_name.replace("_", "-")
    pack = world / "datapacks" / name
    predicate = pack / "data/structura/predicates" / (predicate_name + ".json")
    predicate.parent.mkdir(parents=True)
    write_json(predicate, {"condition": "minecraft:location_check", "predicate": {"light": {"light": {bound: value}}}})
    pack_format = OLDER_LIGHT_PACK_FORMATS[version]
    write_json(pack / "pack.mcmeta", {"pack": {"pack_format": pack_format, "description": "Structura growth light condition"}})
    level = world / "level.dat"
    root = decode(gzip.decompress(level.read_bytes()))
    root["Data"][1]["DataPacks"][1]["Enabled"][1][1].append("file/" + name)
    level.write_bytes(gzip.compress(encode(root), mtime=0))


def bone_meal_commands(cases, dispenser=True, version="1.21.1"):
    setup, ready, pulse = [], [], []
    count_key, count_tag = inventory_count_field(version)
    full_count = f"{count_key}:64" + ("b" if count_tag == 1 else "")
    light = light_predicate(version)
    for case in cases:
        x, y, z = case["point"]
        if dispenser:
            setup += [f"setblock {x - 3} {y} {z} minecraft:air",
                      f"item replace block {x - 1} {y} {z} container.0 with minecraft:bone_meal 64"]
            ready += [f'execute if data block {x - 1} {y} {z} {{Items:[{{Slot:0b,id:"minecraft:bone_meal",{full_count}}}]}}']
        ready += [f"execute if block {px} {py} {pz} minecraft:{case['block']}" for px, py, pz in case["seeds"]]
        tree = "stem" in case and not case["id"].endswith(("mushroom", "fungus"))
        if tree or case["id"] in {"wheat", "carrots", "potatoes", "beetroots", "torchflower", "pitcher", "mature_wheat", "melon_stem", "pumpkin_stem"}:
            ready += [f"execute positioned {px} {py} {pz} if predicate {light}" for px, py, pz in case["seeds"]]
        if dispenser:
            pulse.append(f"setblock {x - 3} {y} {z} minecraft:observer[facing=east,powered=false]")
    return setup, ready, pulse


def apply_player_bone_meal(client, cases, send, confirm, record, version="1.21.1"):
    count_key, count_tag = inventory_count_field(version)
    full_count = f"{count_key}:64" + ("b" if count_tag == 1 else "")
    result = {"status": "running", "player": client.name, "version": version, "uses_per_case": 33, "cases": []}
    write_json(record, result)
    try:
        client.wait_teleport(0)
        send("gamemode survival " + client.name)
        send("data modify storage structura:player_bone_meal cases set value {}")
        for case in cases:
            path = "cases." + case["id"]
            send("data modify storage structura:player_bone_meal " + path + " set value {before:{},after:{},complete:0b}")
            send("item replace entity " + client.name + " weapon.mainhand with minecraft:bone_meal 64")
            actions = []
            face = case.get("face", 1)
            for index, point in enumerate(case.get("targets", [case["point"]])):
                x, y, z = point
                previous = client.teleports
                if "targets" in case:
                    dx, dy, dz = FACE_OFFSETS[face]
                    py = y + 2.0 * dy if dy else y
                    send(f"tp {client.name} {x + 0.5 + 2 * dx} {py} {z + 0.5 + 2 * dz} facing {x + 0.5} {y + 0.5} {z + 0.5}")
                else:
                    send(f"tp {client.name} {x + 0.5} {y + 2.0} {z + 0.5} 0 90")
                if index == 0:
                    send("data modify storage structura:player_bone_meal " + path + ".before set from entity " + client.name + " SelectedItem")
                    confirm(['execute if data entity ' + client.name + ' {SelectedItem:{id:"minecraft:bone_meal",' + full_count + '}}'])
                client.wait_teleport(previous)
                actions.extend(client.use_on(point, count=11, face=face) for _ in range(1 if "targets" in case else 3))
            send("data modify storage structura:player_bone_meal " + path + ".after set from entity " + client.name + " SelectedItem")
            send("data modify storage structura:player_bone_meal " + path + ".complete set value 1b")
            confirm(["execute if data storage structura:player_bone_meal {cases:{" + case["id"] + ":{complete:1b}}}"])
            result["cases"].append({"id": case["id"], "point": case["point"], "teleports": client.teleports, "actions": actions})
            write_json(record, result)
        client.finish()
        result["status"] = "passed"
    except BaseException as error:
        result.update(status="failed", reason=str(error))
        raise
    finally:
        write_json(record, result)


def read_player_bone_meal(world):
    root = decode(gzip.decompress((world / "data/command_storage_structura.dat").read_bytes()))
    return root["data"][1]["contents"][1]["player_bone_meal"][1]["cases"][1]


def player_bone_meal_remaining(case, player_items, version="1.21.1"):
    entry = player_items.get(case["id"])
    if entry is None or entry[0] != 10 or entry[1].get("complete") != (1, 1):
        raise ValueError("Player bone meal has no completed hand record: " + case["id"])
    hands = entry[1]
    for label in ("before", "after"):
        hand = hands.get(label)
        if hand is None or hand[0] != 10 or hand[1].get("id") != (8, "minecraft:bone_meal"):
            raise ValueError("Player bone meal has an invalid typed hand: " + case["id"])
    count_key, count_tag = inventory_count_field(version)
    if hands["before"][1].get(count_key) != (count_tag, 64):
        raise ValueError("Player bone meal did not start with the supplied full stack: " + case["id"])
    count = hands["after"][1].get(count_key)
    if count is None or count[0] != count_tag or not 31 <= count[1] <= 64:
        raise ValueError("Player bone meal has an invalid typed remaining count: " + case["id"])
    if not case["stopped"] and count[1] == 64:
        raise ValueError("Growth did not consume the supplied bone meal: " + case["id"])
    if case["stopped"] and count[1] != 64:
        raise ValueError("Unsupported bone meal input consumed items: " + case["id"])
    return count[1]


def inspect_bone_meal(cases, read, catalog, terrain, grown=False, entities=None, player_items=None, version="1.21.1"):
    objects = {tuple(node[axis][1] for axis in ("x", "y", "z")): node
               for root in terrain.values() for node in root.get("block_entities", (9, (10, [])))[1][1]}
    ticks = [node for root in terrain.values() for node in root.get("block_ticks", (9, (10, [])))[1][1]]
    reports, validated = [], set()
    count_key, count_tag = inventory_count_field(version)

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
        crown_points, structure = [], {}

        def inspect(point):
            point = tuple(point)
            value = state(point)
            if point not in visited:
                visited.add(point)
                counts[value[0]] += 1
                digest.update(f"{point}:{value!r}\n".encode())
                if case.get("minimum_trunk_layers") and value[0] == case["crown"]:
                    crown_points.append(point)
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
                          or any(value[0] != case["stem"] if case.get("stem_at_seed", True)
                                 else value[0] == expected(case["block"])[0] for value in seeds)):
                raise ValueError("Bone meal did not produce a complete structure: " + case["id"])
            if case.get("minimum_trunk_layers"):
                radius = case["soil_radius"]
                soil_counts = Counter()
                for point in product(range(x - radius, x + radius + 1), [y - 1], range(z - radius, z + radius + 1)):
                    soil_counts[inspect(point)[0]] += 1
                if grown:
                    layers = 0
                    for dy in range(y1 - y + 1):
                        layer = [inspect((sx, y + dy, sz)) for sx, _, sz in case["seeds"]]
                        if any(value[0] != case["stem"] or dict(value[1]).get("axis") != "y" for value in layer):
                            break
                        layers += 1
                    if layers < case["minimum_trunk_layers"]:
                        raise ValueError("Giant tree did not form its common 2x2 trunk: " + case["id"])
                    lower = [min(point[axis] for point in crown_points) for axis in range(3)]
                    upper = [max(point[axis] for point in crown_points) for axis in range(3)]
                    if upper[0] - lower[0] < 2 or upper[2] - lower[2] < 2 or upper[1] == lower[1]:
                        raise ValueError("Giant tree did not spread a layered crown: " + case["id"])
                    if case.get("ground_decoration") and not soil_counts[case["ground_decoration"]]:
                        raise ValueError("Giant tree did not decorate its ground: " + case["id"])
                    if case.get("vines") and not counts["minecraft:vine"]:
                        raise ValueError("Giant jungle tree did not produce vines: " + case["id"])
                    structure = {"trunk_layers": layers, "trunk_columns": len(case["seeds"]), "crown_bounds": [lower, upper],
                                 "soil_counts": dict(sorted(soil_counts.items()))}
                    if case["stem"] == "minecraft:dark_oak_log":
                        height = dark_oak_trunk_layers(case["seeds"], inspect)
                        if height == 0:
                            raise ValueError("Dark oak did not form its complete 2x2 trunk: " + case["id"])
                        structure["complete_trunk_layers"] = height
        elif "column" in case:
            column = case["column"]
            for offset in range(5):
                value = inspect((x, y + offset * column["step"], z))
                if grown:
                    wanted = "minecraft:" + column["head" if offset == 4 else "stem"]
                    if value[0] != wanted:
                        raise ValueError(f"Bone meal column differs: {case['id']}, {offset}, {value}, expected {wanted}")
                else:
                    initial = case.get("initial", [case["block"]])
                    wanted = initial[offset] if offset < len(initial) else "water[level=0]" if case.get("water") else "air"
                    if value != expected(wanted):
                        raise ValueError("Bone meal column input changed: " + case["id"])
            if inspect((x, y + 5 * column["step"], z)) != expected("stone"):
                raise ValueError("Bone meal column lost its growth limit: " + case["id"])
        elif "spread" in case:
            for point in product(range(x - 2, x + 3), range(y - 2, y + 4), range(z - 2, z + 3)):
                inspect(point)
            produced = sum(counts["minecraft:" + name] for name in case["spread"])
            initial = int(case["block"].split("[", 1)[0] in case["spread"])
            changed = produced >= case.get("minimum", 1) if grown else produced == initial
            if not changed:
                raise ValueError("Bone meal did not spread from its input: " + case["id"])
            if grown:
                source = expected(case["source_result"]) if case.get("source_result") else None
                retained = seeds[0] == source if source else seeds[0][0] == expected(case["block"])[0]
                if not retained:
                    raise ValueError("Bone meal spread lost its source: " + case["id"])
        elif "fruit" in case:
            sides = [("east", 1)]
            if player_items is not None:
                sides.append(("west", -1))
            adjacent = [inspect((x + offset, y, z)) for _, offset in sides]
            air = expected("air")
            empty = [air] * len(sides)
            mature = expected(case["fruit"] + "_stem[age=7]")
            if grown:
                accepted = {(mature, tuple(empty)): None}
                for index, (facing, _) in enumerate(sides):
                    attached = expected(f"attached_{case['fruit']}_stem[facing={facing}]")
                    with_fruit = list(empty)
                    with_fruit[index] = expected(case["fruit"])
                    accepted[attached, tuple(with_fruit)] = facing
                actual = seeds[0], tuple(adjacent)
                if actual not in accepted:
                    raise ValueError("Bone meal stem/fruit relation differs: " + case["id"])
                structure["fruit_side"] = accepted[actual]
            elif adjacent != empty:
                raise ValueError("Bone meal input already has a fruit: " + case["id"])
        else:
            for dy, block in enumerate(case["result"]):
                value = inspect((x, y + dy * case.get("result_step", 1), z))
                initial = case.get("initial", [case["block"]] + ["air"] * (len(case["result"]) - 1))
                wanted = expected(block if grown else initial[dy])
                if value != wanted:
                    raise ValueError(f"Bone meal differs: {case['id']}, {value}, expected {wanted}")
        remaining, clock_ticks = None, []
        if player_items is None:
            machines = [inspect((x + dx, y, z)) for dx in (-3, -2, -1)]
            if any(value[0] != "minecraft:observer" or dict(value[1])["facing"] != facing
                   for value, facing in zip(machines[:2], ("east", "west"))):
                raise ValueError("Bone meal clock is disconnected: " + case["id"])
            if machines[2][0] != "minecraft:dispenser" or dict(machines[2][1])["facing"] != "east":
                raise ValueError("Bone meal dispenser points away from its input: " + case["id"])
            if grown and dict(machines[2][1])["triggered"] != dict(machines[1][1])["powered"]:
                raise ValueError("Bone meal dispenser is not powered by its clock: " + case["id"])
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
                count = items[0].get(count_key) if items else (count_tag, 0)
        elif grown:
            remaining = player_bone_meal_remaining(case, player_items, version)
        if grown and player_items is None:
            if count is None or count[0] != count_tag or not 0 <= count[1] <= 64:
                raise ValueError("Bone meal inventory has an invalid typed count: " + case["id"])
            remaining = count[1]
            if not case["stopped"] and remaining == 64:
                raise ValueError("Growth did not consume the supplied bone meal: " + case["id"])
            if case["stopped"] and remaining != 64:
                raise ValueError("Unsupported bone meal input consumed items: " + case["id"])
        dropped = None
        if case.get("drops"):
            dropped = 0
            for root in (entities or {}).values():
                for node in root.get("Entities", (9, (10, [])))[1][1]:
                    if node.get("id") != (8, "minecraft:item"):
                        continue
                    position = node.get("Pos")
                    if position is None or position[:1] != (9,) or position[1][0] != 6 or len(position[1][1]) != 3:
                        raise ValueError("Bone meal item has an invalid typed position")
                    px, py, pz = [struct.unpack(">d", value)[0] for value in position[1][1]]
                    if not all(math.isfinite(value) for value in (px, py, pz)):
                        raise ValueError("Bone meal item has a non-finite position")
                    item_tag = node.get("Item", (10, {}))
                    if item_tag[0] != 10:
                        raise ValueError("Bone meal item has an invalid typed stack")
                    item = item_tag[1]
                    if abs(px - x) > 7 or abs(pz - z) > 7 or not y - 1 <= py <= y + 3 or item.get("id") != (8, case["drops"]):
                        continue
                    count = item.get(count_key)
                    if count is None or count[0] != count_tag or not 1 <= count[1] <= 64:
                        raise ValueError("Bone meal flower drop has an invalid typed count: " + case["id"])
                    dropped += count[1]
            valid_drops = dropped >= 1 if grown else dropped == 0
            if not valid_drops:
                raise ValueError("Bone meal flower drops differ: " + case["id"])
        reports.append({"id": case["id"], "point": case["point"], "stopped": case["stopped"],
                        "route": "player" if player_items is not None else "dispenser",
                        "cells_checked": sum(counts.values()), "counts": dict(sorted(counts.items())),
                        "states_sha256": digest.hexdigest(), "bone_meal_remaining": remaining, "clock_ticks": clock_ticks,
                        "flower_drops": dropped, **structure})
    return reports
