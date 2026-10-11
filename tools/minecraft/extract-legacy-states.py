import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
minecraft = Path.home() / 'Library/Application Support/minecraft'
client = minecraft / 'versions/1.21.1/1.21.1.jar'
metadata = json.loads(client.with_suffix('.json').read_text())
if hashlib.sha1(client.read_bytes()).hexdigest() != metadata['downloads']['client']['sha1']:
    raise ValueError('Minecraft client checksum mismatch')
libraries = [minecraft / 'libraries' / item['downloads']['artifact']['path'] for item in metadata['libraries'] if 'artifact' in item.get('downloads', {})]
classpath = os.pathsep.join(str(p) for p in [client, *libraries] if p.is_file())
catalog = json.loads((root / 'Modules/Engine/Formats/Sources/BlockStates.json').read_text())['blocks']
with tempfile.TemporaryDirectory(prefix='structura-legacy-') as directory:
    subprocess.run(['javac', '-cp', classpath, '-d', directory, str(Path(__file__).with_name('ExtractLegacyStates.java'))], check=True)
    output = Path(directory) / 'states.json'
    subprocess.run(['java', '-cp', directory + os.pathsep + classpath, 'dev.structura.tools.ExtractLegacyStates', str(output)], cwd=directory, check=True)
    states = json.loads(output.read_text())
result = {}
for number, state in states.items():
    name = state['Name']
    if name not in catalog:
        continue
    block = catalog[name]
    properties = {**block['defaults'], **state.get('Properties', {})}
    if any(key not in block['properties'] or value not in block['properties'][key] for key, value in properties.items()):
        continue
    suffix = '[' + ','.join(key + '=' + properties[key] for key in sorted(properties)) + ']' if properties else ''
    result[number] = name + suffix
(root / 'Modules/Engine/Formats/Sources/LegacyStates.json').write_text(json.dumps(result, sort_keys=True, separators=(',', ':')) + '\n')
print(len(result), 'verified legacy states')
