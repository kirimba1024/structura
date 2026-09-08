#!/usr/bin/env python3
"""Publish or render one authored Structure NBT without transforming it."""

import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import List, Optional

from PIL import Image


ROOT = Path(__file__).resolve().parent.parent
STRUCTURE_OUT = ROOT / "build/data/structura/structure"


def publish(src: Path, name: Optional[str]) -> Path:
    src = src.resolve()
    if not src.is_file():
        raise FileNotFoundError(src)
    output = STRUCTURE_OUT / f"{name or src.stem}.nbt"
    output.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(src, output)
    if output.read_bytes() != src.read_bytes():
        raise RuntimeError("published structure differs from its author source")
    print(output)
    return output


def render(src: Path, output: Path) -> Path:
    src = src.resolve()
    output = output.resolve()
    if not src.is_file():
        raise FileNotFoundError(src)
    output.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [sys.executable, "-m", "structura_render.usdz", str(src), str(output)],
        check=True,
        cwd=ROOT,
    )
    print(output)
    return output


def _run(module: str, *args: object) -> None:
    subprocess.run(
        [sys.executable, "-m", module, *[str(arg) for arg in args]],
        check=True,
        cwd=ROOT,
    )


def _capture(module: str, *args: object) -> str:
    result = subprocess.run(
        [sys.executable, "-m", module, *[str(arg) for arg in args]],
        check=True,
        cwd=ROOT,
        capture_output=True,
        text=True,
    )
    return result.stdout


def _render_collage(images: List[Path], output: Path) -> None:
    opened = [Image.open(path).convert("RGB") for path in images]
    width = max(image.width for image in opened)
    height = max(image.height for image in opened)
    gap = 16
    canvas = Image.new("RGB", (width * 2 + gap, height * 2 + gap), "white")
    for index, image in enumerate(opened):
        x = (index % 2) * (width + gap)
        y = (index // 2) * (height + gap)
        canvas.paste(image, (x, y))
    canvas.save(output)
    for image in opened:
        image.close()


def default_output_dir(src: Path) -> Path:
    src = src.resolve()
    canonical = (ROOT / "canonical").resolve()
    try:
        relative = src.relative_to(canonical)
    except ValueError:
        relative = Path(src.name)
    return ROOT / "renders" / relative.with_suffix("")


def generate(src: Path, output_dir: Optional[Path] = None) -> List[Path]:
    """Render one unchanged source into the complete review artifact set."""
    src = src.resolve()
    output_dir = (output_dir or default_output_dir(src)).resolve()
    if not src.is_file():
        raise FileNotFoundError(src)
    output_dir.mkdir(parents=True, exist_ok=True)
    artifacts = [
        output_dir / "structure.usdz",
        output_dir / "projections.png",
        output_dir / "renders.png",
        output_dir / "metrics.txt",
    ]
    _run("structura_render.usdz", src, artifacts[0])
    _run("structura_render.projections", src, artifacts[1])
    with tempfile.TemporaryDirectory(prefix="structura-renders-") as temporary:
        views = []
        for index, (azimuth, elevation) in enumerate(
            ((35, 28), (215, 28), (125, 38), (305, -28)), start=1,
        ):
            output = Path(temporary) / f"view-{index}.png"
            _run(
                "structura_render.hero", src, output,
                "--azimuth", azimuth, "--elevation", elevation,
            )
            views.append(output)
        _render_collage(views, artifacts[2])
    artifacts[3].write_text(_capture("structura_geo.analyze", src))
    print("\n".join(str(path) for path in artifacts))
    return artifacts


def generate_tree(source_root: Path, output_root: Path) -> None:
    source_root = source_root.resolve()
    for src in sorted(source_root.rglob("*.nbt")):
        relative = src.relative_to(source_root).with_suffix("")
        generate(src, output_root / relative)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)

    publish_parser = commands.add_parser("publish", help="copy original NBT unchanged")
    publish_parser.add_argument("src", type=Path)
    publish_parser.add_argument("--name")

    render_parser = commands.add_parser("render", help="render original NBT unchanged")
    render_parser.add_argument("src", type=Path)
    render_parser.add_argument("output", type=Path)

    generate_parser = commands.add_parser(
        "generate", help="create one USDZ, projections, and four original-only renders",
    )
    generate_parser.add_argument("src", type=Path)
    generate_parser.add_argument("output_dir", type=Path, nargs="?")

    tree_parser = commands.add_parser(
        "generate-tree", help="generate review folders for every NBT under a directory",
    )
    tree_parser.add_argument("source_root", type=Path)
    tree_parser.add_argument("--output-root", type=Path, default=ROOT / "renders")

    args = parser.parse_args()
    if args.command == "publish":
        publish(args.src, args.name)
    elif args.command == "render":
        render(args.src, args.output)
    elif args.command == "generate":
        generate(args.src, args.output_dir)
    else:
        generate_tree(args.source_root, args.output_root)


if __name__ == "__main__":
    main()
