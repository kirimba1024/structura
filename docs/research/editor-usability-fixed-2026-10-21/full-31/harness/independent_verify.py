import gzip
import json
import math
import struct
import zlib
from collections import Counter
from pathlib import Path


class Reader:
    def __init__(self, data):
        self.data = data
        self.offset = 0

    def take(self, count):
        assert count >= 0 and self.offset + count <= len(self.data)
        value = self.data[self.offset:self.offset + count]
        self.offset += count
        return value

    def number(self, fmt):
        return struct.unpack(">" + fmt, self.take(struct.calcsize(">" + fmt)))[0]

    def text(self):
        raw = self.take(self.number("H")).replace(b"\xc0\x80", b"\x00")
        return raw.decode("utf-8", "surrogatepass").encode("utf-16", "surrogatepass").decode("utf-16")

    def payload(self, tag):
        if tag in [1, 2, 3, 4, 5, 6]:
            value = self.number({1:"b", 2:"h", 3:"i", 4:"q", 5:"f", 6:"d"}[tag])
        elif tag == 7:
            value = self.take(self.number("i")).hex()
        elif tag == 8:
            value = self.text()
        elif tag == 9:
            item_tag, count = self.number("B"), self.number("i")
            assert count >= 0
            value = {"element_type":item_tag, "items":[self.payload(item_tag) for _ in range(count)]}
        elif tag == 10:
            value = {}
            while (child_tag := self.number("B")) != 0:
                name = self.text()
                assert name not in value
                value[name] = self.payload(child_tag)
        elif tag in [11, 12]:
            count = self.number("i")
            assert count >= 0
            value = [self.number("i" if tag == 11 else "q") for _ in range(count)]
        else:
            raise ValueError("Unsupported NBT type " + str(tag))
        return {"type":tag, "value":value}

    def root(self):
        tag = self.number("B")
        name = self.text()
        result = self.payload(tag)
        assert self.offset == len(self.data), (self.offset, len(self.data))
        return name, result


def region(world, folder, rx, rz):
    path = world / folder / f"r.{rx}.{rz}.mca"
    data = path.read_bytes()
    result = {}
    for index in range(1024):
        offset = int.from_bytes(data[index * 4:index * 4 + 3], "big")
        if not offset:
            continue
        start = offset * 4096
        length = int.from_bytes(data[start:start + 4], "big")
        compression = data[start + 4]
        cx, cz = rx * 32 + index % 32, rz * 32 + index // 32
        if compression & 128:
            raw = (path.parent / f"c.{cx}.{cz}.mcc").read_bytes()
            compression &= 127
        else:
            raw = data[start + 5:start + 4 + length]
        if compression == 1:
            raw = gzip.decompress(raw)
        elif compression == 2:
            raw = zlib.decompress(raw)
        elif compression != 3:
            raise ValueError("Unsupported region compression " + str(compression))
        result[(cx, cz)] = Reader(raw).root()[1]
    return result


def compound(node):
    assert node["type"] == 10
    return node["value"]


def items(node):
    assert node["type"] == 9
    return node["value"]["items"]


out = Path(__file__).resolve().parent
run = json.loads((out / "run.json").read_text())
assert run["status"] in ["completed", "failed"] and run["original_world_unchanged"]
before_world, after_world = Path(run["original_world"]), Path(run["world"])
before_chunks = region(before_world, "region", -2, 1)
after_chunks = region(after_world, "region", -2, 1)
chest_point = (-873, -18, 570)


def chest(chunks):
    chunk = compound(chunks[(chest_point[0] // 16, chest_point[2] // 16)])
    matches = [x for x in items(chunk["block_entities"]) if tuple(compound(x)[a]["value"] for a in ["x", "y", "z"]) == chest_point]
    assert len(matches) == 1
    return matches[0]


before_chest, after_chest = chest(before_chunks), chest(after_chunks)
a, b = compound(before_chest).copy(), compound(after_chest).copy()
before_items, after_items = a.pop("Items"), b.pop("Items")
assert a == b, "Unrelated typed chest fields changed"
before_slots = {compound(x)["Slot"]["value"]:x for x in items(before_items)}
after_slots = {compound(x)["Slot"]["value"]:x for x in items(after_items)}
changed_slots = [s for s in sorted(before_slots.keys() | after_slots.keys()) if before_slots.get(s) != after_slots.get(s)]
assert len(changed_slots) == 1, changed_slots
slot = changed_slots[0]
value = compound(after_slots[slot])
assert value["id"] == {"type":8, "value":"minecraft:diamond"}
assert value["count"] == {"type":3, "value":7}
assert value["Slot"] == {"type":1, "value":slot}
assert before_items["value"]["element_type"] == after_items["value"]["element_type"] == 10
assert all(before_slots.get(s) == after_slots.get(s) for s in before_slots.keys() | after_slots.keys() if s != slot)

before_entities = region(before_world, "entities", -2, 1)
after_entities = region(after_world, "entities", -2, 1)


def entities(chunks):
    result = []
    for address, root in chunks.items():
        for entity in items(compound(root)["Entities"]):
            result.append((address, entity))
    return result


old, new = entities(before_entities), entities(after_entities)


def uuid(node):
    return tuple(compound(node)["UUID"]["value"])


def pos(node):
    return [x["value"] for x in items(compound(node)["Pos"])]


matches = [(p, e) for p, e in old if compound(e)["id"]["value"] == "minecraft:villager" and [math.floor(v) for v in pos(e)] == [-817, 81, 552]]
assert len(matches) == 1, len(matches)
old_address, original_entity = matches[0]
identity = uuid(original_entity)
changed = [(p, e) for p, e in new if uuid(e) == identity]
assert len(changed) == 1
new_address, moved_entity = changed[0]
assert old_address != new_address, "The scenario must cross a chunk boundary"
expected_pos = [a + b for a, b in zip(pos(original_entity), [20.375, 1.125, -0.625])]
assert pos(moved_entity) == expected_pos
assert compound(moved_entity)["Pos"]["value"]["element_type"] == 6
rotation = items(compound(moved_entity)["Rotation"])
old_yaw = items(compound(original_entity)["Rotation"])[0]["value"]
expected_yaw = (old_yaw + 90 + 180) % 360 - 180
assert abs(rotation[0]["value"] - expected_yaw) < 0.00002
assert rotation[1] == {"type":5, "value":25.0}
assert all(x["type"] == 5 for x in rotation)
left, right = compound(original_entity).copy(), compound(moved_entity).copy()
for key in ["Pos", "Rotation"]:
    left.pop(key)
    right.pop(key)
assert left == right, "Entity fields outside Pos/Rotation changed"
assert Counter(uuid(e) for _, e in old) == Counter(uuid(e) for _, e in new)
old_others = {uuid(e):e for _, e in old if uuid(e) != identity}
new_others = {uuid(e):e for _, e in new if uuid(e) != identity}
assert old_others == new_others, "Other saved entities changed"

report = {"result":"passed", "reader":"Independent standard-library Python, typed NBT from decompressed MCA payloads; no Structura code imported",
          "chest":{"position":chest_point, "changed_slots":changed_slots, "new_item":"minecraft:diamond", "count":7,
                   "slot_nbt_type":"byte", "count_nbt_type":"int", "other_slots_preserved":True, "other_typed_fields_preserved":True},
          "entity":{"uuid":identity, "source_chunk":old_address, "destination_chunk":new_address, "source_position":pos(original_entity),
                    "saved_position":pos(moved_entity), "saved_yaw":rotation[0]["value"], "saved_pitch":rotation[1]["value"],
                    "position_nbt_type":"list<double>", "rotation_nbt_type":"list<float>", "uuid_occurrences":len(changed),
                    "other_typed_fields_preserved":True, "region_entity_count_before":len(old), "region_entity_count_after":len(new), "other_entities_preserved":True},
          "copy_changed_files":run["copy_changes"], "original_world_unchanged":True}
(out / "independent-verification.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
print(json.dumps(report, ensure_ascii=False))
