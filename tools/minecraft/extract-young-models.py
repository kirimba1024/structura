import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument('--mappings', type=Path, required=True)
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
args = parser.parse_args()
client = args.minecraft / 'versions/1.21.1/1.21.1.jar'
metadata = json.loads(client.with_suffix('.json').read_text())
for path, key in [(client, 'client'), (args.mappings, 'client_mappings')]:
    if hashlib.sha1(path.read_bytes()).hexdigest() != metadata['downloads'][key]['sha1']:
        raise ValueError(f'Incorrect Minecraft input: {path}')
mapping = args.mappings.read_text()
classes = dict(re.findall(r'^net.minecraft.client.model.(\w+) -> (\w+):', mapping, re.M))
section = mapping.split('net.minecraft.client.model.geom.ModelLayers ->')[1].split('\nnet.')[0]
fields = dict(re.findall(r'ModelLayerLocation (\w+) -> (\w+)', section))
catalog = Path(__file__).resolve().parents[2] / 'Modules/Engine/Assets/Sources/ObjectModels.json'
data = json.loads(catalog.read_text())
kinds = 'armadillo axolotl bee camel cat chicken cow dolphin donkey drowned fox goat hoglin horse husk llama mooshroom mule ocelot panda pig piglin polar_bear rabbit sheep sniffer strider trader_llama turtle villager wolf zoglin zombie zombie_horse zombie_villager zombified_piglin'.split()
aliases = {'mooshroom': 'Cow', 'mule': 'ChestedHorse', 'donkey': 'ChestedHorse', 'husk': 'Zombie', 'zoglin': 'Hoglin', 'zombie_horse': 'Horse', 'zombified_piglin': 'Piglin', 'trader_llama': 'Llama'}
requests = {}
for kind in kinds:
    entry = data['creatures'].get(kind)
    name = aliases.get(kind, ''.join(word.title() for word in kind.split('_'))) + 'Model'
    if not entry or name not in classes:
        continue
    layer = entry['layer']
    if layer == 'MOOSHROOM':
        layer = 'COW'
    for suffix in ['', '_INNER_ARMOR', '_OUTER_ARMOR', '_FUR', '_COLLAR', '_SADDLE']:
        source = layer + suffix
        if source in fields:
            model = classes['HumanoidModel'] if suffix.endswith('_ARMOR') else classes[name]
            requests[source + '_BABY'] = f'{source}_BABY={model}={fields[source]}'
libraries = [args.minecraft / 'libraries' / item['downloads']['artifact']['path'] for item in metadata['libraries'] if 'artifact' in item.get('downloads', {})]
with tempfile.TemporaryDirectory(prefix='structura-young-') as directory:
    subprocess.run(['javac', '-d', directory, *[str(Path(__file__).with_name(name)) for name in ['ExtractNativeModels.java', 'ExtractYoungModels.java']]], check=True)
    classpath = os.pathsep.join(map(str, [directory, client, *[path for path in libraries if path.is_file()]]))
    result = subprocess.run(['java', '-cp', classpath, 'dev.structura.tools.ExtractYoungModels', *requests.values()], cwd=directory, text=True, capture_output=True)
    print(result.stderr)
    if result.returncode:
        print(result.stdout[-6000:])
        raise RuntimeError('Young model extraction failed')
    extracted = json.loads(result.stdout[result.stdout.index('{"models"'):])
    models = extracted['models']
def extent(model):
    return [max(p[i] for face in model for p in face)-min(p[i] for face in model for p in face) for i in range(3)]
for key in list(models):
    base = data['models'].get(key.removesuffix('_BABY'))
    if base and not any(a < b*0.9 for a, b in zip(extent(models[key]), extent(base))):
        models.pop(key)
for key in list(data['models']):
    if key.endswith('_BABY'):
        data['models'].pop(key)
data['models'].update(models)
data['parts'].update({key: value for key, value in extracted['parts'].items() if key in models})
if 'COW_BABY' in models:
    data['models']['MOOSHROOM_BABY'] = models['COW_BABY']
    data['parts']['MOOSHROOM_BABY'] = extracted['parts']['COW_BABY']
catalog.write_text(json.dumps(data, separators=(',', ':'), sort_keys=True) + '\n')
print(len(models), 'young model layers')
