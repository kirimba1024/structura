from pathlib import Path
import hashlib
import json
import zipfile

root = Path('<PROJECT>')
base = Path(__file__).resolve().parent
folder = base / 'large-native-map-1'
snapshot = json.loads((base / 'final-measurement-reference.json').read_text())
source = Path(snapshot['source'])
measurement = json.loads((root / 'measurements/memory-large-world-2026-10-30.json').read_text())
assert measurement['scenario']['run_status'] == 'passed'
archive = root / 'measurements/memory-large-world-2026-10-30-raw.zip'
assert not archive.exists()
files = {}

def add(path, name):
    assert path.is_file() and name not in files
    files[name] = path

owned = 'Modules/Shell/Tests/MemoryLifecycleMeasurementsTests.swift'
assert hashlib.sha256((source / owned).read_bytes()).hexdigest() == snapshot['owned'][owned]
for relative in [owned, 'Modules/Shell/Tests/FullRouteMeasurementDriver.swift', 'Modules/Shell/Tests/FullRouteActionDriver.swift', 'Modules/Shell/Tests/FullRouteMeasurementsTests.swift', 'Modules/Shell/Tests/FullRouteTimeline.swift', 'tools/r512-route.py', 'tools/test_r512_route.py']:
    add(source / relative, 'source/' + relative)
for name in ['final-measurement-reference.json', 'ready-measurement-sources.json', 'measurement-intent.json', 'accepted-release-products.json', 'accepted-release-clone.json', 'run-large-native-map.py', 'analyse-large-native-map.py', 'world-copy.py', 'package-native-proof.py', 'completed-cache-retirement.json', 'review-final-draft.json', 'review-final.json', 'large-native-map-1-queue.json']:
    add(base / name, 'investigation/' + name)
for name in ['memory-world.json', 'world-copy.json', 'memory-world-verified.json']:
    add(base / 'world-preparation' / name, 'world-preparation/' + name)
for path in folder.rglob('*'):
    if path.is_file() and not path.is_relative_to(folder / 'isolated-saves'):
        add(path, 'native-map/' + str(path.relative_to(folder)))
saves = {path.name: {'bytes': path.stat().st_size, 'sha256': hashlib.sha256(path.read_bytes()).hexdigest()} for path in sorted((folder / 'isolated-saves').glob('*.nbt'))}
assert len(saves) == 23
(base / 'temporary-saves-manifest.json').write_text(json.dumps(saves, indent=2) + '\n')
add(base / 'temporary-saves-manifest.json', 'native-map/temporary-saves-manifest.json')
for variant, record in measurement['validation'].items():
    run = Path(record['run'])
    for path in run.rglob('*'):
        if path.is_file():
            add(path, 'runs/' + variant + '/' + str(path.relative_to(run)))
readme = {'scope': 'Native-map large working-set R2 endpoint; large Open A/B/Cancel remains next', 'source_sha256': snapshot['sha256'], 'compiled_parent': snapshot['parent'], 'reproduction': 'Restore committed parent57b5, overlay source/ files, verify the complete sources.json from runs/large_release, then use the recorded command and accepted product hashes on an independently prepared copy of the same installed world/client input.', 'world_data': 'World binaries and temporary saved structures are not included; complete before/after world manifests and23 temporary-save hashes are retained.', 'acceptance': 'Large run107b85:1 passed,0 skipped;20 measured cycles after3 warmups;3357 ready columns; source/product guards and16MiB retention budget passed.'}
with zipfile.ZipFile(archive, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=6) as output:
    output.writestr('README.json', json.dumps(readme, indent=2) + '\n')
    for name, path in sorted(files.items()):
        output.write(path, name)
measurement['raw_archive_sha256'] = hashlib.sha256(archive.read_bytes()).hexdigest()
measurement['raw_archive_bytes'] = archive.stat().st_size
(root / 'measurements/memory-large-world-2026-10-30.json').write_text(json.dumps(measurement, ensure_ascii=False, indent=2) + '\n')
print({'archive': str(archive.relative_to(root)), 'bytes': archive.stat().st_size, 'files': len(files), 'sha256': measurement['raw_archive_sha256']})
