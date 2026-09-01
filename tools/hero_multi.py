#!/usr/bin/env python3
"""Render 4 textured 3D hero shots and stack them into one labeled image --
3 big ones (two opposite sides + one low angle looking up) plus a compact
2x2 quad of small far-away rotations, for a fuller read of a structure's
shape than a single fixed angle."""
import argparse
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

BIG_SHOTS = (
    ("--azimuth 35 --elevation 35 --zoom 1.0", "side A"),
    ("--azimuth 215 --elevation 35 --zoom 1.0", "side B"),
    ("--azimuth 125 --elevation -25 --zoom 0.8", "low angle"),
)
QUAD_SHOTS = (
    ("--azimuth 45 --elevation 35 --zoom 0.55", "N"),
    ("--azimuth 135 --elevation 35 --zoom 0.55", "E"),
    ("--azimuth 225 --elevation 35 --zoom 0.55", "S"),
    ("--azimuth 315 --elevation 35 --zoom 0.55", "W"),
)
LABEL_HEIGHT = 30


def label_font(size=20):
    try:
        return ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", size)
    except OSError:
        return ImageFont.load_default()


def render_shot(py, src, out_png, shot_args, window, allow_skip):
    cmd = [py, "-m", "structura_render.hero", str(src), str(out_png),
           "--window", str(window), *shot_args.split()]
    if allow_skip:
        cmd.append("--allow-skip")
    subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL)
    return Image.open(out_png).convert("RGB") if out_png.exists() else None


def build_quad(images, cell_height):
    font = label_font(14)
    cells = []
    for image, name in images:
        width = round(image.width * cell_height / image.height)
        cell = image.resize((width, cell_height), Image.LANCZOS)
        cells.append((cell, name))
    col_width = max(cell.width for cell, _ in cells)
    quad = Image.new("RGB", (col_width * 2, cell_height * 2), (255, 255, 255))
    draw = ImageDraw.Draw(quad)
    for i, (cell, name) in enumerate(cells):
        x, y = (i % 2) * col_width, (i // 2) * cell_height
        quad.paste(cell, (x, y))
        draw.text((x + 4, y + 4), name, fill=(20, 20, 20), font=font)
    return quad


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("src")
    parser.add_argument("output", type=Path)
    parser.add_argument("--window", type=int, default=900)
    parser.add_argument("--work-dir", type=Path, default=None)
    parser.add_argument("--allow-skip", action="store_true")
    args = parser.parse_args()

    work_dir = args.work_dir or args.output.parent / "_hero_shots"
    work_dir.mkdir(parents=True, exist_ok=True)
    py = sys.executable

    panels = []
    for shot_args, name in BIG_SHOTS:
        out_png = work_dir / f"{args.output.stem}_{name.replace(' ', '_')}.png"
        image = render_shot(py, args.src, out_png, shot_args, args.window, args.allow_skip)
        if image is not None:
            panels.append((image, name))

    quad_shots = []
    for shot_args, name in QUAD_SHOTS:
        out_png = work_dir / f"{args.output.stem}_quad_{name}.png"
        image = render_shot(py, args.src, out_png, shot_args, args.window // 2, args.allow_skip)
        if image is not None:
            quad_shots.append((image, name))
    if quad_shots:
        panels.append((build_quad(quad_shots, args.window // 2), "orbit"))

    if not panels:
        print(f"{args.output}: skipped (no plotting backend)")
        return

    font = label_font()
    width = sum(image.width for image, _ in panels) + 10 * (len(panels) - 1)
    height = LABEL_HEIGHT + max(image.height for image, _ in panels)
    canvas = Image.new("RGB", (width, height), (255, 255, 255))
    draw = ImageDraw.Draw(canvas)
    x = 0
    for image, name in panels:
        draw.text((x + 6, 4), name, fill=(20, 20, 20), font=font)
        canvas.paste(image, (x, LABEL_HEIGHT))
        x += image.width + 10

    args.output.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(args.output)
    print(args.output)


if __name__ == "__main__":
    main()
