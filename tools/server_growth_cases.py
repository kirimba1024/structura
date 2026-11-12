def growth_cases():
    cases = [
        {"block": "sugar_cane[age=0]", "soil": "sand", "direction": 1},
        {"block": "cactus[age=0]", "soil": "sand", "direction": 1},
        {"block": "bamboo[age=0,leaves=none,stage=0]", "direction": 1},
        {"block": "kelp[age=0]", "body": "kelp_plant", "direction": 1},
        {"block": "cocoa[age=0,facing=east]"},
        {"block": "melon_stem[age=0]", "fruit": "melon"},
        {"block": "pumpkin_stem[age=0]", "fruit": "pumpkin"},
        {"block": "twisting_vines[age=0]", "body": "twisting_vines_plant", "direction": 1, "soil": "warped_nylium"},
        {"block": "weeping_vines[age=0]", "body": "weeping_vines_plant", "direction": -1, "ceiling": "nether_wart_block"},
        {"block": "cave_vines[age=0,berries=false]", "body": "cave_vines_plant", "direction": -1},
    ]
    for case in list(cases):
        name = case["block"].split("[", 1)[0]
        if name in {"kelp", "twisting_vines", "weeping_vines", "cave_vines"}:
            cases.append({**case, "block": case["block"].replace("age=0", "age=25"), "stopped": True})
        elif name == "bamboo":
            cases.append({**case, "block": "bamboo[age=1,leaves=large,stage=1]", "stopped": True})
    for index, case in enumerate(cases):
        case["point"] = [499 + 6 * (index % 5), 112, 3 + 6 * (index // 5)]
        case["paired"] = False
    return cases


def growth_edits(case):
    x, y, z = case["point"]
    name = case["block"].split("[", 1)[0]
    edits = []

    def put(lower, upper, block):
        edits.append({"lower": lower, "upper": upper, "block": "minecraft:" + block, "paint": False})

    if case.get("direction") == -1:
        put([x, y - 3, z], [x, y - 3, z], "stone")
        put([x, y + 1, z], [x, y + 1, z], case.get("ceiling", "stone"))
    elif name == "kelp":
        put([x - 1, y - 1, z - 1], [x + 1, y + 3, z + 1], "stone")
        put([x, y, z], [x, y + 2, z], "water[level=0]")
    else:
        put([x - 2, y - 2, z - 2], [x + 2, y - 2, z + 2], "stone")
        put([x - 2, y - 1, z - 2], [x + 2, y - 1, z + 2], "dirt")
        soil = "farmland[moisture=7]" if case.get("fruit") else case.get("soil", "dirt")
        put([x, y - 1, z], [x, y - 1, z], soil)
        if name == "sugar_cane" or case.get("fruit"):
            offset = 2 if case.get("fruit") else 1
            put([x + offset, y - 1, z], [x + offset, y - 1, z], "water[level=0]")
        if name in {"bamboo", "twisting_vines"}:
            put([x, y + 3, z], [x, y + 3, z], "stone")
        if name == "cocoa":
            put([x + 1, y, z], [x + 1, y, z], "jungle_log")
    edits.append({"lower": case["point"], "upper": case["point"], "block": "minecraft:" + case["block"], "paint": True})
    return edits


def inspect_growth(cases, read, catalog, grown=False):
    states = []

    def observe(point):
        actual = read(tuple(point))
        definition = catalog[actual[0]]["properties"]
        values = dict(actual[1])
        if set(values) != set(definition) or any(value not in definition[key] for key, value in values.items()):
            raise ValueError(f"Growth produced an invalid state at {point}: {actual}")
        states.append({"point": point, "actual": actual})
        return actual

    def expect(point, identifier):
        name, _, raw = identifier.partition("[")
        name = "minecraft:" + name
        values = dict(catalog[name]["defaults"])
        if raw:
            values.update(value.split("=") for value in raw.rstrip("]").split(","))
        actual = observe(point)
        if actual != (name, tuple(sorted(values.items()))):
            raise ValueError(f"Growth differs at {point}: {actual}, expected {identifier}")

    for case in cases:
        x, y, z = case["point"]
        name = case["block"].split("[", 1)[0]
        direction = case.get("direction")
        if not grown or case.get("stopped"):
            expect([x, y, z], case["block"])
            if direction:
                for offset in (1, 2):
                    expect([x, y + direction * offset, z], "water[level=0]" if name == "kelp" else "air")
            elif case.get("fruit"):
                for dx, dz in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    expect([x + dx, y, z + dz], "air")
        elif direction:
            for offset in range(3):
                point = [x, y + direction * offset, z]
                actual = observe(point)
                expected = case.get("body", name) if offset < 2 else name
                if actual[0] != "minecraft:" + expected:
                    raise ValueError(f"Growth is missing at {point}: {actual}, expected {expected}")
                if offset == 2 and name in {"kelp", "twisting_vines", "weeping_vines", "cave_vines"} and int(dict(actual[1])["age"]) < 2:
                    raise ValueError(f"The grown head did not retain its age at {point}: {actual}")
            expect([x, y + direction * 3, z], "air" if name in {"sugar_cane", "cactus"} else "stone")
        elif case.get("fruit"):
            fruit = case["fruit"]
            stem = observe([x, y, z])
            if stem[0] != "minecraft:attached_" + fruit + "_stem":
                raise ValueError(f"The stem did not attach to its fruit at {(x, y, z)}: {stem}")
            facing = dict(stem[1])["facing"]
            for side, dx, dz in (("east", 1, 0), ("west", -1, 0), ("south", 0, 1), ("north", 0, -1)):
                expect([x + dx, y, z + dz], fruit if side == facing else "air")
        else:
            expect([x, y, z], "cocoa[age=2,facing=east]")
    return states
