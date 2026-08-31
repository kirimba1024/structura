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
HERO_SHOTS = (
    ("--azimuth 35 --elevation 35 --zoom 1.0", "side A"),
    ("--azimuth 215 --elevation 35 --zoom 1.0", "side B"),
    ("--azimuth 125 --elevation 45 --zoom 0.55", "far"),
)
HERO_WINDOW = 500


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
    parser.add_argument("--no-hero", action="store_true",
                         help="skip the 3 textured 3D shots per variant (flat projections only)")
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

        hero_images = []
        if not args.no_hero:
            for shot_index, (shot_args, shot_name) in enumerate(HERO_SHOTS):
                hero_png = args.work_dir / f"variant_{index}_{tag}_hero_{shot_index}.png"
                cmd = (
                    f"{py} -m structura_render.hero {nbt} {hero_png} "
                    f"--window {HERO_WINDOW} {shot_args} --allow-skip"
                )
                subprocess.run(cmd, shell=True, check=True, stdout=subprocess.DEVNULL)
                if hero_png.exists():
                    hero_images.append((Image.open(hero_png).convert("RGB"), shot_name))

        hero_strip_height = 0
        if hero_images:
            hero_strip_height = LABEL_HEIGHT + max(image.height for image, _ in hero_images)

        label = f"{index + 1}. {variant_args.strip() or '(base)'}"
        hero_width = sum(image.width for image, _ in hero_images) + 10 * max(0, len(hero_images) - 1)
        row_width = max(strip.width, hero_width)
        row = Image.new(
            "RGB", (row_width, LABEL_HEIGHT + strip.height + hero_strip_height), (255, 255, 255),
        )
        ImageDraw.Draw(row).text((10, 6), label, fill=(20, 20, 20), font=font)
        row.paste(strip, (0, LABEL_HEIGHT))
        x = 0
        y = LABEL_HEIGHT + strip.height
        draw = ImageDraw.Draw(row)
        for image, shot_name in hero_images:
            draw.text((x + 6, y + 6), shot_name, fill=(20, 20, 20), font=font)
            row.paste(image, (x, y + LABEL_HEIGHT))
            x += image.width + 10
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
