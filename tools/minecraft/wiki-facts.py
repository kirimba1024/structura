import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import sys


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
from dev_runs import run_steps


def verify(output):
    facts = {kind: json.loads((output / (kind + '.json')).read_text()) for kind in ['blocks', 'items', 'entities', 'effects']}
    checks = [facts['blocks']['minecraft:stone']['hardness'] == 1.5,
              facts['blocks']['minecraft:stone']['correctToolRequired'] is True,
              facts['blocks']['minecraft:dirt']['correctToolRequired'] is False,
              facts['blocks']['minecraft:oak_log']['correctToolRequired'] is False,
              facts['blocks']['minecraft:obsidian']['blastResistance'] == 1200,
              facts['blocks']['minecraft:bedrock']['hardness'] == -1,
              facts['blocks']['minecraft:torch']['light'] == 14,
              facts['blocks']['minecraft:brain_coral_wall_fan']['lootTable'] == 'minecraft:blocks/brain_coral_fan',
              facts['blocks']['minecraft:dead_brain_coral_wall_fan']['lootTable'] == 'minecraft:blocks/dead_brain_coral_fan',
              facts['blocks']['minecraft:oak_planks']['canCatchFire'] is True,
              facts['blocks']['minecraft:oak_slab']['canCatchFire'] is True,
              facts['blocks']['minecraft:oak_fence_gate']['canCatchFire'] is True,
              facts['blocks']['minecraft:oak_door']['canCatchFire'] is False,
              facts['blocks']['minecraft:oak_trapdoor']['canCatchFire'] is False,
              facts['blocks']['minecraft:oak_button']['canCatchFire'] is False,
              facts['blocks']['minecraft:oak_pressure_plate']['canCatchFire'] is False,
              facts['blocks']['minecraft:crimson_fence_gate']['canCatchFire'] is False,
              facts['items']['minecraft:diamond_pickaxe']['durability'] == 1561,
              facts['items']['minecraft:ender_pearl']['stack'] == 16,
              facts['entities']['minecraft:skeleton']['baseHealth'] == 20]
    if not all(checks):
        raise ValueError('Native Wiki fact capture did not match the independent sanity values')
    print(json.dumps({key: len(value) for key, value in facts.items()}, sort_keys=True))
    return 0

def main():
    parser = argparse.ArgumentParser(description='Read default Wiki facts from the installed Java 1.21.1 registries without a world or window')
    parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
    parser.add_argument('--verify', type=Path, help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.verify is not None:
        return verify(args.verify)
    client = args.minecraft / 'versions/1.21.1/1.21.1.jar'
    metadata = json.loads(client.with_suffix('.json').read_text())
    expected = next(p['clientSHA256'] for p in json.loads((ROOT / 'Modules/Engine/Assets/Sources/CreativeCatalogs.json').read_text()) if p['version'] == '1.21.1')
    if hashlib.sha256(client.read_bytes()).hexdigest() != expected:
        raise ValueError('The installed client differs from the selected Wiki profile')
    libraries = [args.minecraft / 'libraries' / v['downloads']['artifact']['path'] for v in metadata['libraries'] if 'artifact' in v.get('downloads', {})]
    libraries = [p for p in libraries if p.is_file()]
    output = ROOT / 'build/dev/wiki-native'
    classes = output / 'classes'
    classes.mkdir(parents=True, exist_ok=True)
    classpath = os.pathsep.join(map(str, [classes, client, *libraries]))
    java = shutil.which('java')
    javac = shutil.which('javac')
    if not java or not javac:
        raise ValueError('Installed Java with javac is required; nothing was downloaded')
    source = Path(__file__).with_name('ExtractWikiFacts.java')
    steps = [
        ('compile-wiki-facts', [javac, '-J-Xmx256m', '-cp', classpath, '-d', str(classes), str(source)], []),
        ('read-wiki-facts', [java, '-Xmx384m', '-XX:ActiveProcessorCount=2', '-Djava.awt.headless=true', '-cp', classpath,
                             'dev.structura.tools.ExtractWikiFacts', str(output)], []),
        ('verify-wiki-facts', [sys.executable, str(Path(__file__).resolve()), '--verify', str(output)], []),
    ]
    try:
        return run_steps(ROOT, 'wiki-native-facts 1.21.1', lambda _: steps)
    finally:
        shutil.rmtree(classes)


if __name__ == '__main__':
    raise SystemExit(main())
