import gzip
import json
import zipfile

from server_semantics import block_state, edit
from server_sequence import roots
from world_contracts import decode, encode


CASES = [("water", (502, 141, 6), (501, 141, 6)), ("lava", (512, 141, 6), (511, 141, 6))]
EDITS = []
for kind, (x, y, z), _ in CASES:
    EDITS += [edit((x - 2, y - 1, z - 2), "stone", upper=(x + 2, y + 2, z + 2)),
              edit((x - 1, y, z - 1), "air", upper=(x + 1, y + 2, z + 1)),
              edit((x, y, z), kind + "[level=0]")]
SCENARIO = {"columns": [[31, 0], [32, 0], [31, 1], [32, 1]], "block": [502, 141, 6],
            "parentTag": "unused", "offset": [0, 0, 0], "edits": EDITS}


def configure(world, client, ultrawarm):
    if any((world / "data" / name).exists() for name in ("chunks.dat", "forcedchunks.dat")):
        raise ValueError("Fluid timing requires a corpus without previously forced chunks")
    level = world / "level.dat"
    root = decode(gzip.decompress(level.read_bytes()))
    data = root["Data"][1]
    spawn_x, spawn_z = (data["Spawn" + axis][1] // 16 for axis in ("X", "Z"))
    if any(max(abs(spawn_x - x // 16), abs(spawn_z - z // 16)) <= 11 for _, (x, _, z), _ in CASES):
        raise ValueError("Fluid timing cases must be outside the startup spawn area")
    with zipfile.ZipFile(client) as archive:
        definition = json.loads(archive.read("data/minecraft/dimension_type/overworld.json"))
        pack_format = json.loads(archive.read("version.json"))["pack_version"]["data"]
    definition["ultrawarm"] = ultrawarm
    pack = world / "datapacks/structura-fluid-timing"
    target = pack / "data/structura/dimension_type/fluid_timing.json"
    target.parent.mkdir(parents=True)
    target.write_text(json.dumps(definition) + "\n")
    (pack / "pack.mcmeta").write_text(json.dumps({"pack": {"pack_format": pack_format, "description": "Structura first fluid tick fixture"}}) + "\n")
    data["WorldGenSettings"][1]["dimensions"][1]["minecraft:overworld"][1]["type"] = (8, "structura:fluid_timing")
    data["DataPacks"][1]["Enabled"][1][1].append("file/structura-fluid-timing")
    rules = data["GameRules"][1]
    if "spawnChunkRadius" in rules:
        rules["spawnChunkRadius"] = (8, "0")
    level.write_bytes(gzip.compress(encode(root), mtime=0))
    return {"dimension": "minecraft:overworld", "type": "structura:fluid_timing", "ultrawarm": ultrawarm,
            "definition": definition, "pack_format": pack_format, "spawn_chunk": [spawn_x, spawn_z]}


def verify_before_ticks(world, ultrawarm):
    terrain, cache = roots(world, "region"), {}
    result = []
    for kind, center, witness in CASES:
        if block_state(terrain, center, cache) != ("minecraft:" + kind, (("level", "0"),)) or block_state(terrain, witness, cache) != ("minecraft:air", ()):
            raise ValueError("Saved first-tick fluid or empty witness differs: " + kind)
        ticks = terrain[(center[0] // 16, center[2] // 16)]["fluid_ticks"][1][1]
        matching = [tick for tick in ticks if tuple(tick.get(axis, (0, None))[1] for axis in ("x", "y", "z")) == center and tick.get("i") == (8, "minecraft:" + kind)]
        delay = 5 if kind == "water" else 10 if ultrawarm else 30
        if len(matching) != 1 or matching[0].get("t") != (3, delay):
            raise ValueError(f"Saved first-tick delay differs for {kind}: {matching}")
        result.append({"kind": kind, "center": center, "witness": witness, "delay": delay})
    return {"reader": "independent Python Anvil/NBT", "cases": result}


def console(action, dimension="overworld"):
    return ["tick freeze", "forceload add 496 0 527 31"], [], []


def preparation(load, dimension):
    return load, [f"execute if loaded {x * 16} 141 {z * 16}" for x, z in SCENARIO["columns"]]


def checkpoints(ultrawarm):
    lava_delay = 10 if ultrawarm else 30
    result = []
    for offset in (0, 4, 5, lava_delay - 1, lava_delay):
        conditions = []
        for kind, center, witness in CASES:
            expected = kind if offset >= (5 if kind == "water" else lava_delay) else "air"
            conditions.append("execute if block " + " ".join(map(str, witness)) + " minecraft:" + expected)
            conditions.append("execute if block " + " ".join(map(str, center)) + " minecraft:" + kind + "[level=0]")
        result.append((offset, conditions))
    return result


def verify_after_ticks(world):
    terrain, cache = roots(world, "region"), {}
    result = []
    for kind, _, witness in CASES:
        actual = block_state(terrain, witness, cache)
        if actual[0] != "minecraft:" + kind:
            raise ValueError("First fluid update was not persisted at " + str(witness))
        result.append({"witness": witness, "state": actual})
    return {"reader": "independent Python Anvil/NBT", "cases": result}
