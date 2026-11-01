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

parser = argparse.ArgumentParser(description='Capture the scale stage of every living renderer from the installed Minecraft 1.21.1 client without a window or world')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
client = args.minecraft / 'versions/1.21.1/1.21.1.jar'
metadata = json.loads(client.with_suffix('.json').read_text())
if hashlib.sha1(client.read_bytes()).hexdigest() != metadata['downloads']['client']['sha1']:
    raise ValueError('The local Minecraft 1.21.1 client does not match its version metadata')
libraries = [args.minecraft / 'libraries' / value['downloads']['artifact']['path'] for value in metadata['libraries'] if 'artifact' in value.get('downloads', {})]
source = Path(__file__).with_name('ExtractRendererScales.java')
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
        raise RuntimeError(f'Native renderer scale capture failed; see {output / log_name}')

provenance = {
    'minecraft': '1.21.1', 'client_sha256': hashlib.sha256(client.read_bytes()).hexdigest(),
    'source_sha256': hashlib.sha256(source.read_bytes()).hexdigest(), 'processes': processes,
    'scope': 'LivingEntityRenderer.scale of every registered living renderer created by its own provider with a model-only context; entity state fixed to the listed variants at partial tick 0; no Minecraft window, server, world or simulation',
}
try:
    with tempfile.TemporaryDirectory(prefix='structura-renderer-scales-') as temporary:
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
        run([javac, '-nowarn', '-cp', classpath, '-d', str(directory), str(source.resolve())], directory, 'compile.log')
        run([java, '-cp', classpath, 'ExtractRendererScales'], directory, 'capture.log')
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
