#!/usr/bin/env python3
"""Remove minecraft:snow (the thin, weather-driven snow layer) from a
structure so it isn't stuck looking snow-biome-specific everywhere it
spawns. minecraft:snow_block, minecraft:ice/packed_ice/blue_ice are left
alone -- a deliberately placed solid block or frozen water is an authored
choice, not a coat of weather that happened to be on when the build was
captured; structures with those stay snow/cold-biome-only by their own
palette, same as before."""
import argparse

from structura_core import Structure, save_structure


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("src")
    parser.add_argument("dst")
    args = parser.parse_args()

    src = Structure(args.src)
    snow = [pos for pos, idx in src.present.items() if src.palette[idx] == "minecraft:snow"]
    replacements = [(pos, "minecraft:air") for pos in snow]

    block_count = save_structure(src, args.dst, src.size, replacements=replacements)
    print(f"blocks={block_count} snow_layers_removed={len(snow)}")


if __name__ == "__main__":
    main()
