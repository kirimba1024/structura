import json
from pathlib import Path
import subprocess
import tempfile

from client_probe import InstalledClient

root = Path(__file__).resolve().parents[2]
minecraft = Path.home() / 'Library/Application Support/minecraft'
client = InstalledClient(minecraft, '1.21.1', 3955)
catalog = json.loads((root / 'Modules/Engine/Formats/Sources/BlockStates.json').read_text())['blocks']
with tempfile.TemporaryDirectory(prefix='structura-legacy-') as directory:
    classpath = client.classpath(Path(directory))
    subprocess.run(['javac', '-J-Xmx256m', '-cp', classpath, '-d', directory, str(Path(__file__).with_name('ExtractLegacyStates.java'))], check=True)
    output = Path(directory) / 'states.json'
    context_file = Path(directory) / 'context.json'
    subprocess.run(['java', '-Xmx512m', '-XX:ActiveProcessorCount=2', '-Djava.awt.headless=true', '-cp', classpath, 'dev.structura.tools.ExtractLegacyStates', str(output), str(context_file)], cwd=directory, check=True)
    context = json.loads(context_file.read_text())
    states = json.loads(output.read_text())
fixture = root / 'Modules/Engine/Formats/Tests/Fixtures/NativeLegacyContext.json'
if context['states'] != json.loads(fixture.read_text()):
    raise ValueError('Native legacy context differs from the independently captured fixture')
for key, state in context['states'].items():
    if key.startswith('leaf:'):
        _, number, data = key.split(':')
        states[str(int(number) * 16 + int(data))] = state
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

def identifier(state):
    name = state['Name']
    definition = catalog[name]
    properties = {**definition['defaults'], **state.get('Properties', {})}
    if any(value not in definition['properties'][key] for key, value in properties.items()):
        raise ValueError('Invalid native legacy context')
    return name + ('[' + ','.join(key + '=' + properties[key] for key in sorted(properties)) + ']' if properties else '')

(root / 'Modules/Engine/Formats/Sources/LegacyContext.json').write_text(json.dumps({'names': context['names'], 'heads': {key: identifier(value) for key, value in context['states'].items() if key.startswith('skull:')}, 'incomplete': {key: identifier(value) for key, value in context['states'].items() if key.startswith('incomplete:') and value['Name'] != 'minecraft:air'}}, sort_keys=True, separators=(',', ':')) + '\n')
print(len(context['states']), 'native context cases')
