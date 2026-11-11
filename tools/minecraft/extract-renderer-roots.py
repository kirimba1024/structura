import argparse
import hashlib
import json
from pathlib import Path
import tempfile

from client_probe import JavaCapture

parser = argparse.ArgumentParser(description='Capture the native root transforms of special living renderers from the installed Minecraft 1.21.1 client without a window or world')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
capture = JavaCapture(args.minecraft, args.output, 'Native renderer root capture')
sources = [Path(__file__).with_name('ExtractRendererRoots.java'), Path(__file__).with_name('ExtractRendererScales.java')]
output = capture.output

provenance = {
    'minecraft': '1.21.1', 'client_sha256': capture.client_sha256,
    'source_sha256': {source.name: hashlib.sha256(source.read_bytes()).hexdigest() for source in sources}, 'processes': capture.processes,
    'scope': 'Own setupRotations, flip, scale() and model offset of the squid, glow squid and phantom renderers created by their providers; resting squid body angles, saved phantom pitch and size at partial tick 0; no Minecraft window, server, world or simulation',
}
try:
    with tempfile.TemporaryDirectory(prefix='structura-renderer-roots-') as temporary:
        directory = Path(temporary)
        classpath = capture.prepare_classpath(directory)
        javac, java = capture.tools('javac', 'java')
        capture.run([javac, '-nowarn', '-cp', classpath, '-d', str(directory), *[str(source.resolve()) for source in sources]], directory, 'compile.log')
        capture.run([java, '-cp', classpath, 'ExtractRendererRoots'], directory, 'capture.log')
        text = (output / 'capture.log').read_text().split('RENDERER_ROOTS=', 1)[1]
        native, _ = json.JSONDecoder().raw_decode(text)
        roots = native['roots']
        counts = {key: len([name for name in value if name != 'renderer']) for key, value in roots.items()}
        if native['version'] != '1.21.1' or native['failures'] or counts != {'minecraft:squid': 3, 'minecraft:glow_squid': 3, 'minecraft:phantom': 30}:
            raise ValueError('Incomplete native renderer root capture')
        native['client_sha256'] = provenance['client_sha256']
        native['scope'] = provenance['scope']
        (output / 'NativeRendererRoots.json').write_text(json.dumps(native, separators=(',', ':'), sort_keys=True) + '\n')
        provenance['fixture_sha256'] = hashlib.sha256((output / 'NativeRendererRoots.json').read_bytes()).hexdigest()
finally:
    (output / 'provenance.json').write_text(json.dumps(provenance, indent=2, sort_keys=True) + '\n')
print(f'Captured {sum(counts.values())} native renderer root transforms in {output}')
