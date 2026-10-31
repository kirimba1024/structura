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

parser = argparse.ArgumentParser(description='Capture saved animal poses from the installed Minecraft 1.21.1 models without a window or world')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
client = args.minecraft / 'versions/1.21.1/1.21.1.jar'
metadata = json.loads(client.with_suffix('.json').read_text())
if hashlib.sha1(client.read_bytes()).hexdigest() != metadata['downloads']['client']['sha1']:
    raise ValueError('The local Minecraft 1.21.1 client does not match its version metadata')
libraries = [args.minecraft / 'libraries' / value['downloads']['artifact']['path'] for value in metadata['libraries'] if 'artifact' in value.get('downloads', {})]
source = Path(__file__).with_name('ExtractSavedPoses.java')
named_source = source.with_name('ExtractNamedPose.java')
output = args.output.resolve()
output.mkdir(parents=True, exist_ok=False)
processes = []

def run(command, directory, log_name):
    started = time.monotonic()
    with (output / log_name).open('w') as log:
        process = subprocess.Popen(command, cwd=directory, stdout=log, stderr=subprocess.STDOUT)
        code = process.wait()
    processes.append({'command': command, 'cwd': str(directory), 'pid': process.pid, 'exit_code': code, 'seconds': time.monotonic() - started, 'log': log_name})
    if code:
        raise RuntimeError(f'Native pose capture failed; see {output / log_name}')

provenance = {
    'minecraft': '1.21.1', 'client_sha256': hashlib.sha256(client.read_bytes()).hexdigest(),
    'source_sha256': hashlib.sha256(source.read_bytes()).hexdigest(), 'named_source_sha256': hashlib.sha256(named_source.read_bytes()).hexdigest(), 'processes': processes,
    'scope': 'Model preparation and setupAnim at tick 0; fox crouching settled at 3 model units; native Enderman carried-block layer matrix; no Minecraft window, server, world or simulation',
}
try:
    with tempfile.TemporaryDirectory(prefix='structura-saved-poses-') as temporary:
        directory = Path(temporary)
        probe_client = directory / 'client-probe.jar'
        with zipfile.ZipFile(client) as original, zipfile.ZipFile(probe_client, 'w') as copied:
            for info in original.infolist():
                if info.filename.startswith('META-INF/') and info.filename.upper().endswith(('.SF', '.RSA', '.DSA', '.EC')):
                    continue
                copied.writestr(info, original.read(info))
        classpath = os.pathsep.join(str(path) for path in [directory, probe_client, *libraries] if path.is_file() or path == directory)
        javac, java = shutil.which('javac'), shutil.which('java')
        if not javac or not java:
            raise RuntimeError('Local Java 21+ with javac is required')
        run([javac, '-cp', classpath, '-d', str(directory), str(source.resolve()), str(named_source.resolve())], directory, 'compile.log')
        run([java, '-cp', classpath, 'ExtractSavedPoses'], directory, 'capture.log')
        text = (output / 'capture.log').read_text()
        native, _ = json.JSONDecoder().raw_decode(text[text.index('{"version"'):])
        if native['version'] != '1.21.1' or len(native['poses']) != 16 or len(native['endermanCarriedBlockTransform']) != 16:
            raise ValueError('Incomplete native pose capture')
        shulker = native.pop('shulker')
        if len(shulker['poses']) != 101 or len(shulker['placements']) != 18 or len(shulker['headPoses']) != 3 or len(shulker['headYaws']) != 3:
            raise ValueError('Incomplete native Shulker capture')
        shulker.update(version='1.21.1', client_sha256=provenance['client_sha256'], scope='Settled Peek 0–100 at tick 0, saved head pitch/yaw with native body yaw 0, native ShulkerRenderer attachment placement before model parts; no window, world or simulation')
        (output / 'NativeShulkerPoses.json').write_text(json.dumps(shulker, separators=(',', ':'), sort_keys=True) + '\n')
        provenance['shulker_fixture_sha256'] = hashlib.sha256((output / 'NativeShulkerPoses.json').read_bytes()).hexdigest()
        run([java, '-cp', classpath, 'ExtractNamedPose'], directory, 'capture-named.log')
        named_text = (output / 'capture-named.log').read_text().split('NAMED_POSE=', 1)[1]
        named, _ = json.JSONDecoder().raw_decode(named_text)
        if len(named['names']) != 12 or len(named['heights']) != 130 or len(named['matrices']) != 15 or sum(value.get('inverted', False) for value in named['names']) != 7:
            raise ValueError('Incomplete native named-pose capture')
        named.update(version='1.21.1', client_sha256=provenance['client_sha256'])
        (output / 'NativeNamedPose.json').write_text(json.dumps(named, separators=(',', ':'), sort_keys=True) + '\n')
        provenance['named_fixture_sha256'] = hashlib.sha256((output / 'NativeNamedPose.json').read_bytes()).hexdigest()
        native['client_sha256'] = provenance['client_sha256']
        native['scope'] = provenance['scope']
        (output / 'NativeSavedAnimalPoses.json').write_text(json.dumps(native, separators=(',', ':'), sort_keys=True) + '\n')
        provenance['fixture_sha256'] = hashlib.sha256((output / 'NativeSavedAnimalPoses.json').read_bytes()).hexdigest()
finally:
    (output / 'provenance.json').write_text(json.dumps(provenance, indent=2, sort_keys=True) + '\n')
print(f'Captured {len(native["poses"])} native poses in {output}')
