#!/usr/bin/env python3
"""Thin stone safety pad under an enveloped structure, for underground placement."""
import argparse

import numpy as np

from build_terrain_pod import base_footprint
from structlib import Structure, save_structure


def pad_blocks(pad, stone):
    stone_variants = (stone, "minecraft:cobblestone", "minecraft:andesite")
    for x, y, z in np.argwhere(pad):
        salt = (x * 73856093 ^ y * 19349663 ^ z * 83492791) & 0xff
        yield (int(x), int(y), int(z)), stone_variants[salt % 3]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("src", help="enveloped Structure NBT")
    parser.add_argument("dst")
    parser.add_argument("--envelope-masks", required=True)
    parser.add_argument("--thickness", type=int, default=3)
    parser.add_argument("--stone", default="minecraft:stone")
    args = parser.parse_args()

    src = Structure(args.src)
    masks = np.load(args.envelope_masks)
    envelope = masks["envelope"]
    base_y = int(masks["base_y"])
    if envelope.shape != src.size:
        parser.error("envelope masks do not match the source NBT")

    footprint = base_footprint(envelope, base_y)
    pad = np.zeros((footprint.shape[0], base_y + args.thickness, footprint.shape[1]), dtype=bool)
    for layer in range(args.thickness):
        pad[:, base_y + args.thickness - 1 - layer, :] = footprint

    shift = (0, args.thickness, 0)
    size = (pad.shape[0], src.size[1] + args.thickness, pad.shape[2])
    block_count = save_structure(src, args.dst, size, shift, pad_blocks(pad, args.stone))
    print(f"size={size} blocks={block_count} pad={int(pad.sum())}")


if __name__ == "__main__":
    main()
