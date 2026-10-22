import hashlib
import json
from pathlib import Path
import os
import subprocess
import tempfile
import zipfile

def definitions(report):
    blocks = {name: {'defaults': next(state.get('properties', {}) for state in entry['states'] if state.get('default')), 'properties': entry.get('properties', {})} for name, entry in report.items()}
    types = {}
    for name, entry in report.items():
        definition = entry['definition']
        blocks[name]['type'] = definition['type']
        kind = definition['type'].removeprefix('minecraft:')
        if kind == 'piglinwallskull':
            kind = 'wall_skull'
            definition = dict(definition, kind='piglin')
        types.setdefault(kind, []).append((name, definition))
    families = [('torch', 'wall_torch', 'particle_options', 'floor'),
                ('redstone_torch', 'redstone_wall_torch', None, 'floor'),
                ('standing_sign', 'wall_sign', 'wood_type', 'floor'),
                ('ceiling_hanging_sign', 'wall_hanging_sign', 'wood_type', 'ceiling'),
                ('banner', 'wall_banner', 'color', 'floor'),
                ('skull', 'wall_skull', 'kind', 'floor'),
                ('wither_skull', 'wither_wall_skull', None, 'floor'),
                ('player_head', 'player_wall_head', None, 'floor')]
    for standing, wall, key, mount in families:
        floors = {entry[key] if key else None: name for name, entry in types.get(standing, [])}
        walls = {entry[key] if key else None: name for name, entry in types.get(wall, [])}
        if floors.keys() != walls.keys():
            raise ValueError('Incomplete placement family: '+standing)
        for value, floor in floors.items():
            variants = {mount: floor, 'wall': walls[value]}
            for name in variants.values():
                blocks[name]['variants'] = variants
    return blocks


def main():
    minecraft = Path.home() / 'Library/Application Support/minecraft'
    client = minecraft / 'versions/1.21.1/1.21.1.jar'
    metadata = json.loads(client.with_suffix('.json').read_text())
    if hashlib.sha1(client.read_bytes()).hexdigest() != metadata['downloads']['client']['sha1']:
        raise ValueError('Minecraft client checksum mismatch')
    libraries = [minecraft / 'libraries' / item['downloads']['artifact']['path'] for item in metadata['libraries'] if 'artifact' in item.get('downloads', {})]
    classpath = os.pathsep.join(str(p) for p in [client, *libraries] if p.is_file())
    with tempfile.TemporaryDirectory(prefix='structura-blocks-') as directory:
        subprocess.run(['java', '-Djava.awt.headless=true', '-cp', classpath, 'net.minecraft.data.Main', '--reports', '--output', directory], cwd=directory, check=True)
        report = json.loads((Path(directory) / 'reports/blocks.json').read_text())
    blocks = definitions(report)
    output = Path(__file__).resolve().parents[2] / 'Modules/Engine/Formats/Sources/BlockStates.json'
    with zipfile.ZipFile(client) as archive:
        replaceable = json.loads(archive.read('data/minecraft/tags/block/replaceable.json'))['values']
    if any(name.startswith('#') or name not in blocks for name in replaceable):
        raise ValueError('Replaceable tag requires known block IDs')
    output.write_text(json.dumps({'version': '1.21.1', 'dataVersion': 3955, 'blocks': blocks, 'replaceable': sorted(replaceable)}, sort_keys=True, separators=(',', ':'))+'\n')
    print(len(blocks), 'block definitions')


if __name__ == '__main__':
    main()
