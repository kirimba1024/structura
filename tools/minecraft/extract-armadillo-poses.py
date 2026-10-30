import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import zipfile

parser = argparse.ArgumentParser(description='Capture Minecraft 1.21.1 saved armadillo state-entry geometry from the installed client without a world or window')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
client = args.minecraft / 'versions/1.21.1/1.21.1.jar'
metadata = json.loads(client.with_suffix('.json').read_text())
if hashlib.sha1(client.read_bytes()).hexdigest() != metadata['downloads']['client']['sha1']:
    raise ValueError('Local client does not match Minecraft 1.21.1 metadata')
libraries = [args.minecraft / 'libraries' / entry['downloads']['artifact']['path'] for entry in metadata['libraries'] if 'artifact' in entry.get('downloads', {})]
source = Path(__file__).with_name('ExtractArmadilloPose.java').resolve()
output = args.output.resolve()
output.mkdir(parents=True, exist_ok=False)
records = []

def run(command, cwd, name):
    started = time.monotonic()
    with (output / name).open('w') as log:
        process = subprocess.Popen(command, cwd=cwd, stdout=log, stderr=subprocess.STDOUT)
        code = process.wait()
    records.append({'command': command, 'cwd': str(cwd), 'pid': process.pid, 'exit_code': code, 'seconds': time.monotonic() - started, 'log': name})
    if code:
        raise RuntimeError('Native armadillo capture failed; see ' + str(output / name))

record = {'minecraft': '1.21.1', 'client_sha256': hashlib.sha256(client.read_bytes()).hexdigest(), 'source_sha256': hashlib.sha256(source.read_bytes()).hexdigest(), 'processes': records}
try:
    with tempfile.TemporaryDirectory(prefix='structura-armadillo-') as temporary:
        directory = Path(temporary)
        probe = directory / 'client-probe.jar'
        with zipfile.ZipFile(client) as original, zipfile.ZipFile(probe, 'w') as copied:
            for info in original.infolist():
                if info.filename.startswith('META-INF/') and info.filename.upper().endswith(('.SF', '.RSA', '.DSA', '.EC')):
                    continue
                copied.writestr(info, original.read(info))
        classpath = os.pathsep.join(str(path) for path in [directory, probe, *libraries] if path.is_file() or path == directory)
        javac, java, javap = (shutil.which(name) for name in ['javac', 'java', 'javap'])
        if not javac or not java or not javap:
            raise RuntimeError('Local Java 21+ compiler is required')
        run([javac, '-cp', classpath, '-d', str(directory), str(source)], directory, 'compile.log')
        for name in ['fui', 'fue', 'cgn', 'cgn$a']:
            run([javap, '-p', '-c', '-classpath', classpath, name], directory, name.replace('$', '-') + '.txt')
        run([java, '-cp', classpath, 'ExtractArmadilloPose'], directory, 'capture.log')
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
