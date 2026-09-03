import subprocess
import sys
from pathlib import Path

import numpy as np
import pytest

from structura_core.nbt import Structure

ROOT = Path(__file__).resolve().parent.parent
NICEVILLAGETRAIN = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[AManofKent]NiceVillageTrain.nbt"
)
MAX_ADJACENT_WIDTH_JUMP = 10


@pytest.mark.skipif(not NICEVILLAGETRAIN.exists(), reason="canonical asset not checked out")
def test_cave_pod_tapers_without_a_cliff(tmp_path):
    enveloped = tmp_path / "enveloped.nbt"
    envelope_masks = tmp_path / "envelope.npz"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.envelope", str(NICEVILLAGETRAIN),
            str(enveloped), "--aura-radius", "1.0", "--masks", str(envelope_masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    final = tmp_path / "final.nbt"
    pod_masks = tmp_path / "pod.npz"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.terrain_pod", str(enveloped), str(final),
            "--envelope-masks", str(envelope_masks), "--masks", str(pod_masks),
            "--max-depth", "40", "--soil-depth", "0", "--grass", "minecraft:stone",
            "--top-radius", "2", "--bulge", "4", "--curve-amount", "11", "--curve-angle", "25",
            "--curve-twist", "65", "--rounding", "4.0", "--roundness", "0.2",
            "--smoothing", "2.2", "--geoid-amount", "10", "--geoid-cell", "10",
            "--pit-count", "5", "--pit-min-radius", "2", "--pit-max-radius", "4",
            "--wrap-radius", "5.0", "--wrap-smoothing", "2.0", "--wrap-taper", "0.35",
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )

    structure = Structure(str(final))
    solid = np.zeros(structure.size, dtype=bool)
    air_names = {"minecraft:air", "minecraft:cave_air", "minecraft:void_air"}
    for pos, index in structure.present.items():
        if structure.palette[index] not in air_names:
            solid[pos] = True

    base_y = int(np.load(pod_masks)["base_y"])
    widths = []
    for y in range(0, base_y):
        xs = np.nonzero(solid[:, y, :])[0]
        widths.append(int(xs.max() - xs.min() + 1) if len(xs) else 0)

    jumps = [abs(b - a) for a, b in zip(widths, widths[1:])]
    assert max(jumps) <= MAX_ADJACENT_WIDTH_JUMP, (
        f"pod width jumps by {max(jumps)} blocks between two adjacent Y-layers "
        f"below ground (widths={widths}) -- the profile-based capsule and the "
        f"wrap-taper collar disagree on width at their handoff (regression: "
        f"radius_profile's peak_radius/belly_t must track the plinth's own "
        f"widest reach -- see terrain_pod.py main(), plinth_peak_radius)"
    )


@pytest.mark.skipif(not NICEVILLAGETRAIN.exists(), reason="canonical asset not checked out")
def test_pod_never_rises_above_base_y(tmp_path):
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
    final = tmp_path / "final.nbt"
    pod_masks = tmp_path / "pod.npz"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.terrain_pod", str(enveloped), str(final),
            "--envelope-masks", str(envelope_masks), "--masks", str(pod_masks),
            "--max-depth", "20", "--top-radius", "2", "--bulge", "4",
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )

    masks = np.load(pod_masks)
    pod = masks["pod"]
    base_y = int(masks["base_y"])
    solid_ys = np.flatnonzero(pod.any(axis=(0, 2)))
    topmost = int(solid_ys.max()) if len(solid_ys) else -1
    assert topmost <= base_y, (
        f"terrain_pod generated solid pod material up to Y={topmost}, above "
        f"base_y={base_y} (both in the pod.npz's own frame) -- the pod must "
        f"never rise higher than the structure's own ground level, or it "
        f"buries/overlaps the building instead of sitting cleanly below it"
    )
