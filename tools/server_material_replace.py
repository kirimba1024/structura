from dataclasses import dataclass, field, replace
import json

import server_sequence
from world_contracts import section_states


@dataclass(frozen=True)
class Case:
    point: tuple
    source: str
    target: str
    properties: dict
    overrides: dict = field(default_factory=dict)

    def state(self, edited):
        properties = self.properties | self.overrides if edited else self.properties
        return "minecraft:" + (self.target if edited else self.source), tuple(sorted(properties.items()))


BASE = [
    Case((499 + 3 * (i % 10), 64, 2 + 3 * (i // 10)), "oak_leaves", "spruce_leaves",
         {"distance": str(i % 7 + 1), "persistent": str(i % 2 == 0).lower(), "waterlogged": str(i % 4 == 0).lower()})
    for i in range(20)
]
BASE += [
    Case((499 + 3 * i, 64, 8), "oak_stairs", "spruce_stairs",
         {"facing": ("north", "east", "south", "west")[i // 2], "half": ("bottom", "top")[i % 2],
          "shape": "straight", "waterlogged": str(i % 3 == 0).lower()})
    for i in range(8)
]
BASE += [Case((499 + 3 * i, 64, 11), "oak_log", "spruce_log", {"axis": axis}) for i, axis in enumerate("xyz")]
BASE += [
    Case((499, 64, 14), "azalea_leaves", "birch_leaves", {"distance": "2", "persistent": "true", "waterlogged": "false"},
         {"persistent": "false"}),
    Case((511, 64, 11), "oak_sign", "spruce_sign", {"rotation": "7", "waterlogged": "false"}),
    Case((512, 64, 11), "oak_hanging_sign", "spruce_hanging_sign", {"rotation": "9", "waterlogged": "false", "attached": "true"}),
    Case((518, 64, 11), "red_shulker_box", "blue_shulker_box", {"facing": "west"}),
    Case((523, 64, 11), "white_banner", "blue_banner", {"rotation": "11"}),
]
CASES = BASE + [replace(case, point=(case.point[0], case.point[1], case.point[2] + 16)) for case in BASE]
CONTROLS = {(526, 64, 13): ("minecraft:gold_block", ()), (526, 64, 29): ("minecraft:oak_log", (("axis", "x"),))}
OBJECT_IDS = {"oak_sign": "minecraft:sign", "oak_hanging_sign": "minecraft:hanging_sign",
              "red_shulker_box": "minecraft:shulker_box", "white_banner": "minecraft:banner"}
FRONT = ("Привет 🍃", "表", "", "Oak")
BACK = ("Обратная сторона", "雪", "", "Spruce")


def block_identifier(state):
    name, properties = state
    return name + ("[" + ",".join(key + "=" + value for key, value in properties) + "]" if properties else "")


def scenario_edits():
    result = []
    for z in (0, 16):
        groups = {}
        for case in CASES:
            if case.point[2] // 16 * 16 == z:
                target = block_identifier(("minecraft:" + case.target, tuple(sorted(case.overrides.items()))))
                groups.setdefault((case.source, target), []).append(list(case.point))
        for (source, target), cells in groups.items():
            edit = {"lower": [496, 64, z], "upper": [527, 79, z + 15],
                    "block": target, "paint": False, "replaceMaterial": "minecraft:" + source}
            if z == 16:
                edit["cells"] = cells
            result.append(edit)
    return result


SCENARIO = {**server_sequence.SCENARIO, "block": list(BASE[0].point), "parentTag": "unused", "offset": [0, 0, 0],
            "edits": scenario_edits()}


def preparation(load, dimension):
    return server_sequence.preparation(load)


def xyz(point):
    return " ".join(map(str, point))


def sign_messages(values):
    return "[" + ",".join(json.dumps(json.dumps({"text": value}, ensure_ascii=False), ensure_ascii=False) for value in values) + "]"


def banner_patterns(version):
    if version == "1.20.4":
        return "Patterns", [{"Pattern": (8, "bs"), "Color": (3, 14)}, {"Pattern": (8, "ts"), "Color": (3, 11)}]
    return "patterns", [{"pattern": (8, "minecraft:stripe_bottom"), "color": (8, "red")},
                        {"pattern": (8, "minecraft:stripe_top"), "color": (8, "blue")}]


def console(action, version):
    load = ["forceload add 496 0 527 31", "gamerule randomTickSpeed 0", "gamerule doMobSpawning false",
            "gamerule doWeatherCycle false", "gamerule doDaylightCycle false", "weather clear", "time set day"]
    seed = ["kill @e", "fill 496 63 0 527 63 31 minecraft:stone"]
    for case in CASES:
        x, y, z = case.point
        distance = int(case.properties.get("distance", "7"))
        if distance < 7:
            seed.append(f"setblock {x} {y + distance} {z} minecraft:jungle_log")
            for step in range(distance - 1, 0, -1):
                seed.append(f"setblock {x} {y + step} {z} minecraft:jungle_leaves[distance={distance - step},persistent=true]")
        if case.properties.get("waterlogged") == "true":
            seed += [f"setblock {x + dx} {y} {z + dz} minecraft:stone" for dx, dz in ((1, 0), (-1, 0), (0, 1), (0, -1))]
        if case.source == "oak_hanging_sign":
            seed.append(f"setblock {x} {y + 1} {z} minecraft:stone")
    patterns_key, patterns = banner_patterns(version)
    patterns_snbt = json.dumps([{key: node[1] for key, node in layer.items()} for layer in patterns], separators=(",", ":"))
    sign = "{front_text:{messages:" + sign_messages(FRONT) + ',color:"blue",has_glowing_text:1b},back_text:{messages:' \
        + sign_messages(BACK) + ',color:"red",has_glowing_text:0b},is_waxed:1b}'
    for case in CASES:
        position = xyz(case.point)
        state = block_identifier(case.state(False))
        if case.source in ("oak_sign", "oak_hanging_sign"):
            state += sign
        elif case.source == "white_banner":
            state += "{" + patterns_key + ":" + patterns_snbt + "}"
        seed.append(f"setblock {position} {state}")
        if case.source == "red_shulker_box":
            item_data = server_sequence.item_custom_data_suffix(version)
            seed.append(f"item replace block {position} container.5 with minecraft:diamond{item_data} 3")
    seed += [f"setblock {xyz(point)} {block_identifier(state)}" for point, state in CONTROLS.items()]
    conditions = [f"execute if block {xyz(case.point)} {block_identifier(case.state(action == 'check'))}" for case in CASES]
    conditions += [f"execute if block {xyz(point)} {block_identifier(state)}" for point, state in CONTROLS.items()]
    return load, seed if action == "create" else [], conditions


def verify_seeded_object(node, case, version):
    identifier = OBJECT_IDS[case.source]
    if node.get("id") != (8, identifier) or any(node.get(axis) != (3, value) for axis, value in zip("xyz", case.point)):
        raise ValueError(f"The seeded object at {case.point} has the wrong ID or typed coordinates")
    if identifier in ("minecraft:sign", "minecraft:hanging_sign"):
        for side, expected, color, glowing in (("front_text", FRONT, "blue", 1), ("back_text", BACK, "red", 0)):
            tag, text = node[side]
            messages = text["messages"]
            lines = [json.loads(value) for value in messages[1][1]]
            contents = tuple(line.get("text") if isinstance(line, dict) else line for line in lines)
            if (tag != 10 or messages[0] != 9 or messages[1][0] != 8 or contents != expected
                    or text.get("color") != (8, color) or text.get("has_glowing_text") != (1, glowing) or node.get("is_waxed") != (1, 1)):
                raise ValueError(f"The seeded Unicode text or flags differ at {case.point} {side}")
    elif identifier == "minecraft:shulker_box":
        count_key, count_tag = server_sequence.inventory_count_field(version)
        tag, (element, items) = node["Items"]
        if tag != 9 or element != 10 or len(items) != 1:
            raise ValueError("The seeded shulker must have one compound item")
        item = items[0]
        if (item.get("id") != (8, "minecraft:diamond") or item.get("Slot") != (1, 5)
                or item.get(count_key) != (count_tag, 3)
                or server_sequence.item_custom_data(item, version) != (10, server_sequence.TYPED_FIELDS)):
            raise ValueError("The seeded shulker item or typed custom data differs")
    else:
        key, patterns = banner_patterns(version)
        if node.get(key) != (9, (10, patterns)):
            raise ValueError("The seeded banner patterns differ")


def verify(source, edited, version):
    original = server_sequence.roots(source, "region")
    saved = server_sequence.roots(edited, "region")
    expected_states = [(case.point, case.state(False), case.state(True)) for case in CASES]
    expected_states += [(point, state, state) for point, state in CONTROLS.items()]
    section_y = 64 // 16
    checked = 0
    for column, root in original.items():
        old = section_states(next(section for section in root["sections"][1][1] if section["Y"][1] == section_y))
        actual = section_states(next(section for section in saved[column]["sections"][1][1] if section["Y"][1] == section_y))
        expected = list(old)
        for point, prior, following in expected_states:
            x, y, z = point
            if (x // 16, z // 16) != column:
                continue
            index = (y % 16) * 256 + (z % 16) * 16 + x % 16
            if old[index] != prior:
                raise ValueError(f"The native source state differs at {point}: {old[index]} != {prior}")
            expected[index] = following
        if actual != expected:
            index = next(i for i, pair in enumerate(zip(actual, expected)) if pair[0] != pair[1])
            point = (column[0] * 16 + index % 16, 64 + index // 256, column[1] * 16 + index // 16 % 16)
            raise ValueError(f"The material replacement differs at {point}: {actual[index]} != {expected[index]}")
        checked += len(expected)
    def objects(terrain):
        records = [node for root in terrain.values() for node in root["block_entities"][1][1]]
        by_position = {tuple(node[axis][1] for axis in "xyz"): node for node in records}
        if len(by_position) != len(records):
            raise ValueError("The material corpus contains duplicate block entity positions")
        return by_position
    before, after = objects(original), objects(saved)
    object_cases = [case for case in CASES if case.source in OBJECT_IDS]
    if set(before) != {case.point for case in object_cases} or before != after:
        raise ValueError("Material Replace changed the complete block entity records")
    for case in object_cases:
        verify_seeded_object(before[case.point], case, version)
    return {"section_cells_checked": checked, "changes": len(CASES), "palette_changes": len(BASE),
            "masked_changes": len(BASE), "block_entities": len(before), "block_entity_types": sorted(OBJECT_IDS.values()),
            "typed_item_tags": list(range(1, 13)), "reader": "independent Python Anvil/NBT"}
