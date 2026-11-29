from collections import Counter
import hashlib
from itertools import product

from server_bone_meal import player_bone_meal_remaining
from server_growth_client import FACE_OFFSETS
from server_semantics import edit
from server_sequence import roots
from world_contracts import write_regions


FAMILIES = ("tube", "brain", "bubble", "fire", "horn")
FACES = {"north": 2, "south": 3, "west": 4, "east": 5}
CORALS = {"minecraft:" + kind + suffix for kind in FAMILIES for suffix in ("_coral", "_coral_fan", "_coral_wall_fan")}
COLUMNS = [[31, 0], [32, 0], [31, 1], [32, 1]]


def coral_cases():
    cases = []
    for index, (name, face, biome, fluid) in enumerate([
        ("warm_up", 1, "warm_ocean", "water[level=0]"),
        ("warm_north", 2, "warm_ocean", "water[level=0]"),
        ("warm_south", 3, "warm_ocean", "water[level=0]"),
        ("warm_west", 4, "warm_ocean", "water[level=0]"),
        ("warm_east", 5, "warm_ocean", "water[level=0]"),
        ("plains_up", 1, "plains", "water[level=0]"),
        ("flowing", 1, "warm_ocean", "water[level=1]"),
        ("dry", 1, "warm_ocean", "air"),
    ]):
        y = 148 + index * 16
        targets = [[x, y - 1, 15] for x in (503, 511, 519)]
        if face in (2, 3):
            targets = [[x, y + 1, 29 if face == 2 else 1] for x in (503, 511, 519)]
        elif face in (4, 5):
            targets = [[525 if face == 4 else 497, y + 1, z] for z in (7, 15, 23)]
        cases.append({"id": name, "point": targets[0], "targets": targets, "seeds": targets, "face": face,
                      "block": "stone", "biome": "minecraft:" + biome, "fluid": "minecraft:" + fluid,
                      "water_y": y, "bounds": [497, y - 1, 1, 525, y + 5, 29], "stopped": name in ("flowing", "dry")})
    return cases


def coral_edits(case):
    y = case["water_y"]
    return [edit((497, y - 1, 1), "stone", upper=(525, y + 5, 29)),
            edit((498, y, 2), case["fluid"].removeprefix("minecraft:"), upper=(524, y + 4, 28))]


def prepare_coral_biomes(world, cases):
    terrain = roots(world, "region", COLUMNS)
    for root in terrain.values():
        sections = root["sections"][1][1]
        by_y = {section["Y"][1]: section for section in sections}
        for case in cases:
            y = case["water_y"] // 16
            if y not in by_y:
                section = {"Y": (1, y), "block_states": (10, {"palette": (9, (10, [{"Name": (8, "minecraft:air")}]))})}
                sections.append(section)
                by_y[y] = section
            section = by_y[y]
            biomes = dict(section.get("biomes", (10, {}))[1])
            biomes["palette"] = (9, (8, [case["biome"]]))
            biomes.pop("data", None)
            section["biomes"] = (10, biomes)
    write_regions(world, "region", terrain, 2)


def coral_conditions(cases):
    conditions = []
    for case in cases:
        direction = FACE_OFFSETS[case["face"]]
        for target in case["targets"]:
            point = " ".join(str(value + offset) for value, offset in zip(target, direction))
            conditions += ["execute if block " + point + " " + case["fluid"],
                           "execute if biome " + point + " " + case["biome"]]
    return conditions


def inspect_corals(cases, terrain, read, catalog, grown=False, player_items=None, version="1.21.1"):
    reports, all_families, all_forms = [], set(), set()
    for case in cases:
        y = case["water_y"]
        for root in terrain.values():
            section = next((s for s in root["sections"][1][1] if s["Y"] == (1, y // 16)), None)
            if section is None or section.get("biomes", (0, {}))[1].get("palette") != (9, (8, [case["biome"]])):
                raise ValueError("Saved coral biome differs: " + case["id"])
        counts, families, forms, digest = Counter(), set(), set(), hashlib.sha256()
        coral_count = seagrass_count = cells = 0
        for point in product(range(497, 526), range(y - 1, y + 6), range(1, 30)):
            name, properties = read(point)
            values = dict(properties)
            if name not in catalog or set(values) != set(catalog[name]["properties"]) or any(v not in catalog[name]["properties"][k] for k, v in values.items()):
                raise ValueError("Invalid coral growth state: " + str((point, name, properties)))
            cells += 1
            counts[name] += 1
            digest.update(f"{point}:{(name, properties)!r}\n".encode())
            boundary = point[0] in (497, 525) or point[1] in (y - 1, y + 5) or point[2] in (1, 29)
            if boundary:
                if (name, properties) != ("minecraft:stone", ()):
                    raise ValueError("Coral chamber support changed: " + str(point))
                continue
            if not grown:
                expected = ("minecraft:air", ()) if case["fluid"] == "minecraft:air" else ("minecraft:water", (("level", "1" if case["id"] == "flowing" else "0"),))
                if (name, properties) != expected:
                    raise ValueError("Coral input is not its saved water/air state: " + str(point))
                continue
            if case["id"] == "dry" and (name, properties) != ("minecraft:air", ()):
                raise ValueError("The dry coral control changed: " + str(point))
            if case["id"] == "dry":
                continue
            if name in CORALS:
                if case["biome"] != "minecraft:warm_ocean" or case["stopped"] or values.get("waterlogged") != "true":
                    raise ValueError("Coral grew outside warm source water: " + case["id"])
                family = name.removeprefix("minecraft:").split("_coral")[0]
                form = "wall_fan" if name.endswith("_wall_fan") else "fan" if name.endswith("_fan") else "plant"
                coral_count += 1
                families.add(family)
                forms.add(form)
                direction = FACE_OFFSETS[FACES[values["facing"]]] if form == "wall_fan" else (0, 1, 0)
                support = tuple(value - offset for value, offset in zip(point, direction))
                if read(support) != ("minecraft:stone", ()):
                    raise ValueError("Coral has no saved support: " + str(point))
            elif name in ("minecraft:seagrass", "minecraft:tall_seagrass"):
                if case["stopped"]:
                    raise ValueError("Underwater growth accepted a stopped input: " + case["id"])
                seagrass_count += 1
                if name == "minecraft:seagrass" or values.get("half") == "lower":
                    if read((point[0], point[1] - 1, point[2])) != ("minecraft:stone", ()):
                        raise ValueError("Seagrass has no saved floor: " + str(point))
                if name.endswith("tall_seagrass"):
                    other = (point[0], point[1] + (1 if values["half"] == "lower" else -1), point[2])
                    if read(other) != (name, (("half", "upper" if values["half"] == "lower" else "lower"),)):
                        raise ValueError("Underwater growth lost a seagrass half: " + str(point))
            elif name != "minecraft:water" and not (case["stopped"] and name == "minecraft:air"):
                raise ValueError("Unexpected underwater growth: " + str((point, name)))
            elif not case["stopped"] and values.get("level") != "0":
                raise ValueError("Coral source water drained: " + str(point))
        remaining = player_bone_meal_remaining(case, player_items, version) if grown else None
        if grown and not case["stopped"]:
            if case["biome"] == "minecraft:warm_ocean" and not coral_count:
                raise ValueError("Warm water did not produce coral: " + case["id"])
            if case["biome"] == "minecraft:plains" and (coral_count or not seagrass_count):
                raise ValueError("Plain water did not retain its non-coral growth rule")
            if case["face"] in FACES.values():
                direction = FACE_OFFSETS[case["face"]]
                facing = next(name for name, face in FACES.items() if face == case["face"])
                for target in case["targets"]:
                    seed = tuple(value + offset for value, offset in zip(target, direction))
                    name, properties = read(seed)
                    if name not in CORALS or not name.endswith("_wall_fan") or dict(properties).get("facing") != facing:
                        raise ValueError("Coral wall fan did not follow the clicked face: " + str(seed))
        all_families.update(families)
        all_forms.update(forms)
        reports.append({"id": case["id"], "point": case["point"], "stopped": case["stopped"], "biome": case["biome"], "face": case["face"],
                        "cells_checked": cells, "counts": dict(sorted(counts.items())), "states_sha256": digest.hexdigest(),
                        "coral_families": sorted(families), "coral_forms": sorted(forms), "bone_meal_remaining": remaining})
    if grown and any(not c["stopped"] and c["biome"] == "minecraft:warm_ocean" for c in cases):
        if all_families != set(FAMILIES) or all_forms != {"plant", "fan", "wall_fan"}:
            raise ValueError("Native water growth did not witness all five coral families and three forms")
    return reports
