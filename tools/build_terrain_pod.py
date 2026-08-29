#!/usr/bin/env python3
"""Add an organic terrain pod below an enveloped structure."""
import argparse
import math

import numpy as np
from scipy import ndimage

from structlib import Structure, save_structure
from voxel import closing, signed_distance


def base_footprint(envelope, base_y, tolerance=2):
    top = min(envelope.shape[1], base_y + tolerance + 1)
    footprint = envelope[:, base_y:top, :].any(axis=1)
    return ndimage.binary_fill_holes(closing(footprint, 2.0))


def rounded_footprint(footprint, sigma, threshold):
    if sigma <= 0:
        return footprint
    field = ndimage.gaussian_filter(footprint.astype(np.float32), sigma=sigma)
    return ndimage.binary_fill_holes((field >= threshold) | footprint)


def inradius_of(footprint):
    return float(ndimage.distance_transform_edt(footprint).max())


def smootherstep(edge0, edge1, x):
    t = np.clip((x - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * t * (t * (t * 6 - 15) + 10)


def radius_profile(inradius, top_radius, bulge, depth):
    end_radius = top_radius - inradius - 1
    peak_radius = top_radius + bulge
    t = np.linspace(0.0, 1.0, depth)
    belly_t = 0.28
    rise = smootherstep(0.0, belly_t, t)
    fall = smootherstep(belly_t, 1.0, t)
    return np.where(
        t <= belly_t,
        top_radius + bulge * rise,
        peak_radius - (peak_radius - end_radius) * fall,
    )


def pod_depth(inradius, top_radius, bulge):
    return int(round((bulge + inradius) * 2.1)) + 6


def build_pod(footprint, base_y, depth, profile, smoothing):
    field = signed_distance(footprint)
    pod = np.zeros((footprint.shape[0], base_y + depth, footprint.shape[1]), dtype=bool)
    top_y = base_y + depth - 1
    for layer, radius in enumerate(profile):
        pod[:, top_y - layer, :] = field <= radius
    if smoothing > 0:
        field3d = ndimage.gaussian_filter(pod.astype(np.float32), sigma=smoothing)
        pod = field3d >= 0.5
    return pod


def hash3(x, y, z, salt):
    return (x * 73856093 ^ y * 19349663 ^ z * 83492791 ^ salt) & 0xff


def pod_blocks(pod, soil_depth, grass, dirt, stone):
    surface_dist = ndimage.distance_transform_edt(pod)
    grass_mask = pod & ~np.pad(pod, ((0, 0), (0, 1), (0, 0)))[:, 1:, :]

    stone_variants = (stone, "minecraft:cobblestone", "minecraft:andesite")
    for x, y, z in np.argwhere(pod):
        if grass_mask[x, y, z]:
            material = grass
        elif surface_dist[x, y, z] <= soil_depth:
            material = "minecraft:coarse_dirt" if hash3(x, y, z, 1) < 60 else dirt
        else:
            material = stone_variants[hash3(x, y, z, 2) % 3]
        yield (int(x), int(y), int(z)), material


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
    parser.add_argument("--grass", default="minecraft:grass_block")
    parser.add_argument("--dirt", default="minecraft:dirt")
    parser.add_argument("--stone", default="minecraft:stone")
    parser.add_argument("--masks", help="optional compressed NumPy debug file")
    args = parser.parse_args()

    src = Structure(args.src)
    masks = np.load(args.envelope_masks)
    envelope = masks["envelope"]
    base_y = int(masks["base_y"])
    if envelope.shape != src.size:
        parser.error("envelope masks do not match the source NBT")

    raw_footprint = base_footprint(envelope, base_y)
    if "glass_dome" in masks and masks["glass_dome"].any():
        glass_ring = masks["glass_dome"][:, base_y, :]
        raw_footprint = ndimage.binary_fill_holes(
            closing(raw_footprint | glass_ring, 2.0),
        )
    if min(args.top_radius, args.bulge, args.rounding) < 0:
        parser.error("radii must be non-negative")
    if not 0 < args.rounding_threshold < 1:
        parser.error("rounding threshold must be between 0 and 1")

    margin = math.ceil(args.top_radius + args.bulge + 2 * args.rounding + 2 * args.smoothing) + 2
    raw_footprint = np.pad(raw_footprint, margin)
    footprint = rounded_footprint(
        raw_footprint, args.rounding, args.rounding_threshold,
    )
    inradius = inradius_of(footprint)
    depth = pod_depth(inradius, args.top_radius, args.bulge)
    profile = radius_profile(inradius, args.top_radius, args.bulge, depth)
    pod = build_pod(footprint, base_y, depth, profile, args.smoothing)

    pod_xz = np.argwhere(pod.any(axis=1))
    x0 = min(margin, int(pod_xz[:, 0].min()))
    z0 = min(margin, int(pod_xz[:, 1].min()))
    x1 = max(margin + src.size[0] - 1, int(pod_xz[:, 0].max()))
    z1 = max(margin + src.size[2] - 1, int(pod_xz[:, 1].max()))
    pod = pod[x0:x1 + 1, :, z0:z1 + 1]
    footprint = footprint[x0:x1 + 1, z0:z1 + 1]
    raw_footprint = raw_footprint[x0:x1 + 1, z0:z1 + 1]

    shift = (margin - x0, depth, margin - z0)
    size = (pod.shape[0], src.size[1] + depth, pod.shape[2])
    block_count = save_structure(
        src, args.dst, size, shift,
        pod_blocks(
            pod, args.soil_depth, args.grass, args.dirt, args.stone,
        ),
    )

    if args.masks:
        with open(args.masks, "wb") as output:
            np.savez_compressed(
                output, raw_footprint=raw_footprint, footprint=footprint,
                pod=pod, profile=profile,
                shift=np.asarray(shift), base_y=base_y + depth,
            )

    print(f"size={size} blocks={block_count} pod={int(pod.sum())}")
    print(
        f"footprint={int(footprint.sum())} depth={depth} "
        f"radius={profile[0]:.1f}->{profile.max():.1f}->{profile[-1]:.1f}"
    )


if __name__ == "__main__":
    main()
