import argparse
from contextlib import ExitStack
from pathlib import Path
import gzip
import json
import os
import shutil
import stat
import subprocess
import zipfile

from repository_policy import is_private_path


ROOT = Path(__file__).resolve().parents[1]
ARCHIVE = "Structura-macOS-arm64.zip"
SYMBOLS = "Structura-symbols.zip"


def check_distribution(archive):
    private = (b"/Users/", b"/var/folders/", os.fsencode(ROOT), os.fsencode(Path.home()) + b"/")
    with zipfile.ZipFile(archive) as package:
        names = package.namelist()
        if len(set(names)) != len(names) or "Structura.app/Contents/MacOS/Structura" not in names:
            raise ValueError("Invalid application archive")
        for entry in package.infolist():
            name = entry.filename
            parts = name.removesuffix("/").split("/")
            forbidden = any(
                part in {"", "..", "."} or part.lower() in {".ds_store", ".git", ".env"}
                or part.lower().endswith((".dsym", ".xctest", ".pem", ".key"))
                for part in parts
            )
            if (not name.startswith("Structura.app/") or "\\" in name or stat.S_ISLNK(entry.external_attr >> 16)
                    or forbidden or is_private_path(name) or any(value in os.fsencode(name) for value in private)):
                raise ValueError("Unexpected entry in application archive")
            with package.open(entry) as stream:
                if stream.peek(2).startswith(b"\x1f\x8b"):
                    with gzip.GzipFile(fileobj=stream) as decoded:
                        check_paths(decoded, private)
                else:
                    check_paths(stream, private)


def check_paths(stream, private):
    overlap = max(map(len, private)) - 1
    tail = b""
    for chunk in iter(lambda: stream.read(1 << 20), b""):
        data = tail + chunk
        if any(value in data for value in private):
            raise ValueError("Local path in application archive")
        tail = data[-overlap:]


def package(run_dir):
    run = json.loads((run_dir / "run.json").read_text())
    products = ROOT / "build/dev/derived/release/Build/Products/Release"
    output = run_dir / "package"
    output.mkdir()
    app = output / "Structura.app"
    if not (products / app.name).is_dir() or not (products / "Structura.app.dSYM").is_dir():
        raise FileNotFoundError("Build the Release application and symbols before packaging")
    subprocess.run(["ditto", "--norsrc", "--noextattr", str(products / app.name), str(app)], check=True)
    subprocess.run(["xcrun", "strip", "-S", str(app / "Contents/MacOS/Structura")], check=True)
    resources = app / "Contents/Resources"
    resources.mkdir(parents=True, exist_ok=True)
    provenance = resources / "BuildInfo.json"
    source = {
        "git_head": run["head"],
        "source_sha256": run["source_sha256"],
        "working_tree_dirty": bool(run["git_status"]),
    }
    provenance.write_text(json.dumps({"format": 1, **source,
        "xcode": subprocess.check_output(["xcodebuild", "-version"], text=True).strip()}, indent=2) + "\n")
    provenance.chmod(0o644)
    subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(app)], check=True)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    symbols = output / "symbols"
    symbols.mkdir()
    dsym = symbols / "Structura.app.dSYM"
    subprocess.run(["ditto", str(products / dsym.name), str(dsym)], check=True)
    identifiers = []
    with (symbols / "build-uuid.txt").open("w") as log:
        for path in [app / "Contents/MacOS/Structura", dsym]:
            output_text = subprocess.check_output(["dwarfdump", "--uuid", str(path)], text=True)
            log.write(output_text)
            identifiers.append({line.split()[1] for line in output_text.splitlines() if line.startswith("UUID: ")})
    if not identifiers[0] or identifiers[0] != identifiers[1]:
        raise ValueError("Debug symbols do not match the application")
    subprocess.run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(symbols),
                    str(output / SYMBOLS)], check=True)
    archive = output / ARCHIVE
    subprocess.run(["ditto", "-c", "-k", "--norsrc", "--noextattr", "--keepParent", str(app), str(archive)], check=True)
    check_distribution(archive)


def finish_package(root, run_dir, run):
    stage = run_dir / "package"
    previous = run_dir / "previous"
    try:
        if run["status"] != "passed" or not run["sources_unchanged"]:
            return
        if subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, text=True).strip() != run["head"]:
            raise ValueError("Git HEAD changed during packaging. The previous package was kept.")
        output = root / "build/package"
        if output.is_symlink():
            raise ValueError("Cannot publish into a symbolic package directory")
        output.mkdir(exist_ok=True)
        previous.mkdir()
        with ExitStack() as rollback:
            for name in ("Structura.app", "symbols", SYMBOLS):
                target = output / name
                if target.exists() or target.is_symlink():
                    backup = target.replace(previous / name)
                    rollback.callback(backup.replace, target)
                (stage / name).replace(target)
                rollback.callback(target.replace, stage / name)
            (stage / ARCHIVE).replace(output / ARCHIVE)
            rollback.pop_all()
        shutil.rmtree(previous)
    finally:
        if stage.exists():
            shutil.rmtree(stage)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Stage the release application for ./dev package")
    parser.add_argument("run_dir", type=Path)
    package(parser.parse_args().run_dir)
