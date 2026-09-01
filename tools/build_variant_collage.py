#!/usr/bin/env python3
"""Combine every existing environment variant of one asset (surface, sky,
underwater, cave) -- projections + hero render each -- into one labeled PNG,
at full native resolution so it can be zoomed into. A variant missing on
disk is skipped, not blanked."""
import argparse
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

def variants_for(single_label):
    return [
        (single_label, ""),
        ("FLOATING", "_sky"),
        ("UNDERWATER", "_underwater"),
        ("UNDERGROUND", "_cave"),
    ]

GAP = 24
BG = (245, 245, 245)
LABEL_BG = (30, 30, 30)
LABEL_FG = (255, 255, 255)
LABEL_SCALE = 0.07


def load_font(size):
    for path in (
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
    ):
        if Path(path).exists():
            try:
                return ImageFont.truetype(path, size)
            except OSError:
                pass
    return ImageFont.load_default()


def scaled_to_height(path, height):
    img = Image.open(path).convert("RGB")
    if img.height == height:
        return img
    width = round(img.width * height / img.height)
    return img.resize((width, height), Image.LANCZOS)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("base", help="e.g. renders/.../[Otium]HalfTimberedHouse")
    parser.add_argument("output")
    parser.add_argument(
        "--single-label", default="TERRAIN",
        help="label for the suffix-less variant (e.g. WATER/GROUND/UNDERGROUND "
             "for a flush-family asset that only ever has this one variant)",
    )
    args = parser.parse_args()

    base = Path(args.base)
    rows = []
    for label, suffix in variants_for(args.single_label):
        proj = base.parent / f"{base.name}{suffix}_projections.png"
        hero = base.parent / f"{base.name}{suffix}_hero.png"
        if proj.exists():
            rows.append((label, proj, hero if hero.exists() else None))

    if not rows:
        raise SystemExit(f"no variant renders found for {base}")

    images = []
    width = 0
    label_height = 0
    for label, proj_path, hero_path in rows:
        proj_img = Image.open(proj_path).convert("RGB")
        row_height = proj_img.height
        hero_img = scaled_to_height(hero_path, row_height) if hero_path else None
        row_width = proj_img.width + (GAP + hero_img.width if hero_img else 0)
        width = max(width, row_width)
        label_height = max(label_height, round(row_height * LABEL_SCALE))
        images.append((label, proj_img, hero_img, row_height))

    font = load_font(round(label_height * 0.6))
    total_height = sum(h for *_, h in images) + len(images) * (label_height + GAP) + GAP
    canvas = Image.new("RGB", (width, total_height), BG)
    draw = ImageDraw.Draw(canvas)

    y = GAP
    for label, proj_img, hero_img, row_height in images:
        draw.rectangle([0, y, width, y + label_height], fill=LABEL_BG)
        bbox = draw.textbbox((0, 0), label, font=font)
        text_h = bbox[3] - bbox[1]
        draw.text(
            (GAP, y + (label_height - text_h) // 2 - bbox[1]),
            label, font=font, fill=LABEL_FG,
        )
        y += label_height
        canvas.paste(proj_img, (0, y))
        if hero_img:
            canvas.paste(hero_img, (proj_img.width + GAP, y))
        y += row_height + GAP

    canvas.save(args.output)
    print(f"{args.output} variants={[r[0] for r in rows]} size={canvas.size}")


if __name__ == "__main__":
    main()
