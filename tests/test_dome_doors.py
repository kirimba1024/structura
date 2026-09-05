import ast
import subprocess
import sys
from pathlib import Path

import numpy as np
import pytest

from structura_core.nbt import Structure
from structura_geo.dome_doors import tunnel_levels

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
            sys.executable, "-m", "structura_geo.envelope", str(NICEVILLAGETRAIN),
            str(enveloped), "--aura-radius", "0", "--cavern-aura-radius", "0",
            "--glass-dome", "--glass-layers", "1", "--masks", str(envelope_masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    pre_port = tmp_path / "pre_port.nbt"
    pod_masks = tmp_path / "pod.npz"
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.terrain_pod", str(enveloped), str(pre_port),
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
            sys.executable, "-m", "structura_geo.dome_doors", str(pre_port), str(final),
            "--pod-masks", str(pod_masks), "--envelope-masks", str(envelope_masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True, timeout=60,
    )

    door_lines = [line for line in result.stdout.splitlines() if line.startswith("door ")]
    assert door_lines, (
        f"no door was placed at all, got: {result.stdout}{result.stderr}. Four "
        "used to be guaranteed because the search walked until the structure "
        "ran out, which put a door on the boundary whenever a ray found no "
        "wall; it now stops at the first non-solid cell and skips a facing "
        "with nothing to attach to, so fewer than four is a legitimate result "
        "and none at all is not."
    )

    structure = Structure(str(final))
    axis_by_facing = {"north": (2, -1), "south": (2, 1), "east": (0, 1), "west": (0, -1)}
    for line in door_lines:
        label, pos_str = line.split(": ", 1)
        facing = label.removeprefix("door ")
        pos = ast.literal_eval(pos_str)
        axis, sign = axis_by_facing[facing]
        assert all(0 <= v < limit for v, limit in zip(pos, structure.size)), (
            f"{facing} door at {pos} is outside the structure. A door needs "
            "nothing behind it -- it does not fall, and it is not what makes "
            "the bubble tight -- but it does have to land inside the piece. "
            "The backing assertion that used to be here was dropped when the "
            "dome stopped being allowed to reach past the ground under it: a "
            "ray can now leave the shell without ever crossing glass."
        )
