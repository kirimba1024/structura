#!/usr/bin/env python3
"""Render 3 textured 3D hero shots (two opposite sides + one further away)
and stack them into one labeled image -- more informative for judging a
structure's shape than a single fixed angle."""
import argparse
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

SHOTS = (
    ("--azimuth 35 --elevation 35 --zoom 1.0", "side A"),
    ("--azimuth 215 --elevation 35 --zoom 1.0", "side B"),
    ("--azimuth 125 --elevation 45 --zoom 0.55", "far"),
)
LABEL_HEIGHT = 30


def label_font():
    try:
        return ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 20)
    except OSError:
        return ImageFont.load_default()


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

    images = []
    for shot_args, name in SHOTS:
        shot_png = work_dir / f"{args.output.stem}_{name.replace(' ', '_')}.png"
        cmd = (
            f"{py} -m structura_render.hero {args.src} {shot_png} "
            f"--window {args.window} {shot_args}"
        )
        if args.allow_skip:
            cmd += " --allow-skip"
        subprocess.run(cmd, shell=True, check=True, stdout=subprocess.DEVNULL)
        if shot_png.exists():
            images.append((Image.open(shot_png).convert("RGB"), name))

    if not images:
        print(f"{args.output}: skipped (no plotting backend)")
        return

    font = label_font()
    width = sum(image.width for image, _ in images) + 10 * (len(images) - 1)
    height = LABEL_HEIGHT + max(image.height for image, _ in images)
    canvas = Image.new("RGB", (width, height), (255, 255, 255))
    draw = ImageDraw.Draw(canvas)
    x = 0
    for image, name in images:
        draw.text((x + 6, 4), name, fill=(20, 20, 20), font=font)
        canvas.paste(image, (x, LABEL_HEIGHT))
        x += image.width + 10

    args.output.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(args.output)
    print(args.output)


if __name__ == "__main__":
    main()
