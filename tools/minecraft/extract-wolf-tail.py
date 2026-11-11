import argparse
import hashlib
import json
from pathlib import Path
import tempfile

from client_probe import JavaCapture

parser = argparse.ArgumentParser(description='Capture Minecraft 1.21.1 saved wolf tail geometry from the installed client without a world or window')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
capture = JavaCapture(args.minecraft, args.output, 'Native wolf tail capture')
source = Path(__file__).with_name('ExtractWolfTail.java').resolve()
output = capture.output

record = {'minecraft': '1.21.1', 'client_sha256': capture.client_sha256, 'source_sha256': hashlib.sha256(source.read_bytes()).hexdigest(), 'processes': capture.processes}
try:
    with tempfile.TemporaryDirectory(prefix='structura-wolf-tail-') as temporary:
        directory = Path(temporary)
        classpath = capture.prepare_classpath(directory)
        javac, java, javap = capture.tools('javac', 'java', 'javap')
        capture.run([javac, '-cp', classpath, '-d', str(directory), str(source)], directory, 'compile.log')
        for name in ['cgh', 'fyb', 'fuf', 'bus', 'buu']:
            capture.run([javap, '-p', '-c', '-classpath', classpath, name], directory, name.replace('$', '-') + '.txt')
        capture.run([java, '-cp', classpath, 'ExtractWolfTail'], directory, 'capture.log')
        text = (output / 'capture.log').read_text().split('WOLF_TAIL=', 1)[1]
        native, _ = json.JSONDecoder().raw_decode(text)
        if native['version'] != '1.21.1' or len(native['poses']) != 24 or len(native['angles']) != 144 or native['default_maximum'] != 8:
            raise ValueError('Incomplete wolf tail capture')
        native.update(client_sha256=record['client_sha256'], scope='Native cgh.gy angle; native bus attribute modifiers and clamp; native fyb preparation/setup plus fuf young-body transform; native tail-only VertexConsumer output. No world/window/downloads.')
        fixture = output / 'NativeWolfTail.json'
        fixture.write_text(json.dumps(native, separators=(',', ':'), sort_keys=True) + '\n')
        record['fixture_sha256'] = hashlib.sha256(fixture.read_bytes()).hexdigest()
finally:
    (output / 'provenance.json').write_text(json.dumps(record, indent=2) + '\n')
