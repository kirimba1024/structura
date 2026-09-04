#!/usr/bin/env python3
"""Render envelope.py's per-column terrain_height_field (the ground guess
--terrain-drape shapes the pod against) as two PNGs, same AI-and-human
observability pair as render_projections.py is for the structure itself:

1. <out>_terrain_height_map.png -- a standalone hillshaded topographic map
   of the guessed height field, with contour lines, the structure's own
   footprint outline, and hatching over any column with no GROUND_MARKERS
   nearby (interpolated, not measured).
2. <out>_terrain_height_overlay.png -- the same contours laid directly over
   a top-down render of the structure's own blocks, to eyeball whether the
   guess actually follows the authored building's real footprint/terracing
   or cuts across it.

Companion to terrain_morphology.py's ASCII report -- same underlying
signal, as an image instead of a paragraph of numbers."""
import argparse
import os
import sys
from pathlib import Path

os.environ.setdefault("MPLCONFIGDIR", "/tmp/structura-matplotlib")
os.environ.setdefault("XDG_CACHE_HOME", "/tmp/structura-cache")

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent / "datapack"))
from envelope import GROUND_MARKERS, _topmost_per_column, detect_base_y, terrain_height_field

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.colors import LightSource, Normalize

from structura_core import AIR_NAMES, Structure
from structura_render.projections import block_color, frontmost

CMAP = "gist_earth"


def known_mask(shape, by_column):
    known = np.zeros(shape, dtype=bool)
    for x, z in by_column:
        known[x, z] = True
    return known


def field_stats(field, known, base_y):
    dx = np.abs(np.diff(field, axis=0))
    dz = np.abs(np.diff(field, axis=1))
    roughness = 0.5 * (float(dx.mean()) + float(dz.mean()))
    coverage = 100.0 * known.sum() / known.size
    return (
        f"base_y={base_y}  spread={field.min() - base_y:+.1f}/{field.max() - base_y:+.1f}  "
        f"roughness={roughness:.2f}/col  coverage={coverage:.0f}%"
    )


def is_flat(field):
    """Perfectly level ground -- common across the archive, and matplotlib
    refuses a contour set whose levels are all the same value, so the
    isolines are simply left off rather than crashing the run."""
    return float(field.max()) - float(field.min()) < 1e-6


def draw_contours(ax, field, known, footprint, levels, colors, cmap=None, linewidths=1.0):
    x = np.arange(field.shape[0])
    z = np.arange(field.shape[1])
    kwargs = {"cmap": cmap} if cmap else {"colors": colors}
    if not is_flat(field):
        contours = ax.contour(
            z, x, field, levels=levels, linewidths=linewidths, alpha=0.8, **kwargs,
        )
        ax.clabel(contours, inline=True, fontsize=6, fmt="%d")
    ax.contour(z, x, footprint.astype(float), levels=[0.5], colors="#e23fd6", linewidths=1.8)
    if np.any(~known):
        ax.contourf(
            z, x, (~known).astype(float), levels=[0.5, 1.5], colors="none", hatches=["////"],
        )
    ax.set_xlabel("Z")
    ax.set_ylabel("X")
    ax.set_xlim(-0.5, field.shape[1] - 0.5)
    ax.set_ylim(field.shape[0] - 0.5, -0.5)


def figure_for(field):
    width = max(9.5, field.shape[1] / 8 + 2.2)
    height = max(5.0, field.shape[0] / 8) + 1.1
    fig, ax = plt.subplots(figsize=(width, height), dpi=150)
    fig.subplots_adjust(top=1 - 1.1 / height)
    return fig, ax


def title_block(fig, main, stats):
    fig.suptitle(main, fontsize=11, y=0.995)
    fig.text(0.5, 1 - 0.62 / fig.get_figheight(), stats, fontsize=8, ha="center", color="#444")


def render_map(field, known, footprint, base_y, output, title):
    cmap = plt.get_cmap(CMAP)
    shaded = LightSource(azdeg=315, altdeg=45).shade(
        field, cmap=cmap, vert_exag=1.5, blend_mode="soft",
    )
    fig, ax = figure_for(field)
    ax.imshow(
        shaded, origin="upper",
        extent=(-0.5, field.shape[1] - 0.5, field.shape[0] - 0.5, -0.5),
    )
    levels = np.linspace(float(field.min()), float(field.max()), 12)
    draw_contours(ax, field, known, footprint, levels, colors="black", linewidths=0.6)
    mappable = plt.cm.ScalarMappable(cmap=cmap, norm=Normalize(field.min(), field.max()))
    fig.colorbar(mappable, ax=ax, shrink=0.8, label="predicted ground Y")
    title_block(fig, f"{title} -- predicted terrain height field", field_stats(field, known, base_y))
    fig.savefig(output)
    plt.close(fig)


def render_overlay(structure, field, known, footprint, base_y, output, title):
    solid_index = np.full(structure.size, -1, dtype=np.int32)
    for pos, index in structure.present.items():
        if structure.palette[index] not in AIR_NAMES:
            solid_index[pos] = index
    visible = frontmost(solid_index, 1, True)
    canvas = np.full((*visible.shape, 3), 246.0)
    for index in np.unique(visible[visible >= 0]):
        canvas[visible == index] = block_color(structure.palette[int(index)], "family")

    fig, ax = figure_for(field)
    ax.imshow(
        canvas / 255.0, origin="upper",
        extent=(-0.5, field.shape[1] - 0.5, field.shape[0] - 0.5, -0.5),
    )
    draw_contours(ax, field, known, footprint, 12, colors=None, cmap=CMAP, linewidths=1.2)
    mappable = plt.cm.ScalarMappable(cmap=CMAP, norm=Normalize(field.min(), field.max()))
    fig.colorbar(mappable, ax=ax, shrink=0.8, label="predicted ground Y")
    title_block(
        fig, f"{title} -- predicted ground contours over the authored structure (top-down)",
        field_stats(field, known, base_y),
    )
    fig.savefig(output)
    plt.close(fig)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("src", help="canonical Structure NBT path")
    ap.add_argument("--out-dir", default="build/renders")
    ap.add_argument("--name", help="defaults to the source file's own stem")
    ap.add_argument(
        "--allow-skip", action="store_true",
        help="return successfully without a PNG when the structure has no "
             "GROUND_MARKERS at all -- there is no per-column height field to "
             "draw for an all-stone or interior-only capture, and a batch "
             "over the whole archive shouldn't fail on one (same convention "
             "as hero.py's own --allow-skip)",
    )
    args = ap.parse_args()

    structure = Structure(args.src)
    solid = np.zeros(structure.size, dtype=bool)
    for pos, index in structure.present.items():
        if structure.palette[index] not in AIR_NAMES:
            solid[pos] = True
    if not solid.any():
        raise SystemExit("structure has no solid blocks")

    base_y = detect_base_y(structure, solid, 0)
    field = terrain_height_field(structure, (solid.shape[0], solid.shape[2]), 0)
    if field is None:
        message = "no GROUND_MARKERS at all -- no per-column height field to render"
        if not args.allow_skip:
            raise SystemExit(message)
        print(f"skipped: {message}")
        return

    by_column = _topmost_per_column(structure, lambda name: name in GROUND_MARKERS)
    known = known_mask(field.shape, by_column)
    footprint = solid.any(axis=1)

    name = args.name or Path(args.src).stem
    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    map_out = out_dir / f"{name}_terrain_height_map.png"
    overlay_out = out_dir / f"{name}_terrain_height_overlay.png"

    render_map(field, known, footprint, base_y, map_out, name)
    render_overlay(structure, field, known, footprint, base_y, overlay_out, name)
    print(map_out)
    print(overlay_out)


if __name__ == "__main__":
    main()
