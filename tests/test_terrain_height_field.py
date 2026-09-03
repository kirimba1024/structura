import subprocess
import sys
from pathlib import Path

import numpy as np
import pytest

from structura_core.nbt import Structure
from tools.datapack.terrain_pod import drape_to_height

ROOT = Path(__file__).resolve().parent.parent
NICEVILLAGETRAIN = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[AManofKent]NiceVillageTrain.nbt"
)
HALF_TIMBERED_HOUSE = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[Otium]HalfTimberedHouse.nbt"
)


def test_drape_to_height_is_a_noop_at_zero_delta():
    pod = np.zeros((4, 12, 4), dtype=bool)
    pod[:, 3:9, :] = True
    height_field = np.full((4, 4), 20.0, dtype=np.float32)

    draped = drape_to_height(pod, 20, height_field)

    assert np.array_equal(draped, pod), (
        "drape_to_height must be a byte-identical no-op wherever height_field "
        "== reference_y -- this is the whole backward-compatibility guarantee "
        "behind shipping --terrain-drape as opt-in: every structure whose "
        "terrain reads as flat renders exactly as it did before this flag "
        "existed"
    )


def test_drape_to_height_shifts_each_column_independently():
    pod = np.zeros((3, 10, 1), dtype=bool)
    pod[:, 3:7, :] = True
    height_field = np.array([[20.0], [23.0], [16.0]], dtype=np.float32)

    draped = drape_to_height(pod, 20, height_field)

    assert np.array_equal(draped[0, :, 0], pod[0, :, 0]), (
        "delta=0 column must be untouched by a neighboring column's own shift"
    )
    assert draped[1, :, 0].tolist() == [False] * 6 + [True] * 4, (
        "delta=+3 column should have its content shifted 3 rows up"
    )
    assert draped[2, :, 0].tolist() == [True] * 3 + [False] * 7, (
        "delta=-4 column should have its content shifted 4 rows down, "
        "clipping the row that would fall below index 0 (out-of-range "
        "source rows go empty, never wrap around)"
    )


@pytest.mark.skipif(not NICEVILLAGETRAIN.exists(), reason="canonical asset not checked out")
def test_terrain_height_field_has_no_gaps_or_nan(tmp_path):
    from tools.datapack.envelope import terrain_height_field

    src = Structure(str(NICEVILLAGETRAIN))
    solid = np.zeros(src.size, dtype=bool)
    for pos, idx in src.present.items():
        solid[pos] = True
    margin = 5

    field = terrain_height_field(src, (solid.shape[0] + 2 * margin, solid.shape[2] + 2 * margin), margin)

    assert field is not None, "expected NiceVillageTrain to have GROUND_MARKERS"
    assert not np.isnan(field).any(), (
        "every cell of the reconstructed height field must have a real value "
        "-- the nearest-known-column fallback exists precisely so no cell is "
        "ever left undefined, even one with zero nearby GROUND_MARKERS signal"
    )


@pytest.mark.skipif(not NICEVILLAGETRAIN.exists(), reason="canonical asset not checked out")
def test_terrain_drape_never_touches_an_authored_block(tmp_path):
    enveloped = tmp_path / "enveloped.nbt"
    envelope_masks = tmp_path / "envelope.npz"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.envelope", str(NICEVILLAGETRAIN),
            str(enveloped), "--aura-radius", "0", "--cavern-aura-radius", "0",
            "--masks", str(envelope_masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    height_field = np.load(envelope_masks)["height_field"]
    assert not np.all(np.isnan(height_field)), (
        "expected NiceVillageTrain to have a real height_field -- if this "
        "fixture no longer does, swap in one that does; this test needs real "
        "terrain signal (some nonzero delta somewhere) to be meaningful"
    )

    final = tmp_path / "final.nbt"
    pod_masks = tmp_path / "pod.npz"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.terrain_pod", str(enveloped), str(final),
            "--envelope-masks", str(envelope_masks), "--masks", str(pod_masks),
            "--max-depth", "20", "--top-radius", "2", "--bulge", "4",
            "--wrap-radius", "3.0", "--wrap-smoothing", "2.0", "--wrap-taper", "0.15",
            "--terrain-drape",
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )

    before = Structure(str(enveloped))
    after = Structure(str(final))
    dx, dy, dz = (int(v) for v in np.load(pod_masks)["shift"])

    mismatches = []
    for (x, y, z), index in before.present.items():
        shifted = (x + dx, y + dy, z + dz)
        before_name = before.palette[index]
        after_name = after.name_at(shifted)
        if after_name != before_name:
            mismatches.append((shifted, before_name, after_name))

    assert not mismatches, (
        f"{len(mismatches)} authored block(s) changed or vanished after "
        f"--terrain-drape, e.g. {mismatches[:5]} (pos, was, now) -- "
        f"terrain_drape's safety net (pod intersected with ~solid & "
        f"~interior_air after draping) must guarantee every position the "
        f"source structure already occupied comes through completely "
        f"unchanged, exactly like every other additive mechanism in "
        f"terrain_pod.py"
    )


@pytest.mark.skipif(not HALF_TIMBERED_HOUSE.exists(), reason="canonical asset not checked out")
def test_terrain_drape_is_a_full_pipeline_noop_on_flat_ground(tmp_path):
    enveloped = tmp_path / "enveloped.nbt"
    envelope_masks = tmp_path / "envelope.npz"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.envelope", str(HALF_TIMBERED_HOUSE),
            str(enveloped), "--aura-radius", "0", "--cavern-aura-radius", "0",
            "--masks", str(envelope_masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    base_y = int(np.load(envelope_masks)["base_y"])
    height_field = np.load(envelope_masks)["height_field"]
    assert not np.all(np.isnan(height_field)), "expected a real height_field for this fixture"
    assert np.all(np.round(height_field - base_y) == 0), (
        "expected this fixture's own ground to read as exactly flat (delta=0 "
        "everywhere) -- if it no longer does, this test's premise needs a "
        "different fixture; it exists to catch --terrain-drape doing anything "
        "at all, including cosmetically (different stone/andesite/mossy_"
        "cobblestone variant picks from a shifted crop origin), when there's "
        "truly nothing to drape"
    )

    common_args = [
        "--max-depth", "20", "--top-radius", "2", "--bulge", "4",
        "--curve-amount", "11", "--curve-angle", "25", "--curve-twist", "65",
        "--rounding", "4.0", "--roundness", "0.2", "--smoothing", "2.2",
        "--geoid-amount", "10", "--geoid-cell", "10", "--pit-count", "5",
        "--pit-min-radius", "2", "--pit-max-radius", "4", "--wrap-radius", "3.0",
        "--wrap-smoothing", "2.0", "--wrap-taper", "0.15",
        "--cut-talus-radius", "1.5", "--cut-talus-taper", "1.19",
    ]
    flat_final = tmp_path / "flat_final.nbt"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.terrain_pod", str(enveloped), str(flat_final),
            "--envelope-masks", str(envelope_masks), *common_args,
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    draped_final = tmp_path / "draped_final.nbt"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.terrain_pod", str(enveloped), str(draped_final),
            "--envelope-masks", str(envelope_masks), *common_args, "--terrain-drape",
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )

    flat = Structure(str(flat_final))
    draped = Structure(str(draped_final))
    flat_blocks = {pos: flat.palette[i] for pos, i in flat.present.items()}
    draped_blocks = {pos: draped.palette[i] for pos, i in draped.present.items()}

    assert flat.size == draped.size, (
        f"--terrain-drape changed the output structure's size ({draped.size}) "
        f"relative to the flat baseline ({flat.size}) on ground this flat -- "
        f"it should be indistinguishable from --terrain-drape never having "
        f"been passed"
    )
    diff = {
        pos for pos in set(flat_blocks) | set(draped_blocks)
        if flat_blocks.get(pos) != draped_blocks.get(pos)
    }
    assert not diff, (
        f"{len(diff)} position(s) differ between --terrain-drape and the flat "
        f"baseline on ground that reads as perfectly flat (delta=0 "
        f"everywhere) -- draping itself is a proven no-op at zero delta, so "
        f"any full-pipeline difference here means something downstream (the "
        f"~solid/~interior_air safety net, most likely) is running -- and "
        f"perturbing the pod's crop origin, cascading into different "
        f"deterministic stone-variant picks -- even when there was nothing "
        f"to drape; regression of the 2026-09-04 fix gating that block on "
        f"an actual nonzero delta"
    )
