from pathlib import Path
import struct, zlib, gzip, math, json
import argparse
parser = argparse.ArgumentParser(description='Create a new synthetic world for native object rendering checks')
parser.add_argument('--output', type=Path, required=True)
root = parser.parse_args().output
root.mkdir(parents=True, exist_ok=False)
(root / 'region').mkdir()

def text(s):
    b = s.encode()
    return struct.pack('>H', len(b)) + b

def tag(t, n, v):
    return bytes([t]) + text(n) + payload(t, v)

def payload(t, v):
    if t == 1:
        return struct.pack('>b', v)
    if t == 3:
        return struct.pack('>i', v)
    if t == 4:
        return struct.pack('>Q', v & (1 << 64) - 1)
    if t == 5:
        return struct.pack('>f', v)
    if t == 6:
        return struct.pack('>d', v)
    if t == 8:
        return text(v)
    if t == 9:
        (k, items) = v
        return bytes([k]) + struct.pack('>i', len(items)) + b''.join((payload(k, x) for x in items))
    if t == 10:
        return b''.join((tag(k, n, x) for (n, (k, x)) in v.items())) + b'\x00'
    if t == 11:
        return struct.pack('>i', len(v)) + b''.join((struct.pack('>i', x) for x in v))
    if t == 12:
        return struct.pack('>i', len(v)) + b''.join((payload(4, x) for x in v))
    raise ValueError(t)

def state(name, **props):
    return {'Name': (8, 'minecraft:' + name), **({'Properties': (10, {k: (8, str(v)) for (k, v) in props.items()})} if props else {})}
blocks = {}
entities = []
block_entities = []
for z in range(32):
    for x in range(32):
        blocks[x, 0, z] = state('stone')
for (i, name) in enumerate(['pig', 'cow', 'sheep', 'chicken', 'rabbit', 'fox', 'wolf', 'cat', 'zombie', 'skeleton', 'creeper', 'armor_stand', 'bat', 'allay', 'squid', 'guardian']):
    x = 4 + i % 4 * 7
    z = 3 + i // 4 * 6
    entities.append({'id': (8, 'minecraft:' + name), 'Pos': (9, (6, [float(x) + 0.5, 1.0, float(z) + 0.5])), 'Rotation': (9, (5, [0.0, 0.0])), 'UUID': (11, [0, 0, 0, i + 1])})
    if name == 'sheep':
        entities[-1]['Color'] = (1, 14)
    for dx in [-1, 0, 1]:
        for dz in [-1, 0, 1]:
            blocks[x + dx, 0, z + dz] = state('white_concrete')
objects = [state('chest', type='single', facing='south', waterlogged='false'), state('red_bed', part='head', facing='south', occupied='false'), state('red_bed', part='foot', facing='south', occupied='false'), state('decorated_pot', facing='north', waterlogged='false', cracked='false'), state('oak_sign', rotation='0', waterlogged='false'), state('purple_shulker_box', facing='up'), state('player_head', rotation='0'), state('white_banner', rotation='0')]
for (i, s) in enumerate(objects):
    x = 2 + i * 4
    z = 28
    blocks[x, 1, z] = s
    name = s['Name'][1]
    if name.endswith('pot'):
        block_entities.append({'id': (8, name), 'x': (3, x), 'y': (3, 1), 'z': (3, z), 'sherds': (9, (8, ['minecraft:angler_pottery_sherd', 'minecraft:brick', 'minecraft:brick', 'minecraft:skull_pottery_sherd']))})
    if name.endswith('sign'):
        block_entities.append({'id': (8, 'minecraft:sign'), 'x': (3, x), 'y': (3, 1), 'z': (3, z), 'front_text': (10, {'messages': (9, (8, ['"Structura"', '"Мир А"', '"Metal"', '"123456"']))})})
    if name.endswith('banner'):
        block_entities.append({'id': (8, 'minecraft:banner'), 'x': (3, x), 'y': (3, 1), 'z': (3, z), 'patterns': (9, (10, [{'pattern': (8, 'minecraft:stripe_center'), 'color': (8, 'red')}]))})

for x in range(2, 10):
    blocks[x, 1, 30] = state('water', level=x - 2)
blocks[12, 1, 30] = state('oak_slab', type='bottom', waterlogged='true')
blocks[13, 1, 30] = state('oak_slab', type='top', waterlogged='true')
for x in range(20, 24):
    for y in range(1, 4):
        blocks[x, y, 30] = state('stone')
        blocks[20, y, 27 + x - 20] = state('stone')

def region_file(folder, chunks):
    (root / folder).mkdir(exist_ok=True)
    region = bytearray(8192)
    for ((cx, cz), chunk) in chunks.items():
        compressed = zlib.compress(tag(10, '', chunk))
        blob = struct.pack('>I', len(compressed) + 1) + b'\x02' + compressed
        sector = len(region) // 4096
        count = math.ceil(len(blob) / 4096)
        i = (cx + cz * 32) * 4
        region[i:i + 4] = struct.pack('>I', sector << 8 | count)
        region.extend(blob)
        region.extend(bytes(count * 4096 - len(blob)))
    (root / folder / 'r.0.0.mca').write_bytes(region)
chunks = {}
echunks = {}
for cz in range(2):
    for cx in range(2):
        palette = [state('air')]
        lookup = {json.dumps(palette[0], sort_keys=True): 0}
        indices = [0] * 4096
        for ((x, y, z), s) in blocks.items():
            if x // 16 != cx or z // 16 != cz:
                continue
            key = json.dumps(s, sort_keys=True)
            if key not in lookup:
                lookup[key] = len(palette)
                palette.append(s)
            indices[x % 16 + z % 16 * 16 + y * 256] = lookup[key]
        bits = max(4, (len(palette) - 1).bit_length())
        per = 64 // bits
        longs = [sum((indices[i + j] << j * bits for j in range(min(per, len(indices) - i)))) for i in range(0, len(indices), per)]
        bes = [b for b in block_entities if b['x'][1] // 16 == cx and b['z'][1] // 16 == cz]
        biome = 'minecraft:plains' if cx == 0 else 'minecraft:swamp'
        chunks[cx, cz] = {'DataVersion': (3, 3955), 'xPos': (3, cx), 'zPos': (3, cz), 'sections': (9, (10, [{'Y': (1, 0), 'block_states': (10, {'palette': (9, (10, palette)), 'data': (12, longs)}), 'biomes': (10, {'palette': (9, (8, [biome]))})}])), 'block_entities': (9, (10, bes))}
        es = [e for e in entities if int(e['Pos'][1][1][0]) // 16 == cx and int(e['Pos'][1][1][2]) // 16 == cz]
        echunks[cx, cz] = {'DataVersion': (3, 3955), 'Position': (11, [cx, cz]), 'Entities': (9, (10, es))}
region_file('region', chunks)
region_file('entities', echunks)
level = {'Data': (10, {'DataVersion': (3, 3955), 'LevelName': (8, 'Object gallery'), 'Player': (10, {'Dimension': (8, 'minecraft:overworld'), 'Pos': (9, (6, [16.0, 22.0, 30.0])), 'Rotation': (9, (5, [180.0, 40.0]))})})}
(root / 'level.dat').write_bytes(gzip.compress(tag(10, '', level)))
print(root)
