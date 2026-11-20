import argparse
import hashlib
import json
import os
from pathlib import Path
import tempfile

from client_probe import JavaCapture

parser = argparse.ArgumentParser(description='Capture native squid tentacle poses with an explicit approximate preview clock, without a world or client copy')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
capture = JavaCapture(args.minecraft, args.output, 'Native squid idle capture')
names = ['ExtractSquidIdle.java', 'ExtractEntityIdle.java', 'ExtractEntityLocomotion.java', 'ExtractEntityAnimations.java']
sources = [Path(__file__).with_name(name).resolve() for name in names]
provenance = {'minecraft': '1.21.1', 'client_sha256': capture.client_sha256,
              'source_sha256': {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sources}, 'processes': capture.processes,
              'scope': 'Native SquidModel.setupAnim and Mth.sin, with a nominal 48-tick underwater cycle; timing is approximate, not saved or simulated; no world, window or client copy'}
try:
    with tempfile.TemporaryDirectory(prefix='structura-squid-idle-') as temporary:
        directory = Path(temporary)
        classpath = os.pathsep.join(str(p) for p in [directory, capture.client, *capture.libraries] if p == directory or p.is_file())
        javac, java = capture.tools('javac', 'java')
        capture.run([javac, '-J-Xmx256m', '-J-XX:ActiveProcessorCount=2', '-cp', classpath, '-d', str(directory), *map(str, sources)], directory, 'compile.log')
        capture.run([java, '-Xmx256m', '-XX:ActiveProcessorCount=2', '-Djava.awt.headless=true', '-cp', classpath, 'dev.structura.tools.ExtractSquidIdle'], directory, 'capture.log')
        text = (capture.output / 'capture.log').read_text().split('STRUCTURA_SQUID_IDLE=', 1)[1]
        native, _ = json.JSONDecoder().raw_decode(text)
        if native['version'] != '1.21.1' or len(native['samples']) != 16:
            raise ValueError('Incomplete native squid capture')
        native['client_sha256'] = capture.client_sha256
        native['scope'] = provenance['scope']
        fixture = capture.output / 'NativeSquidIdle.json'
        fixture.write_text(json.dumps(native, separators=(',', ':'), sort_keys=True) + '\n')
        provenance['fixture_sha256'] = hashlib.sha256(fixture.read_bytes()).hexdigest()
finally:
    (capture.output / 'provenance.json').write_text(json.dumps(provenance, indent=2) + '\n')
print(fixture)
