import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

from package_targets import ROOT, read_targets


def save(path, value):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")
    temporary.replace(path)


def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            value.update(block)
    return value.hexdigest()


def inputs(world):
    started = time.monotonic()
    values = []
    for parent, directories, files in os.walk(world, followlinks=False):
        for name in directories + files:
            if (Path(parent) / name).is_symlink():
                raise ValueError("Prototype input manifest refuses symbolic links inside the world")
        for name in files:
            path = Path(parent) / name
            before = path.stat()
            value = digest(path)
            after = path.stat()
            if (before.st_size, before.st_mtime_ns, before.st_ino) != (after.st_size, after.st_mtime_ns, after.st_ino):
                raise ValueError(f"Source changed while hashing: {path}")
            values.append({"path": str(path.relative_to(world)), "bytes": before.st_size,
                           "mtime_ns": before.st_mtime_ns, "sha256": value})
    values.sort(key=lambda item: item["path"])
    content = [{key: value[key] for key in ("path", "bytes", "sha256")} for value in values]
    fingerprint = hashlib.sha256(json.dumps(content, sort_keys=True).encode()).hexdigest()
    return {"sha256": fingerprint, "files": values, "bytes": sum(item["bytes"] for item in values),
            "wall_seconds": time.monotonic() - started}


def source_snapshot():
    targets = read_targets()
    reached, pending = {"AtlasPrototype"}, ["AtlasPrototype"]
    while pending:
        for dependency in targets[pending.pop()]["dependencies"]:
            if dependency not in reached:
                reached.add(dependency)
                pending.append(dependency)
    if reached & {"Maps", "MapsCore", "Streaming", "Rendering", "Shell"}:
        raise ValueError("Prototype depends on an application or existing map target")
    application, pending = set(), ["Shell"]
    while pending:
        for dependency in targets[pending.pop()]["dependencies"]:
            if dependency not in application:
                application.add(dependency)
                pending.append(dependency)
    if application & {"AtlasCore", "AtlasPrototype"}:
        raise ValueError("Application depends on the atlas prototype")
    paths = {ROOT / "Modules/Package.swift", Path(__file__).resolve()}
    for target in reached:
        base = ROOT / "Modules" / targets[target]["path"]
        paths.update(path for path in base.rglob("*") if path.is_file() and not {".build", ".swiftpm"}.intersection(path.parts))
    values = [{"path": str(path.relative_to(ROOT)), "sha256": digest(path)} for path in sorted(paths)]
    return {"sha256": hashlib.sha256(json.dumps(values, sort_keys=True).encode()).hexdigest(),
            "targets": sorted(reached), "files": values}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--world", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--client", type=Path)
    parser.add_argument("--cases", nargs="+", choices=["smoke", "cold256", "warm256", "cold128", "one-worker", "four-workers", "quality", "cancel", "crash"],
                        default=["cold256", "warm256", "quality"])
    parser.add_argument("--timeout", type=int, default=1800)
    args = parser.parse_args()
    world, output, binary = args.world.resolve(), args.output.resolve(), args.binary.resolve()
    if output == world or output.is_relative_to(world) or world.is_relative_to(output):
        raise ValueError("Measurement output must be outside the source world")
    if args.timeout <= 0 or output.exists() or len(set(args.cases)) != len(args.cases):
        raise ValueError("Use a new output directory, a positive timeout and distinct cases")
    output.mkdir(parents=True)
    metadata = {"status": "preparing", "pid": os.getpid(), "command": [sys.executable] + sys.argv,
                "started_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
                "binary": str(binary), "binary_sha256": digest(binary), "source_snapshot": source_snapshot(),
                "head": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
                "cache_condition": "Fresh or reused application tile cache as named. OS file cache is prewarmed by source integrity hashing; no claim of physical disk cold performance.",
                "scope": "Descriptive independent-process measurements, not a statistical speedup comparison or input-to-present benchmark.", "runs": []}
    save(output / "run.json", metadata)
    before = inputs(world)
    save(output / "input-before.json", before)
    metadata.update(status="running", input_sha256=before["sha256"], input_bytes=before["bytes"], integrity_before_seconds=before["wall_seconds"])
    save(output / "run.json", metadata)
    cases = {"smoke": ["build", "--tile-size", "128", "--workers", "1", "--limit", "1280"],
             "cold256": ["build", "--tile-size", "256", "--workers", "2"],
             "warm256": ["build", "--tile-size", "256", "--workers", "2", "--reuse-cache"],
             "cold128": ["build", "--tile-size", "128", "--workers", "2"],
             "one-worker": ["build", "--tile-size", "256", "--workers", "1"],
             "four-workers": ["build", "--tile-size", "256", "--workers", "4"],
             "quality": ["quality", "--samples", "16"],
             "cancel": ["build", "--tile-size", "256", "--workers", "2"],
             "crash": ["build", "--tile-size", "256", "--workers", "2"]}
    child = None

    def cancel(number, frame):
        if child is not None and child.poll() is None:
            child.terminate()
        raise KeyboardInterrupt

    previous = signal.signal(signal.SIGTERM, cancel)
    try:
        for case in args.cases:
            case_output = output / case
            command = [str(binary)] + cases[case] + ["--world", str(world), "--output", str(case_output),
                        "--cache", str(output / (case + "-cache" if case in {"cancel", "crash"} else "cache")),
                        "--level", "2", "--input-sha256", before["sha256"]]
            if args.client:
                command += ["--client", str(args.client.resolve())]
            record = {"case": case, "status": "running", "command": command, "log": str(output / (case + ".log"))}
            started = time.monotonic()
            with Path(record["log"]).open("wb") as log:
                child = subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
                record["pid"] = child.pid
                metadata["runs"].append(record)
                save(output / "run.json", metadata)
                print(f"Started {case}: PID {child.pid}; log {record['log']}", flush=True)
                try:
                    if case in {"cancel", "crash"}:
                        deadline = started + min(args.timeout, 30)
                        while child.poll() is None and time.monotonic() < deadline:
                            if "Atlas tiles " in Path(record["log"]).read_text():
                                break
                            time.sleep(0.01)
                        record["signal_after_first_tile"] = "Atlas tiles " in Path(record["log"]).read_text()
                        record["signal"] = signal.SIGTERM if case == "cancel" else signal.SIGKILL
                        signalled = time.monotonic()
                        if child.poll() is None:
                            child.send_signal(record["signal"])
                        child.wait(timeout=10)
                        record["signal_to_exit_seconds"] = time.monotonic() - signalled
                    child.wait(timeout=args.timeout)
                except subprocess.TimeoutExpired:
                    child.terminate()
                    try:
                        child.wait(timeout=10)
                    except subprocess.TimeoutExpired:
                        child.kill(); child.wait()
                    record["timeout"] = True
            expected = 130 if case == "cancel" else -signal.SIGKILL if case == "crash" else 0
            successful = child.returncode == expected and not record.get("timeout") and record.get("signal_after_first_tile", True)
            record.update(exit_code=child.returncode, expected_exit_code=expected, wall_seconds=time.monotonic() - started,
                          status="completed" if successful else "failed")
            result_file = case_output / "result.json"
            if result_file.exists():
                record["result"] = str(result_file)
            save(output / "run.json", metadata)
            print(f"Finished {case}: {record['status']} in {record['wall_seconds']:.3f}s", flush=True)
            if not successful:
                break
    except KeyboardInterrupt:
        metadata["status"] = "cancelled"
    finally:
        if child is not None and child.poll() is None:
            child.terminate()
            try:
                child.wait(timeout=10)
            except subprocess.TimeoutExpired:
                child.kill(); child.wait()
        signal.signal(signal.SIGTERM, previous)
        save(output / "run.json", metadata)
    try:
        after = inputs(world)
    except (OSError, ValueError) as error:
        metadata.update(status="inconclusive", input_validation_error=str(error))
        save(output / "run.json", metadata)
        return 2
    save(output / "input-after.json", after)
    metadata["source_world_unchanged"] = before["files"] == after["files"]
    metadata["integrity_after_seconds"] = after["wall_seconds"]
    metadata["sources_unchanged"] = metadata["source_snapshot"] == source_snapshot()
    metadata["binary_unchanged"] = metadata["binary_sha256"] == digest(binary)
    if metadata["status"] != "cancelled":
        metadata["status"] = "completed" if all(item["status"] == "completed" for item in metadata["runs"]) and len(metadata["runs"]) == len(args.cases) else "failed"
    if not all(metadata[key] for key in ["source_world_unchanged", "sources_unchanged", "binary_unchanged"]):
        metadata["status"] = "inconclusive"
    metadata["finished_utc"] = datetime.datetime.now(datetime.timezone.utc).isoformat()
    save(output / "run.json", metadata)
    print(json.dumps({key: metadata[key] for key in ["status", "source_world_unchanged", "sources_unchanged", "binary_unchanged"]}), flush=True)
    return 0 if metadata["status"] == "completed" else 2


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError) as error:
        print(f"Error: {error}", file=sys.stderr)
        raise SystemExit(1)
