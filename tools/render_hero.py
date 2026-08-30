#!/usr/bin/env python3
"""Render one perspective/isometric 'hero shot' PNG of a Structure NBT,
as a companion to render_projections.py's flat orthographic views."""
import argparse

import numpy as np
import pyvista as pv

from mc_textures import TextureBank
from render_projections import block_color, family
from structlib import AIR_NAMES, Structure

GLASS_ALPHA = 90

CUBE_CORNERS = np.array([
    [0, 0, 0], [1, 0, 0], [1, 0, 1], [0, 0, 1],
    [0, 1, 0], [1, 1, 0], [1, 1, 1], [0, 1, 1],
], dtype=np.float32)

CUBE_FACES = {
    "up": [4, 5, 6, 7], "down": [0, 1, 2, 3],
    "north": [0, 1, 5, 4], "south": [3, 2, 6, 7],
    "east": [1, 2, 6, 5], "west": [0, 3, 7, 4],
}
FACE_STEP = {
    "up": (0, 1, 0), "down": (0, -1, 0),
    "north": (0, 0, -1), "south": (0, 0, 1),
    "east": (1, 0, 0), "west": (-1, 0, 0),
}
UV_CORNERS = np.array([[0, 0], [1, 0], [1, 1], [0, 1]], dtype=np.float32)


class Atlas:
    def __init__(self):
        self.images = []
        self.index = {}

    def add(self, image):
        key = id(image)
        if key not in self.index:
            self.index[key] = len(self.images)
            self.images.append(image)
        return self.index[key]

    def build(self):
        count = len(self.images)
        cols = max(1, int(np.ceil(np.sqrt(count))))
        rows = int(np.ceil(count / cols))
        size = 16
        atlas = np.zeros((rows * size, cols * size, 4), dtype=np.uint8)
        rects = []
        for i, image in enumerate(self.images):
            row, col = divmod(i, cols)
            atlas[row * size:(row + 1) * size, col * size:(col + 1) * size] = np.asarray(
                image.convert("RGBA"),
            )
            v_max = 1 - row / rows
            v_min = 1 - (row + 1) / rows
            rects.append((col / cols, (col + 1) / cols, v_min, v_max))
        return atlas, rects


def face_texture_key(direction, faces):
    if direction == "up" and "top" in faces:
        return "top"
    if direction == "down" and "bottom" in faces:
        return "bottom"
    if "side" in faces:
        return "side"
    return "all"


def uv_for_rect(rect):
    u0, u1, v0, v1 = rect
    return np.array([[u0, v0], [u1, v0], [u1, v1], [u0, v1]], dtype=np.float32)


def quads_from_positions(positions, corner_offsets, uv):
    count = len(positions)
    if count == 0:
        return None, None, None
    points = (positions[:, None, :] + corner_offsets[None, :, :]).reshape(-1, 3)
    idx = np.arange(count * 4).reshape(count, 4)
    faces = np.hstack([np.full((count, 1), 4), idx]).ravel()
    tcoords = np.tile(uv, (count, 1))
    return points, faces, tcoords


def exposed_mask(own_mask, solid, direction):
    dx, dy, dz = FACE_STEP[direction]
    shifted = np.zeros_like(solid)
    tx = slice(max(0, -dx), solid.shape[0] - max(0, dx))
    ty = slice(max(0, -dy), solid.shape[1] - max(0, dy))
    tz = slice(max(0, -dz), solid.shape[2] - max(0, dz))
    sx = slice(max(0, dx), solid.shape[0] + min(0, dx))
    sy = slice(max(0, dy), solid.shape[1] + min(0, dy))
    sz = slice(max(0, dz), solid.shape[2] + min(0, dz))
    shifted[tx, ty, tz] = solid[sx, sy, sz]
    return own_mask & ~shifted


def box_corners(lo, hi):
    lo = np.array(lo, dtype=np.float32)
    hi = np.array(hi, dtype=np.float32)
    return np.array([
        [lo[0], lo[1], lo[2]], [hi[0], lo[1], lo[2]], [hi[0], lo[1], hi[2]], [lo[0], lo[1], hi[2]],
        [lo[0], hi[1], lo[2]], [hi[0], hi[1], lo[2]], [hi[0], hi[1], hi[2]], [lo[0], hi[1], hi[2]],
    ], dtype=np.float32)


FACING_AXIS = {"east": 0, "west": 0, "south": 2, "north": 2}
FACING_SIGN = {"east": 1, "west": 0, "south": 1, "north": 0}


def stair_boxes(half, facing):
    axis = FACING_AXIS.get(facing, 0)
    sign = FACING_SIGN.get(facing, 1)
    slab_y = (0.0, 0.5) if half == "bottom" else (0.5, 1.0)
    box_y = (0.5, 1.0) if half == "bottom" else (0.0, 0.5)
    step_lo, step_hi = (0.5, 1.0) if sign else (0.0, 0.5)
    a_lo, a_hi = [0.0, slab_y[0], 0.0], [1.0, slab_y[1], 1.0]
    b_lo, b_hi = [0.0, box_y[0], 0.0], [1.0, box_y[1], 1.0]
    b_lo[axis], b_hi[axis] = step_lo, step_hi
    inner_lo, inner_hi = [0.0, 0.5, 0.0], [1.0, 0.5, 1.0]
    other_lo, other_hi = (0.0, step_lo) if sign else (step_hi, 1.0)
    inner_lo[axis], inner_hi[axis] = other_lo, other_hi
    return (a_lo, a_hi), (b_lo, b_hi), (inner_lo, inner_hi), axis, sign, slab_y[1]


def build_textured_meshes(src, solid, state, index_names, index_props, bank):
    atlas = Atlas()
    resolved = {}
    for index, name in index_names.items():
        if family(name) == "glass":
            continue
        faces = bank.resolve(name)
        if faces:
            resolved[index] = {key: atlas.add(image) for key, image in faces.items()}
    if not resolved:
        return [], set(resolved)

    atlas_image, rects = atlas.build()
    texture = pv.Texture(atlas_image)

    points_all, faces_all, uv_all = [], [], []

    def append(positions, offsets, uv):
        points, faces, tcoords = quads_from_positions(positions, offsets, uv)
        if points is None:
            return
        base = sum(len(p) for p in points_all)
        faces = faces.reshape(-1, 5)
        faces[:, 1:] += base
        points_all.append(points)
        faces_all.append(faces.ravel())
        uv_all.append(tcoords)

    for index, face_ids in resolved.items():
        name = index_names[index]
        own = state == index
        if not own.any():
            continue
        props = index_props.get(index, {})
        if name.endswith("_slab"):
            kind = props.get("type", "bottom")
            lo = (0.0, 0.0 if kind != "top" else 0.5, 0.0)
            hi = (1.0, 1.0 if kind == "double" else (1.0 if kind == "top" else 0.5), 1.0)
            corners = box_corners(lo, hi)
            for direction in CUBE_FACES:
                mask = exposed_mask(own, solid, direction)
                pos = np.argwhere(mask).astype(np.float32)
                key = face_texture_key(direction, face_ids)
                rect = rects[face_ids.get(key, face_ids.get("all"))]
                offsets = corners[CUBE_FACES[direction]]
                append(pos, offsets, uv_for_rect(rect))
        elif name.endswith("_stairs"):
            half = props.get("half", "bottom")
            facing = props.get("facing", "north")
            (a_lo, a_hi), (b_lo, b_hi), (in_lo, in_hi), axis, sign, seam_y = stair_boxes(half, facing)
            a_corners = box_corners(a_lo, a_hi)
            b_corners = box_corners(b_lo, b_hi)
            in_corners = box_corners(in_lo, in_hi)
            positions = np.argwhere(own).astype(np.float32)
            outer_a = "down" if half == "bottom" else "up"
            inner_a = "up" if half == "bottom" else "down"
            for direction in ("north", "south", "east", "west", outer_a):
                mask = exposed_mask(own, solid, direction)
                pos = np.argwhere(mask).astype(np.float32)
                key = face_texture_key(direction, face_ids)
                rect = rects[face_ids.get(key, face_ids.get("all"))]
                append(pos, a_corners[CUBE_FACES[direction]], uv_for_rect(rect))
            key = face_texture_key(inner_a, face_ids)
            rect = rects[face_ids.get(key, face_ids.get("all"))]
            append(positions, in_corners[CUBE_FACES[inner_a]], uv_for_rect(rect))
            riser = {"east": "west", "west": "east", "south": "north", "north": "south"}[facing]
            outer_b = "up" if half == "bottom" else "down"
            side_dirs = ("north", "south") if axis == 0 else ("east", "west")
            for direction in (*side_dirs, facing, outer_b):
                mask = exposed_mask(own, solid, direction)
                pos = np.argwhere(mask).astype(np.float32)
                key = face_texture_key(direction, face_ids)
                rect = rects[face_ids.get(key, face_ids.get("all"))]
                append(pos, b_corners[CUBE_FACES[direction]], uv_for_rect(rect))
            key = face_texture_key(riser, face_ids)
            rect = rects[face_ids.get(key, face_ids.get("all"))]
            append(positions, b_corners[CUBE_FACES[riser]], uv_for_rect(rect))
        else:
            for direction in CUBE_FACES:
                mask = exposed_mask(own, solid, direction)
                pos = np.argwhere(mask).astype(np.float32)
                key = face_texture_key(direction, face_ids)
                rect = rects[face_ids.get(key, face_ids.get("all"))]
                append(pos, CUBE_CORNERS[CUBE_FACES[direction]], uv_for_rect(rect))

    if not points_all:
        return [], set(resolved)

    mesh = pv.PolyData(np.vstack(points_all), np.concatenate(faces_all).astype(np.int64))
    mesh.active_texture_coordinates = np.vstack(uv_all)
    mesh = mesh.compute_normals(auto_orient_normals=True, consistent_normals=False)
    return [(mesh, texture)], set(resolved)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("src")
    parser.add_argument("output")
    parser.add_argument("--color-mode", choices=("family", "block"), default="family")
    parser.add_argument("--window", type=int, default=1600)
    parser.add_argument("--azimuth", type=float, default=35.0)
    parser.add_argument("--elevation", type=float, default=35.0)
    parser.add_argument("--zoom", type=float, default=1.0)
    parser.add_argument("--no-textures", action="store_true")
    args = parser.parse_args()

    src = Structure(args.src)
    sx, sy, sz = src.size

    state = np.full((sx, sy, sz), -1, dtype=np.int32)
    for pos, index in src.present.items():
        if src.palette[index] not in AIR_NAMES:
            state[pos] = index
    solid = state >= 0

    index_names, index_props = {}, {}
    for index in np.unique(state[solid]):
        index = int(index)
        index_names[index] = src.palette[index]
        raw = src.palette_raw[index]
        index_props[index] = (
            {str(k): str(v) for k, v in raw["Properties"].items()}
            if "Properties" in raw else {}
        )

    textured_meshes, textured_indices = [], set()
    bank = TextureBank()
    if not args.no_textures and bank.available():
        textured_meshes, textured_indices = build_textured_meshes(
            src, solid, state, index_names, index_props, bank,
        )

    colors = np.zeros((sx, sy, sz, 4), dtype=np.uint8)
    flat_solid = np.zeros_like(solid)
    for index, name in index_names.items():
        if index in textured_indices:
            continue
        mask = state == index
        flat_solid |= mask
        alpha = GLASS_ALPHA if family(name) == "glass" else 255
        colors[mask] = (*block_color(name, args.color_mode), alpha)

    plotter = pv.Plotter(off_screen=True, window_size=(args.window, args.window))
    plotter.set_background("white")
    plotter.enable_depth_peeling(number_of_peels=12, occlusion_ratio=0.0)

    if flat_solid.any():
        grid = pv.ImageData(dimensions=(sx + 1, sy + 1, sz + 1))
        grid.cell_data["solid"] = flat_solid.ravel(order="F")
        grid.cell_data["color"] = colors.reshape(-1, 4, order="F")
        voxels = grid.threshold(0.5, scalars="solid")
        plotter.add_mesh(voxels, scalars="color", rgba=True, show_edges=False)

    for mesh, texture in textured_meshes:
        plotter.add_mesh(mesh, texture=texture)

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
    print(f"{args.output} size={src.size} solid={int(solid.sum())} textured={len(textured_indices)}")


if __name__ == "__main__":
    main()
