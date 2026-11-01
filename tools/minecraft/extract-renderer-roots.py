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

parser = argparse.ArgumentParser(description='Capture the native root transforms of special living renderers from the installed Minecraft 1.21.1 client without a window or world')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
client = args.minecraft / 'versions/1.21.1/1.21.1.jar'
metadata = json.loads(client.with_suffix('.json').read_text())
if hashlib.sha1(client.read_bytes()).hexdigest() != metadata['downloads']['client']['sha1']:
    raise ValueError('The local Minecraft 1.21.1 client does not match its version metadata')
libraries = [args.minecraft / 'libraries' / value['downloads']['artifact']['path'] for value in metadata['libraries'] if 'artifact' in value.get('downloads', {})]
sources = [Path(__file__).with_name('ExtractRendererRoots.java'), Path(__file__).with_name('ExtractRendererScales.java')]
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
        raise RuntimeError(f'Native renderer root capture failed; see {output / log_name}')

provenance = {
    'minecraft': '1.21.1', 'client_sha256': hashlib.sha256(client.read_bytes()).hexdigest(),
    'source_sha256': {source.name: hashlib.sha256(source.read_bytes()).hexdigest() for source in sources}, 'processes': processes,
    'scope': 'Own setupRotations, flip, scale() and model offset of the squid, glow squid and phantom renderers created by their providers; resting squid body angles, saved phantom pitch and size at partial tick 0; no Minecraft window, server, world or simulation',
}
try:
    with tempfile.TemporaryDirectory(prefix='structura-renderer-roots-') as temporary:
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
        run([java, '-cp', classpath, 'ExtractRendererRoots'], directory, 'capture.log')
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
