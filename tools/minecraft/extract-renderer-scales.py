import argparse
import hashlib
import json
from pathlib import Path
import tempfile

from client_probe import JavaCapture

parser = argparse.ArgumentParser(description='Capture the scale stage of every living renderer from the installed Minecraft 1.21.1 client without a window or world')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
capture = JavaCapture(args.minecraft, args.output, 'Native renderer scale capture')
source = Path(__file__).with_name('ExtractRendererScales.java')
output = capture.output

provenance = {
    'minecraft': '1.21.1', 'client_sha256': capture.client_sha256,
    'source_sha256': hashlib.sha256(source.read_bytes()).hexdigest(), 'processes': capture.processes,
    'scope': 'LivingEntityRenderer.scale of every registered living renderer created by its own provider with a model-only context; entity state fixed to the listed variants at partial tick 0; no Minecraft window, server, world or simulation',
}
try:
    with tempfile.TemporaryDirectory(prefix='structura-renderer-scales-') as temporary:
        directory = Path(temporary)
        classpath = capture.prepare_classpath(directory)
        javac, java = capture.tools('javac', 'java')
        capture.run([javac, '-nowarn', '-cp', classpath, '-d', str(directory), str(source.resolve())], directory, 'compile.log')
        capture.run([java, '-cp', classpath, 'ExtractRendererScales'], directory, 'capture.log')
        text = (output / 'capture.log').read_text().split('RENDERER_SCALES=', 1)[1]
        native, _ = json.JSONDecoder().raw_decode(text)
        types = native['types']
        expected = {'minecraft:villager': ['adult', 'baby'], 'minecraft:strider': ['adult', 'baby'], 'minecraft:wither': ['invul-0', 'invul-1', 'invul-110', 'invul-220'],
                    'minecraft:phantom': ['size-0', 'size-1', 'size-5', 'size-64'], 'minecraft:slime': ['size-1', 'size-2', 'size-4', 'size-127'],
                    'minecraft:magma_cube': ['size-1', 'size-2', 'size-4', 'size-127'], 'minecraft:player#wide': ['default'], 'minecraft:player#slim': ['default']}
        if native['version'] != '1.21.1' or native['failures'] or len(types) != 84 or any(sorted(types[key]['scale']) != sorted(value) for key, value in expected.items()):
            raise ValueError('Incomplete native renderer scale capture')
        native['client_sha256'] = provenance['client_sha256']
        native['scope'] = provenance['scope']
        (output / 'NativeRendererScales.json').write_text(json.dumps(native, separators=(',', ':'), sort_keys=True) + '\n')
        provenance['fixture_sha256'] = hashlib.sha256((output / 'NativeRendererScales.json').read_bytes()).hexdigest()
finally:
    (output / 'provenance.json').write_text(json.dumps(provenance, indent=2, sort_keys=True) + '\n')
print(f'Captured {len(types)} native renderer scale stages in {output}')
