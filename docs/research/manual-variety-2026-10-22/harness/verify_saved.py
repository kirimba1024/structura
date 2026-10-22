import argparse
import gzip
import importlib.util
import json
import struct
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('--repo', type=Path, required=True)
parser.add_argument('--files', type=Path, default=Path(__file__).resolve().parent)
args = parser.parse_args()
spec = importlib.util.spec_from_file_location('nbt_reader', args.repo / 'tools/world_contracts.py')
nbt = importlib.util.module_from_spec(spec)
spec.loader.exec_module(nbt)
folder = args.files
chest = nbt.decode(gzip.decompress((folder / 'selected-chest.nbt').read_bytes()))
object_nbt = chest['blocks'][1][1][0]['nbt'][1]
inner_item = object_nbt['Items'][1][1][0]['tag'][1]['BlockEntityTag'][1]['Items'][1][1][0]
player = nbt.decode(gzip.decompress((folder / 'saved-player.dat').read_bytes()))
foreign = player['Foreign'][1]
inventory = player['Inventory'][1][1]
ender = player['EnderItems'][1][1]
glb = (folder / 'House α with spaces.glb').read_bytes()
stl = (folder / 'House α with spaces.stl').read_bytes()
obj = (folder / 'House α with spaces.obj').read_text()
materials = [line.removeprefix('mtllib ') for line in obj.splitlines() if line.startswith('mtllib ')]
checks = {
    'selection_is_exactly_one_cell': chest['size'] == (9, (3, [1, 1, 1])),
    'chest_foreign_long': object_nbt['CustomChest'] == (4, 99),
    'nested_count_stays_byte': inner_item['Count'] == (1, 7),
    'nested_foreign_short': inner_item['Foreign'] == (2, 1234),
    'player_position_double_bits': player['Pos'] == (9, (6, [struct.pack('>d', n) for n in [-20.125, 82.5, 9.25]])),
    'player_foreign_exact_long': foreign['exact'] == (4, 9007199254740993),
    'player_foreign_empty_list_type': foreign['empty'] == (9, (4, [])),
    'player_foreign_bytes': foreign['bytes'] == (7, [0, -128, -1]),
    'player_inventory_types': [(item['Slot'], item['id'], item['count']) for item in inventory] == [
        ((1, 3), (8, 'minecraft:stone'), (3, 7)),
        ((1, 103), (8, 'minecraft:iron_helmet'), (3, 1)),
        ((1, -106), (8, 'minecraft:shield'), (3, 1))],
    'player_ender_items_kept': len(ender) == 1 and ender[0]['id'] == (8, 'minecraft:diamond') and ender[0]['count'] == (3, 11),
    'glb_header_and_length': glb[:4] == b'glTF' and len(glb) == struct.unpack('<I', glb[8:12])[0],
    'stl_triangle_length': len(stl) > 84 and len(stl) == 84 + struct.unpack('<I', stl[80:84])[0] * 50,
    'obj_material_references_exist': bool(materials) and all((folder / name).is_file() for name in materials),
    'vox_header': (folder / 'House α with spaces.vox').read_bytes()[:4] == b'VOX ',
}
(folder / 'independent-verification.json').write_text(json.dumps(checks, indent=2) + '\n')
print(json.dumps({'passed': sum(checks.values()), 'total': len(checks), 'failed': [name for name, value in checks.items() if not value]}))
raise SystemExit(0 if all(checks.values()) else 1)
