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

parser = argparse.ArgumentParser(description='Capture native sleeping poses, bed shifts and standing eye heights from the installed Minecraft 1.21.1 client without a window or world')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
client = args.minecraft / 'versions/1.21.1/1.21.1.jar'
metadata = json.loads(client.with_suffix('.json').read_text())
if hashlib.sha1(client.read_bytes()).hexdigest() != metadata['downloads']['client']['sha1']:
    raise ValueError('The local Minecraft 1.21.1 client does not match its version metadata')
libraries = [args.minecraft / 'libraries' / value['downloads']['artifact']['path'] for value in metadata['libraries'] if 'artifact' in value.get('downloads', {})]
sources = [Path(__file__).with_name('ExtractSleepingPose.java'), Path(__file__).with_name('ExtractRendererScales.java')]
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
        raise RuntimeError(f'Native sleeping pose capture failed; see {output / log_name}')

provenance = {
    'minecraft': '1.21.1', 'client_sha256': hashlib.sha256(client.read_bytes()).hexdigest(),
    'source_sha256': {source.name: hashlib.sha256(source.read_bytes()).hexdigest() for source in sources}, 'processes': processes,
    'scope': 'LivingEntityRenderer.render bed shift with native getEyeHeight(STANDING), own setupRotations and scale() of renderers created by their providers for sleeping entities with each horizontal bed facing or none; the shulker gets the client body rotation 0; EntityType standing eye heights and native baby eye heights; partial tick 0; no Minecraft window, server, world or simulation',
}
try:
    with tempfile.TemporaryDirectory(prefix='structura-sleeping-pose-') as temporary:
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
        run([javac, '-nowarn', '-cp', classpath, '-d', str(directory), *[str(source.resolve()) for source in sources]], directory, 'compile.log')
        run([java, '-cp', classpath, 'ExtractSleepingPose'], directory, 'capture.log')
        text = (output / 'capture.log').read_text().split('SLEEPING_POSE=', 1)[1]
        native, _ = json.JSONDecoder().raw_decode(text)
        counts = {key: len(native[key]) for key in ('eyeHeights', 'babyEyeHeights', 'facings', 'poses')}
        if native['version'] != '1.21.1' or native['failures'] or counts != {'eyeHeights': 82, 'babyEyeHeights': 33, 'facings': 4, 'poses': 120}:
            raise ValueError('Incomplete native sleeping pose capture')
        native['client_sha256'] = provenance['client_sha256']
        native['scope'] = provenance['scope']
        (output / 'NativeSleepingPose.json').write_text(json.dumps(native, separators=(',', ':'), sort_keys=True) + '\n')
        provenance['fixture_sha256'] = hashlib.sha256((output / 'NativeSleepingPose.json').read_bytes()).hexdigest()
finally:
    (output / 'provenance.json').write_text(json.dumps(provenance, indent=2, sort_keys=True) + '\n')
print(f'Captured {counts["poses"]} native sleeping poses and {counts["eyeHeights"]} eye heights in {output}')
