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

parser = argparse.ArgumentParser(description='Capture Minecraft 1.21.1 camel dimensions and inverted-name renderer geometry from the installed client without a world or window')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
client = args.minecraft / 'versions/1.21.1/1.21.1.jar'
metadata = json.loads(client.with_suffix('.json').read_text())
if hashlib.sha1(client.read_bytes()).hexdigest() != metadata['downloads']['client']['sha1']:
    raise ValueError('Local client does not match Minecraft 1.21.1 metadata')
libraries = [args.minecraft / 'libraries' / entry['downloads']['artifact']['path'] for entry in metadata['libraries'] if 'artifact' in entry.get('downloads', {})]
source = Path(__file__).with_name('ExtractCamelDimensions.java').resolve()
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
        raise RuntimeError('Native camel pose capture failed; see ' + str(output / name))

record = {'minecraft': '1.21.1', 'client_sha256': hashlib.sha256(client.read_bytes()).hexdigest(), 'source_sha256': hashlib.sha256(source.read_bytes()).hexdigest(), 'pose_helper_sha256': hashlib.sha256(source.with_name('ExtractCamelPose.java').read_bytes()).hexdigest(), 'processes': records}
try:
    with tempfile.TemporaryDirectory(prefix='structura-camel-dimensions-') as temporary:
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
        run([javac, '-cp', classpath, '-d', str(directory), str(source.with_name('ExtractCamelPose.java')), str(source)], directory, 'compile.log')
        for name in ['cgv', 'gjq', 'glk', 'bsu']:
            run([javap, '-p', '-c', '-classpath', classpath, name], directory, name.replace('$', '-') + '.txt')
        run([java, '-cp', classpath, 'ExtractCamelDimensions'], directory, 'capture.log')
        text = (output / 'capture.log').read_text().split('CAMEL_DIMENSIONS=', 1)[1]
        native, _ = json.JSONDecoder().raw_decode(text)
        if native['version'] != '1.21.1' or len(native['profiles']) != 4 or len(native['poses']) != 12:
            raise ValueError('Incomplete camel dimensions capture')
        native.update(client_sha256=record['client_sha256'], scope='Native cgv standing registry/cL sitting dimensions and native ea age scale; gjq inherited glk named rotation; native fuu full rendered meshes; no world/window/download')
        fixture = output / 'NativeCamelDimensions.json'
        fixture.write_text(json.dumps(native, separators=(',', ':'), sort_keys=True) + '\n')
        record['fixture_sha256'] = hashlib.sha256(fixture.read_bytes()).hexdigest()
finally:
    (output / 'provenance.json').write_text(json.dumps(record, indent=2) + '\n')
