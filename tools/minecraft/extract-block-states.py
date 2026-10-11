import hashlib
import json
from pathlib import Path
import os
import subprocess
import tempfile

minecraft = Path.home() / 'Library/Application Support/minecraft'
client = minecraft / 'versions/1.21.1/1.21.1.jar'
metadata = json.loads(client.with_suffix('.json').read_text())
if hashlib.sha1(client.read_bytes()).hexdigest() != metadata['downloads']['client']['sha1']:
    raise ValueError('Minecraft client checksum mismatch')
libraries = [minecraft / 'libraries' / item['downloads']['artifact']['path'] for item in metadata['libraries'] if 'artifact' in item.get('downloads', {})]
classpath = os.pathsep.join(str(p) for p in [client, *libraries] if p.is_file())
with tempfile.TemporaryDirectory(prefix='structura-blocks-') as directory:
    subprocess.run(['java', '-cp', classpath, 'net.minecraft.data.Main', '--reports', '--output', directory], cwd=directory, check=True)
    report = json.loads((Path(directory) / 'reports/blocks.json').read_text())
    blocks = {name: {'defaults': next(state.get('properties', {}) for state in entry['states'] if state.get('default')), 'properties': entry.get('properties', {})} for name, entry in report.items()}
output = Path(__file__).resolve().parents[2] / 'Modules/Engine/Formats/Sources/BlockStates.json'
output.write_text(json.dumps({'version': '1.21.1', 'dataVersion': 3955, 'blocks': blocks}, sort_keys=True, separators=(',', ':'))+'\n')
print(len(blocks), 'block definitions')
