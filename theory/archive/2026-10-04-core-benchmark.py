import gc
import gzip
import json
import math
import random
import shutil
import sys
import tempfile
import time
from pathlib import Path

from amulet_nbt import ByteArrayTag, CompoundTag, IntTag, ListTag, NamedTag, ShortTag, StringTag
from structura_core import Litematic, Schematic, Structure
from structura_core.nbt_io import load_root, write_root
from structura_core.structure_writer import structure_root
from structura_core.world_backup import digest, install_staged, restore_backup

label = sys.argv[1]
directory = Path(tempfile.mkdtemp(prefix='structura-core-benchmark-'))
results = {'configuration': label, 'python': sys.version, 'cells': 64**3, 'platform': sys.platform}

def measure(name, operation, repetitions=3):
    times = []
    value = None
    for _ in range(repetitions):
        gc.collect()
        started = time.perf_counter()
        value = operation()
        times.append(time.perf_counter()-started)
    results[name] = {'seconds': times, 'best': min(times)}
    print(label, name, results[name], flush=True)
    return value

try:
    root = CompoundTag({'DataVersion': IntTag(3955), 'size': ListTag([IntTag(64)]*3),
        'palette': ListTag([CompoundTag({'Name': StringTag('minecraft:stone')})]),
        'entities': ListTag(), 'blocks': ListTag([
            CompoundTag({'pos': ListTag([IntTag(i%64), IntTag(i//4096), IntTag(i//64%64)]), 'state': IntTag(0)})
            for i in range(64**3)])})
    def parse():
        value = Structure.__new__(Structure)
        value.path = Path('<benchmark>')
        value._read(root, 0)
        return value
    source = measure('structure_parse', parse)
    output = measure('structure_write', lambda: structure_root(source, source.size))
    assert output == root
    binary = NamedTag(root).save_to(compressed=False)
    gzip_output = measure('gzip_write', lambda: write_root(root, directory/'copy.nbt'))
    data = (directory/'copy.nbt').read_bytes()
    assert gzip.decompress(data) == binary
    results['gzip_bytes'] = len(data)
    for cells in ([8192, 16384, 32768] if label == 'baseline' else [8192, 16384, 32768, 262144]):
        text_root = CompoundTag(dict(root))
        text_root['blocks'] = ListTag(list(root['blocks'])[:cells])
        file = directory/'copy.snbt'
        file.write_text(text_root.to_snbt(indent=2))
        loaded = measure(f'snbt_{cells}', lambda: load_root(file), repetitions=1)
        assert loaded == text_root
    sponge = CompoundTag({'Version': IntTag(2), 'DataVersion': IntTag(3955), 'Width': ShortTag(64), 'Height': ShortTag(64), 'Length': ShortTag(64),
        'Palette': CompoundTag({'minecraft:stone': IntTag(0)}), 'BlockData': ByteArrayTag([0]*(64**3))})
    schematic = Schematic.from_root(sponge)
    normalized = measure('sponge_normalize', schematic.to_structure)
    assert len(normalized.present) == 64**3 and normalized.name_at((63,63,63)) == 'minecraft:stone'
    if isinstance(normalized.present, dict):
        results['sponge_storage_bytes'] = sys.getsizeof(normalized.present)+sum(sys.getsizeof(k)+sys.getsizeof(v) for k,v in normalized.present.items())
    else:
        results['sponge_storage_bytes'] = 4*64**3
    export = __import__('structura_core', fromlist=['export_litematic']).export_litematic
    export(source, directory/'copy.litematic')
    litematic = Litematic(directory/'copy.litematic')
    normalized = measure('litematic_normalize', litematic.to_structure)
    assert len(normalized.present) == 64**3 and normalized.name_at((63,63,63)) == 'minecraft:stone'
    world = directory/'world'
    world.mkdir()
    relative = Path('region/r.0.0.mca')
    original = random.Random(1024).randbytes(12*1024*1024)
    target = world/relative
    target.parent.mkdir()
    target.write_bytes(original)
    durations, first_backup = [], None
    for index in range(13):
        stage = directory/f'stage-{index}'
        for part in ['before','after']:
            (stage/part/relative.parent).mkdir(parents=True)
            shutil.copy2(target, stage/part/relative)
        patched = stage/'after'/relative
        with patched.open('r+b') as stream:
            stream.seek(64*1024*index+100)
            stream.write(bytes([index]))
        stamp = digest(target)
        started = time.perf_counter()
        backup = install_staged(world, stage, {relative:stamp}, {relative})
        durations.append(time.perf_counter()-started)
        first_backup = first_backup or backup
        shutil.rmtree(stage)
    results['backup_13'] = {'seconds': durations, 'bytes': sum(file.stat().st_size for file in (world/'.structura').rglob('*') if file.is_file())}
    print(label, 'backup_13', results['backup_13'], flush=True)
    restore_backup(world, first_backup)
    assert target.read_bytes() == original
finally:
    Path(f'/tmp/structura-core-{label}-measurements.json').write_text(json.dumps(results, indent=2))
    shutil.rmtree(directory)
