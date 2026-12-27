import argparse
import gzip
import json
import os
import platform
import plistlib
import re
import stat
import struct
import subprocess
from pathlib import Path


FIXTURE = '''{
  DataVersion: 3955, size: [2,2,2],
  palette: [{Name:"minecraft:chest",Properties:{facing:"north",type:"single",waterlogged:"false"}},
    {Name:"minecraft:glass"},{Name:"minecraft:stone"},{Name:"minecraft:air"}],
  blocks: [
    {pos:[0,0,0],state:0,nbt:{id:"minecraft:chest",x:0,y:0,z:0,
      Items:[{Slot:0b,id:"minecraft:egg",count:3}],CustomLong:9007199254740993L,CustomBytes:[B;1b,-2b,3b]}},
    {pos:[1,0,0],state:1},{pos:[0,0,1],state:2},{pos:[1,0,1],state:3},
    {pos:[0,1,0],state:3},{pos:[1,1,0],state:3},{pos:[0,1,1],state:3},{pos:[1,1,1],state:3}],
  entities: [{pos:[0.25d,1.125d,0.75d],blockPos:[0,1,0],
    nbt:{id:"minecraft:sheep",Pos:[0.25d,1.125d,0.75d],Rotation:[35.5f,-12.25f],
      UUID:[I;1001,-2,3,4],Health:17.5f,Custom:{Kept:1b,Numbers:[L;9L,-10L]}}}]
}'''


class NBTReader:
    def __init__(self, data):
        self.data = data
        self.offset = 0

    def take(self, count):
        if count < 0 or self.offset + count > len(self.data):
            raise ValueError("Truncated NBT output")
        value = self.data[self.offset:self.offset + count]
        self.offset += count
        return value

    def number(self, kind):
        return struct.unpack(">" + kind, self.take(struct.calcsize(kind)))[0]

    def string(self):
        return self.take(self.number("H")).decode("utf-8")

    def payload(self, tag):
        scalars = {1: "b", 2: "h", 3: "i", 4: "q", 5: "f", 6: "d"}
        if tag in scalars:
            return self.number(scalars[tag])
        if tag == 8:
            return self.string()
        if tag == 9:
            kind, count = self.number("B"), self.number("i")
            return kind, [self.payload(kind) for _ in range(count)]
        if tag == 10:
            fields = {}
            while (kind := self.number("B")) != 0:
                name = self.string()
                fields[name] = kind, self.payload(kind)
            return fields
        if tag in (7, 11, 12):
            count = self.number("i")
            kind = {7: "b", 11: "i", 12: "q"}[tag]
            return [self.number(kind) for _ in range(count)]
        raise ValueError(f"Unexpected NBT tag {tag}")


def read_nbt(path):
    data = path.read_bytes()
    reader = NBTReader(gzip.decompress(data) if data.startswith(b"\x1f\x8b") else data)
    if reader.number("B") != 10:
        raise ValueError("Expected an NBT root compound")
    reader.string()
    root = reader.payload(10)
    if reader.offset != len(reader.data):
        raise ValueError("Trailing NBT output")
    return root


def contents(root):
    palette = root["palette"][1][1]
    blocks = {}
    for block in root["blocks"][1][1]:
        position = tuple(block["pos"][1][1])
        blocks[position] = palette[block["state"][1]], block.get("nbt")
    return root["size"], blocks, root["entities"]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def encode_nbt(fields):
    def string(value):
        data = value.encode("utf-8")
        return struct.pack(">H", len(data)) + data

    def payload(kind, value):
        if kind in (1, 2, 3, 4, 5, 6):
            return struct.pack(">" + {1: "b", 2: "h", 3: "i", 4: "q", 5: "f", 6: "d"}[kind], value)
        if kind == 8:
            return string(value)
        if kind == 9:
            element, values = value
            return struct.pack(">Bi", element, len(values)) + b"".join(payload(element, item) for item in values)
        if kind == 10:
            return b"".join(bytes([element]) + string(name) + payload(element, item)
                for name, (element, item) in value.items()) + b"\0"
        raise ValueError(f"Unsupported fixture NBT type {kind}")

    return b"\x0a\0\0" + payload(10, fields)


def modern_world(directory):
    dimension = directory / "dimensions/minecraft/overworld"
    regions = dimension / "region"
    regions.mkdir(parents=True)
    chunk = encode_nbt({"DataVersion": (3, 4786), "xPos": (3, 0), "zPos": (3, 0),
        "ModChunk": (4, 99), "sections": (9, (10, [{"Y": (1, 0), "block_states": (10, {
            "palette": (9, (10, [{"Name": (8, "minecraft:stone")}]))})}]))})
    region = bytearray(12288)
    region[:4] = bytes([0, 0, 2, 1])
    entry = struct.pack(">IB", len(chunk) + 1, 3) + chunk
    region[8192:8192 + len(entry)] = entry
    (regions / "r.0.0.mca").write_bytes(region)
    (directory / "level.dat").write_bytes(gzip.compress(encode_nbt({"Data": (10, {
        "DataVersion": (3, 4786), "LevelName": (8, "Package fixture")})}), mtime=0))
    generation = directory / "data/minecraft/world_gen_settings.dat"
    generation.parent.mkdir(parents=True)
    generation.write_bytes(gzip.compress(encode_nbt({"DataVersion": (3, 4786), "data": (10, {
        "dimensions": (10, {"minecraft:overworld": (10, {"type": (8, "minecraft:overworld")})})})}), mtime=0))
    return dimension


def run(args):
    from dev_runs import file_sha256
    from package_app import check_distribution

    check_distribution(args.archive)
    output = args.output.resolve()
    require(not output.exists() or not any(output.iterdir()), "Output directory must be new or empty")
    output.mkdir(parents=True, exist_ok=True)
    installed = output / "Installed application"
    subprocess.run(["ditto", "-x", "-k", str(args.archive.resolve()), str(installed)], check=True)
    application = installed / "Structura.app"
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(application)], check=True)
    info = plistlib.loads((application / "Contents/Info.plist").read_bytes())
    require(info["CFBundleIdentifier"] == "dev.structura.editor", "Unexpected application identifier")
    executable = application / "Contents/MacOS/Structura"
    dependencies = subprocess.check_output(["otool", "-L", str(executable)], text=True)
    require(all(line.strip().startswith(("/System/Library/", "/usr/lib/"))
        for line in dependencies.splitlines()[1:]), "The application has a non-system dynamic dependency")
    resources = application / "Contents"
    require(not any("XCTest" in p.name or "asan" in p.name.lower() for p in resources.rglob("*")),
        "A test or sanitizer runtime was included in the package")
    provenance_file = application / "Contents/Resources/BuildInfo.json"
    provenance = json.loads(provenance_file.read_text())
    require(provenance.get("format") == 1, "Unsupported build provenance format")
    for key, length in (("git_head", 40), ("source_sha256", 64)):
        value = provenance.get(key)
        require(isinstance(value, str) and re.fullmatch("[0-9a-f]{" + str(length) + "}", value), "Invalid build provenance: " + key)
    require(isinstance(provenance.get("working_tree_dirty"), bool) and bool(provenance.get("xcode")), "Incomplete build provenance")
    require(stat.S_IMODE(executable.stat().st_mode) & 0o111 == 0o111, "The executable is not runnable by all application users")
    for path in application.rglob("*"):
        mode = stat.S_IMODE(path.stat().st_mode)
        required = 0o555 if path.is_dir() else 0o444
        require(mode & required == required, "An application entry is not readable: " + str(path.relative_to(application)))
    environment = os.environ.copy()
    environment["PATH"] = str(output / "unavailable-tools")
    commands = []

    def command(name, operation, source, destination, *options, failure=None):
        invocation = [str(executable), "--batch", operation, "--input", str(source), "--output", str(destination), *options]
        result = subprocess.run(invocation, cwd=output, env=environment, capture_output=True, text=True, timeout=180)
        (output / (name + ".log")).write_text(result.stdout + result.stderr)
        require(result.returncode == (1 if failure else 0), f"{name}: unexpected exit {result.returncode}: {result.stderr}")
        if failure:
            require(failure in result.stderr, f"{name}: the refusal did not explain its cause")
            report = None
        else:
            report = json.loads(result.stdout)
            require(destination.exists(), f"{name}: output was not written")
        commands.append({"name": name, "operation": operation, "exit_code": result.returncode,
            "warnings": report.get("warnings", []) if report else [], "refusal": failure})
        return report

    source = output / "source.snbt"
    source.write_text(FIXTURE)
    baseline = output / "source.nbt"
    command("read-typed-fixture", "convert", source, baseline)
    root = read_nbt(baseline)
    size, blocks, entities = contents(root)
    chest = blocks[(0, 0, 0)][1][1]
    require(size == (9, (3, [2, 2, 2])), "Fixture dimensions changed")
    require(chest["CustomLong"] == (4, 9007199254740993), "Long NBT precision was lost")
    require(chest["CustomBytes"] == (7, [1, -2, 3]), "Byte NBT array changed")
    require(chest["Items"][1][1][0]["Slot"] == (1, 0), "Inventory Slot lost its byte type")
    sheep = entities[1][1][0]["nbt"][1]
    require(sheep["Pos"] == (9, (6, [0.25, 1.125, 0.75])), "Fractional entity position changed")
    require(sheep["Rotation"] == (9, (5, [35.5, -12.25])), "Entity rotation lost its float type")
    require(sheep["Custom"][1]["Numbers"] == (12, [9, -10]), "Custom long NBT array changed")

    analysis = output / "analysis.json"
    command("analyze", "analyze", baseline, analysis)
    spatial = json.loads(analysis.read_text())["spatial"]
    require((spatial["knownCells"], spatial["occupiedCells"], spatial["blockEntities"], spatial["entityRoots"])
        == (8, 3, 1, 1), "Analysis disagrees with the independent fixture")

    for extension in ("schem", "litematic"):
        intermediate = output / ("converted." + extension)
        command("to-" + extension, "convert", baseline, intermediate)
        restored = output / (extension + "-restored.nbt")
        command("from-" + extension, "convert", intermediate, restored, "--allow-loss")
        require(contents(read_nbt(restored)) == contents(root), f"{extension}: blocks or typed object NBT changed")

    replaced = output / "replaced.nbt"
    command("replace", "replace", baseline, replaced, "--from", "stone", "--block", "moss_block")
    changed = read_nbt(replaced)
    expected_blocks = dict(blocks)
    expected_blocks[(0, 0, 1)] = ({"Name": (8, "minecraft:moss_block")}, None)
    require(contents(changed) == (size, expected_blocks, entities), "Replace changed unrelated blocks or object NBT")

    original_bytes = baseline.read_bytes()
    command("reject-existing-output", "convert", source, baseline, failure="already exists")
    require(baseline.read_bytes() == original_bytes, "An existing destination was overwritten")
    command("reject-input-overwrite", "replace", baseline, baseline, "--from", "stone", "--block", "glass",
        failure="separate from the input")
    require(baseline.read_bytes() == original_bytes, "The input was overwritten")
    unsupported = output / "strict.mcstructure"
    command("reject-lossy-schema", "convert", baseline, unsupported, failure="Strict conversion refused")
    require(not unsupported.exists(), "A refused conversion left an output")

    world = output / "Modern world fixture"
    dimension = modern_world(world)
    original_world = {path.relative_to(world): path.read_bytes() for path in world.rglob("*") if path.is_file()}
    world_analysis = output / "modern-analysis.json"
    command("analyze-modern-root", "analyze", world, world_analysis, "--selection", "0,0,0:0,0,0")
    spatial = json.loads(world_analysis.read_text())["spatial"]
    require((spatial["knownCells"], spatial["occupiedCells"]) == (1, 1), "Modern root read the wrong dimension")
    for name, folder in (("root", world), ("dimension", dimension)):
        selection = output / ("modern-" + name + ".nbt")
        command("trim-modern-" + name, "trim", folder, selection, "--selection", "0,0,0:0,0,0")
        selected = read_nbt(selection)
        require(selected["DataVersion"] == (3, 4786), "Modern chunk version changed")
        selected_size, selected_blocks, selected_entities = contents(selected)
        require(selected_size == (9, (3, [1, 1, 1])) and selected_blocks == {
            (0, 0, 0): ({"Name": (8, "minecraft:stone")}, None)}, "Modern dimension selected different blocks")
    (world / "region").mkdir()
    rejected = output / "ambiguous-world.nbt"
    command("reject-ambiguous-world", "trim", world, rejected, "--selection", "0,0,0:0,0,0", failure="ambiguous")
    require(not rejected.exists(), "Ambiguous world left an output")
    require({path.relative_to(world): path.read_bytes() for path in world.rglob("*") if path.is_file()} == original_world,
        "Modern world source changed")

    if args.assets:
        model = output / "stone.glb"
        command("export", "export", baseline, model, "--selection", "0,0,1:0,0,1", "--assets", str(args.assets.resolve()))
        data = model.read_bytes()
        require(struct.unpack("<4sII", data[:12]) == (b"glTF", 2, len(data)), "Invalid GLB header")
        length, kind = struct.unpack("<II", data[12:20])
        require(kind == 0x4E4F534A, "The GLB JSON chunk is missing")
        gltf = json.loads(data[20:20 + length])
        require(gltf["asset"]["version"] == "2.0", "Invalid glTF version")
        primitives = [p for mesh in gltf["meshes"] for p in mesh["primitives"]]
        vertices = 0
        for primitive in primitives:
            accessor = primitive["indices"] if "indices" in primitive else primitive["attributes"]["POSITION"]
            vertices += gltf["accessors"][accessor]["count"]
        require(vertices == 36, "The isolated stone cube must export twelve triangles")

    require(baseline.read_bytes() == original_bytes and source.read_text() == FIXTURE, "A command changed its input")
    report = {"result": "Passed", "platform": platform.platform(),
        "provenance": provenance, "bundle_permissions": "readable; directories and main executable traversable by all users",
        "archive_sha256": file_sha256(args.archive),
        "binary_sha256": file_sha256(executable), "dependencies": dependencies.splitlines()[1:],
        "application_directory": str(application), "working_directory": str(output),
        "app_path_has_spaces": True, "executable_search_path": environment["PATH"], "commands": commands,
        "limitations": ["Headless package execution on the current macOS; GUI, macOS 15 and notarization remain unverified"]}
    (output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
    print(f"Passed {len(commands)} package checks; {output / 'summary.json'}")


def main():
    parser = argparse.ArgumentParser(description="Verify a relocated packaged application without a window or tools in its executable search path")
    parser.add_argument("--archive", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--assets", type=Path)
    args = parser.parse_args()
    try:
        run(args)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        parser.exit(1, str(error) + "\n")


if __name__ == "__main__":
    main()
