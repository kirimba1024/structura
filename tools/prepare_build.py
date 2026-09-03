#!/usr/bin/env python3
"""Create reproducible shared datapack inputs before asset-specific builds."""

import argparse
import json
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from tools.datapack.loot_tables import build as build_loot_table  # noqa: E402
from structura_core.version import PACK_FORMAT  # noqa: E402


def prepare(build_root: Path, clean=False):
    build_root = build_root.resolve()
    expected = (ROOT / "build").resolve()
    if clean:
        if build_root != expected:
            raise ValueError(f"refusing to clean unexpected path: {build_root}")
        if build_root.exists():
            shutil.rmtree(build_root)

    data_root = build_root / "data"
    for path in (build_root / "debug", build_root / "renders", data_root / "structura/structure"):
        path.mkdir(parents=True, exist_ok=True)

    metadata = {
        "pack": {
            "pack_format": PACK_FORMAT,
            "description": "Structura generated datapack",
        },
    }
    (build_root / "pack.mcmeta").write_text(json.dumps(metadata, indent=2) + "\n")
    build_loot_table("minecraft:chests/simple_dungeon", data_root / "structura")
    return build_root


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--build-root", type=Path, default=ROOT / "build")
    parser.add_argument("--clean", action="store_true")
    args = parser.parse_args()
    print(prepare(args.build_root, args.clean))


if __name__ == "__main__":
    main()
