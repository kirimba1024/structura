import argparse
from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import sys
import tempfile
import uuid

from dev_runs import MIN_FREE_BYTES, require_storage_budget


PURPOSE = "Structura R512 route temporary world"
MARKER = "r512-owner.json"
ACTIVE = "route.active"
ROOT = Path(__file__).resolve().parents[1]


def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            value.update(block)
    return value.hexdigest()


def manifest(world, hashes=True):
    if world.is_symlink() or not world.is_dir():
        raise ValueError("The route source must be a regular world directory")
    result = {}
    for directory, folders, files in os.walk(world, followlinks=False):
        for name in sorted(folders + files):
            path = Path(directory) / name
            mode = path.lstat().st_mode
            if stat.S_ISLNK(mode):
                raise ValueError("The route world contains a symbolic link: " + str(path.relative_to(world)))
            if stat.S_ISDIR(mode):
                continue
            if not stat.S_ISREG(mode):
                raise ValueError("The route world contains a non-regular file: " + str(path.relative_to(world)))
            value = {"bytes": path.stat().st_size}
            if hashes:
                value["sha256"] = digest(path)
            result[str(path.relative_to(world))] = value
    return dict(sorted(result.items()))


def manifest_digest(files):
    return hashlib.sha256(json.dumps(files, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def directories(world):
    return sorted(str((Path(directory) / name).relative_to(world))
                  for directory, folders, _ in os.walk(world, followlinks=False) for name in folders)


def write_json(path, value):
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, prefix=path.name + ".", delete=False) as stream:
        temporary = Path(stream.name)
        json.dump(value, stream, ensure_ascii=False, indent=2)
        stream.write("\n")
    try:
        temporary.replace(path)
    finally:
        temporary.unlink(missing_ok=True)


def prepare(source, output):
    if source.is_symlink():
        raise ValueError("The route source cannot be a symbolic link")
    source = source.resolve()
    output = output.resolve()
    if output == source or output.is_relative_to(source):
        raise ValueError("Route reports must be outside the original world")
    if not (source / "level.dat").is_file() or not (source / "region").is_dir():
        raise ValueError("The route source needs level.dat and region")
    budget = require_storage_budget(ROOT)
    sizes = manifest(source, hashes=False)
    input_bytes = sum(item["bytes"] for item in sizes.values())
    temporary_free = shutil.disk_usage(tempfile.gettempdir()).free
    if input_bytes > temporary_free - MIN_FREE_BYTES:
        raise ValueError("Storage budget: the temporary copy must leave at least 30 GiB free")
    original = manifest(source)
    if {name: {"bytes": item["bytes"]} for name, item in original.items()} != sizes:
        raise ValueError("The source world changed during the storage budget check")
    original_directories = directories(source)
    output.mkdir(parents=True, exist_ok=True)
    destination = output / "world-copy.json"
    if destination.exists() or destination.is_symlink():
        raise ValueError("Use a new report directory for each route preparation")
    root = Path(tempfile.mkdtemp(prefix="structura-r512-")).resolve()
    if root.is_relative_to(source):
        root.rmdir()
        raise ValueError("The route source cannot contain the temporary world")
    nonce = str(uuid.uuid4())
    world = root / "world"
    record = {"schema": 1, "status": "copying", "pid": os.getpid(), "purpose": PURPOSE, "nonce": nonce,
              "source": str(source), "temporary_root": str(root), "world": str(world), "files": original, "directories": original_directories,
              "input_sha256": manifest_digest(original), "input_bytes": input_bytes,
              "resource_budget": dict(budget, temporary_free_bytes=temporary_free, copy_budget_bytes=input_bytes),
              "cache_condition": "source and copied files read for complete SHA-256 verification before the route"}
    try:
        owner = {"purpose": PURPOSE, "nonce": nonce, "source": str(source), "world": str(world)}
        write_json(root / MARKER, owner)
        with claim(record):
            write_json(destination, record)
            world.mkdir()
            for name in original_directories:
                (world / name).mkdir(parents=True, exist_ok=True)
            for name in original:
                old, new = source / name, world / name
                if old.is_symlink() or not stat.S_ISREG(old.lstat().st_mode):
                    raise ValueError("A source file changed while preparing the temporary world: " + name)
                new.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(old, new)
                if old.stat().st_ino == new.stat().st_ino and old.stat().st_dev == new.stat().st_dev:
                    raise ValueError("The temporary world must have independent files")
            copied = manifest(world)
            if copied != original or manifest(source) != original or directories(source) != original_directories:
                raise ValueError("The source or copied world changed during preparation")
            record["status"] = "prepared"
            write_json(destination, record)
            return destination, record
    except BaseException as error:
        record.update(status="failed", reason=str(error))
        try:
            write_json(destination, record)
        except OSError:
            pass
        try:
            shutil.rmtree(root)
        except FileNotFoundError:
            pass
        raise


def owned_world(record, cleaning=False):
    if record.get("schema") != 1 or record.get("purpose") != PURPOSE or record.get("status") not in (("copying", "prepared", "cleaning", "failed") if cleaning else ("prepared",)):
        raise ValueError("The route copy has no matching provenance")
    source = Path(record["source"]).resolve()
    root = Path(record["temporary_root"])
    world = Path(record["world"])
    if root.is_symlink() or world.is_symlink() or (root / MARKER).is_symlink():
        raise ValueError("The route copy cannot use symbolic links")
    root, world = root.resolve(), world.resolve()
    if root.parent != Path(tempfile.gettempdir()).resolve() or not root.name.startswith("structura-r512-"):
        raise ValueError("The route copy is outside its owned temporary directory")
    if world != root / "world" or source == world or source.is_relative_to(root) or root.is_relative_to(source):
        raise ValueError("The route must write only its independent temporary world")
    marker = json.loads((root / MARKER).read_text())
    expected = {"purpose": PURPOSE, "nonce": str(uuid.UUID(record["nonce"])), "source": str(source), "world": str(world)}
    if marker != expected:
        raise ValueError("The route temporary world belongs to another preparation")
    if manifest_digest(record["files"]) != record["input_sha256"]:
        raise ValueError("The route source manifest is inconsistent")
    return source, world


def verify(path):
    record = json.loads(path.read_text())
    if record.get("status") == "cleaned":
        source = Path(record["source"])
        if manifest(source) != record["files"] or directories(source) != record["directories"]:
            raise ValueError("The original world changed after the route")
        return dict(record["cleanup"], status="verified", source_unchanged=True)
    source, world = owned_world(record)
    if manifest(source) != record["files"] or directories(source) != record["directories"]:
        raise ValueError("The original world changed during the route")
    return {"status": "verified", "pid": os.getpid(), "source_unchanged": True,
            "input_sha256": record["input_sha256"], "world": str(world), "world_files": manifest(world)}


@contextmanager
def claim(record):
    _, world = owned_world(record, cleaning=True)
    descriptor = os.open(world.parent / ACTIVE, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        try:
            fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise ValueError("The route temporary world is in use; no files were removed") from error
        yield world
    finally:
        os.close(descriptor)


def cleanup(path, outcome="finished"):
    record = json.loads(path.read_text())
    root = Path(record["temporary_root"])
    if record.get("status") == "cleaned":
        if root.exists() or root.is_symlink():
            raise ValueError("The cleaned route path has been reused; no files were removed")
        return record["cleanup"]
    if record.get("status") == "cleaning" and not root.exists() and not root.is_symlink():
        record["status"] = "cleaned"
        write_json(path, record)
        return record["cleanup"]
    with claim(record) as world:
        source = Path(record["source"])
        source_error = None
        try:
            unchanged = manifest(source) == record["files"] and directories(source) == record["directories"]
        except (OSError, ValueError) as error:
            unchanged = False
            source_error = str(error)
        files = manifest(world) if world.exists() else {}
        result = {"status": "cleaned", "pid": os.getpid(), "outcome": outcome, "source_unchanged": unchanged,
                  "input_sha256": record["input_sha256"], "world_files_sha256": manifest_digest(files),
                  "world_files": len(files), "world_bytes": sum(item["bytes"] for item in files.values())}
        if source_error:
            result["source_verification_error"] = source_error
        record.update(status="cleaning", cleanup=result)
        write_json(path, record)
        shutil.rmtree(world.parent)
        record.update(status="cleaned", cleanup=result)
        write_json(path, record)
        return result


def main():
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="command", required=True)
    create = commands.add_parser("prepare")
    create.add_argument("--source", type=Path, required=True)
    create.add_argument("--output", type=Path, required=True)
    check = commands.add_parser("verify")
    check.add_argument("--manifest", type=Path, required=True)
    finish = commands.add_parser("cleanup")
    finish.add_argument("--manifest", type=Path, required=True)
    finish.add_argument("--outcome", choices=("passed", "failed", "cancelled", "finished"), default="finished")
    args = parser.parse_args()
    try:
        if args.command == "prepare":
            path, record = prepare(args.source, args.output)
            result = {"status": record["status"], "manifest": str(path), "world": record["world"],
                      "input_sha256": record["input_sha256"], "input_bytes": record["input_bytes"]}
        elif args.command == "verify":
            result = verify(args.manifest)
        else:
            result = cleanup(args.manifest, args.outcome)
        print(json.dumps(result, ensure_ascii=False))
        return 1 if result.get("source_unchanged") is False else 0
    except (OSError, ValueError, KeyError) as error:
        print(json.dumps({"status": "failed", "reason": str(error)}, ensure_ascii=False), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
