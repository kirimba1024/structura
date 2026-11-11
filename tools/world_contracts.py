import argparse
import copy
import gzip
import hashlib
import importlib.util
import json
from pathlib import Path
import shutil
import struct
import subprocess
import zlib


_spec = importlib.util.spec_from_file_location("package_check", Path(__file__).with_name("package-check.py"))
_package = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_package)
TARGET = (-1, -1, -1)
COLUMNS = [(-1, -1), (-2, -1), (0, -1)]
CASES = [(version, compression) for version in [3465, 3955] for compression in [1, 2, 3]]


class ExactNBTReader(_package.NBTReader):
    def string(self):
        data = self.take(self.number("H")).replace(b"\xc0\x80", b"\0")
        text = data.decode("utf-8", errors="surrogatepass")
        return text.encode("utf-16-be", errors="surrogatepass").decode("utf-16-be")

    def payload(self, tag):
        if tag in (5, 6):
            return self.take(4 if tag == 5 else 8)
        return super().payload(tag)


def encode(fields):
    def text(value):
        data = value.encode("utf-8")
        return struct.pack(">H", len(data)) + data

    def payload(tag, value):
        formats = {1: "b", 2: "h", 3: "i", 4: "q", 5: "f", 6: "d"}
        if tag in formats:
            return value if tag in (5, 6) and isinstance(value, bytes) else struct.pack(">" + formats[tag], value)
        if tag == 8:
            return text(value)
        if tag == 9:
            kind, items = value
            return struct.pack(">Bi", kind, len(items)) + b"".join(payload(kind, item) for item in items)
        if tag == 10:
            return b"".join(bytes([kind]) + text(name) + payload(kind, item)
                for name, (kind, item) in value.items()) + b"\0"
        if tag in (7, 11, 12):
            kind = {7: "b", 11: "i", 12: "q"}[tag]
            return struct.pack(">i", len(value)) + b"".join(struct.pack(">" + kind, item) for item in value)
        raise ValueError(f"Unsupported fixture NBT tag {tag}")

    return b"\x0a\0\0" + payload(10, fields)


def decode(data):
    reader = ExactNBTReader(data)
    if reader.number("B") != 10:
        raise ValueError("Expected a compound root")
    reader.string()
    value = reader.payload(10)
    if reader.offset != len(data):
        raise ValueError("Trailing NBT bytes")
    return value


def region_path(world, folder, address):
    return world / folder / f"r.{address[0] // 32}.{address[1] // 32}.mca"


def chunk(world, folder, address, limit=1 << 20):
    data = region_path(world, folder, address).read_bytes()
    index = ((address[0] % 32) + (address[1] % 32) * 32) * 4
    sector, count = int.from_bytes(data[index:index + 3], "big"), data[index + 3]
    if sector < 2 or count == 0 or (sector + count) * 4096 > len(data):
        raise ValueError(f"Invalid region entry {folder} {address}")
    offset = sector * 4096
    length = int.from_bytes(data[offset:offset + 4], "big")
    if not 1 <= length <= count * 4096 - 4:
        raise ValueError(f"Invalid chunk length {folder} {address}")
    raw = data[offset + 4:offset + 4 + length]
    if len(raw) != length:
        raise ValueError("Truncated contract chunk")
    encoded = raw[1:]
    if raw[0] & 128:
        if length != 1:
            raise ValueError("Invalid external contract reference")
        encoded = (world / folder / f"c.{address[0]}.{address[1]}.mcc").read_bytes()
    compression = raw[0] & 127
    if compression == 1:
        payload = gzip.decompress(encoded)
    elif compression == 2:
        payload = zlib.decompress(encoded)
    elif compression == 3:
        payload = encoded
    else:
        raise ValueError(f"Unsupported contract compression {raw[0]}")
    if len(payload) > limit:
        raise ValueError("Contract chunk exceeded its read limit")
    return decode(payload), raw


def write_regions(world, folder, roots, compression):
    groups = {}
    for address, root in roots.items():
        groups.setdefault(region_path(world, folder, address), []).append((address, root))
    for path, entries in groups.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        data = bytearray(8192)
        for address, root in sorted(entries):
            encoded = encode(root)
            payload = gzip.compress(encoded, mtime=0) if compression == 1 else zlib.compress(encoded) if compression == 2 else encoded
            record = struct.pack(">IB", len(payload) + 1, compression) + payload
            sector, sectors = len(data) // 4096, (len(record) + 4095) // 4096
            index = ((address[0] % 32) + (address[1] % 32) * 32) * 4
            data[index:index + 4] = sector.to_bytes(3, "big") + bytes([sectors])
            data.extend(record + bytes(sectors * 4096 - len(record)))
        path.write_bytes(data)


def typed_fields():
    return {"byte": (1, -7), "short": (2, 300), "int": (3, 70000), "long": (4, 9007199254740993),
        "float": (5, bytes.fromhex("80000000")), "double": (6, bytes.fromhex("8000000000000000")),
        "nan": (5, bytes.fromhex("7fc01234")), "bytes": (7, [-128, 0, 127]), "text": (8, "Keep α 雪"),
        "empty": (9, (4, [])), "nested": (9, (10, [{"value": (2, -8)}])),
        "ints": (11, [-2147483648, 2147483647]), "longs": (12, [-9223372036854775808, 9223372036854775807])}


def block_states(inventory, edited):
    palette = [{"Name": (8, "minecraft:stone"), "example:palette": (10, typed_fields())}, {"Name": (8, "minecraft:chest" if inventory else "minecraft:gold_block")},
        {"Name": (8, "example:ore"), "Properties": (10, {"axis": (8, "x")})}, {"Name": (8, "minecraft:glass")}]
    values = [0] * 4096
    values[4078], values[0] = 1, 2
    if edited:
        values[4095] = 3
    words = [sum(values[start + i] << (i * 4) for i in range(16)) for start in range(0, 4096, 16)]
    return {"palette": (9, (10, palette)), "data": (12, words), "example:codec": (10, typed_fields())}


def without_saved_light(root):
    result = copy.deepcopy(root)
    result["isLightOn"] = (1, 0)
    for section in result["sections"][1][1]:
        for key in ["SkyLight", "BlockLight"]:
            section.pop(key, None)
    return result


def fixture(world, version, compression, edited=False):
    world.mkdir(parents=True)
    inventory = compression == 2
    roots = {}
    for address in COLUMNS:
        changing = edited and address == (-1, -1)
        x, z = address[0] * 16, address[1] * 16
        sections = [{"Y": (1, -1), "block_states": (10, block_states(inventory, changing)),
            "biomes": (10, {"palette": (9, (8, ["minecraft:plains"])), "example:biome": (10, typed_fields())}),
            "example:section": (10, typed_fields()), "SkyLight": (7, [-1] * 2048)},
            {"Y": (1, 0), "block_states": (10, {"palette": (9, (10, [{"Name": (8, "example:unchanged")}]))}),
                "biomes": (10, {"palette": (9, (8, ["minecraft:plains"]))}), "example:upper": (10, typed_fields())}]
        objects = [{"id": (8, "minecraft:chest"), "x": (3, x + 14), "y": (3, -1), "z": (3, z + 14),
            "Items": (9, (10, [{"Slot": (1, 0), "id": (8, "minecraft:stone"),
                "Count" if version == 3465 else "count": (1, 3) if version == 3465 else (3, 3), "example:item": (4, 9007199254740993)}])),
            "example:container": (9, (2, []))}] if inventory else []
        ticks = [{"x": (3, x + 15), "y": (3, -1), "z": (3, z + 15), "i": (8, "minecraft:stone"), "t": (3, 4)},
            {"x": (3, x + 14), "y": (3, -1), "z": (3, z + 15), "i": (8, "example:tick"), "t": (3, 9)},
            {"example:unreadable": (4, 11)}]
        if changing:
            ticks = ticks[1:]
        roots[address] = {"DataVersion": (3, version), "xPos": (3, address[0]), "zPos": (3, address[1]),
            "Status": (8, "minecraft:full"), "sections": (9, (10, sections)), "example:root": (10, typed_fields()),
            "block_entities": (9, (10 if inventory or compression == 3 else 0, objects)),
            "block_ticks": (9, (10, ticks)), "fluid_ticks": (9, (10, copy.deepcopy(ticks)))}
    if edited:
        for address in COLUMNS[1:]:
            roots[address] = without_saved_light(roots[address])
    write_regions(world, "region", roots, compression)
    parent = {"id": (8, "minecraft:pig"), "UUID": (11, [1, 2, 3, 4]), "Pos": (9, (6, [-1.5, 1.0, -1.5])),
        "example:entity": (10, typed_fields()), "Passengers": (9, (10, [{"id": (8, "minecraft:chicken"),
            "UUID": (11, [5, 6, 7, 8]), "Pos": (9, (6, [-1.5, 1.0, -1.5]))}]))}
    entities = {"DataVersion": (3, version), "Position": (11, [-1, -1]), "Entities": (9, (10, [parent]))}
    write_regions(world, "entities", {(-1, -1): entities}, compression)
    poi = {"DataVersion": (3, version), "Sections": (10, {
        "-1": (10, {"Valid": (1, 0 if edited else 1), "example:poi": (10, typed_fields())}),
        "0": (10, {"Valid": (1, 1), "example:untouched": (4, 33)})})}
    write_regions(world, "poi", {(-1, -1): poi}, compression)
    metadata = {"Data": (10, {"DataVersion": (3, version), "LevelName": (8, "Contract world"),
        "example:metadata": (10, typed_fields())})}
    (world / "level.dat").write_bytes(gzip.compress(encode(metadata), mtime=0))
    profiles = world / "playerdata"
    profiles.mkdir()
    (profiles / "00000000-0000-0000-0000-000000000001.dat").write_bytes(gzip.compress(encode({"DataVersion": (3, version),
        "example:profile": (10, typed_fields())}), mtime=0))


def same(actual, expected, path):
    if type(actual) is not type(expected):
        raise AssertionError(f"{path}: expected {type(expected).__name__}, got {type(actual).__name__}")
    if isinstance(expected, tuple) and len(expected) == 2 and isinstance(expected[0], int):
        if actual[0] != expected[0]:
            raise AssertionError(f"{path}: expected NBT type {expected[0]}, got {actual[0]}")
        same(actual[1], expected[1], path)
        return
    if isinstance(expected, dict):
        if actual.keys() != expected.keys():
            raise AssertionError(f"{path}: missing {sorted(expected.keys() - actual.keys())}, added {sorted(actual.keys() - expected.keys())}")
        for name in expected:
            same(actual[name], expected[name], f"{path}.{name}")
    elif isinstance(expected, (list, tuple)):
        if len(actual) != len(expected):
            raise AssertionError(f"{path}: expected {len(expected)} values, got {len(actual)}")
        for i, value in enumerate(expected):
            same(actual[i], value, f"{path}[{i}]")
    elif actual != expected:
        raise AssertionError(f"{path}: expected {expected!r}, got {actual!r}")


def palette_indices(fields, count, minimum_bits):
    size = len(fields["palette"][1][1])
    if size == 1:
        return [0] * count
    bits = max(minimum_bits, (size - 1).bit_length())
    per_word, mask = 64 // bits, (1 << bits) - 1
    if fields["data"][0] != 12:
        raise AssertionError("Packed palette data must be a long array")
    words = fields["data"][1]
    return [(words[i // per_word] >> ((i % per_word) * bits)) & mask for i in range(count)]


def section_states(section):
    states = section["block_states"][1]
    if states["palette"][0] != 9 or states["palette"][1][0] != 10:
        raise AssertionError("Block palette must be a compound list")
    palette = [(value["Name"][1], tuple(sorted((name, item[1]) for name, item in value.get("Properties", (10, {}))[1].items())))
        for value in states["palette"][1][1]]
    return [palette[index] for index in palette_indices(states, 4096, 4)]


def section_biomes(section):
    biomes = section["biomes"][1]
    if biomes["palette"][0] != 9 or biomes["palette"][1][0] != 8:
        raise AssertionError("Biome palette must be a string list")
    palette = biomes["palette"][1][1]
    return [palette[index] for index in palette_indices(biomes, 64, 1)]


def verify(source, edited, moving_entities=False, limit=1 << 20):
    before, _ = chunk(source, "region", (-1, -1), limit=limit)
    after, _ = chunk(edited, "region", (-1, -1), limit=limit)
    old_sections = {value["Y"][1]: value for value in before["sections"][1][1]}
    new_sections = {value["Y"][1]: value for value in after["sections"][1][1]}
    same(set(new_sections), set(old_sections), "terrain.sections")
    for y, old in old_sections.items():
        expected, actual = section_states(old), section_states(new_sections[y])
        same(section_biomes(new_sections[y]), section_biomes(old), f"terrain.biomes.section[{y}]")
        if y == -1:
            expected[4095] = ("minecraft:glass", ())
        for i, (value, wanted) in enumerate(zip(actual, expected)):
            point = (-16 + i % 16, y * 16 + i // 256, -16 + i // 16 % 16)
            same(value, wanted, f"terrain.block{point}")
        def state_key(entry):
            return entry["Name"], tuple(sorted(entry.get("Properties", (10, {}))[1].items()))
        for entry in old["block_states"][1]["palette"][1][1]:
            extras = {key: value for key, value in entry.items() if key not in ("Name", "Properties")}
            if extras:
                matching = [candidate for candidate in new_sections[y]["block_states"][1]["palette"][1][1]
                    if state_key(candidate) == state_key(entry)]
                retained = [{key: value for key, value in candidate.items() if key not in ("Name", "Properties")} for candidate in matching]
                same(retained, [extras], f"terrain.palette.section[{y}].{entry['Name'][1]}.NBT")
    original, saved = copy.deepcopy(before), copy.deepcopy(after)
    for root in [original, saved]:
        root["sections"][1][1].sort(key=lambda section: section["Y"][1])
        for key in ["Heightmaps", "isLightOn"]:
            root.pop(key, None)
        for section in root["sections"][1][1]:
            for field in ["block_states", "biomes"]:
                for key in ["palette", "data"]:
                    section[field][1].pop(key, None)
            for key in ["SkyLight", "BlockLight"]:
                section.pop(key, None)
    for key in ["block_ticks", "fluid_ticks"]:
        tag, (kind, values) = original[key]
        original[key] = tag, (kind, [value for value in values if tuple(value.get(axis, (0, None))[1] for axis in ["x", "y", "z"]) != TARGET])
    same(saved, original, "terrain.NBT")
    for address in COLUMNS[1:]:
        expected = without_saved_light(chunk(source, "region", address)[0])
        same(chunk(edited, "region", address)[0], expected, f"neighbor{address}.NBT")
    old_poi, _ = chunk(source, "poi", (-1, -1))
    new_poi, _ = chunk(edited, "poi", (-1, -1))
    old_poi["Sections"][1]["-1"][1]["Valid"] = (1, 0)
    same(new_poi, old_poi, "POI.NBT")
    for path in sorted(source.rglob("*")):
        if path.is_file() and path.relative_to(source).parts[0] not in (("region", "poi", "entities") if moving_entities else ("region", "poi")):
            relative = path.relative_to(source)
            same((edited / relative).read_bytes(), path.read_bytes(), str(relative))


def fingerprints(directory):
    return {str(path.relative_to(directory)): hashlib.sha256(path.read_bytes()).hexdigest()
        for path in sorted(directory.rglob("*")) if path.is_file()}


def command(arguments, folder, expected):
    record = {"command": list(map(str, arguments)), "expected_exit": expected}
    with (folder / "command.log").open("wb") as log:
        with subprocess.Popen(record["command"], stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT) as child:
            record["pid"] = child.pid
            (folder / "command.json").write_text(json.dumps(record, indent=2) + "\n")
            try:
                record["exit_code"] = child.wait(timeout=30)
            except subprocess.TimeoutExpired:
                child.kill()
                record["exit_code"] = child.wait()
                record["error"] = "Contract command exceeded 30 seconds"
                (folder / "command.json").write_text(json.dumps(record, indent=2) + "\n")
                raise AssertionError("Contract command exceeded 30 seconds")
    (folder / "command.json").write_text(json.dumps(record, indent=2) + "\n")
    if record["exit_code"] != expected:
        raise AssertionError(f"{folder.name}: exit {record['exit_code']}, expected {expected}; see {folder / 'command.log'}")
    return record


def run(oracle, output):
    if output.exists():
        raise ValueError("Contract output must be a new directory")
    output.mkdir(parents=True)
    results = []
    for version, compression in CASES:
        folder = output / f"java-{version}-compression-{compression}"
        folder.mkdir()
        source, edited = folder / "source", folder / "edited"
        fixture(source, version, compression)
        before = fingerprints(source)
        shutil.copytree(source, edited)
        (edited / ".structura-oracle-copy").touch()
        scenario = folder / "scenario.json"
        scenario.write_text(json.dumps({"columns": COLUMNS, "block": TARGET, "parentTag": "unused", "offset": [0, 0, 0]}))
        refuse = folder / "refuse"
        refuse.mkdir()
        command([oracle, "edit-block", source, scenario, refuse / "report.json"], refuse, 1)
        if "managed temporary" not in (refuse / "command.log").read_text() or (refuse / "report.json").exists():
            raise AssertionError("Unmarked source was not refused safely")
        accepting = folder / "save"
        accepting.mkdir()
        saved = command([oracle, "edit-block", edited, scenario, accepting / "report.json"], accepting, 0)
        verify(source, edited)
        same(fingerprints(source), before, "source SHA-256")
        results.append({"data_version": version, "input_compression": compression, "status": "passed", "save": saved, "source_sha256": before})
        (output / "result.json").write_text(json.dumps({"status": "running", "cases": results}, indent=2) + "\n")
    from world_save_crash_contracts import run as run_crashes
    crashes = run_crashes(oracle, output / "publication")
    (output / "result.json").write_text(json.dumps({"status": "passed", "cases": results, "publication": crashes}, indent=2) + "\n")
    print(f"Independent world contracts passed: {len(results)} cases, every voxel and protected NBT field checked")


def main():
    parser = argparse.ArgumentParser(description="Independent Save contracts on generated temporary Java worlds")
    parser.add_argument("--oracle", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    fresh_output = not args.output.exists()
    try:
        run(args.oracle.resolve(strict=True), args.output.resolve())
    except Exception as error:
        if fresh_output and args.output.is_dir():
            (args.output / "failure.json").write_text(json.dumps({"status": "failed", "error": str(error)}, indent=2) + "\n")
        print(f"Independent world contracts failed: {error}")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
