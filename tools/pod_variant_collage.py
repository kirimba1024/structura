#!/usr/bin/env python3
"""Render several terrain_pod geoid parameter variants for one structure and
collage their TOP projections side by side, for picking a shape by eye."""
import argparse
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw

TOP_CROP = (0, 0, 900, 730)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("enveloped_nbt")
    parser.add_argument("envelope_masks")
    parser.add_argument("out_collage", type=Path)
    parser.add_argument("--variant", action="append", required=True,
                         help="amount:cell, repeatable, e.g. --variant 6:6 --variant 10:8")
    parser.add_argument("--base-args", default="",
                         help="shared terrain_pod flags as one string, e.g. "
                              "'--top-radius 2 --bulge 4 --max-depth 20'")
    parser.add_argument("--work-dir", type=Path, default=Path("build/debug/pod_variants"))
    parser.add_argument("--columns", type=int, default=3)
    args = parser.parse_args()

    args.work_dir.mkdir(parents=True, exist_ok=True)
    py = sys.executable
    tiles = []
    for spec in args.variant:
        amount, _, cell = spec.partition(":")
        cell = cell or "14"
        nbt = args.work_dir / f"variant_{amount}_{cell}.nbt"
        masks = args.work_dir / f"variant_{amount}_{cell}.npz"
        proj = args.work_dir / f"variant_{amount}_{cell}_proj.png"
        cmd = (
            f"{py} -m structura_core.terrain_pod {args.enveloped_nbt} {nbt} "
            f"--envelope-masks {args.envelope_masks} --masks {masks} "
            f"{args.base_args} --geoid-amount {amount} --geoid-cell {cell}"
        )
        subprocess.run(cmd, shell=True, check=True, stdout=subprocess.DEVNULL)
        cmd = (
            f"{py} -m structura_render.projections {nbt} {proj} "
            f"--envelope-masks {args.envelope_masks} --pod-masks {masks}"
        )
        subprocess.run(cmd, shell=True, check=True, stdout=subprocess.DEVNULL)

        tile = Image.open(proj).crop(TOP_CROP)
        d = ImageDraw.Draw(tile)
        label = f"amount={amount} cell={cell}"
        d.rectangle([0, 0, 10 + 11 * len(label), 30], fill=(255, 255, 0))
        d.text((5, 5), label, fill=(0, 0, 0))
        tiles.append(tile)

    w, h = tiles[0].size
    rows = (len(tiles) + args.columns - 1) // args.columns
    grid = Image.new("RGB", (w * args.columns, h * rows), (255, 255, 255))
    for i, t in enumerate(tiles):
        grid.paste(t, ((i % args.columns) * w, (i // args.columns) * h))
    grid.save(args.out_collage)
    print(args.out_collage)


if __name__ == "__main__":
    main()
