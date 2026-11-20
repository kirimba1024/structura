import argparse
import hashlib
import json
import os
from pathlib import Path
import tempfile

from client_probe import JavaCapture

parser = argparse.ArgumentParser(description='Capture required native idle timestamps without mappings, a world or a client copy')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--saved-poses', action='store_true')
args = parser.parse_args()
capture = JavaCapture(args.minecraft, args.output, 'Native idle family capture')
entry = 'ExtractSavedIdle' if args.saved_poses else 'ExtractIdleFamilies'
names = [entry + '.java', 'ExtractEntityIdle.java', 'ExtractEntityLocomotion.java', 'ExtractEntityAnimations.java']
sources = [Path(__file__).with_name(name).resolve() for name in names]
provenance = {'minecraft': '1.21.1', 'client_sha256': capture.client_sha256,
              'source_sha256': {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sources}, 'processes': capture.processes,
              'scope': 'Full native prepareMobModel/setupAnim for saved Bee OnGround/Motion/AngerTime and Enderman carrying inputs; zero limb/look, runtime ID 0; no world, window, downloads, mappings or client copy.' if args.saved_poses
              else 'Full native setupAnim with prepareMobModel for 11 ordinary idle families, including Warden; zero limb/look inputs and inactive runtime states; native Camel idle keyframes. Entity runtime ID 0, no world, window, downloads, mappings or client copy.'}
try:
    with tempfile.TemporaryDirectory(prefix='structura-idle-families-') as temporary:
        directory = Path(temporary)
        classpath = os.pathsep.join(str(p) for p in [directory, capture.client, *capture.libraries] if p == directory or p.is_file())
        javac, java = capture.tools('javac', 'java')
        capture.run([javac, '-J-Xmx256m', '-J-XX:ActiveProcessorCount=2', '-cp', classpath, '-d', str(directory), *map(str, sources)], directory, 'compile.log')
        capture.run([java, '-Xmx256m', '-XX:ActiveProcessorCount=2', '-Djava.awt.headless=true', '-cp', classpath, 'dev.structura.tools.' + entry], directory, 'capture.log')
        marker = 'STRUCTURA_SAVED_IDLE=' if args.saved_poses else 'STRUCTURA_IDLE_FAMILIES='
        text = (capture.output / 'capture.log').read_text().split(marker, 1)[1]
        native, _ = json.JSONDecoder().raw_decode(text)
        expected_samples, expected_profiles = (24, 6) if args.saved_poses else (48, 12)
        if native['version'] != '1.21.1' or len(native['samples']) != expected_samples or len(native['profiles']) != expected_profiles:
            raise ValueError('Incomplete native idle family capture')
        native['client_sha256'] = capture.client_sha256
        native['scope'] = provenance['scope']
        fixture = capture.output / ('NativeSavedIdle.json' if args.saved_poses else 'NativeIdleFamilies.json')
        fixture.write_text(json.dumps(native, separators=(',', ':'), sort_keys=True) + '\n')
        provenance['fixture_sha256'] = hashlib.sha256(fixture.read_bytes()).hexdigest()
finally:
    (capture.output / 'provenance.json').write_text(json.dumps(provenance, indent=2) + '\n')
print(fixture)
