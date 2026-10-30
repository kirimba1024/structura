from pathlib import Path
from types import SimpleNamespace
import argparse
import datetime
import fcntl
import hashlib
import importlib.util
import json
import os
import sys

root = Path('<PROJECT>')
investigation = Path(__file__).resolve().parent
snapshot = json.loads((investigation / 'final-measurement-reference.json').read_text())
accepted = json.loads((investigation / 'accepted-release-products.json').read_text())
clone = json.loads((investigation / 'accepted-release-clone.json').read_text())
source = Path(snapshot['source'])
parser = argparse.ArgumentParser()
parser.add_argument('--attempt', required=True)
args = parser.parse_args()
assert args.attempt.isalnum()
output = investigation / ('large-native-map-' + args.attempt)
assert not output.exists(), 'A measurement attempt must have a fresh output directory'
sys.path.insert(0, str(source / 'tools'))
import dev
import dev_runs

spec = importlib.util.spec_from_file_location('route', source / 'tools/r512-route.py')
route = importlib.util.module_from_spec(spec)
spec.loader.exec_module(route)
world_record = json.loads((investigation / 'world-preparation/memory-world.json').read_text())
manifest = Path(world_record['copy_manifest'])
copy_record = json.loads(manifest.read_text())
world = Path(world_record['world'])
marker = b'Structura memory measurement copy 1\n'
derived = Path(clone['derived'])
assert clone['source_sha256'] == snapshot['sha256']
products = derived / 'Build/Products/Release'
app = products / 'Structura.app'
executables = [app / 'Contents/MacOS/Structura', products / 'StructuraTests.xctest/Contents/MacOS/StructuraTests']

def verify_world():
    assert (world / '.structura-memory-copy').read_bytes() == marker
    record = route.verify(manifest)
    expected = dict(copy_record['files'])
    expected['.structura-memory-copy'] = {'bytes': len(marker), 'sha256': hashlib.sha256(marker).hexdigest()}
    assert record['world_files'] == dict(sorted(expected.items())), 'The temporary source world was implicitly written'
    record['copy_world_unchanged'] = True
    return record

def product_hashes():
    return {str(path.relative_to(derived)): hashlib.sha256(path.read_bytes()).hexdigest() for path in executables}

original_snapshot = dev_runs.source_snapshot
assert original_snapshot(source)['sha256'] == snapshot['sha256']
dev_runs.source_snapshot = lambda _: original_snapshot(source)
flags = {'STRUCTURA_PERFORMANCE': '1', 'STRUCTURA_MEMORY_WORLD': str(world),
         'STRUCTURA_PERFORMANCE_OUTPUT': str(output), 'STRUCTURA_PERFORMANCE_SOURCE_SHA256': snapshot['sha256'],
         'MTL_DEBUG_LAYER': '0', 'MTL_SHADER_VALIDATION': '0', 'MTL_CAPTURE_ENABLED': '0'}
for key, value in flags.items():
    os.environ[key] = value
    os.environ['TEST_RUNNER_' + key] = value

def steps(run):
    route.write_json(output / 'target-run.json', {'directory': str(run), 'source': snapshot['sha256'], 'pid': os.getpid(), 'output': str(output)})
    result = dev.steps_for(SimpleNamespace(command='test', groups=['MemoryLifecycleMeasurementsTests/testLargeWorldNativeMapIsolationCyclesMeasureTheWholeProcess'], configuration='Release', asan=False), run)
    for _, command, _ in result:
        assert command[-1] == 'test'
        command[-1:-1] = ['-test-timeouts-enabled', 'YES', '-default-test-execution-time-allowance', '900', '-maximum-test-execution-time-allowance', '900']
        command[-1] = 'test-without-building'
        command[command.index('-derivedDataPath') + 1] = str(derived)
    return result

with (root / 'build/dev/runner.lock').open('a') as lock:
    queue = {'status': 'queued', 'pid': os.getpid(), 'source': snapshot['sha256'], 'queued_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(), 'command': [sys.executable] + sys.argv}
    route.write_json(investigation / ('large-native-map-' + args.attempt + '-queue.json'), queue)
    fcntl.flock(lock, fcntl.LOCK_EX)
    release_pointer = {'directory': accepted['release_run'], 'source': accepted['source_sha256']}
    release = json.loads((Path(accepted['release_run']) / 'run.json').read_text())
    assert release['status'] == 'passed' and release['sources_unchanged']
    assert release['source_sha256'] == snapshot['sha256']
    assert original_snapshot(source)['sha256'] == snapshot['sha256']
    queue.update(status='acquired', acquired_utc=datetime.datetime.now(datetime.timezone.utc).isoformat())
    route.write_json(investigation / ('large-native-map-' + args.attempt + '-queue.json'), queue)
    hashes = product_hashes()
    assert accepted['source_sha256'] == snapshot['sha256'] and accepted['products'] == hashes, 'The final functional Release products were replaced'
    output.mkdir()
    route.write_json(output / 'world-before.json', verify_world())
    route.write_json(output / 'provenance.json', {'source': snapshot, 'release_functional_run': release_pointer, 'release_products': hashes, 'environment': flags, 'world': world_record, 'condition': 'Prepared copy and page caches warm; accepted f12 Release app/test products independently cloned before the R1 guard-only rebuild; separate measurement process, no new build and no native physical presentation'})
    result = 1
    try:
        result = dev_runs.execute(root, root / 'build/dev', '0334 R2 isolated Release large native map memory20 temporary world A', steps)
    finally:
        route.write_json(output / 'world-after.json', verify_world())
        final_hashes = product_hashes()
        route.write_json(output / 'products-after.json', final_hashes)
        assert final_hashes == hashes, 'The accepted Release products changed during measurement'
    raise SystemExit(result)
