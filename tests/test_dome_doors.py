import ast
import subprocess
import sys
from pathlib import Path

import numpy as np
import pytest

from structura_core.nbt import Structure
from tools.datapack.dome_doors import tunnel_levels

ROOT = Path(__file__).resolve().parent.parent
NICEVILLAGETRAIN = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[AManofKent]NiceVillageTrain.nbt"
)


def test_tunnel_levels_terminates_when_door_is_behind_the_dome_exit():
    levels = list(tunnel_levels((5, 10, 5), dome_exit=20, door_axis_pos=19, axis=0, sign=1))

    assert levels == [(19, 10, 5), (20, 10, 5)], (
        "a door can legitimately land at or behind the dome's own exit point "
        "(no pod material past the glass in that direction at all), not only "
        "further out -- a walk that steps by `sign` from dome_exit looking for "
        "an exact match on door_axis_pos never terminates in that case"
    )


def test_tunnel_levels_spans_dome_exit_to_door_forward():
    levels = list(tunnel_levels((5, 10, 5), dome_exit=20, door_axis_pos=23, axis=0, sign=1))

    assert levels == [(20, 10, 5), (21, 10, 5), (22, 10, 5), (23, 10, 5)]


@pytest.mark.skipif(not NICEVILLAGETRAIN.exists(), reason="canonical asset not checked out")
def test_underwater_dome_pipeline_completes_with_connected_doors(tmp_path):
    enveloped = tmp_path / "enveloped.nbt"
    envelope_masks = tmp_path / "envelope.npz"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.envelope", str(NICEVILLAGETRAIN),
            str(enveloped), "--aura-radius", "0", "--cavern-aura-radius", "0",
            "--glass-dome", "--glass-layers", "1", "--masks", str(envelope_masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    pre_port = tmp_path / "pre_port.nbt"
    pod_masks = tmp_path / "pod.npz"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.terrain_pod", str(enveloped), str(pre_port),
            "--envelope-masks", str(envelope_masks), "--masks", str(pod_masks),
            "--max-depth", "20", "--top-radius", "2", "--bulge", "4",
            "--wrap-radius", "3.0", "--wrap-smoothing", "2.0", "--wrap-taper", "0.15",
            "--outer-grass", "minecraft:sand", "--outer-dirt", "minecraft:sandstone",
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    final = tmp_path / "final.nbt"
    result = subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.dome_doors", str(pre_port), str(final),
            "--pod-masks", str(pod_masks), "--envelope-masks", str(envelope_masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True, timeout=60,
    )

    door_lines = [line for line in result.stdout.splitlines() if line.startswith("door ")]
    assert len(door_lines) == 4, f"expected all 4 doors reported, got: {result.stdout}"

    structure = Structure(str(final))
    axis_by_facing = {"north": (2, -1), "south": (2, 1), "east": (0, 1), "west": (0, -1)}
    for line in door_lines:
        label, pos_str = line.split(": ", 1)
        facing = label.removeprefix("door ")
        pos = ast.literal_eval(pos_str)
        axis, sign = axis_by_facing[facing]
        behind = list(pos)
        behind[axis] -= sign
        assert tuple(behind) in structure.present, (
            f"{facing} door at {pos} has nothing behind it along its own axis "
            f"(pos {tuple(behind)} is air) -- a sealed door with open space on "
            f"both sides doesn't actually seal anything; every door must sit "
            f"directly against solid (the dome's own glass, or the connecting "
            f"tunnel wall), not stranded"
        )


@pytest.mark.skipif(not NICEVILLAGETRAIN.exists(), reason="canonical asset not checked out")
def test_underwater_pod_never_bulges_past_the_glass_dome(tmp_path):
    from tools.datapack.terrain_pod import bubble_mask
    from structura_core.voxel import dilation

    enveloped = tmp_path / "enveloped.nbt"
    envelope_masks = tmp_path / "envelope.npz"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.envelope", str(NICEVILLAGETRAIN),
            str(enveloped), "--aura-radius", "0", "--cavern-aura-radius", "0",
            "--glass-dome", "--glass-layers", "1", "--masks", str(envelope_masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    pre_port = tmp_path / "pre_port.nbt"
    pod_masks = tmp_path / "pod.npz"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.terrain_pod", str(enveloped), str(pre_port),
            "--envelope-masks", str(envelope_masks), "--masks", str(pod_masks),
            "--max-depth", "20", "--top-radius", "2", "--bulge", "4",
            "--wrap-radius", "3.0", "--wrap-smoothing", "2.0", "--wrap-taper", "0.15",
            "--outer-grass", "minecraft:sand", "--outer-dirt", "minecraft:sandstone",
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )

    env = np.load(envelope_masks)
    pad = np.load(pod_masks)
    pod = pad["pod"]
    margin_x = round(float(pad["shift"][0]))
    margin_z = round(float(pad["shift"][2]))
    shift_y = round(float(pad["shift"][1]))
    dome_center = (
        env["bubble_center"][0] + margin_x,
        env["bubble_center"][1] + shift_y,
        env["bubble_center"][2] + margin_z,
    )
    allowed = dilation(
        bubble_mask(pod.shape, dome_center, env["bubble_radii"], float(env["bubble_power"])),
        float(env["glass_thickness"]),
    )

    outside = pod & ~allowed
    assert not outside.any(), (
        f"{int(outside.sum())} pod block(s) sit outside the dilated glass-dome "
        f"volume -- the underwater seabed pod should never bulge past the dome "
        f"it surrounds, only fill in up to its own glass shell"
    )
