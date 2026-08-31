#!/usr/bin/env python3
"""Render several terrain_pod parameter variants for one structure and
stack their projections (top + south) into one labeled collage, for picking
a shape by eye. Each --variant is a raw string of extra terrain_pod flags
appended after --base-args (argparse: the last repeated flag wins), so a
variant can override anything -- geoid noise, depth, width, rounding."""
import argparse
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

LABEL_HEIGHT = 34


def label_font():
    try:
        return ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 22)
    except OSError:
        return ImageFont.load_default()


def slug(text):
    return "".join(c if c.isalnum() else "_" for c in text).strip("_") or "variant"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("enveloped_nbt")
    parser.add_argument("envelope_masks")
    parser.add_argument("out_collage", type=Path)
    parser.add_argument(
        "--variant", action="append", required=True,
        help="extra terrain_pod flags for this variant, applied over "
             "--base-args, e.g. --variant '--geoid-amount 10 --geoid-cell 8' "
             "--variant '--max-depth 40' --variant '--bulge 7 --top-radius 4'",
    )
    parser.add_argument("--base-args", default="",
                         help="shared terrain_pod flags as one string")
    parser.add_argument("--work-dir", type=Path, default=Path("build/debug/pod_variants"))
    parser.add_argument("--title", default=None)
    args = parser.parse_args()

    args.work_dir.mkdir(parents=True, exist_ok=True)
    py = sys.executable
    font = label_font()
    rows = []
    for index, variant_args in enumerate(args.variant):
        tag = slug(variant_args)[:60]
        nbt = args.work_dir / f"variant_{index}_{tag}.nbt"
        masks = args.work_dir / f"variant_{index}_{tag}.npz"
        proj = args.work_dir / f"variant_{index}_{tag}_proj.png"
        cmd = (
            f"{py} -m structura_core.terrain_pod {args.enveloped_nbt} {nbt} "
            f"--envelope-masks {args.envelope_masks} --masks {masks} "
            f"{args.base_args} {variant_args}"
        )
        subprocess.run(cmd, shell=True, check=True, stdout=subprocess.DEVNULL)
        cmd = (
            f"{py} -m structura_render.projections {nbt} {proj} "
            f"--envelope-masks {args.envelope_masks} --pod-masks {masks}"
        )
        subprocess.run(cmd, shell=True, check=True, stdout=subprocess.DEVNULL)

        strip = Image.open(proj).convert("RGB")
        label = f"{index + 1}. {variant_args.strip() or '(base)'}"
        row = Image.new("RGB", (strip.width, LABEL_HEIGHT + strip.height), (255, 255, 255))
        ImageDraw.Draw(row).text((10, 6), label, fill=(20, 20, 20), font=font)
        row.paste(strip, (0, LABEL_HEIGHT))
        rows.append(row)

    width = max(row.width for row in rows)
    title = args.title or f"pod shape variants -- {Path(args.enveloped_nbt).stem}"
    title_height = 40
    collage = Image.new(
        "RGB", (width, title_height + sum(row.height for row in rows)), (255, 255, 255),
    )
    ImageDraw.Draw(collage).text((10, 8), title, fill=(0, 0, 0), font=font)
    y = title_height
    for row in rows:
        collage.paste(row, (0, y))
        y += row.height
    collage.save(args.out_collage)
    print(args.out_collage)


if __name__ == "__main__":
    main()
