#!/usr/bin/env python3
"""Render one perspective/isometric 'hero shot' PNG of a Structure NBT,
as a companion to render_projections.py's flat orthographic views."""
import argparse

import numpy as np
import pyvista as pv

from full_cube import is_full_cube_shape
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
    "north": [1, 0, 4, 5], "south": [3, 2, 6, 7],
    "east": [2, 1, 5, 6], "west": [0, 3, 7, 4],
}
FACE_STEP = {
    "up": (0, 1, 0), "down": (0, -1, 0),
    "north": (0, 0, -1), "south": (0, 0, 1),
    "east": (1, 0, 0), "west": (-1, 0, 0),
}
UV_CORNERS = np.array([[0, 0], [1, 0], [1, 1], [0, 1]], dtype=np.float32)

CROSS_PLANES = [
    np.array([[0, 0, 0], [1, 0, 1], [1, 1, 1], [0, 1, 0]], dtype=np.float32),
    np.array([[0, 0, 0], [0, 1, 0], [1, 1, 1], [1, 0, 1]], dtype=np.float32),
    np.array([[0, 0, 1], [1, 0, 0], [1, 1, 0], [0, 1, 1]], dtype=np.float32),
    np.array([[0, 0, 1], [0, 1, 1], [1, 1, 0], [1, 0, 0]], dtype=np.float32),
]


FLOWER_NAMES = {
    "dandelion", "poppy", "blue_orchid", "allium", "azure_bluet",
    "red_tulip", "orange_tulip", "white_tulip", "pink_tulip",
    "oxeye_daisy", "cornflower", "lily_of_the_valley", "wither_rose",
    "lilac", "rose_bush", "peony", "dead_bush", "sunflower",
}


def is_cross(name):
    base = name.split(":", 1)[-1]
    if base in FLOWER_NAMES:
        return True
    if base.endswith("_leaves") or "vine" in base or "lichen" in base:
        return False
    return family(name) == "plant"


def is_fence(name):
    base = name.split(":", 1)[-1]
    return base.endswith("_fence")


def is_pane(name):
    return name.split(":", 1)[-1].endswith("_pane")


def is_wall(name):
    return name.split(":", 1)[-1].endswith("_wall")


def is_bars(name):
    return name.split(":", 1)[-1] == "iron_bars"


def flat_rgba(name, mode="family"):
    alpha = GLASS_ALPHA if family(name) == "glass" else 255
    return (*block_color(name, mode), alpha)


def is_full_cube(name, props):
    if is_cross(name):
        return False
    base = name.split(":", 1)[-1]
    if base.endswith("_slab"):
        return props.get("type") == "double"
    return is_full_cube_shape(name)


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
            u_min, u_max = col / cols, (col + 1) / cols
            inset_u, inset_v = (u_max - u_min) / (2 * size), (v_max - v_min) / (2 * size)
            rects.append((
                u_min + inset_u, u_max - inset_u, v_min + inset_v, v_max - inset_v,
            ))
        return atlas, rects


def face_texture_key(direction, faces):
    if direction == "up" and "top" in faces:
        return "top"
    if direction == "down" and "bottom" in faces:
        return "bottom"
    if "side" in faces:
        return "side"
    if "all" in faces:
        return "all"
    return next(iter(faces))


def uv_for_rect(rect):
    u0, u1, v0, v1 = rect
    return np.array([[u0, v0], [u1, v0], [u1, v1], [u0, v1]], dtype=np.float32)


FACE_UV_AXES = {
    "up": (0, False, 2, False), "down": (0, False, 2, False),
    "north": (0, True, 1, False), "south": (0, False, 1, False),
    "east": (2, True, 1, False), "west": (2, False, 1, False),
}


def cropped_uv(rect, direction, lo, hi):
    u_axis, u_flip, v_axis, v_flip = FACE_UV_AXES[direction]
    u_lo, u_hi = lo[u_axis], hi[u_axis]
    v_lo, v_hi = lo[v_axis], hi[v_axis]
    if u_flip:
        u_lo, u_hi = 1.0 - u_hi, 1.0 - u_lo
    if v_flip:
        v_lo, v_hi = 1.0 - v_hi, 1.0 - v_lo
    ru0, ru1, rv0, rv1 = rect
    uspan, vspan = ru1 - ru0, rv1 - rv0
    return np.array([
        [ru0 + uspan * u_lo, rv0 + vspan * v_lo],
        [ru0 + uspan * u_hi, rv0 + vspan * v_lo],
        [ru0 + uspan * u_hi, rv0 + vspan * v_hi],
        [ru0 + uspan * u_lo, rv0 + vspan * v_hi],
    ], dtype=np.float32)


def quads_from_positions(positions, corner_offsets, uv):
    count = len(positions)
    if count == 0:
        return None, None, None
    points = (positions[:, None, :] + corner_offsets[None, :, :]).reshape(-1, 3)
    idx = np.arange(count * 4).reshape(count, 4)
    faces = np.hstack([np.full((count, 1), 4), idx]).ravel()
    tcoords = np.tile(uv, (count, 1))
    return points, faces, tcoords


def shift_toward(mask, direction):
    dx, dy, dz = FACE_STEP[direction]
    shifted = np.zeros_like(mask)
    tx = slice(max(0, -dx), mask.shape[0] - max(0, dx))
    ty = slice(max(0, -dy), mask.shape[1] - max(0, dy))
    tz = slice(max(0, -dz), mask.shape[2] - max(0, dz))
    sx = slice(max(0, dx), mask.shape[0] + min(0, dx))
    sy = slice(max(0, dy), mask.shape[1] + min(0, dy))
    sz = slice(max(0, dz), mask.shape[2] + min(0, dz))
    shifted[tx, ty, tz] = mask[sx, sy, sz]
    return shifted


def exposed_mask(own_mask, solid, direction):
    return own_mask & ~shift_toward(solid, direction)


def connects_mask(own_mask, connectable, direction):
    return own_mask & shift_toward(connectable, direction)


def box_corners(lo, hi):
    lo = np.array(lo, dtype=np.float32)
    hi = np.array(hi, dtype=np.float32)
    return np.array([
        [lo[0], lo[1], lo[2]], [hi[0], lo[1], lo[2]], [hi[0], lo[1], hi[2]], [lo[0], lo[1], hi[2]],
        [lo[0], hi[1], lo[2]], [hi[0], hi[1], lo[2]], [hi[0], hi[1], hi[2]], [lo[0], hi[1], hi[2]],
    ], dtype=np.float32)


FACING_AXIS = {"east": 0, "west": 0, "south": 2, "north": 2}
FACING_SIGN = {"east": 1, "west": 0, "south": 1, "north": 0}

TORCH_STANDING = ("minecraft:torch", "minecraft:soul_torch", "minecraft:redstone_torch")
TORCH_WALL = ("minecraft:wall_torch", "minecraft:soul_wall_torch", "minecraft:redstone_wall_torch")
WALL_TORCH_OFFSET = {
    "east": (-0.3, 0.0), "west": (0.3, 0.0), "south": (0.0, -0.3), "north": (0.0, 0.3),
}


def torch_boxes(offset=(0.0, 0.0)):
    ox, oz = offset
    plane_x = box_corners((0.4375 + ox, 0.0, 0.0 + oz), (0.5625 + ox, 1.0, 1.0 + oz))
    plane_z = box_corners((0.0 + ox, 0.0, 0.4375 + oz), (1.0 + ox, 1.0, 0.5625 + oz))
    return plane_x, plane_z


ARM_AXIS = {"north": 2, "south": 2, "east": 0, "west": 0}
ARM_SPAN = {"north": (0.0, 0.5625), "south": (0.4375, 1.0), "east": (0.4375, 1.0), "west": (0.0, 0.5625)}
ARM_SIDE_FACES = {"north": ("east", "west"), "south": ("east", "west"), "east": ("north", "south"), "west": ("north", "south")}

FENCE_POST = ((0.375, 0.0, 0.375), (0.625, 1.0, 0.625))
FENCE_BAR_Y = ((0.75, 0.9375), (0.375, 0.5625))
FENCE_BAR_THICKNESS = (0.4375, 0.5625)
PANE_POST = ((0.4375, 0.0, 0.4375), (0.5625, 1.0, 0.5625))
PANE_THICKNESS = (0.4375, 0.5625)
WALL_POST = ((0.25, 0.0, 0.25), (0.75, 1.0, 0.75))
WALL_THICKNESS = (0.3125, 0.6875)
WALL_LOW_TOP = 0.875


def arm_bounds(direction, y_range, thickness):
    axis = ARM_AXIS[direction]
    lo, hi = [thickness[0], y_range[0], thickness[0]], [thickness[1], y_range[1], thickness[1]]
    lo[axis], hi[axis] = ARM_SPAN[direction]
    return lo, hi


def arm_corners(direction, y_range, thickness):
    return box_corners(*arm_bounds(direction, y_range, thickness))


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
        if family(name) == "glass" and "_pane" not in name:
            continue
        faces = bank.resolve(name)
        if faces:
            resolved[index] = {key: atlas.add(image) for key, image in faces.items()}
    if not resolved:
        return [], set(resolved)

    occluder = np.zeros_like(solid)
    fence_family = np.zeros_like(solid)
    pane_family = np.zeros_like(solid)
    wall_family = np.zeros_like(solid)
    bars_family = np.zeros_like(solid)
    for index, name in index_names.items():
        if is_full_cube(name, index_props.get(index, {})):
            occluder |= state == index
        if is_fence(name):
            fence_family |= state == index
        if is_pane(name):
            pane_family |= state == index
        if is_wall(name):
            wall_family |= state == index
        if is_bars(name):
            bars_family |= state == index
    fence_connectable = occluder | fence_family
    pane_connectable = occluder | pane_family
    wall_connectable = occluder | wall_family
    bars_connectable = occluder | bars_family

    atlas_image, rects = atlas.build()
    texture = pv.Texture(atlas_image)
    texture.SetInterpolate(False)
    texture.mipmap = False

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
        if is_cross(name):
            positions = np.argwhere(own).astype(np.float32)
            if "top" in face_ids and "bottom" in face_ids:
                key = "top" if props.get("half") == "upper" else "bottom"
            else:
                key = next(iter(face_ids))
            uv = uv_for_rect(rects[face_ids[key]])
            for plane in CROSS_PLANES:
                append(positions, plane, uv)
        elif is_fence(name) or is_pane(name) or is_wall(name):
            key = next(iter(face_ids))
            rect = rects[face_ids[key]]
            if is_fence(name):
                connectable, (post_lo, post_hi) = fence_connectable, FENCE_POST
            elif is_pane(name):
                connectable, (post_lo, post_hi) = pane_connectable, PANE_POST
            else:
                connectable, (post_lo, post_hi) = wall_connectable, WALL_POST
            post_corners = box_corners(post_lo, post_hi)
            connects = {d: connects_mask(own, connectable, d) for d in ARM_AXIS}
            for direction in ("up", "down"):
                mask = exposed_mask(own, occluder, direction)
                pos = np.argwhere(mask).astype(np.float32)
                append(pos, post_corners[CUBE_FACES[direction]], cropped_uv(rect, direction, post_lo, post_hi))
            for direction in ARM_AXIS:
                pos = np.argwhere(own & ~connects[direction]).astype(np.float32)
                append(pos, post_corners[CUBE_FACES[direction]], cropped_uv(rect, direction, post_lo, post_hi))
            if is_fence(name):
                for direction, mask in connects.items():
                    pos = np.argwhere(mask).astype(np.float32)
                    for y_range in FENCE_BAR_Y:
                        lo, hi = arm_bounds(direction, y_range, FENCE_BAR_THICKNESS)
                        corners = box_corners(lo, hi)
                        for face in ("up", "down", *ARM_SIDE_FACES[direction]):
                            append(pos, corners[CUBE_FACES[face]], cropped_uv(rect, face, lo, hi))
            elif is_pane(name):
                for direction, mask in connects.items():
                    pos = np.argwhere(mask).astype(np.float32)
                    lo, hi = arm_bounds(direction, (0.0, 1.0), PANE_THICKNESS)
                    corners = box_corners(lo, hi)
                    for face in ARM_SIDE_FACES[direction]:
                        append(pos, corners[CUBE_FACES[face]], cropped_uv(rect, face, lo, hi))
            else:
                tall_connects = {d: connects_mask(own, wall_family, d) for d in ARM_AXIS}
                for direction, mask in connects.items():
                    for sub_mask, y_top in (
                        (mask & tall_connects[direction], 1.0),
                        (mask & ~tall_connects[direction], WALL_LOW_TOP),
                    ):
                        pos = np.argwhere(sub_mask).astype(np.float32)
                        lo, hi = arm_bounds(direction, (0.0, y_top), WALL_THICKNESS)
                        corners = box_corners(lo, hi)
                        for face in ("up", "down", *ARM_SIDE_FACES[direction]):
                            append(pos, corners[CUBE_FACES[face]], cropped_uv(rect, face, lo, hi))
        elif is_bars(name):
            key = next(iter(face_ids))
            uv = uv_for_rect(rects[face_ids[key]])
            plane_x, plane_z = torch_boxes((0.0, 0.0))
            positions = np.argwhere(own).astype(np.float32)
            for direction in ("west", "east"):
                append(positions, plane_x[CUBE_FACES[direction]], uv)
            for direction in ("north", "south"):
                append(positions, plane_z[CUBE_FACES[direction]], uv)
            connects = {d: connects_mask(own, bars_connectable, d) for d in ARM_AXIS}
            for direction, mask in connects.items():
                pos = np.argwhere(mask).astype(np.float32)
                lo, hi = arm_bounds(direction, (0.0, 1.0), PANE_THICKNESS)
                corners = box_corners(lo, hi)
                for face in ARM_SIDE_FACES[direction]:
                    append(pos, corners[CUBE_FACES[face]], cropped_uv(rects[face_ids[key]], face, lo, hi))
        elif name in TORCH_STANDING or name in TORCH_WALL:
            positions = np.argwhere(own).astype(np.float32)
            offset = WALL_TORCH_OFFSET.get(props.get("facing", ""), (0.0, 0.0)) if name in TORCH_WALL else (0.0, 0.0)
            plane_x, plane_z = torch_boxes(offset)
            key = next(iter(face_ids))
            uv = uv_for_rect(rects[face_ids[key]])
            for direction in ("west", "east"):
                append(positions, plane_x[CUBE_FACES[direction]], uv)
            for direction in ("north", "south"):
                append(positions, plane_z[CUBE_FACES[direction]], uv)
        elif name.endswith("_slab"):
            kind = props.get("type", "bottom")
            lo = (0.0, 0.0 if kind != "top" else 0.5, 0.0)
            hi = (1.0, 1.0 if kind == "double" else (1.0 if kind == "top" else 0.5), 1.0)
            corners = box_corners(lo, hi)
            for direction in CUBE_FACES:
                mask = exposed_mask(own, occluder, direction)
                pos = np.argwhere(mask).astype(np.float32)
                key = face_texture_key(direction, face_ids)
                rect = rects[face_ids.get(key, face_ids.get("all"))]
                offsets = corners[CUBE_FACES[direction]]
                append(pos, offsets, cropped_uv(rect, direction, lo, hi))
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
                mask = exposed_mask(own, occluder, direction)
                pos = np.argwhere(mask).astype(np.float32)
                key = face_texture_key(direction, face_ids)
                rect = rects[face_ids.get(key, face_ids.get("all"))]
                append(pos, a_corners[CUBE_FACES[direction]], cropped_uv(rect, direction, a_lo, a_hi))
            key = face_texture_key(inner_a, face_ids)
            rect = rects[face_ids.get(key, face_ids.get("all"))]
            append(positions, in_corners[CUBE_FACES[inner_a]], cropped_uv(rect, inner_a, in_lo, in_hi))
            riser = {"east": "west", "west": "east", "south": "north", "north": "south"}[facing]
            outer_b = "up" if half == "bottom" else "down"
            side_dirs = ("north", "south") if axis == 0 else ("east", "west")
            for direction in (*side_dirs, facing, outer_b):
                mask = exposed_mask(own, occluder, direction)
                pos = np.argwhere(mask).astype(np.float32)
                key = face_texture_key(direction, face_ids)
                rect = rects[face_ids.get(key, face_ids.get("all"))]
                append(pos, b_corners[CUBE_FACES[direction]], cropped_uv(rect, direction, b_lo, b_hi))
            key = face_texture_key(riser, face_ids)
            rect = rects[face_ids.get(key, face_ids.get("all"))]
            append(positions, b_corners[CUBE_FACES[riser]], cropped_uv(rect, riser, b_lo, b_hi))
        else:
            for direction in CUBE_FACES:
                mask = exposed_mask(own, occluder, direction)
                pos = np.argwhere(mask).astype(np.float32)
                key = face_texture_key(direction, face_ids)
                rect = rects[face_ids.get(key, face_ids.get("all"))]
                append(pos, CUBE_CORNERS[CUBE_FACES[direction]], uv_for_rect(rect))

    if not points_all:
        return [], set(resolved)

    mesh = pv.PolyData(np.vstack(points_all), np.concatenate(faces_all).astype(np.int64))
    mesh.active_texture_coordinates = np.vstack(uv_all)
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
        colors[mask] = flat_rgba(name, args.color_mode)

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
