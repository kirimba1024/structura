import argparse, hashlib, io, json, os, subprocess, tempfile, zipfile
import numpy as np
from PIL import Image
from pathlib import Path
root = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser(description='Rebuild the 1.21.1 native object catalog from local Minecraft resources and legacy shape contracts')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--mappings', type=Path, required=True)
args = parser.parse_args()
client = args.minecraft / 'versions/1.21.1/1.21.1.jar'
metadata = json.loads(client.with_suffix('.json').read_text())
for (path, key) in [(client, 'client'), (args.mappings, 'client_mappings')]:
    if hashlib.sha1(path.read_bytes()).hexdigest() != metadata['downloads'][key]['sha1']:
        raise ValueError(f'Incorrect Minecraft 1.21.1 input: {path}')
fields = {}
inside = False
for line in args.mappings.read_text().splitlines():
    if line.startswith('net.minecraft.client.model.geom.ModelLayers ->'):
        inside = True
        continue
    if inside and line and (not line.startswith((' ', '#'))):
        break
    if inside and 'ModelLayerLocation ' in line and ('(' not in line):
        (source, destination) = line.strip().split(' -> ')
        fields[source.split()[-1]] = destination
libraries = [args.minecraft / 'libraries' / entry['downloads']['artifact']['path'] for entry in metadata['libraries'] if 'artifact' in entry.get('downloads', {})]
with tempfile.TemporaryDirectory(prefix='structura-models-') as directory:
    subprocess.run(['javac', '-d', directory, str(Path(__file__).with_name('ExtractNativeModels.java'))], check=True)
    classpath = os.pathsep.join(map(str, [directory, client, *[p for p in libraries if p.is_file()]]))
    process = subprocess.run(['java', '-cp', classpath, 'dev.structura.tools.ExtractNativeModels', '--layers', *[f'{k}={v}' for (k, v) in sorted(fields.items())]], cwd=directory, capture_output=True, text=True, check=True)
    extracted = json.loads(process.stdout[process.stdout.index('{"version"'):])
from structura_render.entity_shapes import entity_shape
from structura_render.geometry import box_corners, rotate_y, CUBE_FACES
from structura_render.shape_geometry import WORLD_UV, SIGNED_AXIS
from structura_render.mob_catalog import MOB_SPECS, _COMMON_MOBS
from structura_render.entity_models import _quads
jar = zipfile.ZipFile(client)
layers = extracted['layers']
textures = set((n.removeprefix('assets/minecraft/textures/').removesuffix('.png') for n in jar.namelist() if n.startswith('assets/minecraft/textures/') and n.endswith('.png')))

def inverse(uv, t):
    (u, v) = uv
    return {0: (1 - u, v), 1: (u, 1 - v), 2: (1 - v, u), 3: (1 - u, 1 - v), 4: (v, 1 - u), 5: (v, u), 6: (1 - v, 1 - u)}.get(t, (u, v))

def rounded(v):
    return round(float(v), 7)

def bake(part):
    corners = part.get('corners', box_corners(part['lo'], part['hi']))
    rotated = rotate_y(np.asarray(corners), part.get('angle', 0))
    faces = part.get('faces') or {k: part.get('crop') for k in CUBE_FACES}
    quads = []
    for (face, crop) in faces.items():
        vs = []
        for idx in CUBE_FACES[face]:
            uv = []
            for axis in WORLD_UV[face]:
                (j, sign) = SIGNED_AXIS[axis]
                lo = part['lo'][j]
                hi = part['hi'][j]
                f = (float(corners[idx][j]) - lo) / (hi - lo) if hi != lo else 0
                uv.append(f if sign == 1 else 1 - f)
            uv = inverse(uv, (part.get('turns') or {}).get(face))
            if crop:
                uv = [crop[0] + uv[0] * (crop[2] - crop[0]), crop[1] + uv[1] * (crop[3] - crop[1])]
            else:
                image = Image.open(io.BytesIO(jar.read('assets/minecraft/textures/' + part['texture'] + '.png')))
                uv = [uv[0] * image.width, uv[1] * image.height]
            vs.append([*[rounded(x) for x in rotated[idx]], *[rounded(x) for x in uv]])
        q = {'texture': part['texture'], 'vertices': vs, 'direction': face}
        if part.get('tint') is not None:
            q['tint'] = list(part['tint'])
        quads.append(q)
    return quads
keys = {'facing', 'rotation', 'part', 'type', 'attached'}
blocks = {}
for name in jar.namelist():
    if not name.startswith('assets/minecraft/blockstates/') or not name.endswith('.json'):
        continue
    base = Path(name).stem
    if base in ('water', 'lava', 'bubble_column', 'end_portal', 'end_gateway'):
        continue
    js = json.loads(jar.read(name))
    variants = {'': {}}
    if base.endswith('_chest') or base == 'chest':
        variants = {'type=' + t: {} for t in ['single', 'left', 'right']}
    elif base.endswith('_bed'):
        variants = {'part=' + t: {} for t in ['head', 'foot']}
    elif base.endswith('shulker_box'):
        variants = {'facing=' + t: {} for t in ['up', 'down', 'north', 'south', 'east', 'west']}
    elif base.endswith('_hanging_sign') and '_wall_' not in base:
        variants = {'attached=' + t: {} for t in ['true', 'false']}
    entries = {}
    for state in variants:
        props = dict((p.split('=') for p in state.split(',') if p))
        parts = entity_shape('minecraft:' + base, props)
        if parts is None:
            continue
        for part in parts:
            texture = part['texture']
            bits = texture.split('/')
            (group, last) = bits[-2:]
            if texture not in textures:
                part['texture'] = next((v for v in ['/'.join(bits[:-1] + [last.removeprefix(group + '_')]), '/'.join(bits[:-2] + [last])] if v in textures), texture)
        if any((p['texture'] not in textures for p in parts)):
            continue
        props = {k: v for (k, v) in props.items() if k in keys}
        key = ','.join((k + '=' + v for (k, v) in sorted(props.items())))
        entries[key] = sum((bake(p) for p in parts), [])
    if entries:
        blocks[base] = entries
models = {k: list(_quads(v)) for (k, v) in layers.items()}
models = {k: [[[*[rounded(v) for v in p], *[rounded(v) for v in uv]] for (p, uv) in zip(points, uvs)] for (points, uvs) in quads] for (k, quads) in models.items()}
if 'MOOSHROOM' not in models:
    models['MOOSHROOM'] = models['COW']

def release(s):
    parts = s.split('/')
    (g, n) = parts[-2:]
    return [s, '/'.join(parts[:-1] + [n.removeprefix(g + '_')]), '/'.join(parts[:-2] + [n])]
creatures = {}
for (kind, (family, stems, scale)) in (MOB_SPECS | _COMMON_MOBS).items():
    candidates = [x for stem in stems for x in release(stem)]
    tex = next((s for s in candidates if s in textures), None)
    layer = {'pufferfish': 'PUFFERFISH_SMALL', 'tropical_fish': 'TROPICAL_FISH_SMALL', 'giant': 'GIANT'}.get(kind, kind.upper())
    if tex and layer in models:
        creatures[kind] = {'layer': layer, 'texture': tex}
creatures['armor_stand'] = {'layer': 'ARMOR_STAND', 'texture': 'entity/armorstand/wood'}
creatures['player'] = {'layer': 'PLAYER', 'texture': 'entity/player/wide/steve'}
result = {'version': '1.21.1', 'models': models, 'parts': layers, 'creatures': creatures, 'blocks': blocks}
out = root / 'Modules/Engine/Assets/Sources/ObjectModels.json'
out.write_text(json.dumps(result, separators=(',', ':'), sort_keys=True) + '\n')
print(len(models), 'models', len(creatures), 'creatures', len(blocks), 'special block types', out.stat().st_size, 'bytes')
