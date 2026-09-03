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
