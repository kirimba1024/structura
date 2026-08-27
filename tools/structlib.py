#!/usr/bin/env python3
"""
Shared helpers for reading/writing vanilla Structure NBT
(data/<ns>/structure/*.nbt), used by convert_legacy.py, analyze.py, and the
check_*.py diagnostics. One place for the file format, so the diagnostic
scripts can't drift out of sync with what the converter actually writes.
"""
from amulet_nbt import load as load_nbt

AIR_NAMES = {"minecraft:air", "minecraft:cave_air", "minecraft:void_air"}


class Structure:
    """A loaded structure NBT, indexed for easy lookup.

    size: (x, y, z)
    palette: list of blockstate name strings, in palette order
    present: {pos: palette_index} for every EXPLICITLY listed cell
             (air included, if the converter placed it explicitly)
    """

    def __init__(self, path):
        nbt = load_nbt(path, compressed=True)
        root = nbt.compound
        self.size = tuple(int(v.py_data) for v in root["size"])
        self.palette = [str(p["Name"]) for p in root["palette"]]
        self.palette_raw = list(root["palette"])  # full compounds, with Properties
        self.present = {}
        for b in root["blocks"]:
            p = b["pos"]
            pos = (int(p[0].py_data), int(p[1].py_data), int(p[2].py_data))
            self.present[pos] = int(b["state"].py_data)

    def name_at(self, pos):
        idx = self.present.get(pos)
        return None if idx is None else self.palette[idx]

    def is_air(self, pos):
        name = self.name_at(pos)
        return name in AIR_NAMES if name is not None else False

    def solid_positions(self):
        """Positions of every explicitly-listed non-air block."""
        return {pos for pos, idx in self.present.items() if self.palette[idx] not in AIR_NAMES}
