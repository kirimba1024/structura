#!/usr/bin/env python3
"""Render one perspective/isometric 'hero shot' PNG of a Structure NBT,
as a companion to render_projections.py's flat orthographic views."""
import argparse

import numpy as np
import pyvista as pv

from render_projections import block_color, family
from structlib import AIR_NAMES, Structure

GLASS_ALPHA = 90


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("src")
    parser.add_argument("output")
    parser.add_argument("--color-mode", choices=("family", "block"), default="family")
    parser.add_argument("--window", type=int, default=1600)
    parser.add_argument("--azimuth", type=float, default=35.0)
    parser.add_argument("--elevation", type=float, default=35.0)
    parser.add_argument("--zoom", type=float, default=1.0)
    args = parser.parse_args()

    src = Structure(args.src)
    sx, sy, sz = src.size

    solid = np.zeros((sx, sy, sz), dtype=bool)
    colors = np.zeros((sx, sy, sz, 4), dtype=np.uint8)
    for pos, index in src.present.items():
        name = src.palette[index]
        if name in AIR_NAMES:
            continue
        solid[pos] = True
        alpha = GLASS_ALPHA if family(name) == "glass" else 255
        colors[pos] = (*block_color(name, args.color_mode), alpha)

    grid = pv.ImageData(dimensions=(sx + 1, sy + 1, sz + 1))
    grid.cell_data["solid"] = solid.ravel(order="F")
    grid.cell_data["color"] = colors.reshape(-1, 4, order="F")
    voxels = grid.threshold(0.5, scalars="solid")

    plotter = pv.Plotter(off_screen=True, window_size=(args.window, args.window))
    plotter.set_background("white")
    plotter.enable_depth_peeling(number_of_peels=12, occlusion_ratio=0.0)
    plotter.add_mesh(voxels, scalars="color", rgba=True, show_edges=False)

    center = np.array([sx, sy, sz]) / 2
    radius = float(np.linalg.norm([sx, sy, sz])) * 1.1
    azimuth = np.radians(args.azimuth)
    elevation = np.radians(args.elevation)
    offset = radius * np.array([
        np.cos(elevation) * np.sin(azimuth),
        np.sin(elevation),
        np.cos(elevation) * np.cos(azimuth),
    ])
    plotter.camera.up = (0, 1, 0)
    plotter.camera.focal_point = tuple(center)
    plotter.camera.position = tuple(center + offset)
    plotter.camera.zoom(args.zoom)
    plotter.screenshot(args.output)
    print(f"{args.output} size={src.size} solid={int(solid.sum())}")


if __name__ == "__main__":
    main()
