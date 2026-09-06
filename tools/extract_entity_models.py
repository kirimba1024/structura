#!/usr/bin/env python3
import argparse
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "libs/structura-render/src"))

from structura_render.entity_models import CATALOG_PATH, REQUIRED_LAYERS  # noqa: E402


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("client_jar", type=Path)
    parser.add_argument("version_json", type=Path)
    parser.add_argument("--libraries", type=Path, required=True)
    parser.add_argument("--extra-classpath", type=Path, action="append", default=[])
    parser.add_argument("--output", type=Path, default=CATALOG_PATH)
    args = parser.parse_args()

    metadata = json.loads(args.version_json.read_text())
    libraries = [
        args.libraries / entry["downloads"]["artifact"]["path"]
        for entry in metadata["libraries"]
        if "artifact" in entry.get("downloads", {})
    ]
    libraries = [path for path in libraries if path.is_file()]
    for directory in args.extra_classpath:
        libraries.extend(sorted(directory.glob("*.jar")))

    source = ROOT / "tools/java/ExtractEntityModel.java"
    with tempfile.TemporaryDirectory(prefix="structura-model-extractor-") as raw:
        classes = Path(raw)
        subprocess.run(["javac", "-d", classes, source], check=True)
        classpath = ":".join(map(str, (classes, args.client_jar, *libraries)))
        result = subprocess.run(
            ["java", "-cp", classpath, "ExtractEntityModel", "--layers",
             *sorted(REQUIRED_LAYERS)],
            check=True, capture_output=True, text=True,
        )

    catalog = json.loads(result.stdout)
    missing = REQUIRED_LAYERS - catalog["layers"].keys()
    if missing:
        raise RuntimeError(f"extractor omitted model layers: {sorted(missing)}")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(catalog, separators=(",", ":")) + "\n")
    print(f"{args.output}: {len(catalog['layers'])} layers")


if __name__ == "__main__":
    main()
