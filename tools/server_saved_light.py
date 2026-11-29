import hashlib

from server_semantics import block_state, edit
from server_sequence import roots
from world_contracts import chunk


WEST = (31, 0)
EAST = (32, 0)
DIAGONAL = (32, 1)
OUTSIDE = (34, 0)
COLUMNS = [WEST, EAST, DIAGONAL, OUTSIDE]
AFFECTED = [WEST, EAST, DIAGONAL]
TORCH_ADD = (509, 65, 5)
TORCH_REMOVE = (509, 97, 5)
ROOF_START = (504, 116, 4)
ROOF_END = (511, 116, 12)
RECOLOR = (509, 144, 5)
CHANNELS = ("BlockLight", "SkyLight")
BOTTOM_SECTION = -4
PLAYABLE_SECTIONS = 24
ZERO_LIGHT = bytes(2048)
SCENARIO = {"columns": [list(column) for column in COLUMNS], "block": list(TORCH_ADD),
            "parentTag": "unused", "offset": [0, 0, 0],
            "edits": [edit(TORCH_ADD, "torch"), edit(TORCH_REMOVE, "air"),
                      edit(ROOF_START, "stone", upper=ROOF_END), edit(RECOLOR, "white_concrete")]}
RULES = ["gamerule randomTickSpeed 0", "gamerule doMobSpawning false", "gamerule doWeatherCycle false",
         "gamerule doDaylightCycle false", "weather clear", "time set day"]
SEED = ["kill @e", "setblock 509 64 5 minecraft:stone", "setblock 509 96 5 minecraft:stone",
        "setblock 509 97 5 minecraft:torch", "fill 512 116 4 519 116 12 minecraft:stone",
        "setblock 509 144 5 minecraft:black_concrete", "setblock 520 65 5 minecraft:chest[facing=north]",
        "item replace block 520 65 5 container.3 with minecraft:stone 4",
        "setblock 546 65 5 minecraft:gold_block", "setblock 519 68 17 minecraft:stone"]


def xyz(point):
    return " ".join(map(str, point))


def loading(east_first):
    first, second = (EAST, WEST) if east_first else (WEST, EAST)
    lead_x = first[0] * 16
    separate = f"execute if loaded {first[0] * 16} 65 0 unless loaded {second[0] * 16} 65 0"
    return [([f"forceload add {lead_x} 0"], [separate]),
            (["forceload add 496 0 559 31"], [f"execute if loaded {x * 16} 65 {z * 16}" for x, z in COLUMNS])]


def operations(action):
    edited = action != "create"
    seed = SEED if not edited else []
    if action == "reference":
        seed = [f"setblock {xyz(TORCH_ADD)} minecraft:torch", f"setblock {xyz(TORCH_REMOVE)} minecraft:air",
                f"fill {xyz(ROOF_START)} {xyz(ROOF_END)} minecraft:stone", f"setblock {xyz(RECOLOR)} minecraft:white_concrete"]
    conditions = [f"execute if block {xyz(TORCH_ADD)} minecraft:" + ("torch" if edited else "air"),
                  f"execute if block {xyz(TORCH_REMOVE)} minecraft:" + ("air" if edited else "torch"),
                  f"execute if block {xyz(ROOF_START)} minecraft:" + ("stone" if edited else "air"),
                  f"execute if block {xyz(RECOLOR)} minecraft:" + ("white_concrete" if edited else "black_concrete"),
                  "execute if block 520 65 5 minecraft:chest",
                  'execute if data block 520 65 5 Items[{Slot:3b,id:"minecraft:stone"}]',
                  "execute if block 546 65 5 minecraft:gold_block"]
    return seed, conditions


def interaction(action, east_first):
    def play(send, confirm):
        for rule in RULES:
            send(rule)
        for commands, conditions in loading(east_first):
            for command in commands:
                send(command)
            confirm(conditions, 25, "preparation_conditions")
        commands, conditions = operations(action)
        for command in commands:
            send(command)
        confirm(conditions)
    return play


def terrain(world):
    result = roots(world, "region", COLUMNS)
    if set(result) != set(COLUMNS):
        raise ValueError("The saved-light corpus is missing a managed column")
    return result


def sections(root):
    return {section["Y"][1]: section for section in root["sections"][1][1]}


def packed(section, channel):
    node = section.get(channel)
    if node is None:
        return None
    if node[0] != 7 or len(node[1]) != 2048:
        raise ValueError(f"{channel} must contain one native 2048-byte array")
    return bytes(value & 255 for value in node[1])


def sample(chunks, point, channel):
    x, y, z = point
    column = chunks[(x // 16, z // 16)]
    if column.get("isLightOn") != (1, 1):
        raise ValueError(f"Native lighting is unfinished at {point}")
    values = packed(sections(column).get(y // 16, {}), channel)
    if values is None:
        if channel == "BlockLight":
            return 0
        raise ValueError(f"Native sky channel is missing at witness {point}")
    nibble = (y % 16) * 256 + (z % 16) * 16 + x % 16
    return (values[nibble // 2] >> (4 * (nibble % 2))) & 15


def strip_light(root):
    result = {key: value for key, value in root.items() if key not in ("isLightOn", "sections")}
    result["sections"] = (9, (10, [{key: value for key, value in section.items() if key not in CHANNELS}
                                   for section in root["sections"][1][1]]))
    return result


def expected_blocks():
    changes = {TORCH_ADD: ("minecraft:air", "minecraft:torch"), TORCH_REMOVE: ("minecraft:torch", "minecraft:air"),
               RECOLOR: ("minecraft:black_concrete", "minecraft:white_concrete")}
    for x in range(ROOF_START[0], ROOF_END[0] + 1):
        for z in range(ROOF_START[2], ROOF_END[2] + 1):
            changes[x, ROOF_START[1], z] = ("minecraft:air", "minecraft:stone")
    return changes


def stored_columns(world):
    columns = set()
    for region in (world / "region").glob("r.*.*.mca"):
        _, rx, rz, _ = region.name.split(".")
        with region.open("rb") as file:
            table = file.read(4096)
        if len(table) != 4096:
            raise ValueError("The saved-light corpus has a truncated region table")
        for index in range(1024):
            if table[index * 4:(index + 1) * 4] != bytes(4):
                columns.add((int(rx) * 32 + index % 32, int(rz) * 32 + index // 32))
    return columns


def verify_before_ticks(source, saved):
    original, actual = terrain(source), terrain(saved)
    for address in AFFECTED:
        if original[address].get("isLightOn") != (1, 1) or actual[address].get("isLightOn") != (1, 0):
            raise ValueError(f"Save did not invalidate ready native light at {address}")
        if any(any(key in section for key in CHANNELS) for section in sections(actual[address]).values()):
            raise ValueError(f"Save retained stale packed light arrays at {address}")
    for neighbor in (EAST, DIAGONAL):
        if strip_light(original[neighbor]) != strip_light(actual[neighbor]):
            raise ValueError(f"Relighting changed non-light data in the unedited column {neighbor}")
    if chunk(source, "region", OUTSIDE)[1] != chunk(saved, "region", OUTSIDE)[1]:
        raise ValueError("Save rewrote the payload outside the light halo")
    if stored_columns(source) != set(COLUMNS) or stored_columns(saved) != set(COLUMNS):
        raise ValueError("Save changed the set of stored columns in the light corpus")
    old_cache, new_cache = {}, {}
    changes = expected_blocks()
    for point, (old, new) in changes.items():
        if block_state(original, point, old_cache) != (old, ()) or block_state(actual, point, new_cache) != (new, ()):
            raise ValueError(f"The native seed or the saved edit differs at {point}")
    return {"changed_blocks": len(changes), "invalidated_columns": AFFECTED, "unaltered_nonlight_columns": [EAST, DIAGONAL],
            "outside_payload_identical": True, "stored_columns_unchanged": True}


def compare_arrays(actual, expected):
    count, present = 0, 0
    equivalent_zeros = 0
    digest = hashlib.sha256()
    for column in COLUMNS:
        a, b = actual[column], expected[column]
        if a.get("isLightOn") != (1, 1) or b.get("isLightOn") != (1, 1):
            raise ValueError(f"Native lighting is unfinished in column {column}")
        left, right = sections(a), sections(b)
        normal_sections = range(BOTTOM_SECTION - 1, BOTTOM_SECTION + PLAYABLE_SECTIONS + 1)
        for section_y in sorted(set(normal_sections).union(left, right)):
            for channel in CHANNELS:
                one = packed(left.get(section_y, {}), channel)
                two = packed(right.get(section_y, {}), channel)
                if channel == "BlockLight" or section_y == BOTTOM_SECTION - 1:
                    no_light = (None, ZERO_LIGHT)
                    if one in no_light and two in no_light:
                        equivalent_zeros += one != two
                        one = two = None
                if one != two:
                    raise ValueError(f"Saved light differs in column {column}, section {section_y}, channel {channel}")
                count += 1
                digest.update(f"{column}:{section_y}:{channel}:{one is not None}\n".encode())
                if one is not None:
                    present += 1
                    digest.update(one)
    return {"channels_compared": count, "arrays_compared": present, "packed_bytes_compared": present * 2048,
            "equivalent_zero_encodings": equivalent_zeros, "light_sha256": digest.hexdigest()}


def witnesses(source, result):
    points = {
        "torch_add": ([(x, 65, 5) for x in range(509, 514)], "BlockLight"),
        "torch_remove": ([(x, 97, 5) for x in range(509, 514)], "BlockLight"),
        "roof": ([(510, 115, 8), (512, 115, 8), (512, 117, 8)], "SkyLight"),
        "recolor": ([(509, 143, 5), (509, 145, 5)], "SkyLight"),
    }
    result_values = {}
    for name, (positions, channel) in points.items():
        before = [sample(source, point, channel) for point in positions]
        after = [sample(result, point, channel) for point in positions]
        result_values[name] = {"points": positions, "channel": channel, "before": before, "after": after}
    add, remove, roof, recolor = [result_values[key] for key in ("torch_add", "torch_remove", "roof", "recolor")]
    torch = [14, 13, 12, 11, 10]
    if add["before"] != [0] * 5 or add["after"] != torch or remove["before"] != torch or remove["after"] != [0] * 5:
        raise ValueError("The torch witnesses did not prove crossing and clearing light at the region seam")
    if roof["before"] != [15, 14, 15] or roof["after"] != [10, 10, 15] or recolor["before"] != recolor["after"]:
        raise ValueError(f"The sky witnesses did not show the expected roof and recolor behavior: {roof}, {recolor}")
    return result_values


def compare(source, edited, reference, replay):
    baseline, actual, native, repeated = (terrain(world) for world in (source, edited, reference, replay))
    changes = expected_blocks()
    for roots in (actual, native, repeated):
        cache = {}
        for point, (_, name) in changes.items():
            if block_state(roots, point, cache) != (name, ()):
                raise ValueError(f"The native world lost the edited block at {point}")
    for column in COLUMNS:
        maps = actual[column]["Heightmaps"]
        if maps != native[column]["Heightmaps"] or maps != repeated[column]["Heightmaps"]:
            raise ValueError(f"Native heightmaps differ at {column}")
    heights = actual[WEST]["Heightmaps"][1]
    index = (8 % 16) * 16 + 510 % 16
    roof_heights = {name: ((words[index // 7] >> (9 * (index % 7))) & 511) + 16 * BOTTOM_SECTION
                    for name, (tag, words) in heights.items() if tag == 12 and len(words) == 37}
    if len(roof_heights) != 4 or set(roof_heights.values()) != {117}:
        raise ValueError(f"Native heightmaps did not put the first air block above the roof: {roof_heights}")
    return {"native_reference": compare_arrays(actual, native), "reverse_cold_load": compare_arrays(actual, repeated),
            "witnesses": witnesses(baseline, actual), "changed_blocks_reloaded": len(changes),
            "heightmap_columns_compared": len(COLUMNS), "roof_first_air_y": roof_heights}
