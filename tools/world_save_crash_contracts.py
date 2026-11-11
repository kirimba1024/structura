import argparse
import copy
from contextlib import contextmanager
import hashlib
import json
import math
import os
from pathlib import Path
import random
import shutil
import signal
import struct
import subprocess
import time

import world_contracts as nbt


def public_snapshot(world):
    regions, files = {}, {}
    for path in sorted(world.rglob("*")):
        relative = path.relative_to(world)
        if not path.is_file() or any(part.startswith(".") for part in relative.parts):
            continue
        if path.suffix != ".mca":
            files[str(relative)] = hashlib.sha256(path.read_bytes()).hexdigest()
            continue
        data = path.read_bytes()
        if len(data) < 8192 or len(data) % 4096:
            raise AssertionError(f"Incomplete region: {relative}")
        _, rx, rz = path.stem.split(".")
        entries = {}
        for index in range(1024):
            if data[index * 4:index * 4 + 4] == bytes(4):
                continue
            address = int(rx) * 32 + index % 32, int(rz) * 32 + index // 32
            entries[address] = nbt.chunk(world, relative.parts[0], address, limit=2 << 20)[0]
        regions[str(relative)] = entries
    return regions, files


def external_records(world, regions):
    return {(name, address) for name, entries in regions.items() for address in entries
            if nbt.chunk(world, Path(name).parts[0], address, limit=2 << 20)[1][0] & 128}


def verify_publication(world, before, complete, atomic_entities=False, external_chunks=frozenset()):
    regions, files = public_snapshot(world)
    old_regions, old_files = before
    new_regions, new_files = complete
    for name in set(regions) | set(old_regions) | set(new_regions):
        actual = regions.get(name)
        if actual != old_regions.get(name) and actual != new_regions.get(name):
            external = {address for container, address in external_chunks if container == name and address in (actual or {})
                        and nbt.chunk(world, Path(name).parts[0], address, limit=2 << 20)[1][0] & 128}
            inline = lambda entries: {address: root for address, root in (entries or {}).items() if address not in external}
            valid = bool(external) and inline(actual) in [inline(old_regions.get(name)), inline(new_regions.get(name))]
            for address in external:
                valid = valid and actual[address] in [(old_regions.get(name) or {}).get(address), (new_regions.get(name) or {}).get(address)]
            if not valid:
                raise AssertionError(f"Partial or changed NBT container: {name}")
    if atomic_entities:
        entities = lambda values: {key: value for key, value in values.items() if key.startswith("entities/")}
        if entities(regions) != entities(old_regions) and entities(regions) != entities(new_regions):
            raise AssertionError("The entities directory contains a mixed publication")
    for name in set(files) | set(old_files) | set(new_files):
        allowed = [old_files.get(name), new_files.get(name)]
        if name.endswith(".mcc"):
            allowed.append(None)
        if files.get(name) not in allowed:
            raise AssertionError(f"A protected file changed: {name}")


def entities(snapshot):
    result = {}
    for name, entries in snapshot[0].items():
        if not name.startswith("entities/"):
            continue
        for address, root in entries.items():
            for node in root.get("Entities", (9, (10, [])))[1][1]:
                identity = tuple(node["UUID"][1])
                if identity in result:
                    raise AssertionError("Duplicate entity UUID")
                result[identity] = address, node
    return result


def translated(node, offset):
    node = copy.deepcopy(node)
    values = node["Pos"][1][1]
    node["Pos"] = 9, (6, [struct.pack(">d", struct.unpack(">d", value)[0] + delta) for value, delta in zip(values, offset)])
    if "Passengers" in node:
        node["Passengers"] = 9, (10, [translated(child, offset) for child in node["Passengers"][1][1]])
    return node


def verify_reference(source, complete, scenario):
    nbt.verify(source, complete, moving_entities=True, limit=2 << 20)
    before, after = public_snapshot(source), public_snapshot(complete)
    expected = {}
    for identity, (address, node) in entities(before).items():
        tags = node.get("Tags", (9, (8, [])))[1][1]
        offset = scenario["offset"] if scenario["parentTag"] in tags else (
            [-value for value in scenario["offset"]] if scenario.get("reciprocalTag") in tags else [0, 0, 0])
        moved = translated(node, offset)
        position = [struct.unpack(">d", value)[0] for value in moved["Pos"][1][1]]
        expected[identity] = (math.floor(position[0] / 16), math.floor(position[2] / 16)), moved
    nbt.same(entities(after), expected, "entities by UUID")
    for name, entries in before[0].items():
        if not name.startswith("entities/"):
            continue
        for address, root in entries.items():
            saved = after[0].get(name, {}).get(address, {})
            for key, value in root.items():
                if key != "Entities":
                    nbt.same(saved.get(key), value, f"{name}.{address}.{key}")
    return before, after


def fixture(world, kind):
    nbt.fixture(world, 3955, 3 if kind in ("external", "cleanup") else 2)
    parent = nbt.chunk(world, "entities", (-1, -1))[0]["Entities"][1][1][0]
    parent["Tags"] = 9, (8, ["first"])
    roots = {(-1, -1): {"DataVersion": (3, 3955), "Position": (11, [-1, -1]), "Entities": (9, (10, [parent])),
        "example:container": (10, nbt.typed_fields())}}
    scenario = {"columns": nbt.COLUMNS, "block": nbt.TARGET, "parentTag": "first", "offset": [-16, 0, 0]}
    if kind == "cycle":
        other = translated(parent, [16, 0, 0])
        other["UUID"] = 11, [11, 12, 13, 14]
        other["Passengers"][1][1][0]["UUID"] = 11, [15, 16, 17, 18]
        other["Tags"] = 9, (8, ["second"])
        roots[(0, -1)] = {"DataVersion": (3, 3955), "Position": (11, [0, -1]), "Entities": (9, (10, [other])),
            "example:container": (4, 9007199254740993)}
        scenario.update(offset=[16, 0, 0], reciprocalTag="second")
    nbt.write_regions(world, "entities", roots, 2)
    if kind in ("external", "cleanup"):
        root = nbt.chunk(world, "region", (-1, -1))[0]
        noise = random.Random(73).randbytes(1_100_000) if kind == "external" else bytes(1_100_000)
        root["example:external"] = 7, [value if value < 128 else value - 256 for value in noise]
        (world / "region/c.-1.-1.mcc").write_bytes(nbt.encode(root))
        path = nbt.region_path(world, "region", (-1, -1))
        data = bytearray(path.read_bytes())
        sector = int.from_bytes(data[4092:4095], "big")
        data[sector * 4096:sector * 4096 + 5] = b"\0\0\0\1\x83"
        path.write_bytes(data)
    return scenario


@contextmanager
def reap_on_termination():
    def cancel(number, _frame):
        raise SystemExit(128 + number)
    previous = signal.signal(signal.SIGTERM, cancel)
    try:
        yield
    finally:
        signal.signal(signal.SIGTERM, previous)


def interrupt(arguments, folder, target, after):
    report = folder / "checkpoint.json"
    record = {"command": list(map(str, arguments + [report, ("after:" if after else "before:") + target])), "target": target, "after": after}
    with reap_on_termination(), (folder / "command.log").open("wb") as log:
        with subprocess.Popen(record["command"], stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT) as child:
            record["pid"] = child.pid
            try:
                deadline = time.monotonic() + 30
                while not report.exists():
                    if child.poll() is not None:
                        raise AssertionError(f"Save exited before its checkpoint: {folder / 'command.log'}")
                    if time.monotonic() >= deadline:
                        raise AssertionError("Save did not reach its checkpoint within 30 seconds")
                    time.sleep(0.01)
                checkpoint = json.loads(report.read_text())
                if checkpoint != {"pid": child.pid, "target": target, "after": after}:
                    raise AssertionError("Save checkpoint does not belong to the child")
                _, status = os.waitpid(child.pid, os.WUNTRACED)
                if not os.WIFSTOPPED(status) or os.WSTOPSIG(status) != signal.SIGSTOP:
                    raise AssertionError("The child did not stop at the publication boundary")
                child.kill()
                record["exit_code"] = child.wait(timeout=5)
                if record["exit_code"] != -signal.SIGKILL:
                    raise AssertionError("The publication child was not killed")
            except BaseException as error:
                record["error"] = str(error)
                raise
            finally:
                if child.poll() is None:
                    child.kill()
                    child.wait(timeout=5)
                record["exit_code"] = child.returncode
                (folder / "command.json").write_text(json.dumps(record, indent=2) + "\n")
    return record


def run(oracle, output):
    if output.exists():
        raise ValueError("Publication output must be a new directory")
    output.mkdir(parents=True)
    results = []
    for kind in ["normal", "external", "cleanup", "cycle"]:
        folder = output / kind
        folder.mkdir()
        source, complete = folder / "source", folder / "complete"
        scenario = fixture(source, kind)
        original_files = nbt.fingerprints(source)
        shutil.copytree(source, complete)
        (complete / ".structura-oracle-copy").touch()
        scenario_file = folder / "scenario.json"
        scenario_file.write_text(json.dumps(scenario))
        saving = folder / "reference"
        saving.mkdir()
        nbt.command([oracle, "edit", complete, scenario_file, saving / "snapshot.json"], saving, 0)
        before, final = verify_reference(source, complete, scenario)
        external = external_records(source, before[0]) | external_records(complete, final[0])
        targets = ["region/r.-1.-1.mca", "poi/r.-1.-1.mca", "entities-exchange" if kind == "cycle" else "entities/r.-1.-1.mca"]
        if kind in ("external", "cleanup"):
            targets.insert(0 if kind == "external" else 1, "region/c.-1.-1.mcc")
        for target in targets:
            for after in [False, True]:
                case = folder / (target.replace("/", "_") + ("-after" if after else "-before"))
                case.mkdir()
                world = case / "world"
                shutil.copytree(source, world)
                (world / ".structura-oracle-copy").touch()
                stopped = interrupt([oracle, "edit-stop", world, scenario_file], case, target, after)
                verify_publication(world, before, final, atomic_entities=kind == "cycle", external_chunks=external)
                reopened = case / "reopened"
                reopened.mkdir()
                nbt.command([oracle, "inspect", world, scenario_file, reopened / "snapshot.json"], reopened, 0)
                nbt.same(nbt.fingerprints(source), original_files, "source SHA-256")
                results.append({"kind": kind, "status": "passed", "stop": stopped, "reopened": str(reopened / "snapshot.json"),
                    "public_files_sha256": {name: digest for name, digest in nbt.fingerprints(world).items()
                        if not any(part.startswith(".") for part in Path(name).parts)}})
                (output / "result.json").write_text(json.dumps({"status": "running", "cases": results}, indent=2) + "\n")
    result = {"status": "passed", "cases": results}
    (output / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    print(f"Save publication crash contracts passed: {len(results)} killed children and fresh opens")
    return result


def main():
    parser = argparse.ArgumentParser(description="Kill managed Save children at publication boundaries and independently read their temporary worlds")
    parser.add_argument("--oracle", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    fresh_output = not args.output.exists()
    try:
        run(args.oracle.resolve(strict=True), args.output.resolve())
    except Exception as error:
        if fresh_output and args.output.is_dir():
            (args.output / "failure.json").write_text(json.dumps({"status": "failed", "error": str(error)}, indent=2) + "\n")
        print(f"Save publication crash contracts failed: {error}")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
