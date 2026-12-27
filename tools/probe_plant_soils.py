import argparse
import gzip
import hashlib
import json
from pathlib import Path
import shutil
import socket
import subprocess
import zipfile

from dev_runs import file_sha256, require_storage_budget, write_json
from server_oracle import ROOT, accepted_eula, inventory, review_log, serve, server_command, server_properties, validate_server
from server_plants import CASES, EDITS, SCENARIO as PLANT_SCENARIO, plant, verify_before_ticks
from server_semantics import block_state
from server_sequence import WORLD_VERSIONS, roots, verify_version
from server_growth_client import GrowthClient
from server_growth_cases import growth_cases, growth_edits, inspect_growth
from server_ecosystem_growth import ecosystem_cases, ecosystem_edits, inspect_ecosystem
from server_bone_meal import (DISPENSER_PROFILES, GIANT_PROFILES, bone_meal_cases, bone_meal_edits, bone_meal_commands, inspect_bone_meal,
                              apply_player_bone_meal, light_predicate, prepare_seed_light, read_player_bone_meal)
from server_coral_growth import coral_cases, coral_edits, coral_conditions, prepare_coral_biomes, inspect_corals


NATURAL_GROWTH_PROFILES = ("growth", "dark-growth", "other-growth", "ecosystem-growth")


def plants(profile):
    if profile == "other-growth":
        return [(case["block"], False) for case in growth_cases()]
    if profile == "dependent-supports":
        return [(case["block"], case["paired"]) for case in dependent_cases()]
    if profile in ["growth", "dark-growth"]:
        return [(name + "[age=0]", False) for name in
                ["wheat", "carrots", "potatoes", "beetroots", "nether_wart", "sweet_berry_bush", "torchflower_crop"]] + [
                    ("pitcher_crop[age=0,half=lower]", False)]
    if profile == "paired-supports":
        return [(block, paired) for block, paired in plants("ground") if paired] + [
            (f"pitcher_crop[age={age},half=lower]", age >= 3) for age in range(5)]
    if profile == "supports":
        crops = [(f"{name}[age={age}]", False) for name, age in [("wheat", 7), ("carrots", 7), ("potatoes", 7), ("beetroots", 3)]]
        return crops + [(block, paired) for group in ["ground", "special", "berry"] for block, paired in plants(group) if not paired]
    if profile == "berry":
        return [(f"sweet_berry_bush[age={age}]", False) for age in range(4)]
    if profile == "special":
        return [(f"{name}[age={age}]", False) for name, ages in
                [("pumpkin_stem", [0, 7]), ("melon_stem", [0, 7]), ("torchflower_crop", [0, 1])] for age in ages] + [
                    ("dead_bush", False), ("wither_rose", False)]
    return [(name + f"_sapling[stage={stage}]", False) for name in
            ["oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "cherry"] for stage in range(2)] + [
        (name, False) for name in ["dandelion", "poppy", "blue_orchid", "allium", "azure_bluet", "red_tulip", "orange_tulip",
                                  "white_tulip", "pink_tulip", "oxeye_daisy", "cornflower", "lily_of_the_valley", "torchflower", "short_grass", "fern"]
    ] + [(name + "[half=lower]", True) for name in
         ["sunflower", "lilac", "rose_bush", "peony", "tall_grass", "large_fern", "pitcher_plant"]]


def dependent_cases():
    names = {"small_dripleaf", "seagrass", "kelp", "sugar_cane", "cactus", "lily_pad", "bamboo", "red_mushroom", "crimson_fungus",
             "warped_fungus", "vine", "glow_lichen", "hanging_roots", "torch", "wall_torch", "lantern"}
    cases = [dict(case) for case in CASES if case["block"].split("[", 1)[0] in names]
    cases += [plant("attached_" + name + "_stem[facing=east]", "farmland", attachment=name) for name in ["pumpkin", "melon"]]
    cases += [plant("tall_seagrass[half=lower]", "stone", paired=True, water=True)]
    return cases


def support_offset(case):
    attachment = case.get("attachment")
    if attachment in ["east", "pumpkin", "melon"]:
        return [1, 0, 0]
    if attachment in ["ceiling", "dirt_ceiling"]:
        return [0, 1, 0]
    if attachment == "water":
        return [1, -1, 0]
    return [0, -1, 0]


def expected_removal(case):
    kind = case["block"].split("[", 1)[0]
    if kind.startswith("attached_"):
        return kind.removeprefix("attached_") + "[age=7]"
    return "water[level=0]" if case.get("water") else "air"


def expected_state(identifier):
    name, _, properties = identifier.partition("[")
    return "minecraft:" + name, tuple(sorted(tuple(value.split("=")) for value in properties.rstrip("]").split(",") if value))


def special_soil(block, soil, dirt, terracotta):
    name = soil.split("[", 1)[0]
    if block == "dead_bush":
        return name in dirt or name in terracotta or name in ["minecraft:sand", "minecraft:red_sand"]
    if block == "wither_rose":
        return name in dirt or name in ["minecraft:farmland", "minecraft:netherrack", "minecraft:soul_sand", "minecraft:soul_soil"]
    return name == "minecraft:farmland"


def planting_soil(block):
    if block.startswith("nether_wart["):
        return "soul_sand"
    crops = ["wheat", "carrots", "potatoes", "beetroots", "pumpkin_stem", "melon_stem", "torchflower_crop", "pitcher_crop"]
    return "farmland[moisture=7]" if block.split("[", 1)[0] in crops else "dirt"


def paint_batches(scenario):
    return [{**scenario, "edits": scenario["edits"][offset:offset + 128]}
            for offset in range(0, len(scenario["edits"]), 128)]


def block_catalog(version):
    sources = ROOT / "Modules/Engine/Formats/Sources"
    if version == "1.21.1":
        return json.loads((sources / "BlockStates.json").read_text())["blocks"]
    with gzip.open(sources / "JavaBlockSchemas.json.gz", "rt") as file:
        return json.load(file)[str(WORLD_VERSIONS[version])]["blocks"]


def paint(args):
    directory = args.run_directory.resolve()
    source = args.paint_world.resolve()
    original = inventory(source, 2 << 20)
    older = args.version != "1.21.1"
    world_versions = {"source": verify_version(source, args.version, PLANT_SCENARIO["columns"])} if older else {}
    work = directory / "server"
    work.mkdir()
    shutil.copy2(args.eula_file, work / "eula.txt")
    properties = server_properties("overworld")
    growth = args.profile in NATURAL_GROWTH_PROFILES
    dark = args.profile == "dark-growth"
    if growth or args.player:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as reservation:
            reservation.bind(("127.0.0.1", 0))
            properties["server-port"] = str(reservation.getsockname()[1])
    (work / "server.properties").write_text("\n".join(key + "=" + value for key, value in properties.items()) + "\n")
    world = work / "world"
    shutil.copytree(source, world)
    (world / ".structura-oracle-copy").write_text("Bounded plant Paint verification\n")
    edits, cases = list(EDITS), []
    if dark:
        for lower, upper in [([496, 110, 0], [527, 110, 31]), ([496, 115, 0], [527, 115, 31]),
                             ([496, 111, 0], [496, 114, 31]), ([527, 111, 0], [527, 114, 31]),
                             ([497, 111, 0], [526, 114, 0]), ([497, 111, 31], [526, 114, 31])]:
            edits.append({"lower": lower, "upper": upper, "block": "minecraft:stone", "paint": False})
    extended = growth_cases() if args.profile == "other-growth" else None
    ecosystem = ecosystem_cases() if args.profile == "ecosystem-growth" else None
    coral = args.profile == "bone-meal-corals"
    bone_meal = coral_cases() if coral else bone_meal_cases(args.profile) if args.profile.startswith("bone-meal") else None
    if bone_meal:
        cases = bone_meal
        if coral:
            prepare_coral_biomes(world, cases)
            edits += [edit for case in cases for edit in coral_edits(case)]
        else:
            edits += [edit for case in cases for edit in bone_meal_edits(case, dispenser=not args.player)]
    if ecosystem:
        cases = ecosystem
        edits += [edit for case in cases for edit in ecosystem_edits(case)]
    if extended:
        cases = extended
        edits += [edit for case in cases for edit in growth_edits(case)]
    dependent = dependent_cases() if args.profile == "dependent-supports" else None
    for index, (block, paired) in enumerate([] if extended or ecosystem or bone_meal else plants(args.profile)):
        x, y, z = point = [499 + 5 * (index % 6), 112, 3 + 4 * (index // 6)]
        detail = dependent[index] if dependent else {}
        soil = detail.get("soil", planting_soil(block))
        environment = [([0, -1, 0], soil)]
        if detail.get("water"):
            for lower, upper in [([-1, -1, -1], [1, 2, -1]), ([-1, -1, 1], [1, 2, 1]),
                                 ([-1, -1, 0], [-1, 2, 0]), ([1, -1, 0], [1, 2, 0])]:
                edits.append({"lower": [point[axis] + lower[axis] for axis in range(3)],
                              "upper": [point[axis] + upper[axis] for axis in range(3)],
                              "block": "minecraft:stone", "paint": False})
            environment.append(([0, -2, 0], "stone"))
            environment += [([0, offset, 0], "water[level=0]") for offset in range(3)]
        attachment = detail.get("attachment")
        if attachment:
            target = "water[level=0]" if attachment == "water" else "dirt" if attachment == "dirt_ceiling" else attachment if attachment in ["pumpkin", "melon"] else "stone"
            environment.append((support_offset(detail), target))
        for offset, state in environment:
            target = [point[axis] + offset[axis] for axis in range(3)]
            edits.append({"lower": target, "upper": target, "block": "minecraft:" + state, "paint": False})
        edits.append({"lower": point, "upper": point, "block": "minecraft:" + block, "paint": True})
        cases.append({**detail, "point": point, "block": block, "paired": paired})
    columns = [[31, 0], [32, 0], [31, 1], [32, 1]]
    scenario = {"columns": columns, "block": cases[0]["point"], "parentTag": "unused", "offset": [0, 0, 0], "edits": edits}
    scenario_path = directory / "scenario.json"
    write_json(scenario_path, scenario)
    batches = paint_batches(scenario)
    for index, batch in enumerate(batches):
        suffix = "" if len(batches) == 1 else "-" + str(index + 1)
        batch_path = scenario_path if len(batches) == 1 else directory / ("scenario" + suffix + ".json")
        if len(batches) > 1:
            write_json(batch_path, batch)
        subprocess.run([str(args.oracle.resolve()), "edit-blocks", str(world), str(batch_path),
                        str(directory / ("paint-snapshot" + suffix + ".json"))], check=True)

    defaults = block_catalog(args.version) if dependent or growth or bone_meal else None
    if older:
        world_versions["edited"] = verify_version(world, args.version, PLANT_SCENARIO["columns"])
        if (bone_meal and not coral) or ecosystem or args.profile in ("growth", "dark-growth"):
            prepare_seed_light(world, args.version, dark=dark)

    def inspect(removed=False, grown=False):
        terrain, cache, states = roots(world, "region", columns), {}, []
        if bone_meal:
            entities = roots(world, "entities", columns) if any(case.get("drops") for case in cases) else None
            player_items = (read_player_bone_meal(world) if grown else {}) if args.player else None
            if coral:
                return inspect_corals(cases, terrain, lambda point: block_state(terrain, point, cache), defaults,
                                      grown, player_items, version=args.version)
            return inspect_bone_meal(cases, lambda point: block_state(terrain, point, cache), defaults, terrain,
                                     grown=grown, entities=entities, player_items=player_items, version=args.version)
        if ecosystem:
            return inspect_ecosystem(cases, lambda point: block_state(terrain, point, cache), defaults, grown=grown)
        if extended:
            return inspect_growth(cases, lambda point: block_state(terrain, point, cache), defaults, grown=grown)
        for case in cases:
            x, y, z = case["point"]
            kind = case["block"].split("[", 1)[0]
            for offset in range(2 if case["paired"] or grown and kind == "pitcher_crop" else 1):
                point = (x, y + offset, z)
                identifier = case["block"].replace("half=lower", "half=upper") if offset else case["block"]
                if removed:
                    identifier = expected_removal(case)
                if grown:
                    ages = {"wheat": 7, "carrots": 7, "potatoes": 7, "beetroots": 3, "nether_wart": 3, "sweet_berry_bush": 3, "pitcher_crop": 4}
                    identifier = "torchflower" if kind == "torchflower_crop" else f"{kind}[age={ages[kind]}]"
                    if kind == "pitcher_crop":
                        identifier = identifier[:-1] + ",half=" + ("upper" if offset else "lower") + "]"
                    if dark:
                        identifier = "nether_wart[age=3]" if kind == "nether_wart" else "sweet_berry_bush[age=0]" if kind == "sweet_berry_bush" else "air"
                actual = block_state(terrain, point, cache)
                expected = expected_state(identifier)
                if defaults is not None:
                    values = {**defaults[expected[0]]["defaults"], **dict(expected[1])}
                    expected = (expected[0], tuple(sorted(values.items())))
                if actual != expected:
                    raise ValueError(f"Paint differs at {point}: {actual}, expected {identifier}")
                states.append({"point": point, "actual": actual})
        return states

    before = inspect()
    retained_before = verify_before_ticks(world)
    if args.profile.endswith("supports"):
        removals = []
        for case in cases:
            offset = support_offset(case) if dependent else [0, -1, 0]
            target = [case["point"][axis] + offset[axis] for axis in range(3)]
            removals.append({"lower": target, "upper": target, "block": "minecraft:air", "paint": True})
        removal_path = directory / "removal-scenario.json"
        write_json(removal_path, {**scenario, "edits": removals})
        subprocess.run([str(args.oracle.resolve()), "edit-blocks", str(world), str(removal_path), str(directory / "removal-snapshot.json")], check=True)
        before = inspect(removed=True)
    load = ["forceload add 496 0 527 31", "gamerule randomTickSpeed 0", "gamerule doMobSpawning false",
            "gamerule doWeatherCycle false", "gamerule doDaylightCycle false", "weather clear", "time set day"]
    if growth or args.player:
        load += ["setworldspawn 510 112 16", "say StructuraGrowthReady"]
    pulse = ["gamerule randomTickSpeed 4096"] if growth else []
    bone_ready = []
    if bone_meal:
        setup, bone_ready, pulse = bone_meal_commands(cases, dispenser=not args.player, version=args.version)
        if coral:
            bone_ready += coral_conditions(cases)
        load = ["tick freeze", *load, *setup]
    for case in [] if extended or ecosystem or bone_meal else cases:
        x, y, z = case["point"]
        pulse += [f"setblock {x - 1} {y} {z} minecraft:structure_void", f"setblock {x - 1} {y} {z} minecraft:air"]
    client = GrowthClient(work / "logs/latest.log", args.version) if growth or args.player else None
    ready = [f"execute if loaded {x * 16} 112 {z * 16}" for x, z in columns]
    ready += bone_ready
    if ecosystem:
        light = light_predicate(args.version)
        ready += [f"execute positioned {x} {y + 1} {z} if predicate {light}"
                  for case in cases if case["kind"] == "tree" for x, y, z in case["seeds"]]
    if args.profile in ("growth", "dark-growth"):
        light = light_predicate(args.version, dark=dark)
        ready += [f"execute positioned {x} {y} {z} if predicate {light}" for x, y, z in (case["point"] for case in cases)]
    if client:
        client.start()
        ready.append("execute if entity @a[name=" + client.name + "]")
    try:
        interaction = (lambda send, confirm: apply_player_bone_meal(
            client, cases, send, confirm, directory / "player-bone-meal.json", version=args.version)) if args.player else None
        serve(server_command(args), work, pulse, [], args.version, 120, directory / "server.json", ticks=1000 if growth else 200,
              preparation=(load, ready), interaction=interaction)
    finally:
        if client:
            client.finish()
    after = inspect(removed=args.profile.endswith("supports"), grown=growth or bool(bone_meal))
    retained_after = verify_before_ticks(world) if not growth else None
    review = review_log(directory / "server.log", args.version)
    if older:
        world_versions["game"] = verify_version(world, args.version, PLANT_SCENARIO["columns"])
    if (not growth and ((not bone_meal and before != after) or retained_before != retained_after)
            or review["errors"] or review["unclassified_warnings"] or inventory(source, 2 << 20) != original):
        raise ValueError("Plant Paint regression changed data, the source fixture, or produced unclassified server diagnostics")
    runtime_hash = {"server_sha256": file_sha256(args.server_jar)} if args.server_jar else {"installed_client_sha256": file_sha256(args.installed_client / (args.version + ".jar"))}
    write_json(directory / "plant-paint.json", {"status": "passed", "profile": args.profile, "cases": cases, "states": after,
               "case_count": len(cases), "states_checked": len(after), "retained_original": retained_after, "source_inventory": original,
               "cells_checked": sum(value.get("cells_checked", 1) for value in after),
               "initial_edits": len(edits), "edit_batches": [len(batch["edits"]) for batch in batches],
               "support_removals": len(cases) if args.profile.endswith("supports") else 0,
               "growth_checked": growth or bool(bone_meal), "bone_meal_checked": bool(bone_meal), "darkness_checked": dark, "initial_states": before,
               "stopped_growth_cases": sum(bool(case.get("stopped")) for case in cases),
               "source_unchanged": True, "review": review, "oracle_sha256": file_sha256(args.oracle), "player_bone_meal": args.player,
               "world_versions": world_versions, **runtime_hash})
    print(f"Plant Paint passed: {len(cases)} cases, {len(after)} states, Undo/Redo, Save/reopen and " +
          ("1000 growth ticks" if growth else "200 ticks"))


def main():
    player_only_profiles = ("bone-meal-corals", *GIANT_PROFILES)
    bone_meal_profiles = (*DISPENSER_PROFILES, *player_only_profiles)
    parser = argparse.ArgumentParser()
    parser.add_argument("--run-directory", type=Path, required=True)
    runtime = parser.add_mutually_exclusive_group(required=True)
    runtime.add_argument("--server-jar", type=Path)
    runtime.add_argument("--installed-client", type=Path)
    parser.add_argument("--eula-file", type=Path, required=True)
    parser.add_argument("--java", required=True)
    parser.add_argument("--version", choices=list(WORLD_VERSIONS), default="1.21.1")
    parser.add_argument("--profile", choices=["berry", "ground", "special", "supports", "paired-supports", "dependent-supports",
                                               *NATURAL_GROWTH_PROFILES, *bone_meal_profiles], default="berry")
    parser.add_argument("--paint-world", type=Path)
    parser.add_argument("--oracle", type=Path)
    parser.add_argument("--inspect-existing", action="store_true")
    parser.add_argument("--player", action="store_true", help="Apply bone meal through a bounded vanilla loopback player")
    args = parser.parse_args()
    if args.version != "1.21.1" and (args.profile not in NATURAL_GROWTH_PROFILES + bone_meal_profiles or not args.paint_world):
        raise ValueError("Java 1.20.4 and 1.20.5 require a saved plant growth profile")
    if args.profile in player_only_profiles and not args.player:
        raise ValueError("Coral and giant-tree growth require the saved --player route")
    storage = require_storage_budget(ROOT)
    accepted_eula(args.eula_file)
    if args.server_jar:
        validate_server(args.server_jar, args.version)
    else:
        server_command(args)
    if args.installed_client and not args.paint_world:
        raise ValueError("The installed-client runtime requires --paint-world")
    if args.player and (args.profile not in bone_meal_profiles or not args.paint_world):
        raise ValueError("Player item use requires a saved bone-meal profile")
    if bool(args.paint_world) != bool(args.oracle) or args.paint_world and args.inspect_existing:
        raise ValueError("Paint verification requires both --paint-world and --oracle, without --inspect-existing")
    if args.profile in NATURAL_GROWTH_PROFILES + bone_meal_profiles and not args.paint_world:
        raise ValueError("Growth verification requires the saved application result")
    if args.profile == "dependent-supports" and not args.paint_world:
        raise ValueError("Dependent support verification requires the saved application result")
    if args.paint_world:
        paint(args)
        return
    runtime = ROOT / "build/minecraft-runtime" / args.version
    with zipfile.ZipFile(args.server_jar) as bundled:
        checksum, version, relative = bundled.read("META-INF/versions.list").decode().strip().split("\t")
    game = runtime / "versions" / relative
    if version != args.version or file_sha256(game) != checksum:
        raise ValueError("The expanded vanilla server differs from its bundled checksum")
    with zipfile.ZipFile(game) as jar:
        dirt = json.loads(jar.read("data/minecraft/tags/block/dirt.json"))["values"]
        terracotta = json.loads(jar.read("data/minecraft/tags/block/terracotta.json"))["values"] if args.profile == "special" else []
    if len(dirt) != 9 or any(not value.startswith("minecraft:") for value in dirt):
        raise ValueError("Unexpected vanilla dirt tag; review the probe inputs")
    soils = [(value, True) for value in dirt] + [("minecraft:farmland[moisture=7]", True)]
    soils += [("minecraft:" + value, False) for value in ["stone", "sand", "soul_sand", "soul_soil"]]
    if args.profile == "special":
        if len(terracotta) != 17 or any(not value.startswith("minecraft:") for value in terracotta):
            raise ValueError("Unexpected vanilla terracotta tag; review the probe inputs")
        soils += [(value, False) for value in ["minecraft:red_sand", "minecraft:netherrack", *terracotta]]
    if args.profile.endswith("supports"):
        soils = [("", False)]
    cases = []
    for soil, supported in soils:
        for block, paired in plants(args.profile):
            if args.profile.endswith("supports"):
                soil = "minecraft:" + planting_soil(block)
            index = len(cases)
            point = [3 + 4 * (index % 7), 64, 3 + 4 * (index // 7)] if args.profile == "berry" else [2 + 3 * (index % 10), 64, 2 + 3 * (index // 10)]
            survives = special_soil(block, soil, dirt, terracotta) if args.profile == "special" else supported
            cases.append({"soil": soil, "supported": survives, "block": block, "paired": paired, "point": point})
    max_z = ((max(case["point"][2] for case in cases) // 16) + 1) * 16 - 1
    columns = [(x, z) for x in [0, 1] for z in range((max_z + 1) // 16)]
    directory = args.run_directory.resolve()
    work = directory / "server"
    properties = server_properties("overworld")
    properties_text = "\n".join(key + "=" + value for key, value in properties.items()) + "\n"
    if not args.inspect_existing:
        work.mkdir()
        shutil.copy2(args.eula_file, work / "eula.txt")
        (work / "server.properties").write_text(properties_text)
    load = [f"forceload add 0 0 31 {max_z}", "gamerule randomTickSpeed 0", "gamerule doMobSpawning false",
            "gamerule doWeatherCycle false", "gamerule doDaylightCycle false", "gamerule doEntityDrops false", "weather clear", "time set day"]
    commands = ["kill @e", f"fill 0 62 0 31 66 {max_z} minecraft:air"]
    conditions = []
    for case in cases:
        x, y, z = case["point"]
        commands += [f"setblock {x} {y - 2} {z} minecraft:stone", f"setblock {x} {y - 1} {z} " + case["soil"],
                     f"setblock {x} {y} {z} minecraft:" + case["block"]]
        if case["paired"]:
            commands.append(f"setblock {x} {y + 1} {z} minecraft:" + case["block"].replace("half=lower", "half=upper"))
        commands += [f"setblock {x - 1} {y} {z} minecraft:structure_void", f"setblock {x - 1} {y} {z} minecraft:air"]
        if args.profile.endswith("supports"):
            commands.append(f"execute if block {x} {y} {z} minecraft:" + case["block"] + f" run setblock {x} {y - 1} {z} minecraft:air")
            conditions.append(f"execute if block {x} {y - 1} {z} minecraft:air")
        else:
            conditions.append(f"execute if block {x} {y - 1} {z} " + case["soil"])
    preparation = (load, [f"execute if loaded {x * 16} 64 {z * 16}" for x, z in columns])
    record = directory / "server.json"
    if args.inspect_existing:
        previous = json.loads(record.read_text())
        if previous["status"] != "passed" or previous["exit_code"] != 0 or previous["version"] != args.version:
            raise ValueError("Only a completed successful server run can be inspected")
        saved = {key: value.replace("\\:", ":") for line in (work / "server.properties").read_text().splitlines()
                 if line and not line.startswith("#") and "=" in line for key, value in [line.split("=", 1)]}
        saved["generator-settings"] = json.loads(saved["generator-settings"])
        expected_properties = {**properties, "generator-settings": json.loads(properties["generator-settings"])}
        if previous["command"] != server_command(args) or any(saved.get(key) != value for key, value in expected_properties.items()):
            raise ValueError("Existing server inputs differ from the probe")
        start = previous["commands"].index(commands[0])
        if previous["commands"][start:start + len(commands)] != commands:
            raise ValueError("Existing soil commands differ from the probe")
    else:
        serve(server_command(args), work, commands, conditions, args.version, 120, record, ticks=200, preparation=preparation)
    terrain = roots(work / "world", "region", columns)
    cache = {}
    matches = True
    for case in cases:
        actual = block_state(terrain, tuple(case["point"]), cache)
        expected = expected_state(case["block"]) if case["supported"] else ("minecraft:air", ())
        case["actual"] = actual
        case["matches"] = actual == expected
        if case["paired"]:
            x, y, z = case["point"]
            upper = block_state(terrain, (x, y + 1, z), cache)
            expected_upper = expected_state(case["block"].replace("half=lower", "half=upper")) if case["supported"] else ("minecraft:air", ())
            case["actual_upper"] = upper
            case["matches"] = case["matches"] and upper == expected_upper
        matches = matches and case["matches"]
    server = json.loads(record.read_text())
    report = {"status": "passed" if matches else "failed", "profile": args.profile, "storage": storage, "version": args.version,
              "server_sha256": file_sha256(args.server_jar), "game_sha256": checksum, "dirt_tag": dirt, "terracotta_tag": terracotta,
              "eula_sha256": file_sha256(args.eula_file), "cases": cases, "cases_checked": len(cases),
              "supported_cases": sum(case["supported"] for case in cases), "ticks": server["ticks"],
              "server_pid": server["pid"], "server_exit_code": server["exit_code"],
              "reader": "independent Python Anvil/NBT", "states_sha256": hashlib.sha256(json.dumps(cases, sort_keys=True).encode()).hexdigest()}
    write_json(directory / (args.profile + "-soils.json"), report)
    print(json.dumps({key: report[key] for key in ["status", "cases_checked", "supported_cases", "ticks", "states_sha256"]}))
    if not matches:
        raise ValueError("Vanilla plant survival differs from the proposed soil rule; inspect the soil report")


if __name__ == "__main__":
    main()
