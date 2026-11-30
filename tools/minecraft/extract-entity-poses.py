import argparse
import hashlib
import json
import os
from pathlib import Path
import tempfile

from client_probe import JavaCapture

parser = argparse.ArgumentParser(description='Capture saved native entity poses without mappings, a world or a client copy')
parser.add_argument('--minecraft', type=Path, default=Path.home() / 'Library/Application Support/minecraft')
parser.add_argument('--output', type=Path, required=True)
mode = parser.add_mutually_exclusive_group(required=True)
mode.add_argument('--riding-poses', action='store_true')
mode.add_argument('--saved-look', action='store_true')
mode.add_argument('--special-roots', action='store_true')
mode.add_argument('--death-roots', action='store_true')
mode.add_argument('--named-roots', action='store_true')
mode.add_argument('--sleeping-roots', action='store_true')
mode.add_argument('--pose-traits', action='store_true')
args = parser.parse_args()
capture = JavaCapture(args.minecraft, args.output, 'Native entity pose capture')
if args.sleeping_roots:
    entry, marker, fixture_name = 'ExtractSleepingRoots', 'STRUCTURA_SLEEPING_ROOTS=', 'NativeSleepingRoots.json'
    expected_samples, expected_profiles = 1520, 380
    scope = 'Actual native renderer constructors and setupRotations/scale for sleeping Camel, Pufferfish, Slime/MagmaCube, Phantom and Wither, with Cow/Spider/Shulker controls; four bed facings and none, names, living passengers, saved yaw, death, Camel baby and Sitting precedence, size/puff/invulnerability and all six Shulker attachments; pure bed-facing getter input in hidden native subclasses, no loaded world; native standing-eye prefix before renderer setup, outer attribute scale 1; numeric coordinate getter inputs, signed original JAR, no window, downloads, mappings or client copy.'
elif args.named_roots:
    entry, marker, fixture_name = 'ExtractNamedRoots', 'STRUCTURA_NAMED_ROOTS=', 'NativeNamedSpecialRoots.json'
    expected_samples, expected_profiles = 1536, 384
    scope = 'Actual native constructors and setupRotations/scale for Pufferfish, Slime, MagmaCube, Phantom and Wither; size/puff/invulnerability fields including native long/double int conversions; native dimensions, normal/Dinnerbone, standalone/living passenger, two yaw and three pitch values, alive/death; native prepare/setup head locals with initial unsaved side-head angles; outer attribute scale 1, original signed JAR, no loaded world, window, downloads, mappings or client copy.'
elif args.death_roots:
    entry, marker, fixture_name = 'ExtractDeathRoots', 'STRUCTURA_DEATH_ROOTS=', 'NativeDeathRoots.json'
    expected_samples, expected_profiles = 1364, 115
    scope = 'Native setupRotations/scale on 83 registered living renderer families, six DeathTime values, two yaw values; named/sleeping/living-vehicle combinations, Camel baby/sitting and six Shulker attachments; sleeping death samples include native standing-eye bed displacement before rotations, no sleeping zero-tick samples; water runtime flag explicitly true, outer attribute scale 1; native numeric DeathTime getter inputs; original signed client, no world, windows, downloads, mappings or client copy.'
elif args.special_roots:
    entry, marker, fixture_name = 'ExtractSpecialRoots', 'STRUCTURA_SPECIAL_ROOTS=', 'NativeSpecialRoots.json'
    expected_samples, expected_profiles = 720, 720
    scope = 'Native Camel/Shulker renderer setupRotations and scale, native model prepare/setup and actual draw vertices reconstructed into head matrices; Camel standing/settled sitting and both ages, Shulker six attachment faces and two Peek values, three saved yaw values, saved pitch, normal/Dinnerbone, standalone/boat/horse; registered EntityTypes, native dimensions and passenger/name getters; original installed client, no world, window, downloads, mappings or client copy.'
elif args.saved_look:
    entry, marker, fixture_name = 'ExtractSavedLook', 'STRUCTURA_SAVED_LOOK=', 'NativeSavedLook.json'
    expected_samples, expected_profiles = 396, 396
    scope = 'Full native prepareMobModel/setupAnim at saved-state entry for 15 registered passenger EntityTypes, 33 saved configurations, two model ages, yaw -120/0/120 with living horse vehicle and normal/Dinnerbone renderer look arguments; native body/head fields set independently before prepare (Horse reads these directly), Shulker keeps accepted body field 0; Camel settled sit, Bat state entry and Armadillo native state update; Wolf uses a hidden native subclass with pure sitting/anger/head-roll/shake getter inputs to avoid unused world variant registry access; head and ancestor parts only, not full renderer placement; no world, window, downloads, mappings or client copy.'
elif args.riding_poses:
    entry, marker, fixture_name = 'ExtractRidingPose', 'STRUCTURA_RIDING_POSE=', 'NativeRidingPose.json'
    expected_samples, expected_profiles = 84, 84
    scope = 'Native model root, head and legs with zero limb inputs for 21 registered passenger types. Includes saved look, equipment and body yaw on native vehicles.'
else:
    entry, marker, fixture_name = 'NativeEntityEquipment', 'STRUCTURA_ENTITY_POSE_TRAITS=', 'EntityPoseTraits.json'
    scope = 'Native client piglin_loved item tag verified against the client item registry.'
if args.pose_traits:
    names = [entry + '.java']
else:
    names = [entry + '.java', 'NativePoseEntity.java', 'NativeModelParts.java', 'NativeEntityEquipment.java']
    if not args.riding_poses:
        names.append('ExtractRidingPose.java')
    if args.death_roots or args.named_roots or args.sleeping_roots:
        names.extend(['ExtractSpecialRoots.java', 'NativeRendererContext.java'])
    if args.named_roots or args.sleeping_roots:
        names.extend(['ExtractDeathRoots.java', 'NativeNumericInputs.java'])
sources = [Path(__file__).with_name(name).resolve() for name in names]
provenance = {'minecraft': '1.21.1', 'client_sha256': capture.client_sha256,
              'source_sha256': {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sources}, 'processes': capture.processes,
              'scope': scope}
renderer_registry = Path(__file__).resolve().parents[2] / 'Modules/Engine/Meshing/Tests/Fixtures/NativeRendererScales.json'
if args.death_roots: provenance['renderer_registry_sha256'] = hashlib.sha256(renderer_registry.read_bytes()).hexdigest()
try:
    with tempfile.TemporaryDirectory(prefix='structura-entity-poses-') as temporary:
        directory = Path(temporary)
        classpath = os.pathsep.join(str(p) for p in [directory, capture.client, *capture.libraries] if p == directory or p.is_file())
        javac, java = capture.tools('javac', 'java')
        capture.run([javac, '-J-Xmx256m', '-J-XX:ActiveProcessorCount=2', '-cp', classpath, '-d', str(directory), *map(str, sources)], directory, 'compile.log')
        extra = []
        if args.death_roots:
            extra = [str(renderer_registry)]
        capture.run([java, '-Xmx256m', '-XX:ActiveProcessorCount=2', '-Djava.awt.headless=true', '-cp', classpath, 'dev.structura.tools.' + entry, *extra], directory, 'capture.log')
        text = (capture.output / 'capture.log').read_text().split(marker, 1)[1]
        native, _ = json.JSONDecoder().raw_decode(text)
        if native['version'] != '1.21.1':
            raise ValueError('Unexpected native client version')
        if args.pose_traits:
            if not native['piglin_loved']:
                raise ValueError('Missing native Piglin pose traits')
        else:
            if len(native['samples']) != expected_samples or len(native['profiles']) != expected_profiles:
                raise ValueError('Incomplete native entity pose capture')
            native['scope'] = provenance['scope']
        native['client_sha256'] = capture.client_sha256
        fixture = capture.output / fixture_name
        fixture.write_text(json.dumps(native, separators=(',', ':'), sort_keys=True) + '\n')
        provenance['fixture_sha256'] = hashlib.sha256(fixture.read_bytes()).hexdigest()
finally:
    (capture.output / 'provenance.json').write_text(json.dumps(provenance, indent=2) + '\n')
print(fixture)
