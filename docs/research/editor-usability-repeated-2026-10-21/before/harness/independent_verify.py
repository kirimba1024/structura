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
assert changed_slots == [10,13,16],changed_slots
for slot,item,count in [(10,"minecraft:gold_block",2),(16,"minecraft:diamond",6)]:
    value = compound(after_slots[slot])
    assert value["id"] == {"type":8,"value":item}
    assert value["count"] == {"type":3,"value":count}
    assert value["Slot"] == {"type":1,"value":slot}
assert 13 not in after_slots
assert before_items["value"]["element_type"] == after_items["value"]["element_type"] == 10
assert all(before_slots.get(s) == after_slots.get(s) for s in before_slots.keys() | after_slots.keys() if s not in changed_slots)
chunk_changes=[]
for key in sorted(before_chunks.keys() | after_chunks.keys()):
    if before_chunks.get(key)==after_chunks.get(key):continue
    x=compound(before_chunks[key]);y=compound(after_chunks[key])
    changed_keys=sorted(k for k in x.keys() | y.keys() if x.get(k)!=y.get(k))
    sections=[]
    xs={compound(s)["Y"]["value"]:compound(s) for s in items(x["sections"])}
    ys={compound(s)["Y"]["value"]:compound(s) for s in items(y["sections"])}
    for level in sorted(xs.keys() | ys.keys()):
        left,right=xs.get(level,{}),ys.get(level,{})
        keys=sorted(k for k in left.keys() | right.keys() if left.get(k)!=right.get(k))
        if keys:sections.append({"Y":level,"changed_fields":keys})
        assert all(left.get(k)==right.get(k) for k in left.keys() | right.keys() if k not in ["SkyLight","BlockLight"]), (key,level,keys)
    assert all(x.get(k)==y.get(k) for k in x.keys() | y.keys() if k not in ["sections","block_entities","Heightmaps","isLightOn"]), (key,changed_keys)
    chunk_changes.append({"chunk":key,"changed_fields":changed_keys,"sections":sections,"light_flag_before":x.get("isLightOn"),"light_flag_after":y.get("isLightOn"),"heightmaps_before_keys":sorted(compound(x["Heightmaps"]).keys()),"heightmaps_after_keys":sorted(compound(y["Heightmaps"]).keys())})
assert len(chunk_changes)==1 and chunk_changes[0]["chunk"]==(-55,35)
report={"result":"passed","scope":"inventory values and typed terrain preservation; derived light invalidation recorded separately","changed_slots":changed_slots,"saved_items":{"10":"minecraft:gold_block ×2","13":"removed","16":"minecraft:diamond ×6"},"slot_nbt_type":"byte","count_nbt_type":"int","other_typed_chest_fields_and_slots_preserved":True,"block_states_and_biomes_preserved":True,"copy_changed_files":run["copy_changes"],"derived_chunk_effects":chunk_changes,"original_world_unchanged":True}
(out/"independent-verification.json").write_text(json.dumps(report,indent=2)+"\n")
print(json.dumps({k:v for k,v in report.items() if k!="derived_chunk_effects"}))
