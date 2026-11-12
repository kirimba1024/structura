from collections import Counter
import hashlib
from itertools import product


def ecosystem_cases():
    trees = [(name, y, 2 if name == "dark_oak" else 1) for name, y in
             zip(("oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "cherry"), (-48, -24, 0, 24, 48, 72, 96))]
    trees += [("spruce", 144, 2), ("jungle", 192, 2), ("mangrove", 240, 1)]
    cases = []
    for index, (name, y, width) in enumerate(trees):
        upper = trees[index + 1][1] - 9 if index + 1 < len(trees) else 284
        block = "mangrove_propagule[age=4,hanging=false,stage=0,waterlogged=false]" if name == "mangrove" else name + "_sapling[stage=0]"
        cases.append({"id": name + ("-giant" if width == 2 and name != "dark_oak" else ""), "kind": "tree", "species": name,
                      "point": [510, y, 16], "seeds": [[510 + dx, y, 16 + dz] for dx, dz in product(range(width), repeat=2)],
                      "block": block, "bounds": [496, y - 8, 0, 527, upper, 31]})
    for index, name in enumerate(("red_mushroom", "brown_mushroom", "grass_block", "mycelium", "vine", "bamboo_sapling")):
        x, z = 499 + 6 * (index % 5), 3 + 6 * (index // 5)
        y = 299 if name in {"grass_block", "mycelium"} else 300
        seeds = [[x + dx, y, z + dz] for dx, dz in product(range(2), repeat=2)] if name.endswith("mushroom") else [[x, y, z]]
        bounds = [x - 2, y, z - 2, x + 2, y, z + 2]
        if name == "vine": bounds = [x, y - 2, z - 2, x, y + 2, z + 2]
        if name == "bamboo_sapling": bounds = [x, y, z, x, y + 2, z]
        block = "vine[east=true]" if name == "vine" else "grass_block[snowy=false]" if name == "grass_block" else name
        cases.append({"id": name, "kind": "spread", "point": [x, y, z], "seeds": seeds, "block": block, "bounds": bounds})
    chorus = {"id": "chorus", "kind": "chorus", "point": [510, 286, 16], "seeds": [[510, 286, 16]],
              "block": "chorus_flower[age=0]", "bounds": [496, 286, 0, 527, 298, 31]}
    amethyst = {"id": "amethyst", "kind": "amethyst", "point": [523, 302, 15], "seeds": [[523, 302, 15]],
                "block": "budding_amethyst", "bounds": [522, 301, 14, 524, 303, 16]}
    cases += [
        {"id": "hanging_propagule", "kind": "age", "point": [505, 300, 9], "seeds": [[505, 300, 9]],
         "block": "mangrove_propagule[age=0,hanging=true,stage=0,waterlogged=false]",
         "mature": "mangrove_propagule[age=4,hanging=true,stage=0,waterlogged=false]", "bounds": [505, 300, 9, 505, 300, 9]},
        {"id": "dripstone", "kind": "dripstone", "point": [511, 296, 9], "seeds": [[511, 296, 9]],
         "block": "pointed_dripstone[thickness=tip,vertical_direction=down,waterlogged=false]", "bounds": [511, 290, 9, 511, 296, 9]},
    ]
    return [chorus, *cases, amethyst]


def ecosystem_edits(case):
    x, y, z = case["point"]
    edits = []

    def put(lower, upper, block, paint=False):
        edits.append({"lower": lower, "upper": upper, "block": "minecraft:" + block, "paint": paint})

    name = case["id"]
    if case["kind"] == "tree":
        put([x - 2, y - 1, z - 2], [x + 2, y - 1, z + 2], "dirt")
        for dx, dz in ((4, 0), (0, 4)):
            put([x + dx, y - 1, z + dz], [x + dx, y - 1, z + dz], "sea_lantern")
    elif name.endswith("mushroom"):
        put([x - 2, y - 1, z - 2], [x + 2, y - 1, z + 2], "mycelium")
    elif name in {"grass_block", "mycelium"}:
        put([x - 2, y, z - 2], [x + 2, y, z + 2], "dirt")
    elif name == "vine":
        put([x + 1, y - 2, z - 2], [x + 1, y + 2, z + 2], "stone")
        for dy in (-3, 3): put([x, y + dy, z - 2], [x, y + dy, z + 2], "stone")
    elif name == "bamboo_sapling":
        put([x, y - 1, z], [x, y - 1, z], "dirt")
        put([x, y + 3, z], [x, y + 3, z], "stone")
    elif name == "chorus":
        put([496, 299, 0], [527, 299, 31], "stone")
        put([x - 2, y - 1, z - 2], [x + 2, y - 1, z + 2], "end_stone")
    elif name == "hanging_propagule":
        put([x, y + 1, z], [x, y + 1, z], "mangrove_leaves[persistent=true]")
    elif name == "dripstone":
        put([x - 1, y + 1, z - 1], [x + 1, y + 2, z + 1], "stone")
        put([x, y + 1, z], [x, y + 1, z], "dripstone_block")
        put([x, y + 2, z], [x, y + 2, z], "water[level=0]")
        put([x, y - 7, z], [x, y - 7, z], "stone")
    for point in case["seeds"]: put(point, point, case["block"], paint=True)
    return edits


def inspect_ecosystem(cases, read, catalog, grown=False):
    reports = []
    valid = set()

    def state(point):
        value = read(tuple(point))
        if value not in valid:
            definition = catalog[value[0]]["properties"]
            values = dict(value[1])
            if set(values) != set(definition) or any(v not in definition[k] for k, v in values.items()):
                raise ValueError(f"Invalid growth state at {point}: {value}")
            valid.add(value)
        return value

    for case in cases:
        name, _, raw = case["block"].partition("[")
        name = "minecraft:" + name
        values = dict(catalog[name]["defaults"])
        if raw: values.update(item.split("=") for item in raw.rstrip("]").split(","))
        expected = name, tuple(sorted(values.items()))
        seeds = [state(point) for point in case["seeds"]]
        if not grown and any(value != expected for value in seeds):
            raise ValueError(f"Growth input changed before ticking: {case['id']}, {seeds}")
        x0, y0, z0, x1, y1, z1 = case["bounds"]
        counts, digest = Counter(), hashlib.sha256()
        for point in product(range(x0, x1 + 1), range(y0, y1 + 1), range(z0, z1 + 1)):
            value = state(point)
            if grown and case["kind"] == "chorus" and value[0] == "minecraft:chorus_flower" and dict(value[1])["age"] != "5":
                raise ValueError(f"Chorus did not finish growing at {point}: {value}")
            counts[value[0]] += 1
            digest.update(f"{point}:{value!r}\n".encode())
        if case["kind"] == "tree":
            logs = counts["minecraft:" + case["species"] + "_log"]
            leaves = counts["minecraft:" + case["species"] + "_leaves"]
            if not grown and (logs or leaves): raise ValueError("Tree input already contains its result: " + case["id"])
            if grown and (logs < 4 or leaves < 4 or any(value[0] == name for value in seeds)):
                raise ValueError(f"A tree did not grow: {case['id']}, logs={logs}, leaves={leaves}, seeds={seeds}")
            if grown and case["species"] != "mangrove" and any(value[0] != "minecraft:" + case["species"] + "_log" for value in seeds):
                raise ValueError("A tree lost its trunk at the planted cells: " + case["id"])
        elif case["kind"] == "chorus":
            flowers = counts["minecraft:chorus_flower"]
            if grown and (not flowers or counts["minecraft:chorus_plant"] < 2 or seeds[0][0] != "minecraft:chorus_plant"):
                raise ValueError("Chorus did not create a plant and new flowers")
            if not grown and (flowers != 1 or counts["minecraft:chorus_plant"]): raise ValueError("Chorus input already grew")
        elif case["kind"] == "amethyst":
            for side, dx, dy, dz in (("east", 1, 0, 0), ("west", -1, 0, 0), ("up", 0, 1, 0), ("down", 0, -1, 0), ("south", 0, 0, 1), ("north", 0, 0, -1)):
                x, y, z = case["point"]
                actual = state((x + dx, y + dy, z + dz))
                expected_cluster = ("minecraft:amethyst_cluster", tuple(sorted({"facing": side, "waterlogged": "false"}.items())))
                if actual != (expected_cluster if grown else ("minecraft:air", ())): raise ValueError(f"Amethyst face differs: {side}, {actual}")
            if seeds != [("minecraft:budding_amethyst", ())]: raise ValueError("The budding amethyst source changed")
        elif case["kind"] == "age":
            if grown:
                mature, _, raw = case["mature"].partition("[")
                properties = {**catalog["minecraft:" + mature]["defaults"], **dict(item.split("=") for item in raw.rstrip("]").split(","))}
                if seeds != [("minecraft:" + mature, tuple(sorted(properties.items())))]: raise ValueError("The hanging propagule did not mature")
        elif case["kind"] == "dripstone":
            count = counts["minecraft:pointed_dripstone"]
            if not grown and count != 1: raise ValueError("Dripstone input already grew")
            if grown:
                x, y, z = case["point"]
                below = state((x, y - 1, z))
                if count < 2 or below[0] != "minecraft:pointed_dripstone" or dict(below[1])["vertical_direction"] != "down":
                    raise ValueError("The water-fed stalactite did not grow downwards")
        else:
            target = "minecraft:bamboo" if case["id"] == "bamboo_sapling" else name
            count = counts[target]
            if grown and count <= len(case["seeds"]): raise ValueError(f"No new growth for {case['id']}: {count}")
            if grown and case["id"] == "bamboo_sapling" and count != 3: raise ValueError("Bamboo sapling did not fill its growth space")
            if grown and any(value[0] != target for value in seeds): raise ValueError("The planted source disappeared: " + case["id"])
            if not grown and count != (0 if case["id"] == "bamboo_sapling" else len(case["seeds"])):
                raise ValueError("Spread input already contains additional growth: " + case["id"])
        reports.append({"id": case["id"], "point": case["point"], "cells_checked": sum(counts.values()),
                        "counts": dict(sorted(counts.items())), "states_sha256": digest.hexdigest()})
    return reports
