import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import queue
import re
import shutil
import signal
import struct
import subprocess
import sys
import threading
import time
import uuid
import zipfile

from dev_runs import interrupt, require_storage_budget, run_steps, write_json
import server_sequence
import server_semantics
import server_plants
import server_fluid_interactions
import server_fluid_timing
import server_material_replace
import server_saved_light


ROOT = Path(__file__).resolve().parents[1]
VERSIONED_PROFILES = (server_plants, server_fluid_interactions, server_fluid_timing, server_material_replace, server_saved_light)
SCENARIO = {"columns": [[0, 0], [1, 0], [32, 0], [33, 0]], "block": [4, 64, 4],
            "parentTag": "structura-parent", "offset": [512, 0, 0]}
LOAD = ["forceload add 0 0 31 15", "forceload add 512 0 543 15"]
SEED = ["gamerule doMobSpawning false", "gamerule doWeatherCycle false", "weather clear", "time set day",
        "setblock 1 64 1 minecraft:chest", "item replace block 1 64 1 container.0 with minecraft:stone 3",
        "setblock 2 63 1 minecraft:stone",
        'setblock 2 64 1 minecraft:oak_sign{front_text:{messages:[\'{"text":"Structura"}\',\'{"text":"T1"}\',\'{"text":""}\',\'{"text":""}\']}}',
        "setblock 4 64 4 minecraft:stone",
        'summon minecraft:pig 3.5 65 3.5 {NoAI:1b,NoGravity:1b,PersistenceRequired:1b,Tags:["structura-parent"],Passengers:[{id:"minecraft:chicken",NoAI:1b,NoGravity:1b,PersistenceRequired:1b,Tags:["structura-passenger"]}]}',
        'summon minecraft:cow 19.5 65 3.5 {NoAI:1b,NoGravity:1b,PersistenceRequired:1b,Tags:["structura-neighbor"]}']
OFFLINE_WARNINGS = ["SERVER IS RUNNING IN OFFLINE/INSECURE MODE", "The server will make no attempt to authenticate usernames",
                    "While this makes the game possible to play without internet access", 'To change this, set "online-mode" to "true"']


def digest(file):
    value = hashlib.sha256()
    with file.open("rb") as source:
        for block in iter(lambda: source.read(1 << 20), b""):
            value.update(block)
    return value.hexdigest()


def inventory(directory, limit=64 << 20):
    result = {}
    total = 0
    count = 0
    for file in directory.rglob("*"):
        count += 1
        if count > 10000:
            raise ValueError("Oracle input exceeds its entry limit")
        if file.is_symlink() or not (file.is_file() or file.is_dir()):
            raise ValueError("Oracle inputs must contain regular files and directories: " + str(file))
        if file.is_file():
            total += file.stat().st_size
            if total > limit or len(result) >= 10000:
                raise ValueError("Oracle input exceeds its file or byte limit")
            result[str(file.relative_to(directory))] = digest(file)
    return result


def accepted_eula(file):
    values = []
    for line in file.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and line.split("=", 1)[0].strip() == "eula":
            values.append(line.split("=", 1)[-1].strip().lower())
    if values != ["true"]:
        raise ValueError("Supply your existing eula.txt with exactly one eula=true; this tool never accepts EULA")


def validate_server(file, version):
    with zipfile.ZipFile(file) as jar:
        manifest = jar.read("META-INF/MANIFEST.MF").decode("utf-8")
        if not re.search(r"(?m)^Main-Class: net\.minecraft\.bundler\.Main\r?$", manifest):
            raise ValueError("Only a vanilla bundled server JAR is supported; client and installer JARs are refused")
        versions = [line.split("\t") for line in jar.read("META-INF/versions.list").decode("utf-8").splitlines() if line]
        if len(versions) != 1 or len(versions[0]) != 3 or versions[0][1] != version:
            raise ValueError("The bundled server version differs from the requested version")


def slim_world(source, destination, columns, limit=2 << 20, dimension="overworld"):
    if destination.exists():
        raise ValueError("Corpus output must be a new directory")
    destination.mkdir(parents=True)
    shutil.copy2(source / "level.dat", destination / "level.dat")
    packs = source / "datapacks"
    if packs.exists() or packs.is_symlink():
        if packs.is_symlink() or not packs.is_dir():
            raise ValueError("Datapacks must be a regular directory")
        inventory(packs, limit)
        shutil.copytree(packs, destination / "datapacks", symlinks=True)
    terrain = set()
    source_storage = server_semantics.dimension_storage(source, dimension)
    destination_storage = server_semantics.dimension_storage(destination, dimension)
    for folder in ("region", "entities", "poi"):
        groups = {}
        for x, z in columns:
            groups.setdefault((x // 32, z // 32), []).append((x, z))
        for (rx, rz), selected in groups.items():
            file = source_storage / folder / f"r.{rx}.{rz}.mca"
            if not file.exists():
                continue
            data = file.read_bytes()
            if not data:
                continue
            if len(data) < 8192:
                raise ValueError("Truncated region: " + str(file))
            header = bytearray(8192)
            chunks = []
            occupied = set()
            offset = 2
            for x, z in selected:
                index = (x % 32 + 32 * (z % 32)) * 4
                entry = int.from_bytes(data[index:index + 4], "big")
                start, count = entry >> 8, entry & 255
                if entry == 0:
                    continue
                sectors = set(range(start, start + count))
                if start < 2 or not count or (start + count) * 4096 > len(data) or sectors & occupied:
                    raise ValueError("Invalid selected region sectors: " + str(file))
                occupied.update(sectors)
                length = struct.unpack_from(">I", data, start * 4096)[0]
                if length < 1 or length + 4 > count * 4096:
                    raise ValueError("Invalid selected chunk length")
                header[index:index + 4] = ((offset << 8) | count).to_bytes(4, "big")
                header[4096 + index:4100 + index] = data[4096 + index:4100 + index]
                chunks.append(data[start * 4096:(start + count) * 4096])
                offset += count
                if folder == "region":
                    terrain.add((x, z))
                if data[start * 4096 + 4] & 128:
                    external = source_storage / folder / f"c.{x}.{z}.mcc"
                    output = destination_storage / folder / external.name
                    output.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(external, output)
            if chunks:
                output = destination_storage / folder / file.name
                output.parent.mkdir(parents=True, exist_ok=True)
                output.write_bytes(header + b"".join(chunks))
    if terrain != {tuple(pair) for pair in columns}:
        raise ValueError("The generated world is missing requested terrain chunks")
    return inventory(destination, limit)


def review_log(file, version=None):
    if file.stat().st_size > 64 << 20:
        raise ValueError("Server log exceeds the review limit")
    lines = file.read_text(errors="replace").splitlines()
    errors = [line for line in lines if re.search(r"/(?:ERROR|FATAL)\]|\b(?:duplicate (?:entity|uuid)|failed to (?:load|read|save) (?:chunk|entity|block entity)|skipping (?:entity|block entity))\b", line, re.I)]
    warnings = [line for line in lines if "/WARN]" in line and not any(value in line for value in OFFLINE_WARNINGS)]
    result = {"errors": errors, "unclassified_warnings": warnings}
    if version in {"1.20.4", "1.20.5"} and sys.platform == "darwin" and os.uname().machine == "arm64":
        platform_warnings = [line for line in warnings if re.fullmatch(
            r"\[\d{2}:\d{2}:\d{2}\] \[main/WARN\]: Failed sysctl call: hw\.cpufrequency, Error code: 2", line)]
        if platform_warnings:
            result["platform_warnings"] = platform_warnings
            result["unclassified_warnings"] = [line for line in warnings if line not in platform_warnings]
    return result


def server_command(args):
    if getattr(args, "installed_client", None):
        directory = args.installed_client.resolve()
        manifest = json.loads((directory / (args.version + ".json")).read_text())
        client = directory / (args.version + ".jar")
        if manifest.get("id") != args.version:
            raise ValueError("Installed client version differs from the requested version")
        with zipfile.ZipFile(client) as archive:
            if json.loads(archive.read("version.json"))["id"] != args.version or "net/minecraft/server/Main.class" not in archive.namelist():
                raise ValueError("Installed client does not contain the requested vanilla server entry point")
        libraries = directory.parent.parent / "libraries"
        artifacts = [(client, manifest["downloads"]["client"])]
        for library in manifest["libraries"]:
            artifact = library["downloads"]["artifact"]
            file = (libraries / artifact["path"]).resolve()
            if not file.is_relative_to(libraries.resolve()):
                raise ValueError("Installed library path leaves the Minecraft libraries directory")
            if not file.is_file() and len(library["name"].split(":")) == 4:
                continue
            artifacts.append((file, artifact))
        for file, artifact in artifacts:
            if not file.is_file() or file.stat().st_size != artifact["size"] or hashlib.sha1(file.read_bytes()).hexdigest() != artifact["sha1"]:
                raise ValueError("Installed Minecraft artifact is missing or differs from its manifest: " + str(file))
        return [args.java, "-Xms256M", "-Xmx1G", "-XX:ActiveProcessorCount=2", "-Djava.awt.headless=true",
                "-cp", os.pathsep.join(str(file) for file, _ in artifacts), "net.minecraft.server.Main", "--nogui"]
    runtime = ROOT / "build/minecraft-runtime" / args.version
    return [args.java, "-Xms256M", "-Xmx1G", "-XX:ActiveProcessorCount=2", "-DbundlerRepoDir=" + str(runtime),
            "-jar", str(args.server_jar.resolve()), "nogui"]


def serve(command, work, commands, conditions, version, timeout, record, ticks=0, preparation=None, checkpoints=None, interaction=None):
    messages = queue.Queue(maxsize=256)
    process = subprocess.Popen(command, cwd=work, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, text=True, bufsize=1, start_new_session=True)
    metadata = {"command": command, "pid": process.pid, "cwd": str(work), "status": "running", "commands": [], "version": version}
    write_json(record, metadata)
    log = record.with_suffix(".log")
    def read():
        with log.open("w") as output:
            for line in process.stdout:
                output.write(line)
                output.flush()
                messages.put(line.rstrip())
            messages.put(None)
    reader = threading.Thread(target=read, daemon=True)
    reader.start()
    deadline = time.monotonic() + timeout
    version_seen = False
    def wait(predicate, retry=None, phase_timeout=None):
        nonlocal version_seen
        phase_deadline = deadline if phase_timeout is None else min(deadline, time.monotonic() + phase_timeout)
        while True:
            remaining = phase_deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError("Server did not complete the expected console phase")
            try:
                line = messages.get(timeout=min(remaining, 0.1))
            except queue.Empty:
                if process.poll() is not None:
                    raise ValueError("Server exited before completing its console phase")
                if retry:
                    retry()
                continue
            if line is None:
                raise ValueError("Server output ended before completing its console phase")
            version_seen = version_seen or re.search(r"Starting minecraft server version " + re.escape(version) + r"(?:\s|$)", line) is not None
            if predicate(line):
                return line
    def send(value):
        process.stdin.write(value + "\n")
        process.stdin.flush()
        metadata["commands"].append(value)
        write_json(record, metadata)
    def confirm(conditions, phase_timeout=5, key="conditions"):
        for condition in conditions:
            marker = "STRUCTURA_" + uuid.uuid4().hex
            attempts = 0
            def probe():
                nonlocal attempts
                attempts += 1
                send(condition + " run say " + marker)
            started = time.monotonic()
            probe()
            wait(lambda line: line.endswith(marker), retry=probe, phase_timeout=phase_timeout)
            metadata.setdefault(key, []).append({"condition": condition, "attempts": attempts,
                                                           "seconds": round(time.monotonic() - started, 6)})
    try:
        wait(lambda line: "Done (" in line)
        if not version_seen:
            raise ValueError("The server version differs from the requested fixture version")
        if preparation:
            for value in preparation[0]:
                send(value)
            confirm(preparation[1], 30, "preparation_conditions")
        for value in commands:
            send(value)
        confirm(conditions)
        if interaction:
            interaction(send, confirm)
        if ticks or checkpoints:
            def game_time(minimum=0):
                send("time query gametime")
                line = wait(lambda line: (match := re.search(r"The time is (\d+)$", line)) is not None and int(match.group(1)) >= minimum,
                            retry=(lambda: send("time query gametime")) if minimum else None)
                return int(re.search(r"The time is (\d+)$", line).group(1))
        if checkpoints:
            start = game_time()
            previous = 0
            for offset, expected in checkpoints:
                if offset > previous:
                    send(f"tick step {offset - previous}t")
                    wait(lambda line: re.search(r"Stepping \d+ tick\(s\)$", line) is not None)
                actual = game_time(start + offset)
                if actual != start + offset:
                    raise ValueError(f"The server clock missed exact checkpoint {offset}: {actual - start}")
                confirm(expected, key="checkpoint_conditions")
                if game_time() != actual:
                    raise ValueError("The server clock advanced during a frozen checkpoint")
                metadata.setdefault("checkpoints", []).append({"offset": offset, "game_time": actual, "conditions": expected})
                write_json(record, metadata)
                previous = offset
        if ticks:
            before = game_time()
            send(f"tick sprint {ticks}t")
            wait(lambda line: "Sprint completed with " in line)
            after = game_time()
            metadata["ticks"] = {"before": before, "after": after, "minimum": ticks}
            if after - before < ticks:
                raise ValueError("The server did not advance through the required game ticks")
        send("save-all flush")
        barrier = "STRUCTURA_FLUSH_" + uuid.uuid4().hex
        send("say " + barrier)
        wait(lambda line: line.endswith(barrier))
        send("stop")
        while process.poll() is None:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError("Server did not stop within the console deadline")
            try:
                messages.get(timeout=min(remaining, 0.25))
            except queue.Empty:
                pass
        if process.returncode:
            raise ValueError("Server failed with exit " + str(process.returncode))
        metadata["status"] = "passed"
    except BaseException as error:
        metadata.update(status="interrupted" if isinstance(error, KeyboardInterrupt) else "failed", reason=str(error))
        raise
    finally:
        if process.poll() is None:
            os.killpg(process.pid, signal.SIGTERM)
            try:
                process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
        process.stdin.close()
        drain_until = time.monotonic() + 3
        while reader.is_alive() and time.monotonic() < drain_until:
            try:
                messages.get(timeout=0.05)
            except queue.Empty:
                pass
        reader.join(timeout=0.1)
        process.stdout.close()
        metadata["exit_code"] = process.returncode
        write_json(record, metadata)
    result = review_log(log, version)
    write_json(record.with_name(record.stem + "-review.json"), result)
    metadata["status"] = "failed" if result["errors"] else "inconclusive" if result["unclassified_warnings"] else "passed"
    write_json(record, metadata)
    if result["errors"]:
        raise ValueError("Server reported a load/save/UUID error; inspect " + str(log))
    return result


def compare_reference(profile, args, directory, work, world, command):
    edited = directory / "edited-world"
    slim_world(world, edited, profile.SCENARIO["columns"], dimension=args.dimension)
    shutil.rmtree(world)
    shutil.copytree(args.world.resolve(), world)
    load, _, conditions = profile.console("check", args.dimension)
    before = profile.preparation(load, args.dimension)
    commands = profile.reference_commands(args.dimension)
    review = serve(command, work, commands if before else load + commands, conditions, args.version, args.timeout,
                   directory / "reference-server.json", ticks=200, preparation=before)
    result = profile.compare(server_semantics.dimension_storage(edited, args.dimension), server_semantics.dimension_storage(world, args.dimension))
    result["reference_unclassified_warnings"] = review["unclassified_warnings"]
    if profile in VERSIONED_PROFILES:
        result["reference_version"] = server_sequence.verify_version(world, args.version, profile.SCENARIO["columns"])
    shutil.rmtree(edited)
    return result


def review_latest(work, record, version):
    latest = work / "logs/latest.log"
    if not latest.is_file():
        raise ValueError("Minecraft latest.log is missing")
    review = review_log(latest, version)
    write_json(record, review)
    if review["errors"]:
        raise ValueError("Minecraft latest.log contains load/save/UUID errors")
    return review


def play_saved_light(command, work, args, record, action, east_first=False):
    return serve(command, work, [], [], args.version, args.timeout, record, ticks=200,
                 interaction=server_saved_light.interaction(action, east_first))


def compare_saved_light(args, directory, work, world, command, source, pending):
    columns = server_saved_light.SCENARIO["columns"]
    edited, reference = (directory / name for name in ("relit-west-first", "relit-native"))
    slim_world(world, edited, columns)
    versions, warnings = {}, []
    for role, origin, record in (("reference", source, "reference-server"), ("check", pending, "reverse-server")):
        shutil.rmtree(world)
        shutil.copytree(origin, world)
        review = play_saved_light(command, work, args, directory / (record + ".json"), role, east_first=True)
        latest = review_latest(work, directory / (record + "-latest-log-review.json"), args.version)
        warnings += review["unclassified_warnings"] + latest["unclassified_warnings"]
        versions[record] = server_sequence.verify_version(world, args.version, columns)
        if role == "reference":
            slim_world(world, reference, columns)
    result = server_saved_light.compare(source, edited, reference, world)
    for copy in (edited, reference, pending):
        shutil.rmtree(copy)
    return {**result, "control_versions": versions, "control_unclassified_warnings": warnings}


def parser():
    value = argparse.ArgumentParser(description="T1/T8 local vanilla server harness; no downloads or EULA acceptance")
    value.add_argument("action", choices=["create", "check"])
    value.add_argument("--version", required=True, choices=["1.20.1", *server_sequence.WORLD_VERSIONS])
    runtime = value.add_mutually_exclusive_group(required=True)
    runtime.add_argument("--server-jar", type=Path)
    runtime.add_argument("--installed-client", type=Path, help="Existing vanilla version directory; runs its server Main with installed libraries, without downloads or GUI")
    value.add_argument("--java", default="java")
    value.add_argument("--eula-file", type=Path, required=True)
    value.add_argument("--oracle", type=Path, required=True)
    value.add_argument("--world", type=Path)
    value.add_argument("--output", type=Path)
    value.add_argument("--timeout", type=float, default=180)
    value.add_argument("--dry-run", action="store_true")
    value.add_argument("--sequence", action="store_true", help="Twenty edits, Undo/Redo, Save/reopen and 100 game ticks on a native 1.20.4, 1.20.5 or 1.21.1 corpus")
    value.add_argument("--semantics", action="store_true", help="Compare lighting, Paint connections, plants, water and lava flow with vanilla 1.21.1")
    value.add_argument("--plants", action="store_true", help="Compare saved Paint plants with native Java 1.20.4, 1.20.5 or 1.21.1")
    value.add_argument("--fluid-interactions", action="store_true", help="Compare five bounded water/lava and basalt interactions with the native game")
    value.add_argument("--fluid-timing", action="store_true", help="Check the first saved water/lava updates at exact frozen native game ticks")
    value.add_argument("--material-replace", action="store_true", help="Check Material Replace and typed block data across native 1.20.4, 1.20.5 or 1.21.1")
    value.add_argument("--saved-light", action="store_true", help="Compare saved light across a region seam and two native cold-load orders")
    value.add_argument("--ultrawarm", action="store_true", help="Use a custom hot dimension type for --fluid-timing, keeping the Overworld name")
    value.add_argument("--dimension", choices=list(server_semantics.DIMENSIONS), default="overworld", help="Dimension for the 1.21.1 semantics corpus")
    value.add_argument("--run-directory", type=Path, help=argparse.SUPPRESS)
    return value


def server_properties(dimension):
    return {"server-ip": "127.0.0.1", "server-port": "0", "online-mode": "false", "enable-rcon": "false",
                  "enable-query": "false", "allow-nether": "true" if dimension == "nether" else "false", "view-distance": "2", "simulation-distance": "2",
                  "spawn-protection": "0", "level-name": "world", "level-seed": "0", "level-type": "minecraft:flat",
                  "generator-settings": json.dumps({"biome": "minecraft:plains", "layers": [{"block": "minecraft:bedrock", "height": 1},
                    {"block": "minecraft:dirt", "height": 2}, {"block": "minecraft:grass_block", "height": 1}], "structures": {}, "lakes": False, "features": False}),
                  "difficulty": "peaceful", "max-players": "1", "generate-structures": "false"}


def semantics_profile(args):
    if args.saved_light:
        return server_saved_light
    if args.material_replace:
        return server_material_replace
    if args.fluid_timing:
        return server_fluid_timing
    if args.fluid_interactions:
        return server_fluid_interactions
    return server_plants if args.plants else server_semantics if args.semantics else None


def profile_console(profile, args):
    if profile is server_material_replace:
        return profile.console(args.action, args.version)
    return profile.console(args.action, args.dimension)


def execute(args):
    semantics = semantics_profile(args)
    versioned = args.sequence or semantics in VERSIONED_PROFILES
    directory = args.run_directory.resolve()
    storage = require_storage_budget(ROOT)
    work = directory / "server"
    work.mkdir()
    accepted_eula(args.eula_file)
    if args.server_jar:
        validate_server(args.server_jar, args.version)
    shutil.copy2(args.eula_file, work / "eula.txt")
    properties = server_properties(args.dimension)
    (work / "server.properties").write_text("\n".join(key + "=" + value for key, value in properties.items()) + "\n")
    world = work / "world"
    source = args.world.resolve() if args.world else None
    original = inventory(source) if source else None
    if args.server_jar:
        (ROOT / "build/minecraft-runtime" / args.version).mkdir(parents=True, exist_ok=True)
    command = server_command(args)
    report = {"status": "running", "action": args.action, "source_world": str(source) if source else None,
              "source_inventory": original, "eula_sha256": digest(args.eula_file), "version": args.version, "dimension": args.dimension}
    runtime_digest = {"server_sha256": digest(args.server_jar)} if args.server_jar else {
        "installed_client_sha256": digest(args.installed_client / (args.version + ".jar"))}
    report.update(runtime_digest)
    write_json(directory / "oracle.json", report)
    report["storage"] = storage
    try:
        scenario = directory / "scenario.json"
        definition = semantics.SCENARIO if semantics else server_sequence.SCENARIO if args.sequence else SCENARIO
        write_json(scenario, definition)
        expected = directory / "expected.json"
        pending_light = directory / "saved-before-native"
        if args.action == "check":
            if versioned:
                report["input_version"] = server_sequence.verify_version(source, args.version, definition["columns"])
            shutil.copytree(source, world, ignore=shutil.ignore_patterns("session.lock", ".structura-oracle-copy"))
            if args.fluid_timing:
                report["dimension_type"] = server_fluid_timing.configure(world, args.installed_client / (args.version + ".jar"), args.ultrawarm)
            edit_world = server_semantics.dimension_storage(world, args.dimension)
            (edit_world / ".structura-oracle-copy").write_text("Managed temporary copy of " + str(source) + "\n")
            operation = "edit-blocks" if semantics else "edit-sequence" if args.sequence else "edit"
            subprocess.run([str(args.oracle.resolve()), operation, str(edit_world), str(scenario), str(expected)], check=True)
            if versioned:
                report["saved_version"] = server_sequence.verify_version(edit_world, args.version, definition["columns"])
            if args.sequence:
                report["before_ticks"] = server_sequence.verify(source, world, args.version)
            if args.saved_light:
                report["before_ticks"] = server_saved_light.verify_before_ticks(source, edit_world)
                slim_world(edit_world, pending_light, definition["columns"])
            elif args.material_replace:
                report["before_ticks"] = server_material_replace.verify(source, edit_world, args.version)
            elif semantics:
                report["before_ticks"] = semantics.verify_before_ticks(edit_world, args.ultrawarm) if args.fluid_timing else semantics.verify_before_ticks(edit_world)
        conditions = ["execute if block 1 64 1 minecraft:chest", "execute if block 2 64 1 minecraft:oak_sign",
                      'execute if data block 1 64 1 Items[{id:"minecraft:stone"}]',
                      "execute if entity @e[tag=structura-parent]", "execute if entity @e[tag=structura-passenger]",
                      "execute if entity @e[tag=structura-neighbor]",
                      "execute if block 4 64 4 minecraft:" + ("stone" if args.action == "create" else "glass")]
        load, seed = LOAD, SEED
        if args.sequence:
            load, seed, conditions = server_sequence.console(args.action, args.version)
        if semantics and not args.saved_light:
            load, seed, conditions = profile_console(semantics, args)
        if args.saved_light:
            review = play_saved_light(command, work, args, directory / "server.json", args.action)
        else:
            before = semantics.preparation(load, args.dimension) if semantics else server_sequence.preparation(load) if args.sequence else None
            commands = ([] if before else load) + (seed if args.action == "create" or args.plants or args.fluid_interactions else [])
            review = serve(command, work, commands, conditions, args.version, args.timeout,
                           directory / "server.json", ticks=200 if semantics and not args.fluid_timing else 100 if args.sequence and args.action == "check" else 0,
                           preparation=before, checkpoints=server_fluid_timing.checkpoints(args.ultrawarm) if args.fluid_timing else None)
        latest_review = review_latest(work, directory / "latest-log-review.json", args.version)
        warnings = review["unclassified_warnings"] + latest_review["unclassified_warnings"]
        if versioned:
            report["native_world_version"] = server_sequence.verify_version(world, args.version, definition["columns"])
        if args.action == "check":
            if args.fluid_timing:
                report["after_ticks"] = server_fluid_timing.verify_after_ticks(world)
            elif args.saved_light:
                report["comparison"] = compare_saved_light(args, directory, work, world, command, source, pending_light)
                warnings += report["comparison"]["control_unclassified_warnings"]
            elif args.material_replace:
                report["after_ticks"] = server_material_replace.verify(source, world, args.version)
            elif semantics:
                report["comparison"] = compare_reference(semantics, args, directory, work, world, command)
                warnings += report["comparison"]["reference_unclassified_warnings"]
            elif args.sequence:
                report["after_ticks"] = server_sequence.verify(source, world, args.version)
            else:
                subprocess.run([str(args.oracle.resolve()), "verify", str(world), str(scenario), str(expected)], check=True)
        else:
            output = args.output.resolve() if args.output else directory / "corpus"
            files = slim_world(world, output, definition["columns"], dimension=args.dimension)
            if versioned:
                report["corpus_version"] = server_sequence.verify_version(output, args.version, definition["columns"])
            subprocess.run([str(args.oracle.resolve()), "inspect", str(server_semantics.dimension_storage(output, args.dimension)), str(scenario), str(expected)], check=True)
            write_json(output / "provenance.json", {"creator": "vanilla headless server", "version": args.version,
                       **runtime_digest, "command": command, "columns": definition["columns"], "files": files,
                       "generation_run": str(directory), "scenario": definition, "dimension": args.dimension, "unclassified_warnings": warnings})
            inventory(output, 2 << 20)
            report["corpus"] = str(output)
        report["status"] = "inconclusive" if warnings else "passed"
        report["unclassified_warnings"] = warnings
        return 2 if warnings else 0
    except BaseException as error:
        report.update(status="interrupted" if isinstance(error, KeyboardInterrupt) else "failed", reason=str(error))
        raise
    finally:
        if source:
            report["source_unchanged"] = inventory(source) == original
            if not report["source_unchanged"]:
                report.update(status="failed", reason="The input world changed during the oracle run")
        write_json(directory / "oracle.json", report)
        if report.get("source_unchanged") is False:
            raise ValueError(report["reason"])


def main():
    args = parser().parse_args()
    if args.fluid_timing and (args.action != "check" or args.version not in server_sequence.WORLD_VERSIONS or not args.installed_client
                              or args.sequence or args.semantics or args.plants or args.fluid_interactions or args.dimension != "overworld"):
        raise SystemExit("Fluid timing requires check, an installed client for 1.20.4, 1.20.5 or 1.21.1 and the Overworld name, without other profiles")
    if args.ultrawarm and not args.fluid_timing:
        raise SystemExit("--ultrawarm belongs to --fluid-timing")
    if args.installed_client and args.version not in server_sequence.WORLD_VERSIONS:
        raise SystemExit("The installed-client server entry point is verified for 1.20.4, 1.20.5 and 1.21.1")
    if args.saved_light and (args.version not in server_sequence.WORLD_VERSIONS or args.dimension != "overworld"
                             or any((args.sequence, args.semantics, args.plants, args.fluid_interactions, args.fluid_timing, args.material_replace))):
        raise SystemExit("Saved light requires Overworld 1.20.4, 1.20.5 or 1.21.1 without other profiles")
    if args.material_replace and (args.version not in server_sequence.WORLD_VERSIONS or args.dimension != "overworld"
                                  or any((args.sequence, args.semantics, args.plants, args.fluid_interactions, args.fluid_timing))):
        raise SystemExit("Material Replace requires Overworld 1.20.4, 1.20.5 or 1.21.1 without other profiles")
    if args.fluid_interactions and (args.version not in server_sequence.WORLD_VERSIONS or args.sequence or args.semantics or args.plants or args.dimension != "overworld"):
        raise SystemExit("The mixed-fluid comparison requires Overworld 1.20.4, 1.20.5 or 1.21.1 without other profiles")
    if args.plants and (args.version not in server_sequence.WORLD_VERSIONS or args.sequence or args.semantics or args.dimension != "overworld"):
        raise SystemExit("The plant/support comparison requires Overworld 1.20.4, 1.20.5 or 1.21.1 without other profiles")
    if args.sequence and args.version not in server_sequence.WORLD_VERSIONS:
        raise SystemExit("The twenty-edit sequence requires Java 1.20.4, 1.20.5 or 1.21.1")
    if args.semantics and (args.version != "1.21.1" or args.sequence):
        raise SystemExit("The game semantics comparison requires 1.21.1 and cannot be combined with --sequence")
    if args.dimension != "overworld" and not args.semantics:
        raise SystemExit("Dimension selection requires --semantics")
    if args.action == "check" and not args.world:
        raise SystemExit("check requires --world pointing to a generated corpus fixture")
    if args.action == "create" and args.world:
        raise SystemExit("create does not accept an input world")
    if args.action == "check" and args.output:
        raise SystemExit("check writes only its managed run copy; --output belongs to create")
    if not math.isfinite(args.timeout) or not 1 <= args.timeout <= 600:
        raise SystemExit("timeout must be between 1 and 600 seconds")
    if args.dry_run:
        semantics = semantics_profile(args)
        if args.saved_light:
            sides = {"west_first": server_saved_light.loading(False)}
            if args.action == "check":
                sides["east_first"] = server_saved_light.loading(True)
            print(json.dumps({"status": "planned", "action": args.action, "java_command": server_command(args),
                              "scenario": semantics.SCENARIO, "loading_stages": sides, "game_ticks": 200,
                              "commands_and_conditions": server_saved_light.operations(args.action),
                              "reference_commands": server_saved_light.operations("reference")[0] if args.action == "check" else []}, indent=2))
            return 0
        load, seed, conditions = (profile_console(semantics, args) if semantics else
                                  server_sequence.console(args.action, args.version) if args.sequence else (LOAD, SEED, []))
        before = semantics.preparation(load, args.dimension) if semantics else server_sequence.preparation(load) if args.sequence else None
        ticks = 200 if args.material_replace else 100 if args.sequence else 0
        print(json.dumps({"status": "planned", "action": args.action, "java_command": server_command(args),
                          "eula_file": str(args.eula_file), "oracle": str(args.oracle), "world": str(args.world) if args.world else None, "dimension": args.dimension,
                          "scenario": semantics.SCENARIO if semantics else server_sequence.SCENARIO if args.sequence else SCENARIO,
                          "preparation_conditions": before[1] if before else [],
                          "exact_checkpoints": server_fluid_timing.checkpoints(args.ultrawarm) if args.fluid_timing else [],
                          "console": load + (seed if args.action == "create" or args.plants else []) + conditions
                          + ([f"tick sprint {ticks}t"] if ticks and args.action == "check" else []) + ["save-all flush", "stop"],
                          "limits": "Vanilla only; real startup, conditional markers and log patterns require calibration; no execution or files written"}, indent=2))
        return 0
    runtime_file = args.server_jar or args.installed_client / (args.version + ".jar")
    for file in (runtime_file, args.eula_file, args.oracle):
        if not file.is_file():
            raise SystemExit("Required local file is missing: " + str(file))
    if args.world and not (args.world / "level.dat").is_file():
        raise SystemExit("Oracle input must be a corpus world containing level.dat")
    if args.output and (args.output.exists() or (args.world and args.output.resolve().is_relative_to(args.world.resolve()))):
        raise SystemExit("Output must be new and outside the original world")
    accepted_eula(args.eula_file)
    if args.server_jar:
        validate_server(args.server_jar, args.version)
    else:
        server_command(args)
    if args.oracle.name != "structura-world-oracle":
        raise SystemExit("--oracle must name the prepared structura-world-oracle executable")
    if args.run_directory:
        signal.signal(signal.SIGTERM, interrupt)
        return execute(args)
    arguments = [value for value in sys.argv[1:] if value != "--dry-run"]
    return run_steps(ROOT, "server-oracle " + " ".join(arguments), lambda directory: [
        ("server-oracle", [sys.executable, str(ROOT / "tools/server-check.py"), *arguments, "--run-directory", str(directory)], [2])])
