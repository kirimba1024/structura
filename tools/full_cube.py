"""Lookup for whether a block's default shape is a full [0,0,0]-[16,16,16]
cube, derived from real blockstate/model data by build_full_cube_list.py."""
import json
from pathlib import Path

DATA_PATH = Path(__file__).resolve().parent / "data/full_cube_blocks.json"
_table = json.loads(DATA_PATH.read_text())


def is_full_cube_shape(name):
    return _table.get(name, False)
