import copy
import gzip
import hashlib
import json
import struct
import uuid

from world_contracts import chunk, decode, encode, section_states


SCENARIO = {"columns": [[31, 0], [32, 0], [31, 1], [32, 1]], "block": [510, 64, 4],
            "parentTag": "structura-parent", "offset": [16, 0, 0]}
WORLD_VERSIONS = {"1.20.4": 3700, "1.20.5": 3837, "1.21.1": 3955}
TYPED = '{byte:1b,short:2s,int:3,long:9007199254740993L,float:1.25f,double:2.5d,bytes:[B;1b,-2b],ints:[I;3,-4],longs:[L;5L,-6L],text:"kept",list:[{value:1s}],empty:{}}'
TYPED_FIELDS = {"byte": (1, 1), "short": (2, 2), "int": (3, 3), "long": (4, 9007199254740993),
                "float": (5, struct.pack(">f", 1.25)), "double": (6, struct.pack(">d", 2.5)),
                "bytes": (7, [1, -2]), "text": (8, "kept"), "list": (9, (10, [{"value": (2, 1)}])),
                "empty": (10, {}), "ints": (11, [3, -4]), "longs": (12, [5, -6])}
FILLS = [
    ((510, 14, 8), (513, 17, 11), "minecraft:stone"),
    ((511, 15, 9), (512, 16, 10), "minecraft:water[level=0]"),
    ((510, 14, 4), (513, 14, 6), "minecraft:stone"),
    ((511, 15, 4), (511, 15, 4), "minecraft:oak_door[facing=east,half=lower,hinge=left,open=false,powered=false]"),
    ((511, 16, 4), (511, 16, 4), "minecraft:oak_door[facing=east,half=upper,hinge=left,open=false,powered=false]"),
    ((511, 15, 6), (511, 15, 6), "minecraft:red_bed[facing=east,occupied=false,part=foot]"),
    ((512, 15, 6), (512, 15, 6), "minecraft:red_bed[facing=east,occupied=false,part=head]"),
    ((510, 64, 4), (510, 64, 4), "minecraft:glass"),
    ((510, 15, 14), (513, 16, 14), "minecraft:stone"),
]


def inventory_count_field(version):
    return ("Count", 1) if version == "1.20.4" else ("count", 3)


def item_custom_data_suffix(version):
    return TYPED if inventory_count_field(version)[1] == 1 else "[minecraft:custom_data=" + TYPED + "]"


def item_custom_data(item, version):
    if inventory_count_field(version)[1] == 1:
        return item.get("tag")
    components = item.get("components")
    return components[1].get("minecraft:custom_data") if components and components[0] == 10 else None


def preparation(load):
    return load, [f"execute if loaded {x * 16} 64 {z * 16}" for x, z in SCENARIO["columns"]]


def console(action, version):
    load = ["forceload add 496 0 527 31"]
    count_field, count_tag = inventory_count_field(version)
    item_data = item_custom_data_suffix(version)
    count = ("3" if action == "create" else "9") + ("b" if count_tag == 1 else "")
    seed = [
        "gamerule doMobSpawning false", "gamerule doWeatherCycle false", "weather clear", "time set day", "kill @e",
        "setblock 510 64 2 minecraft:chest",
        f"item replace block 510 64 2 container.0 with minecraft:stone{item_data} 3",
        "setblock 511 63 2 minecraft:stone",
        'setblock 511 64 2 minecraft:oak_sign{front_text:{messages:[\'{"text":"Structura"}\',\'{"text":"R3"}\',\'{"text":""}\',\'{"text":""}\']}}',
        "setblock 510 64 4 minecraft:stone",
        'summon minecraft:pig 503.5 65 3.5 {NoAI:1b,NoGravity:1b,PersistenceRequired:1b,Tags:["structura-parent"],Passengers:[{id:"minecraft:chicken",NoAI:1b,NoGravity:1b,PersistenceRequired:1b,Tags:["structura-passenger"]}]}',
        'summon minecraft:cow 519.5 65 19.5 {NoAI:1b,NoGravity:1b,PersistenceRequired:1b,Tags:["structura-neighbor"]}',
    ]
    conditions = [
        "execute if block 510 64 2 minecraft:chest", "execute if block 511 64 2 minecraft:oak_sign",
        'execute if data block 510 64 2 Items[{id:"minecraft:stone",' + f"{count_field}:{count}" + "}]",
        "execute if entity @e[tag=structura-parent]", "execute if entity @e[tag=structura-passenger]",
        "execute if entity @e[tag=structura-neighbor]",
        "execute if block 510 64 4 minecraft:" + ("stone" if action == "create" else "glass"),
    ]
    if action == "check":
        conditions += ["execute if block 511 15 9 minecraft:water[level=0]",
                       "execute if block 511 15 4 minecraft:oak_door[half=lower]",
                       "execute if block 511 16 4 minecraft:oak_door[half=upper]",
                       "execute if block 511 15 6 minecraft:red_bed[part=foot]",
                       "execute if block 512 15 6 minecraft:red_bed[part=head]"]
    return load, seed, conditions


def roots(world, folder, columns=None):
    result = {}
    for address in map(tuple, SCENARIO["columns"] if columns is None else columns):
        path = world / folder / f"r.{address[0] // 32}.{address[1] // 32}.mca"
        if not path.exists():
            continue
        data = path.read_bytes()
        index = (address[0] % 32 + 32 * (address[1] % 32)) * 4
        if len(data) < 8192:
            raise ValueError("Truncated independent oracle region")
        if data[index:index + 4] != bytes(4):
            result[address] = chunk(world, folder, address)[0]
    return result


def verify_version(world, version, columns):
    expected = (3, WORLD_VERSIONS[version])
    with gzip.open(world / "level.dat", "rb") as file:
        data = file.read((16 << 20) + 1)
    if len(data) > 16 << 20:
        raise ValueError("Corpus level.dat exceeds the decoded metadata limit")
    metadata = decode(data).get("Data")
    if metadata is None or metadata[0] != 10 or metadata[1].get("DataVersion") != expected:
        raise ValueError(f"Corpus level.dat must use DataVersion {expected[1]} for Java {version}")
    terrain = roots(world, "region", columns)
    addresses = {tuple(column) for column in columns}
    if set(terrain) != addresses or any(root.get("DataVersion") != expected for root in terrain.values()):
        raise ValueError(f"Every corpus column must use DataVersion {expected[1]} for Java {version}")
    return {"data_version": expected[1], "columns": len(addresses)}


def state(terrain, point, cache):
    x, y, z = point
    key = (x // 16, z // 16, y // 16)
    if key not in cache:
        root = terrain[(key[0], key[1])]
        sections = {node["Y"][1]: node for node in root["sections"][1][1]}
        cache[key] = section_states(sections[key[2]])
    return cache[key][(x % 16) + (z % 16) * 16 + (y % 16) * 256]


def entity_records(world, version):
    result = {}
    def visit(node, column, parent=None):
        uuid_tag, words = node["UUID"]
        if uuid_tag != 11 or len(words) != 4:
            raise ValueError("Independent reader expected a four-int UUID")
        identity = str(uuid.UUID(bytes=struct.pack(">4i", *words)))
        if identity in result:
            raise ValueError("Independent reader found a duplicate entity UUID")
        result[identity] = {"id": node["id"][1], "column": list(column), "parent": parent,
                            "position": [struct.unpack(">d", value)[0] for value in node["Pos"][1][1]],
                            "tags": sorted(node.get("Tags", (9, (8, [])))[1][1])}
        for child in node.get("Passengers", (9, (10, [])))[1][1]:
            visit(child, column, identity)
    for column, root in roots(world, "entities").items():
        if root.get("DataVersion") != (3, WORLD_VERSIONS[version]) or root.get("Position") != (11, list(column)):
            raise ValueError(f"Entity column {column} has the wrong version or stored address")
        for node in root["Entities"][1][1]:
            visit(node, column)
    return result


def verify_chest(original, saved, version):
    expected = copy.deepcopy(original)
    tag, (item_tag, items) = expected["Items"]
    count_field, count_tag = inventory_count_field(version)
    if tag != 9 or item_tag != 10 or len(items) != 1:
        raise ValueError("The source chest does not contain exactly one compound item")
    item = items[0]
    if item.get("id") != (8, "minecraft:stone") or item.get("Slot") != (1, 0) or item.get(count_field) != (count_tag, 3):
        raise ValueError("The source chest does not contain the seeded item with its native count type")
    custom = item_custom_data(item, version)
    if custom != (10, TYPED_FIELDS):
        raise ValueError("The source custom data differs from the seeded NBT types or values")
    item[count_field] = (count_tag, 9)
    if saved != expected:
        raise ValueError("The saved chest differs from the source beyond the native count change")
    stable_custom = (10, dict(sorted(custom[1].items())))
    return {"inventory_count": 9, "inventory_count_field": count_field, "inventory_count_tag": count_tag,
            "typed_custom_data_sha256": hashlib.sha256(encode({"data": stable_custom})).hexdigest(),
            "typed_custom_data_tags": sorted({node[0] for node in custom[1].values()})}


def verify(source, edited, version):
    terrain = roots(edited, "region")
    expected = {}
    for lower, upper, identifier in FILLS:
        name, _, properties = identifier.partition("[")
        properties = tuple(sorted(part.split("=", 1) for part in properties.rstrip("]").split(","))) if properties else ()
        properties = tuple(tuple(pair) for pair in properties)
        for y in range(lower[1], upper[1] + 1):
            for z in range(lower[2], upper[2] + 1):
                for x in range(lower[0], upper[0] + 1):
                    expected[(x, y, z)] = (name, properties)
    for index in range(8):
        expected[(510 + index % 4, 15 + index // 4, 15)] = (["minecraft:stone", "minecraft:glass", "minecraft:gold_block"][index % 3], ())
    cache = {}
    for point, wanted in expected.items():
        actual = state(terrain, point, cache)
        if actual != wanted:
            raise ValueError(f"Independent block result differs at {point}: {actual} != {wanted}")
    def objects(terrain):
        return {tuple(node[axis][1] for axis in ("x", "y", "z")): node
                for root in terrain.values() for node in root["block_entities"][1][1]}
    original_objects, saved_objects = objects(roots(source, "region")), objects(terrain)
    inventory = verify_chest(original_objects[(510, 64, 2)], saved_objects[(510, 64, 2)], version)
    original_sign = original_objects[(511, 64, 2)]
    tag, (line_tag, messages) = original_sign["front_text"][1]["messages"]
    lines = [json.loads(message) for message in messages] if tag == 9 and line_tag == 8 else []
    text = [line.get("text") if isinstance(line, dict) else line for line in lines]
    if text != ["Structura", "R3", "", ""] or saved_objects[(511, 64, 2)] != original_sign:
        raise ValueError("The sign differs from the seeded text or its complete source NBT")
    expected_entities, actual_entities = entity_records(source, version), entity_records(edited, version)
    parent = next(key for key, value in expected_entities.items() if "structura-parent" in value["tags"])
    children = [key for key, value in expected_entities.items() if value["parent"] == parent]
    if len(children) != 1:
        raise ValueError("The source parent does not own exactly one passenger")
    for identity in [parent, *children]:
        expected_entities[identity]["position"][0] += 16
        expected_entities[identity]["column"] = [32, 0]
    if expected_entities != actual_entities:
        raise ValueError("Independent UUID, position or passenger ownership differs")
    return {"blocks_checked": len(expected), "entities_checked": len(actual_entities), "passengers": len(children),
            **inventory, "sign_unchanged": True,
            "region_and_section_seams": True, "reader": "independent Python Anvil/NBT"}
