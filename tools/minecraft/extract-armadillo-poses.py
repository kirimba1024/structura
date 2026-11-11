import argparse
import hashlib
import json
from pathlib import Path
import tempfile

from client_probe import JavaCapture

parser = argparse.ArgumentParser(description='Capture Minecraft 1.21.1 saved armadillo state-entry geometry from the installed client without a world or window')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
capture = JavaCapture(args.minecraft, args.output, 'Native armadillo capture')
source = Path(__file__).with_name('ExtractArmadilloPose.java').resolve()
output = capture.output

record = {'minecraft': '1.21.1', 'client_sha256': capture.client_sha256, 'source_sha256': hashlib.sha256(source.read_bytes()).hexdigest(), 'processes': capture.processes}
try:
    with tempfile.TemporaryDirectory(prefix='structura-armadillo-') as temporary:
        directory = Path(temporary)
        classpath = capture.prepare_classpath(directory)
        javac, java, javap = capture.tools('javac', 'java', 'javap')
        capture.run([javac, '-cp', classpath, '-d', str(directory), str(source)], directory, 'compile.log')
        for name in ['fui', 'fue', 'cgn', 'cgn$a']:
            capture.run([javap, '-p', '-c', '-classpath', classpath, name], directory, name.replace('$', '-') + '.txt')
        capture.run([java, '-cp', classpath, 'ExtractArmadilloPose'], directory, 'capture.log')
        text = (output / 'capture.log').read_text().split('ARMADILLO=', 1)[1]
        native, _ = json.JSONDecoder().raw_decode(text)
        if native['version'] != '1.21.1' or len(native['poses']) != 30 or len(native['baby_models']) != 30:
            raise ValueError('Incomplete armadillo state capture')
        native.update(client_sha256=record['client_sha256'], scope='Native1.21.1 model setup after native animation-state initialization at saved-state entry/age0. Includes native cumulative PoseStack matrices, visibility and skipDraw. Scared peek uses native50tick fast-forward; transition states are frozen at their initial frame. No world or window.')
        fixture = output / 'NativeArmadilloPoses.json'
        fixture.write_text(json.dumps(native, separators=(',', ':'), sort_keys=True) + '\n')
        record['fixture_sha256'] = hashlib.sha256(fixture.read_bytes()).hexdigest()
finally:
    (output / 'provenance.json').write_text(json.dumps(record, indent=2) + '\n')
