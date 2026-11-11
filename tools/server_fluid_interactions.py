import hashlib

from server_sequence import roots
from server_semantics import block_state, edit


CASES = [
    {"name": "source-water-lava", "y": 40,
     "gate": (523, 41, 26),
     "inputs": [((522, 41, 26), "water[level=0]"), ((524, 41, 26), "lava[level=0]")],
     "result": ((524, 41, 26), "minecraft:obsidian")},
    {"name": "source-water-flowing-lava", "y": 52,
     "gate": (523, 53, 26),
     "inputs": [((522, 53, 26), "water[level=0]"), ((524, 53, 26), "lava[level=4]"), ((524, 54, 26), "lava[level=0]")],
     "result": ((524, 53, 26), "minecraft:cobblestone")},
    {"name": "lava-above-water", "y": 64,
     "gate": (522, 66, 26),
     "inputs": [((522, 65, 26), "water[level=0]"), ((522, 67, 26), "lava[level=0]")],
     "result": ((522, 65, 26), "minecraft:stone")},
    {"name": "waterlogged-wall-and-lava", "y": 76,
     "gate": (523, 77, 26),
     "inputs": [((522, 77, 26), "cobblestone_wall[waterlogged=true]"), ((524, 77, 26), "lava[level=0]")],
     "result": ((524, 77, 26), "minecraft:obsidian")},
    {"name": "basalt-generator", "y": 88,
     "gate": (523, 89, 26),
     "inputs": [((523, 88, 26), "soul_soil"), ((524, 89, 26), "blue_ice"), ((522, 89, 26), "lava[level=0]")],
     "result": ((523, 89, 26), "minecraft:basalt")},
]
EDITS = []
for case in CASES:
    y = case["y"]
    barrier = ((521, y + 2, 25), (524, y + 2, 28)) if case["name"] == "lava-above-water" else ((523, y + 1, 25), (523, y + 2, 28))
    EDITS += [edit((520, y, 24), "stone", upper=(525, y + 3, 29)),
              edit((521, y + 1, 25), "air", upper=(524, y + 2, 28)),
              edit(barrier[0], "stone", upper=barrier[1])]
    EDITS += [edit(point, block) for point, block in case["inputs"]]
EDITS.append(edit((510, 64, 4), "glass"))
SCENARIO = {"columns": [[31, 0], [32, 0], [31, 1], [32, 1]], "block": [510, 64, 4],
            "parentTag": "unused", "offset": [0, 0, 0], "edits": EDITS}


def preparation(load, dimension):
    if dimension != "overworld":
        raise ValueError("The mixed-fluid corpus requires the Overworld")
    return load, [f"execute if loaded {x * 16} 64 {z * 16}" for x, z in SCENARIO["columns"]]


def console(action, dimension="overworld"):
    if dimension != "overworld":
        raise ValueError("The mixed-fluid corpus requires the Overworld")
    load = ["forceload add 496 0 527 31", "gamerule randomTickSpeed 0", "gamerule doMobSpawning false",
            "gamerule doWeatherCycle false", "gamerule doDaylightCycle false", "weather clear", "time set day"]
    commands = ["setblock 510 64 4 minecraft:stone"] if action == "create" else open_gates()
    return load, commands, [
        "execute if block 510 64 4 minecraft:" + ("stone" if action == "create" else "glass")]


def reference_commands(dimension="overworld"):
    if dimension != "overworld":
        raise ValueError("The mixed-fluid corpus requires the Overworld")
    return [("setblock" if item["lower"] == item["upper"] else "fill") + " " +
            " ".join(map(str, item["lower"] if item["lower"] == item["upper"] else item["lower"] + item["upper"])) + " " + item["block"]
            for item in EDITS] + open_gates()


def open_gates():
    return ["setblock " + " ".join(map(str, case["gate"])) + " minecraft:air" for case in CASES]


def verify_before_ticks(world):
    terrain, cache = roots(world, "region", SCENARIO["columns"]), {}
    checked = 0
    for case in CASES:
        if block_state(terrain, case["gate"], cache) != ("minecraft:stone", ()):
            raise ValueError("The mixed-fluid gate is not closed before game ticks: " + case["name"])
        for point, identifier in case["inputs"]:
            name, _, raw = identifier.partition("[")
            properties = dict(value.split("=") for value in raw.rstrip("]").split(",")) if raw else {}
            actual = block_state(terrain, point, cache)
            if actual[0] != "minecraft:" + name or any(dict(actual[1]).get(key) != value for key, value in properties.items()):
                raise ValueError(f"Mixed-fluid input differs before game ticks at {point}: {actual}; expected {identifier}")
            checked += 1
    return {"input_states_checked": checked, "cases": len(CASES), "reader": "independent Python Anvil/NBT"}


def compare(edited, reference):
    actual, expected = roots(edited, "region", SCENARIO["columns"]), roots(reference, "region", SCENARIO["columns"])
    cache_a, cache_b, checked = {}, {}, 0
    digest, outcomes = hashlib.sha256(), []
    for case in CASES:
        for y in range(case["y"], case["y"] + 4):
            for z in range(24, 30):
                for x in range(520, 526):
                    point = (x, y, z)
                    a, b = block_state(actual, point, cache_a), block_state(expected, point, cache_b)
                    if a != b:
                        raise ValueError(f"Mixed-fluid result differs at {point}: Structura {a}; vanilla {b}")
                    digest.update(f"{point}:{a!r}\n".encode())
                    checked += 1
        point, wanted = case["result"]
        result = block_state(expected, point, cache_b)
        if result[0] != wanted:
            raise ValueError(f"The vanilla mixed-fluid control did not reach {wanted}: {case['name']}: {result}")
        outcomes.append({"name": case["name"], "point": point, "result": result})
    return {"blocks_checked": checked, "states_sha256": digest.hexdigest(), "cases": outcomes,
            "reader": "independent Python Anvil/NBT", "reference": "closed gates opened in both worlds after load; at least 200 ticks; random ticks disabled"}
