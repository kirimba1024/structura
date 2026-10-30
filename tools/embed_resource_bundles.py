import argparse
import os
from pathlib import Path
import shutil
import stat
import time

from package_targets import read_targets


def resource_bundles(root):
    return {"Structura_" + target["name"] + ".bundle" for target in read_targets(root).values()
            if not target["test"] and target["has_resources"]}


def entries(root):
    result = {}
    for path in root.rglob("*"):
        if path.is_symlink():
            raise ValueError("Resource bundles must not contain symlinks: " + str(path))
        if not path.is_dir() and not path.is_file():
            raise ValueError("Unsupported resource bundle entry: " + str(path))
        result[path.relative_to(root)] = path
    return result


def synchronize(products, resources, names):
    products = products.resolve()
    resources = resources.absolute()
    if resources.name != "Resources" or resources.parent.name != "Contents" or resources.parent.parent.suffix not in {".app", ".xctest"}:
        raise ValueError("Resource output must belong to an application or test bundle")
    for parent in [resources, resources.parent, resources.parent.parent]:
        if parent.is_symlink():
            raise ValueError("Resource output must not traverse symlinks: " + str(parent))
    resources = resources.resolve()
    sources = {}
    for name in sorted(names):
        if Path(name).name != name or not name.startswith("Structura_") or not name.endswith(".bundle"):
            raise ValueError("Invalid package resource bundle name")
        source, destination = products / name, resources / name
        if not source.is_dir() or source.is_symlink():
            raise ValueError("Missing package resource bundle: " + str(source))
        if source == destination or source in destination.parents or destination in source.parents:
            raise ValueError("Resource source and destination must be separate")
        sources[name] = entries(source)
    destinations = {}
    for destination in resources.glob("Structura_*.bundle"):
        if destination.is_symlink() or not destination.is_dir():
            raise ValueError("Invalid embedded resource bundle: " + str(destination))
        destinations[destination.name] = entries(destination)
    updated = removed = 0
    resources.mkdir(parents=True, exist_ok=True)
    for name, old in destinations.items():
        destination = resources / name
        if name not in sources:
            shutil.rmtree(destination)
            removed += len(old)
            continue
        expected = sources[name]
        for relative, path in sorted(old.items(), key=lambda item: len(item[0].parts), reverse=True):
            desired = expected.get(relative)
            if desired is None or desired.is_dir() != path.is_dir():
                if path.is_dir():
                    path.rmdir()
                else:
                    path.unlink()
                    removed += 1
    for name, source in sources.items():
        destination = resources / name
        destination.mkdir(parents=True, exist_ok=True)
        for relative, path in sorted(source.items(), key=lambda item: len(item[0].parts)):
            output = destination / relative
            if path.is_dir():
                output.mkdir(exist_ok=True)
                continue
            source_stat = path.stat()
            output_stat = output.stat() if output.exists() else None
            if output_stat is not None and (source_stat.st_size, source_stat.st_mtime_ns, stat.S_IMODE(source_stat.st_mode)) == (output_stat.st_size, output_stat.st_mtime_ns, stat.S_IMODE(output_stat.st_mode)):
                continue
            temporary = output.with_name("." + output.name + ".structura-resource-sync")
            try:
                shutil.copy2(path, temporary)
                os.replace(temporary, output)
            finally:
                temporary.unlink(missing_ok=True)
            updated += 1
    return updated, removed


def main():
    parser = argparse.ArgumentParser(description="Synchronize Swift package resource bundles into an application or test bundle.")
    parser.add_argument("--products", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--stamp", type=Path, required=True)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    names = resource_bundles(root)
    updated, removed = synchronize(args.products, args.resources, names)
    args.stamp.parent.mkdir(parents=True, exist_ok=True)
    value = "\n".join(sorted(names)) + "\n"
    previous = args.stamp.read_text().splitlines()[:-1] if args.stamp.exists() else []
    if updated or removed or previous != sorted(names):
        args.stamp.write_text(value + str(time.time_ns()) + "\n")
    print(f"Package resources: {len(names)} bundles, {updated} updated, {removed} removed")


if __name__ == "__main__":
    main()
