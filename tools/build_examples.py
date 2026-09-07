"""Rebuild the small packaged examples from authored geometry and existing showcases."""

import argparse
import hashlib
import json
from pathlib import Path

from amulet_nbt import IntTag, StringTag
from structura_core import Structure
from structura_core.nbt import write_root
from structura_render.entities import SUPPORTED_ENTITY_TYPES

from structure_builder import StructureBuilder, message, sign_nbt

ROOT = Path(__file__).resolve().parent.parent
CATALOG_VERSION = 4903


def demo(path):
    builder = StructureBuilder((15, 10, 13))

    def put(x, y, z, state, **props):
        builder.put((x, y, z), f'minecraft:{state}', props)

    for x in range(15):
        for z in range(13):
            put(x, 0, z, 'grass_block', snowy='false')
    for x in range(3, 10):
        for z in range(2, 9):
            put(x, 0, z, 'oak_planks')
            for y in range(1, 5):
                if x in (3, 9) and z in (2, 8):
                    put(x, y, z, 'oak_log', axis='y')
                elif x in (3, 9) or z in (2, 8):
                    put(x, y, z, 'stone_bricks')
    for y in (2, 3):
        for x in (4, 8):
            put(x, y, 8, 'glass')
        for z in (4, 6):
            put(9, y, z, 'glass')
    for y, half in ((1, 'lower'), (2, 'upper')):
        put(6, y, 8, 'oak_door', facing='south', half=half, hinge='left', open='false', powered='false')
    for x in range(2, 11):
        roof_y = 5 + min(x - 2, 10 - x)
        for z in range(1, 10):
            if x == 6:
                put(x, roof_y, z, 'oak_slab', type='bottom', waterlogged='false')
            else:
                put(x, roof_y, z, 'oak_stairs', facing='east' if x < 6 else 'west', half='bottom', shape='straight', waterlogged='false')
        if 3 <= x <= 9:
            for z in (2, 8):
                for y in range(5, roof_y):
                    put(x, y, z, 'oak_planks')
    for x in range(5, 8):
        for z in range(9, 13):
            put(x, 0, z, 'gravel')
    for x in range(11, 14):
        for z in range(3, 7):
            put(x, 0, z, 'water', level='0')
    for y in range(1, 5):
        put(1, y, 8, 'oak_log', axis='y')
    for x in range(3):
        for z in range(7, 10):
            for y in (4, 5):
                put(x, y, z, 'oak_leaves', distance='1', persistent='true', waterlogged='false')
    put(1, 6, 8, 'oak_leaves', distance='1', persistent='true', waterlogged='false')
    put(10, 1, 8, 'chest', facing='south', type='single', waterlogged='false')
    put(3, 1, 11, 'poppy')
    put(9, 1, 11, 'dandelion')
    text = sign_nbt(message(('STRUCTURA', 'Привет, мир!', 'Core + Render', '0123456789')))
    text['id'] = StringTag('minecraft:sign')
    builder.put((4, 1, 10), 'minecraft:oak_sign', {'rotation': 0, 'waterlogged': 'false'}, text)
    builder.save(path)


def catalog(source, output):
    root = Structure(source)._root
    root['DataVersion'] = IntTag(CATALOG_VERSION)
    for block in root['blocks']:
        nbt = block.get('nbt')
        if nbt is None or 'id' in nbt:
            continue
        name = str(root['palette'][int(block['state'])]['Name'])
        if name.endswith(('_hanging_sign', '_wall_hanging_sign')):
            kind = 'hanging_sign'
        elif name.endswith('_sign'):
            kind = 'sign'
        elif name.endswith('_banner'):
            kind = 'banner'
        elif name == 'minecraft:decorated_pot':
            kind = 'decorated_pot'
        else:
            raise ValueError(f'fixture needs an explicit block entity ID: {name}')
        nbt['id'] = StringTag(f'minecraft:{kind}')
    write_root(root, output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=ROOT / 'libs/structura-render/src/structura_render/data/examples')
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    demo(args.output / 'demo.nbt')
    catalog(ROOT / 'sources/block_gallery/block_gallery.nbt', args.output / 'blocks.nbt')
    catalog(ROOT / 'sources/render_probe/render_probe.nbt', args.output / 'entities.nbt')
    entities = Structure(args.output / 'entities.nbt')
    kinds = {str(entity['nbt']['id']).removeprefix('minecraft:') for entity in entities.entities}
    if kinds != SUPPORTED_ENTITY_TYPES:
        raise ValueError(f'entity showcase differs from supported types: {sorted(kinds ^ SUPPORTED_ENTITY_TYPES)}')
    coverage = {'catalog_minecraft_version': '26.2', 'catalog_data_version': CATALOG_VERSION,
                'catalog_kind': 'render test fixtures, including legacy aliases and technical entity markers',
                'excluded_blocks': ['minecraft:air', 'minecraft:cave_air', 'minecraft:void_air'],
                'blockstate_files_in_reference': 1198, 'entity_types': len(kinds), 'files': {}}
    for name in ('demo.nbt', 'blocks.nbt', 'entities.nbt'):
        path = args.output / name
        src = Structure(path)
        coverage['files'][name] = {'bytes': path.stat().st_size, 'sha256': hashlib.sha256(path.read_bytes()).hexdigest(),
                                  'size': src.size, 'blocks': len(src.present), 'states': len(src.palette),
                                  'block_ids': len({state.split('[')[0] for state in src.palette}), 'entities': len(src.entities)}
    (args.output / 'coverage.json').write_text(json.dumps(coverage, indent=2) + '\n')
    print(json.dumps(coverage, indent=2))


if __name__ == '__main__':
    main()
