import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import sys
import tempfile
import uuid


PURPOSE = "Structura R512 route temporary world"
MARKER = "r512-owner.json"


def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            value.update(block)
    return value.hexdigest()


def manifest(world):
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
            result[str(path.relative_to(world))] = {"bytes": path.stat().st_size, "sha256": digest(path)}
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
    original = manifest(source)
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
              "input_sha256": manifest_digest(original), "input_bytes": sum(item["bytes"] for item in original.values()),
              "cache_condition": "source and copied files read for complete SHA-256 verification before the route"}
    try:
        owner = {"purpose": PURPOSE, "nonce": nonce, "source": str(source), "world": str(world)}
        write_json(root / MARKER, owner)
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
        shutil.rmtree(root)
        raise


def owned_world(record):
    if record.get("schema") != 1 or record.get("purpose") != PURPOSE or record.get("status") != "prepared":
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
    source, world = owned_world(record)
    if manifest(source) != record["files"] or directories(source) != record["directories"]:
        raise ValueError("The original world changed during the route")
    return {"status": "verified", "pid": os.getpid(), "source_unchanged": True,
            "input_sha256": record["input_sha256"], "world": str(world), "world_files": manifest(world)}


def main():
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="command", required=True)
    create = commands.add_parser("prepare")
    create.add_argument("--source", type=Path, required=True)
    create.add_argument("--output", type=Path, required=True)
    check = commands.add_parser("verify")
    check.add_argument("--manifest", type=Path, required=True)
    args = parser.parse_args()
    try:
        if args.command == "prepare":
            path, record = prepare(args.source, args.output)
            result = {"status": record["status"], "manifest": str(path), "world": record["world"],
                      "input_sha256": record["input_sha256"], "input_bytes": record["input_bytes"]}
        else:
            result = verify(args.manifest)
        print(json.dumps(result, ensure_ascii=False))
        return 0
    except (OSError, ValueError, KeyError) as error:
        print(json.dumps({"status": "failed", "reason": str(error)}, ensure_ascii=False), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
