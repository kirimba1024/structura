#!/usr/bin/env python3
"""Add an organic terrain pod below an enveloped structure."""
import argparse
import itertools
import json
import math
import sys

import numpy as np
from scipy import ndimage

from structura_core import Structure, save_structure
from structura_core.voxel import closing, dilation, signed_distance


def base_footprint(envelope, base_y, tolerance=2, lookback=6):
    bottom = max(0, base_y - lookback)
    top = max(bottom, min(envelope.shape[1], base_y + tolerance + 1))
    footprint = envelope[:, bottom:top, :].any(axis=1)
    return ndimage.binary_fill_holes(closing(footprint, 2.0))


def dome_ring_footprint(glass_dome, base_y):
    return glass_dome[:, :max(1, base_y + 1), :].any(axis=1)


def rounded_footprint(footprint, sigma, threshold):
    if sigma <= 0:
        return footprint
    field = ndimage.gaussian_filter(footprint.astype(np.float32), sigma=sigma)
    return ndimage.binary_fill_holes((field >= threshold) | footprint)


def inradius_of(footprint):
    return float(ndimage.distance_transform_edt(footprint).max())


def deepest_plinth_inradius(solid, base_y):
    widest = 0.0
    for y in range(0, base_y):
        layer = solid[:, y, :]
        if not layer.any():
            continue
        widest = max(widest, inradius_of(closing(layer, 2.0)))
    return widest


def plinth_reach_profile(solid, base_y, wrap_radius, wrap_taper):
    best_reach, best_row = 0.0, 0
    for y in range(0, base_y):
        layer = solid[:, y, :]
        if not layer.any():
            continue
        reach = (
            inradius_of(closing(layer, 2.0)) + wrap_radius
            + wrap_taper * (base_y - 1 - y)
        )
        if reach > best_reach:
            best_reach, best_row = reach, y
    return best_reach, best_row


def plinth_wrap(
    solid, interior_air, base_y, radius, geoid_amount, geoid_field=None,
    smoothing=1.5, offsets=None, taper=0.0,
):
    shell = np.zeros_like(solid)
    if radius <= 0:
        return shell
    per_column = isinstance(base_y, np.ndarray)
    y_max = int(base_y.max()) if per_column else base_y
    for y in range(0, y_max):
        layer = solid[:, y, :]
        if not layer.any():
            continue
        field = signed_distance(layer)
        if per_column:
            threshold = np.where(
                y <= base_y, radius + taper * (base_y - 1 - y), -np.inf,
            )
        else:
            threshold = radius + taper * (base_y - 1 - y)
        if geoid_field is not None:
            threshold = threshold + geoid_amount * geoid_field[:, y, :]
        if offsets is not None:
            dx, dz = offsets[min(len(offsets) - 1, max(0, base_y - 1 - y))]
            if dx or dz:
                field = ndimage.shift(
                    field, (-dx, -dz), order=1, mode="constant", cval=field.max() + 1,
                )
        grown = (field <= threshold) | layer
        if smoothing > 0:
            grown = ndimage.gaussian_filter(grown.astype(np.float32), sigma=smoothing) >= 0.5
        shell[:, y, :] = grown & ~layer & ~interior_air[:, y, :]
    return shell


def plinth_wrap_blocks(shell, solid, grass, dirt, stone, soil_depth, y_offset=0):
    if not shell.any():
        return
    filled = shell | solid
    grass_mask = shell & ~np.pad(filled, ((0, 0), (0, 1), (0, 0)))[:, 1:, :]
    surface_dist = ndimage.distance_transform_edt(shell)
    for x, y, z in np.argwhere(shell):
        if grass_mask[x, y, z]:
            material = grass
        else:
            material = dirt if surface_dist[x, y, z] <= soil_depth else stone
        yield (int(x), int(y) + y_offset, int(z)), material


def cut_talus_reference(solid, base_y, margin, radius, taper):
    x, _, z = solid.shape
    top = np.full((x, z), -1, dtype=np.int32)
    for y in range(0, base_y):
        layer = solid[:, y, :]
        if layer.any():
            top[layer] = y
    cut = np.zeros((x, z), dtype=bool)
    cut[0, :] = cut[-1, :] = cut[:, 0] = cut[:, -1] = True
    cut &= top >= 0
    padded_shape = (x + 2 * margin, z + 2 * margin)
    if not cut.any():
        return np.full(padded_shape, -1, dtype=np.int32)
    cut_padded = np.zeros(padded_shape, dtype=bool)
    cut_padded[margin:margin + x, margin:margin + z] = cut
    top_padded = np.full(padded_shape, -1, dtype=np.int32)
    top_padded[margin:margin + x, margin:margin + z] = top
    distance, indices = ndimage.distance_transform_edt(~cut_padded, return_indices=True)
    reference = top_padded[tuple(indices)] + 1
    reach = radius + taper * np.maximum(reference - 1, 0)
    reference[distance > reach] = -1
    reference[margin:margin + x, margin:margin + z] = -1
    return reference


def smootherstep(edge0, edge1, x):
    t = np.clip((x - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * t * (t * (t * 6 - 15) + 10)


BELLY_T = 0.28


def radius_profile(inradius, top_radius, bulge, depth, peak_radius=None, belly_t=BELLY_T):
    end_radius = min(-2.0, top_radius - inradius - 1)
    peak_radius = max(top_radius + bulge, peak_radius or 0.0)
    belly_t = min(max(belly_t, 1e-6), 1.0 - 1e-6)
    t = np.linspace(0.0, 1.0, depth)
    u = np.clip(t / belly_t, 0.0, 1.0)
    rise = 1 - (1 - u) ** 2
    fall = np.clip((t - belly_t) / (1.0 - belly_t), 0.0, 1.0)
    return np.where(
        t <= belly_t,
        top_radius + (peak_radius - top_radius) * rise,
        peak_radius - (peak_radius - end_radius) * fall,
    )


def curve_offsets(depth, amount, angle_degrees, twist_degrees=0.0):
    if amount <= 0:
        return np.zeros((depth, 2))
    t = np.linspace(0.0, 1.0, depth)
    lean = smootherstep(BELLY_T, 0.9, t) * amount
    angle = math.radians(angle_degrees) + math.radians(twist_degrees) * smootherstep(0.55, 1.0, t)
    return np.stack([lean * np.cos(angle), lean * np.sin(angle)], axis=1)


def pod_depth(inradius, top_radius, bulge, max_depth=None):
    depth = int(round((bulge + inradius) * 2.1)) + 6
    return depth if max_depth is None else min(depth, max_depth)


def build_pod(
    footprint, base_y, depth, profile, smoothing, offsets=None, roundness=0.0,
    side_bulge=0.0, geoid_amount=0.0, geoid_field=None,
):
    field = signed_distance(footprint)
    coords = np.argwhere(footprint)
    center = coords.mean(axis=0)
    circumscribing_radius = float(np.hypot(*(coords - center).T).max())
    grid = np.mgrid[:footprint.shape[0], :footprint.shape[1]] - center[:, None, None]
    disk_dist = np.hypot(*grid)
    circle_r_by_layer = (
        smootherstep(0.0, BELLY_T, np.linspace(0.0, 1.0, depth))
        * circumscribing_radius * roundness
    )
    rise_frac = np.clip(
        (profile - profile[0]) / (profile.max() - profile[0] + 1e-9), 0.0, None,
    )
    side_lobes = np.clip(np.cos(4 * np.arctan2(grid[1], grid[0])), 0.0, None)
    pod_height = max(base_y, depth)
    pod = np.zeros((footprint.shape[0], pod_height, footprint.shape[1]), dtype=bool)
    top_y = pod_height - 1
    for layer, radius in enumerate(profile):
        circle_r = circle_r_by_layer[layer]
        layer_field = field if circle_r <= 0 else np.minimum(field, disk_dist - circle_r)
        if side_bulge > 0:
            layer_field = layer_field - side_bulge * rise_frac[layer] * side_lobes
        if geoid_field is not None:
            layer_field = (
                layer_field - geoid_amount * rise_frac[layer] * geoid_field[:, top_y - layer, :]
            )
        dx, dz = offsets[layer] if offsets is not None else (0.0, 0.0)
        layer_field = layer_field if dx == 0 and dz == 0 else ndimage.shift(
            layer_field, (-dx, -dz), order=1, mode="constant", cval=layer_field.max() + 1,
        )
        pod[:, top_y - layer, :] = layer_field <= radius
    if smoothing > 0:
        field3d = ndimage.gaussian_filter(pod.astype(np.float32), sigma=smoothing)
        pod = field3d >= 0.5
    return pod


def bubble_mask(shape, center, radii, power):
    x, y, z = np.ogrid[:shape[0], :shape[1], :shape[2]]
    return (
        (np.abs(x - center[0]) / radii[0]) ** power
        + (np.abs(y - center[1]) / radii[1]) ** power
        + (np.abs(z - center[2]) / radii[2]) ** power
        <= 1.0 + 1e-9
    )


def drape_to_height(pod, reference_y, height_field):
    delta = np.round(height_field - reference_y).astype(np.int32)
    y = np.arange(pod.shape[1])
    src_y = y[None, :, None] - delta[:, None, :]
    valid = (src_y >= 0) & (src_y < pod.shape[1])
    draped = np.take_along_axis(pod, np.clip(src_y, 0, pod.shape[1] - 1), axis=1)
    return draped & valid


def pod_sanity_warnings(pod, profile, envelope_shape, top_radius, bulge, max_depth, depth, plinth_peak_radius):
    expected_peak = top_radius + bulge
    if plinth_peak_radius is None and profile.max() > expected_peak + 2.0:
        print(
            f"warning: pod radius peaks at {profile.max():.1f} with no plinth found "
            f"below base_y to justify it (expected close to top_radius+bulge="
            f"{expected_peak:.1f}) -- likely a phantom-plinth inflation, not a real "
            f"wide foundation; try --wrap-radius 0 to isolate",
            file=sys.stderr,
        )
    area_ratio = (pod.shape[0] * pod.shape[2]) / (envelope_shape[0] * envelope_shape[2])
    if area_ratio > 2.5:
        print(
            f"warning: pod footprint area is {area_ratio:.1f}x the envelope's own "
            f"footprint area ({pod.shape[0]}x{pod.shape[2]} vs "
            f"{envelope_shape[0]}x{envelope_shape[2]}) -- unusually wide relative to "
            f"the building, worth a look even if a real plinth explains some of it",
            file=sys.stderr,
        )
    if depth >= max_depth:
        print(
            f"warning: pod depth hit --max-depth={max_depth} -- the profile's own "
            f"natural depth was clipped; if the tail looks cut off rather than "
            f"tapered, raise --max-depth",
            file=sys.stderr,
        )


def keep_largest_component(pod):
    labels, count = ndimage.label(pod, structure=np.ones((3, 3, 3)))
    if count <= 1:
        return pod
    sizes = ndimage.sum(pod, labels, range(1, count + 1))
    largest = 1 + int(np.argmax(sizes))
    return labels == largest


def carve_pits(pod, protect_footprint, count, min_radius, max_radius, salt=11):
    if count <= 0:
        return pod
    grass_mask = pod & ~np.pad(pod, ((0, 0), (0, 1), (0, 0)))[:, 1:, :]
    surface = grass_mask.any(axis=1) & ~protect_footprint
    xs, zs = np.nonzero(surface)
    if len(xs) == 0:
        return pod
    pod = pod.copy()
    for i in range(count):
        pick = hash3(i, 0, 0, salt) % len(xs)
        x, z = int(xs[pick]), int(zs[pick])
        y = int(np.argmax(grass_mask[x, :, z]))
        radius = min_radius + (hash3(i, 1, 0, salt) / 255.0) * (max_radius - min_radius)
        r = int(math.ceil(radius))
        x0, x1 = max(0, x - r), min(pod.shape[0], x + r + 1)
        y0, y1 = max(0, y - r), min(pod.shape[1], y + r + 1)
        z0, z1 = max(0, z - r), min(pod.shape[2], z + r + 1)
        gx, gy, gz = np.mgrid[x0:x1, y0:y1, z0:z1]
        bite = np.sqrt((gx - x) ** 2 + ((gy - y) * 1.3) ** 2 + (gz - z) ** 2) <= radius
        bite &= ~protect_footprint[x0:x1, None, z0:z1]
        pod[x0:x1, y0:y1, z0:z1][bite] = False
        region = pod[x0:x1, y0:y1, z0:z1]
        pod[x0:x1, y0:y1, z0:z1] = ndimage.gaussian_filter(
            region.astype(np.float32), sigma=0.8,
        ) >= 0.5
    return pod


def pod_torch_blocks(pod, house_footprint, density, max_distance=6, rim_depth=1, bucket=3):
    if density <= 0:
        return
    top_y = pod.shape[1] - 1
    grass_mask = pod & ~np.pad(pod, ((0, 0), (0, 1), (0, 0)))[:, 1:, :]
    grass_mask[:, :top_y - rim_depth, :] = False
    free = grass_mask.any(axis=1) & ~house_footprint
    distance = ndimage.distance_transform_edt(~house_footprint)
    for bx in range(0, free.shape[0], bucket):
        for bz in range(0, free.shape[1], bucket):
            block = free[bx:bx + bucket, bz:bz + bucket]
            if not block.any():
                continue
            xs, zs = np.nonzero(block)
            pick = hash3(bx, bz, 1, 10) % len(xs)
            x, z = bx + int(xs[pick]), bz + int(zs[pick])
            d = float(distance[x, z])
            if d > max_distance:
                continue
            local_density = density * (1 - d / max_distance)
            if hash3(bx, bz, 0, 10) >= int(local_density * 255):
                continue
            y = int(np.argmax(grass_mask[x, :, z]))
            yield (x, y + 1, z), "minecraft:torch"


def hash3(x, y, z, salt):
    return (x * 73856093 ^ y * 19349663 ^ z * 83492791 ^ salt) & 0xff


STONE_PATCH = 8

NATURAL_GROUND_BLOCKS = {
    "minecraft:grass_block", "minecraft:dirt", "minecraft:coarse_dirt",
    "minecraft:podzol", "minecraft:mycelium", "minecraft:mud",
    "minecraft:stone", "minecraft:mossy_cobblestone",
    "minecraft:andesite", "minecraft:diorite", "minecraft:granite",
    "minecraft:deepslate", "minecraft:moss_block",
    "minecraft:gravel", "minecraft:sand", "minecraft:red_sand",
}


def ground_palette(src, footprint, base_y):
    names = []
    for x, z in np.argwhere(footprint):
        index = src.present.get((int(x), base_y, int(z)))
        if index is None:
            continue
        name = src.palette[index]
        if name not in NATURAL_GROUND_BLOCKS:
            continue
        names.append(name)
    return weighted_palette(names)


def pick_palette(names, cumulative, hash_value):
    index = min(int(np.searchsorted(cumulative, hash_value / 255)), len(names) - 1)
    return names[index]


PATCH_CELL = 6


def patch_noise(shape, cell, salt):
    lattice_shape = (shape[0] // cell + 2, shape[1] // cell + 2)
    lattice = np.array([
        [hash3(gx, gz, 0, salt) for gz in range(lattice_shape[1])]
        for gx in range(lattice_shape[0])
    ], dtype=np.float64) / 255.0
    smooth = ndimage.zoom(lattice, cell, order=1, mode="nearest")
    return smooth[:shape[0], :shape[1]]


def patch_noise_3d(shape, cell, salt):
    lattice_shape = tuple(s // cell + 2 for s in shape)
    lattice = np.array([
        [[hash3(gx, gy, gz, salt) for gz in range(lattice_shape[2])]
         for gy in range(lattice_shape[1])]
        for gx in range(lattice_shape[0])
    ], dtype=np.float64) / 255.0
    smooth = ndimage.zoom(lattice, cell, order=1, mode="nearest")
    return smooth[:shape[0], :shape[1], :shape[2]]


def weighted_palette(names):
    if not names:
        return None
    counts = {}
    for name in names:
        counts[name] = counts.get(name, 0) + 1
    unique = list(counts)
    weights = np.array([counts[n] for n in unique], dtype=float)
    return unique, np.cumsum(weights / weights.sum())


def pod_blocks(
    pod, soil_depth, grass, dirt, stone, hidden_top=None, ground=None,
    footprint=None, outer_grass=None, outer_dirt=None,
):
    surface_dist = ndimage.distance_transform_edt(pod)
    grass_mask = pod & ~np.pad(pod, ((0, 0), (0, 1), (0, 0)))[:, 1:, :]
    if hidden_top is not None:
        grass_mask[:, -1, :] &= ~hidden_top

    stone_variants = (stone, "minecraft:andesite", "minecraft:mossy_cobblestone")
    surface_noise = patch_noise((pod.shape[0], pod.shape[2]), PATCH_CELL, 6)
    stone_noise = patch_noise_3d(pod.shape, STONE_PATCH, 2)
    for x, y, z in np.argwhere(pod):
        inside = footprint is None or footprint[x, z]
        if grass_mask[x, y, z]:
            if ground:
                material = pick_palette(*ground, int(surface_noise[x, z] * 255))
            elif not inside and outer_grass:
                material = pick_palette(*outer_grass, int(surface_noise[x, z] * 255))
            else:
                material = grass
        elif surface_dist[x, y, z] <= soil_depth:
            if not inside and outer_dirt:
                material = outer_dirt
            else:
                material = "minecraft:coarse_dirt" if hash3(x, y, z, 1) < 60 else dirt
        else:
            index = int(stone_noise[x, y, z] * len(stone_variants))
            material = stone_variants[min(index, len(stone_variants) - 1)]
        yield (int(x), int(y), int(z)), material


def vine_blocks(pod, density, max_length, center=None, lean_angle=None, lean_boost=2.0, claimed=None):
    if density <= 0:
        return
    overhang = pod.copy()
    overhang[:, 1:, :] &= ~pod[:, :-1, :]
    overhang[:, 0, :] = False
    lean_rad = math.radians(lean_angle) if lean_angle else None
    for x, y, z in np.argwhere(overhang):
        local_density = density
        if lean_rad is not None and center is not None:
            angle = math.atan2(z - center[1], x - center[0])
            alignment = max(0.0, math.cos(angle - lean_rad))
            local_density = min(1.0, density * (1 + lean_boost * alignment))
        if hash3(x, y, z, 3) >= int(local_density * 255):
            continue
        anchor_y = y - 1
        if anchor_y < 0 or pod[x, anchor_y, z] or (claimed is not None and claimed[x, anchor_y, z]):
            continue
        if hash3(x, y, z, 5) < 25:
            yield (int(x), int(anchor_y), int(z)), "minecraft:glow_lichen[up=true]"
            continue
        length = 1 + hash3(x, y, z, 4) % max_length
        segments = []
        for i in range(1, length + 1):
            py = y - i
            if py < 0 or pod[x, py, z] or (claimed is not None and claimed[x, py, z]):
                break
            segments.append(py)
        for i, py in enumerate(segments):
            tip = i == len(segments) - 1
            material = (
                "minecraft:cave_vines[berries=false]" if tip
                else "minecraft:cave_vines_plant[berries=false]"
            )
            yield (int(x), int(py), int(z)), material


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("src", help="enveloped Structure NBT")
    parser.add_argument("dst")
    parser.add_argument("--envelope-masks", required=True)
    parser.add_argument("--top-radius", type=float, default=2.0)
    parser.add_argument("--bulge", type=float, default=3.0)
    parser.add_argument("--smoothing", type=float, default=1.2)
    parser.add_argument("--rounding", type=float, default=1.5)
    parser.add_argument("--rounding-threshold", type=float, default=0.5)
    parser.add_argument("--soil-depth", type=int, default=3)
    parser.add_argument("--curve-amount", type=float, default=0.0)
    parser.add_argument("--curve-angle", type=float, default=0.0)
    parser.add_argument("--curve-twist", type=float, default=0.0)
    parser.add_argument("--max-depth", type=int)
    parser.add_argument("--roundness", type=float, default=0.0)
    parser.add_argument("--side-bulge", type=float, default=0.0)
    parser.add_argument("--geoid-amount", type=float, default=0.0)
    parser.add_argument("--geoid-cell", type=int, default=14)
    parser.add_argument("--geoid-salt", type=int, default=7)
    parser.add_argument("--pit-count", type=int, default=0)
    parser.add_argument("--pit-min-radius", type=float, default=2.0)
    parser.add_argument("--pit-max-radius", type=float, default=4.0)
    parser.add_argument("--pit-protect-margin", type=int, default=3)
    parser.add_argument("--pit-salt", type=int, default=11)
    parser.add_argument("--vine-density", type=float, default=0.0)
    parser.add_argument("--vine-length", type=int, default=3)
    parser.add_argument("--torch-density", type=float, default=0.0)
    parser.add_argument("--torch-max-distance", type=float, default=6.0)
    parser.add_argument("--torch-rim-depth", type=int, default=1)
    parser.add_argument("--grass", default="minecraft:grass_block")
    parser.add_argument("--dirt", default="minecraft:dirt")
    parser.add_argument("--stone", default="minecraft:stone")
    parser.add_argument(
        "--outer-grass", action="append",
        help="repeat to weight a surface palette (by occurrence count) used "
             "instead of --grass for pod surface OUTSIDE the dome/plinth "
             "zone (--top-radius + --bulge beyond the building's own "
             "footprint) -- e.g. an underwater pod's surrounding seabed, "
             "sand-and-gravel instead of the grass lawn right at the dome. "
             "Off by default (plain --grass everywhere)",
    )
    parser.add_argument(
        "--outer-dirt",
        help="replaces --dirt's coarse_dirt/dirt mix with one fixed "
             "material for the soil-depth band OUTSIDE the footprint (e.g. "
             "sandstone under an underwater pod's seabed). Off by default",
    )
    parser.add_argument(
        "--auto-ground", action="store_true",
        help="scatter the pod's surface material with a weighted sample of "
             "whatever natural ground blocks (dirt, gravel, ...) sit under "
             "the source footprint, instead of plain --grass everywhere; "
             "off by default -- the source sample is usually a stray patch "
             "near the door, not a deliberate ground texture, and scattering "
             "it via patch noise across the whole pod reads as random dirt "
             "blotches rather than terrain",
    )
    parser.add_argument(
        "--no-hidden-top", action="store_true",
        help="don't blank the top layer under the building footprint -- for "
             "a flush pod (e.g. underwater, top-radius=bulge=0) the pod's "
             "own footprint IS the building footprint, so that masking "
             "would wipe out nearly the entire visible surface",
    )
    parser.add_argument(
        "--wrap-radius", type=float, default=0.0,
        help="grow an organic dirt/stone shell around any authored plinth "
             "standing above base_y (a raised stone platform, steps -- "
             "the kind of thing that would otherwise poke past the "
             "rounded pod with flat, square sides). 0 disables it. Only "
             "adds into air -- never overwrites retained solid, so a "
             "cellar inside the plinth is untouched",
    )
    parser.add_argument("--wrap-smoothing", type=float, default=1.5)
    parser.add_argument(
        "--wrap-taper", type=float, default=0.35,
        help="widen the plinth-wrap collar by this many extra blocks of "
             "radius per layer of depth below base_y (an angle-of-repose "
             "talus slope, not a flat offset) -- --wrap-radius alone reads "
             "fine as a thin skin around a small step or porch footing, "
             "but is barely visible against a tall embedded basement/hill "
             "that fills most of the footprint for many layers; taper "
             "makes the collar naturally widen with depth so it still "
             "reads at any plinth height without retuning --wrap-radius "
             "per-structure. 0 restores the old flat behavior",
    )
    parser.add_argument(
        "--cut-talus-radius", type=float, default=0.0,
        help="grow an angle-of-repose talus apron beyond any column where "
             "the source's own solid terrain touches the schematic's XZ "
             "boundary below base_y -- i.e. where the WorldEdit capture box "
             "sliced through solid rock, leaving a flat vertical cliff at "
             "the edge. 0 disables it (default -- most assets don't reach "
             "the box edge and this is a no-op either way). Detection is "
             "parameter-free (touches the boundary = cut; a natural "
             "silhouette essentially never lands flush with an arbitrary "
             "selection wall) and additive-only, same guarantee as "
             "--wrap-radius: only ever adds into air beyond the source's "
             "own bounds, never touches an authored block. This is the "
             "base thickness right at the rim; see --cut-talus-taper for "
             "the slope that carries it down to real ground",
    )
    parser.add_argument(
        "--cut-talus-taper", type=float, default=1.19,
        help="extra blocks of radius per layer of depth below each cut "
             "column's own height (cot of the talus angle) -- the apron "
             "self-terminates the moment it redescends onto the source's "
             "own real slope lower down, so this needs no separate target "
             "height to blend into. Default ~40 degrees, the steep end of "
             "rock scree's well-established 30-40 degree angle of repose: "
             "shallower reads slightly more natural but costs more blocks "
             "for the same cliff height (run = drop / tan(angle))",
    )
    parser.add_argument("--cut-talus-smoothing", type=float, default=1.5)
    parser.add_argument(
        "--terrain-drape", action="store_true",
        help="shape the pod against envelope.py's own per-column terrain_height_field "
             "(GROUND_MARKERS reconstructed into a full surface by normalized "
             "convolution -- ground filtering + interpolation, the standard "
             "two-step bare-earth DTM extraction) instead of one flat base_y for "
             "the whole footprint -- the existing profile/bulge/taper shape is "
             "built exactly as before, then draped: each XZ column's own pod "
             "content is shifted by height_field(x,z) - base_y, so it reads "
             "correctly against an asymmetric authored hill instead of forming a "
             "cone/pyramid capped at one flat height. No-op (identical output) "
             "wherever height_field == base_y; off by default until validated "
             "against more of the archive. Requires an --envelope-masks file "
             "built by an envelope.py new enough to have written height_field; "
             "silently falls back to the flat behavior otherwise",
    )
    parser.add_argument("--masks", help="optional compressed NumPy debug file")
    parser.add_argument(
        "--summary-json",
        help="optional JSON sidecar with size/blocks/pod/footprint/depth/"
             "start_height -- for a caller that needs depth (e.g. to derive "
             "worldgen start_height) without parsing the printed summary",
    )
    args = parser.parse_args()

    src = Structure(args.src)
    masks = np.load(args.envelope_masks)
    envelope = masks["envelope"]
    base_y = int(masks["base_y"])
    height_field_raw = None
    if "height_field" in masks and not np.all(np.isnan(masks["height_field"])):
        height_field_raw = masks["height_field"]
    if envelope.shape != src.size:
        parser.error("envelope masks do not match the source NBT")

    raw_footprint = base_footprint(envelope, base_y)
    has_dome = "glass_dome" in masks and masks["glass_dome"].any()
    if has_dome:
        glass_ring = dome_ring_footprint(masks["glass_dome"], base_y)
        raw_footprint = ndimage.binary_fill_holes(
            closing(raw_footprint | glass_ring, 2.0),
        )
        bubble_center_raw = masks["bubble_center"]
        bubble_radii = masks["bubble_radii"]
        bubble_power = float(masks["bubble_power"])
        glass_thickness = float(masks["glass_thickness"])
    if min(args.top_radius, args.bulge, args.rounding) < 0:
        parser.error("radii must be non-negative")
    if args.smoothing < 0 or args.side_bulge < 0 or args.curve_amount < 0:
        parser.error("smoothing, side bulge and curve amount must be non-negative")
    if args.roundness < 0:
        parser.error("--roundness must be non-negative")
    if args.max_depth is not None and args.max_depth < 2:
        parser.error("--max-depth must be at least 2")
    if args.vine_length < 1:
        parser.error("--vine-length must be positive")
    if args.soil_depth < 0:
        parser.error("--soil-depth must be non-negative")
    if not 0 <= args.vine_density <= 1 or not 0 <= args.torch_density <= 1:
        parser.error("densities must be between 0 and 1")
    if args.torch_max_distance <= 0 or args.torch_rim_depth < 0:
        parser.error("torch max distance must be positive and rim depth non-negative")
    if not 0 < args.rounding_threshold < 1:
        parser.error("rounding threshold must be between 0 and 1")
    if args.pit_count < 0 or args.pit_protect_margin < 0:
        parser.error("--pit-count and --pit-protect-margin must be non-negative")
    if args.pit_min_radius <= 0 or args.pit_max_radius < args.pit_min_radius:
        parser.error("--pit-max-radius must be >= --pit-min-radius > 0")
    if args.geoid_amount < 0:
        parser.error("--geoid-amount must be non-negative")
    if args.geoid_cell < 1:
        parser.error("--geoid-cell must be at least 1")
    if args.wrap_radius < 0 or args.wrap_taper < 0:
        parser.error("--wrap-radius and --wrap-taper must be non-negative")
    if args.cut_talus_radius < 0 or args.cut_talus_taper < 0 or args.cut_talus_smoothing < 0:
        parser.error(
            "--cut-talus-radius, --cut-talus-taper and --cut-talus-smoothing "
            "must be non-negative",
        )

    ground = ground_palette(src, raw_footprint, base_y) if args.auto_ground else None
    outer_grass = weighted_palette(args.outer_grass)

    max_wrap_radius = (
        args.wrap_radius + args.wrap_taper * max(0, base_y - 1)
        if args.wrap_radius > 0 else 0.0
    )
    max_cut_talus_radius = (
        args.cut_talus_radius + args.cut_talus_taper * max(0, base_y - 1)
        if args.cut_talus_radius > 0 else 0.0
    )
    margin = math.ceil(
        args.top_radius + args.bulge + 2 * args.rounding + 2 * args.smoothing
        + args.curve_amount + args.side_bulge + args.geoid_amount
        + max_wrap_radius + max_cut_talus_radius
    ) + 2
    raw_footprint = np.pad(raw_footprint, margin)
    footprint = rounded_footprint(
        raw_footprint, args.rounding, args.rounding_threshold,
    )
    dome_zone = dilation(raw_footprint, args.top_radius + args.bulge)

    xz_padding = ((margin, margin), (0, 0), (margin, margin))
    plinth_solid = np.pad(masks["solid"], xz_padding)
    plinth_interior_air = np.pad(masks["interior_air"], xz_padding)

    height_field = None
    rise_rows = 0
    if args.terrain_drape and height_field_raw is None:
        print(
            "warning: --terrain-drape requested but --envelope-masks has no usable "
            "height_field (either an older envelope.py, or this structure has no "
            "GROUND_MARKERS at all) -- falling back to flat base_y",
            file=sys.stderr,
        )
    if args.terrain_drape and height_field_raw is not None:
        height_field = np.pad(height_field_raw, margin, mode="edge")
        rise_rows = max(0, int(math.ceil(float(height_field.max()) - base_y)))

    plinth_rows = base_y + 1
    inradius = max(inradius_of(footprint), deepest_plinth_inradius(plinth_solid, base_y))

    if args.wrap_radius > 0:
        plinth_peak_radius, plinth_peak_row = plinth_reach_profile(
            plinth_solid, base_y, args.wrap_radius, args.wrap_taper,
        )
        plinth_peak_radius = plinth_peak_radius or None
        effective_bulge = max(args.bulge, (plinth_peak_radius or 0.0) - args.top_radius)
    else:
        plinth_peak_radius, plinth_peak_row = None, 0
        effective_bulge = args.bulge
    depth = pod_depth(inradius, args.top_radius, effective_bulge, args.max_depth)
    offsets = curve_offsets(depth, args.curve_amount, args.curve_angle, args.curve_twist)

    pod_height = max(plinth_rows, depth)
    shift_y = pod_height - plinth_rows

    if plinth_peak_radius is not None:
        belly_layer = (pod_height - 1) - (shift_y + plinth_peak_row)
        belly_t = belly_layer / max(depth - 1, 1)
    else:
        belly_t = BELLY_T
    profile = radius_profile(
        inradius, args.top_radius, args.bulge, depth, plinth_peak_radius, belly_t,
    )

    geoid_field = None
    if args.geoid_amount > 0:
        geoid_field = patch_noise_3d(
            (footprint.shape[0], pod_height, footprint.shape[1]),
            args.geoid_cell, args.geoid_salt,
        ) * 2.0 - 1.0

    plinth_geoid_field = (
        geoid_field[:, shift_y:shift_y + plinth_rows, :] if geoid_field is not None else None
    )
    plinth_shell = plinth_wrap(
        plinth_solid, plinth_interior_air, base_y, args.wrap_radius,
        args.geoid_amount, plinth_geoid_field, args.wrap_smoothing, offsets,
        args.wrap_taper,
    )
    cut_reference = (
        cut_talus_reference(
            masks["solid"], base_y, margin, args.cut_talus_radius, args.cut_talus_taper,
        )
        if args.cut_talus_radius > 0 else None
    )
    cut_talus_shell = plinth_wrap(
        plinth_solid, plinth_interior_air, cut_reference, args.cut_talus_radius,
        args.geoid_amount, plinth_geoid_field, args.cut_talus_smoothing,
        taper=args.cut_talus_taper,
    )
    pod = build_pod(
        footprint, plinth_rows, depth, profile, args.smoothing, offsets, args.roundness,
        args.side_bulge, args.geoid_amount, geoid_field,
    )
    if height_field is not None and np.any(np.round(height_field - base_y) != 0):
        if rise_rows > 0:
            pod = np.pad(pod, ((0, 0), (0, rise_rows), (0, 0)))
        pod = drape_to_height(pod, base_y, height_field)
        pod_y0, pod_y1 = shift_y, min(pod.shape[1], shift_y + plinth_solid.shape[1])
        if pod_y1 > pod_y0:
            pod[:, pod_y0:pod_y1, :] &= (
                ~plinth_solid[:, :pod_y1 - pod_y0, :]
                & ~plinth_interior_air[:, :pod_y1 - pod_y0, :]
            )
    if has_dome:
        dome_center = (
            bubble_center_raw[0] + margin,
            bubble_center_raw[1] + shift_y,
            bubble_center_raw[2] + margin,
        )
        interior = bubble_mask(pod.shape, dome_center, bubble_radii, bubble_power)
        pod &= dilation(interior, glass_thickness)
    if args.pit_count > 0:
        protect = ndimage.binary_dilation(raw_footprint, iterations=args.pit_protect_margin)
        pod = carve_pits(
            pod, protect, args.pit_count, args.pit_min_radius, args.pit_max_radius,
            args.pit_salt,
        )
    pod = keep_largest_component(pod)
    pod_sanity_warnings(
        pod, profile, envelope.shape, args.top_radius, args.bulge, args.max_depth,
        depth, plinth_peak_radius,
    )

    extent_xz = np.argwhere(
        pod.any(axis=1) | plinth_shell.any(axis=1) | cut_talus_shell.any(axis=1),
    )
    x0 = min(margin, int(extent_xz[:, 0].min()))
    z0 = min(margin, int(extent_xz[:, 1].min()))
    x1 = max(margin + src.size[0] - 1, int(extent_xz[:, 0].max()))
    z1 = max(margin + src.size[2] - 1, int(extent_xz[:, 1].max()))
    pod = pod[x0:x1 + 1, :, z0:z1 + 1]
    footprint = footprint[x0:x1 + 1, z0:z1 + 1]
    raw_footprint = raw_footprint[x0:x1 + 1, z0:z1 + 1]
    dome_zone = dome_zone[x0:x1 + 1, z0:z1 + 1]
    plinth_shell = plinth_shell[x0:x1 + 1, :, z0:z1 + 1]
    cut_talus_shell = cut_talus_shell[x0:x1 + 1, :, z0:z1 + 1] & ~plinth_shell
    plinth_solid = plinth_solid[x0:x1 + 1, :, z0:z1 + 1]
    plinth_in_pod_frame = np.zeros_like(pod)
    pod_y0, pod_y1 = shift_y, min(pod.shape[1], shift_y + plinth_shell.shape[1])
    if pod_y1 > pod_y0:
        plinth_shell[:, :pod_y1 - pod_y0, :] &= ~pod[:, pod_y0:pod_y1, :]
        cut_talus_shell[:, :pod_y1 - pod_y0, :] &= ~pod[:, pod_y0:pod_y1, :]
        plinth_in_pod_frame[:, pod_y0:pod_y1, :] = (
            plinth_shell[:, :pod_y1 - pod_y0, :] | cut_talus_shell[:, :pod_y1 - pod_y0, :]
        )

    shift = (margin - x0, shift_y, margin - z0)
    size = (pod.shape[0], src.size[1] + shift_y, pod.shape[2])
    pod_center = np.argwhere(raw_footprint).mean(axis=0)
    block_count = save_structure(
        src, args.dst, size, shift,
        itertools.chain(
            pod_blocks(
                pod, args.soil_depth, args.grass, args.dirt, args.stone,
                None if args.no_hidden_top else raw_footprint, ground,
                footprint=dome_zone, outer_grass=outer_grass, outer_dirt=args.outer_dirt,
            ),
            vine_blocks(
                pod, args.vine_density, args.vine_length,
                pod_center, args.curve_angle, claimed=plinth_in_pod_frame,
            ),
            pod_torch_blocks(
                pod, raw_footprint, args.torch_density, args.torch_max_distance,
                args.torch_rim_depth,
            ),
            plinth_wrap_blocks(
                plinth_shell, plinth_solid, args.grass, args.dirt, args.stone,
                args.soil_depth, shift_y,
            ),
            plinth_wrap_blocks(
                cut_talus_shell, plinth_solid | plinth_shell, args.grass, args.dirt,
                args.stone, args.soil_depth, shift_y,
            ),
        ),
    )

    if args.masks:
        with open(args.masks, "wb") as output:
            np.savez_compressed(
                output, raw_footprint=raw_footprint, footprint=footprint,
                pod=pod, profile=profile,
                shift=np.asarray(shift), base_y=base_y + shift_y,
            )

    ground_names = ", ".join(ground[0]) if ground else "none"
    print(f"size={size} blocks={block_count} pod={int(pod.sum())} ground=[{ground_names}]")
    print(
        f"footprint={int(footprint.sum())} depth={depth} "
        f"radius={profile[0]:.1f}->{profile.max():.1f}->{profile[-1]:.1f}"
    )

    if args.summary_json:
        with open(args.summary_json, "w") as output:
            json.dump({
                "size": list(size), "blocks": block_count, "pod": int(pod.sum()),
                "footprint": int(footprint.sum()), "depth": depth,
                "start_height": -(pod_height - 1), "ground": ground[0] if ground else [],
            }, output)


if __name__ == "__main__":
    main()
