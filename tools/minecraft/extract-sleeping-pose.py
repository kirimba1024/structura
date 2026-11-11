import argparse
import hashlib
import json
from pathlib import Path
import tempfile

from client_probe import JavaCapture

parser = argparse.ArgumentParser(description='Capture native sleeping poses, bed shifts and standing eye heights from the installed Minecraft 1.21.1 client without a window or world')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
capture = JavaCapture(args.minecraft, args.output, 'Native sleeping pose capture')
sources = [Path(__file__).with_name('ExtractSleepingPose.java'), Path(__file__).with_name('ExtractRendererScales.java')]
output = capture.output

provenance = {
    'minecraft': '1.21.1', 'client_sha256': capture.client_sha256,
    'source_sha256': {source.name: hashlib.sha256(source.read_bytes()).hexdigest() for source in sources}, 'processes': capture.processes,
    'scope': 'LivingEntityRenderer.render bed shift with native getEyeHeight(STANDING), own setupRotations and scale() of renderers created by their providers for sleeping entities with each horizontal bed facing or none; the shulker gets the client body rotation 0; EntityType standing eye heights and native baby eye heights; partial tick 0; no Minecraft window, server, world or simulation',
}
try:
    with tempfile.TemporaryDirectory(prefix='structura-sleeping-pose-') as temporary:
        directory = Path(temporary)
        classpath = capture.prepare_classpath(directory)
        javac, java = capture.tools('javac', 'java')
        capture.run([javac, '-nowarn', '-cp', classpath, '-d', str(directory), *[str(source.resolve()) for source in sources]], directory, 'compile.log')
        capture.run([java, '-cp', classpath, 'ExtractSleepingPose'], directory, 'capture.log')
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
