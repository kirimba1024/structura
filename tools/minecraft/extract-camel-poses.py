import argparse
import hashlib
import json
from pathlib import Path
import tempfile

from client_probe import JavaCapture

parser = argparse.ArgumentParser(description='Capture Minecraft 1.21.1 saved camel geometry from the installed client without a world or window')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
capture = JavaCapture(args.minecraft, args.output, 'Native camel pose capture')
source = Path(__file__).with_name('ExtractCamelPose.java').resolve()
output = capture.output

record = {'minecraft': '1.21.1', 'client_sha256': capture.client_sha256, 'source_sha256': hashlib.sha256(source.read_bytes()).hexdigest(), 'processes': capture.processes}
try:
    with tempfile.TemporaryDirectory(prefix='structura-camel-pose-') as temporary:
        directory = Path(temporary)
        classpath = capture.prepare_classpath(directory)
        javac, java, javap = capture.tools('javac', 'java', 'javap')
        capture.run([javac, '-cp', classpath, '-d', str(directory), str(source)], directory, 'compile.log')
        for name in ['cgv', 'fuu', 'chi']:
            capture.run([javap, '-p', '-c', '-classpath', classpath, name], directory, name.replace('$', '-') + '.txt')
        capture.run([java, '-cp', classpath, 'ExtractCamelPose'], directory, 'capture.log')
        text = (output / 'capture.log').read_text().split('CAMEL=', 1)[1]
        native, _ = json.JSONDecoder().raw_decode(text)
        if native['version'] != '1.21.1' or len(native['poses']) != 80 or native['pose_clock'] != 64:
            raise ValueError('Incomplete camel pose capture')
        native.update(client_sha256=record['client_sha256'], scope='Native canonical camel rest at pose clock64/tick0; LastPoseTick sign only. Native fuu/cgv setup, saddle/reins visibility, head clamp, full rendered meshes and cumulative young PoseStack. No world/window/downloads.')
        fixture = output / 'NativeCamelPoses.json'
        fixture.write_text(json.dumps(native, separators=(',', ':'), sort_keys=True) + '\n')
        record['fixture_sha256'] = hashlib.sha256(fixture.read_bytes()).hexdigest()
finally:
    (output / 'provenance.json').write_text(json.dumps(record, indent=2) + '\n')
