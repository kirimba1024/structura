import ast
import subprocess
import sys
from pathlib import Path

import numpy as np
import pytest

from structura_core import AIR_NAMES
from structura_core.nbt import Structure
from structura_geo.dome_doors import (
    find_dome_access, find_dome_apex, top_hatch_cells, tunnel_levels,
)
from structura_geo.placement_report import dome_metrics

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


def test_raised_access_never_uses_the_opposite_wall():
    center = (10, 4, 10)
    size = (21, 15, 21)
    shell = {(10, 4, 17), (10, 6, 3)}

    access = find_dome_access(
        shell.__contains__, lambda _pos: False, center, axis=2, sign=-1,
        size=size, max_lift=4,
    )

    assert access == ((10, 6, 10), (10, 6, 3), 2), (
        "a buried north wall may become exposed a few blocks higher; it must "
        "never fall back to the visible south wall and bore a mislabeled tube "
        "across the whole dome"
    )


def test_access_below_the_piece_lifts_to_a_tube_with_a_floor():
    shell = {(10, 1, 3)}
    access = find_dome_access(
        shell.__contains__, lambda _pos: False, (10, -1, 10),
        axis=2, sign=-1, size=(21, 15, 21), max_lift=4,
    )
    assert access == ((10, 1, 10), (10, 1, 3), 2)


def test_access_moves_along_the_wall_instead_of_leaving_a_drop():
    center = (10, 4, 10)
    size = (21, 12, 21)
    shell = {(x, 4, 3) for x in range(21)}

    access = find_dome_access(
        shell.__contains__, lambda _pos: False, center, axis=2, sign=-1,
        size=size, walkable=lambda shell, _axis, _sign: shell[0] == 7,
    )

    assert access == ((7, 4, 10), (7, 4, 3), 2)


def test_access_prefers_a_nearby_existing_cavity():
    center = (5, 4, 5)
    shell = {(1, 4, 5), (1, 4, 6)}

    def preferred(pos):
        return pos[0] >= 2 and pos[2] == 6

    access = find_dome_access(
        shell.__contains__, lambda _pos: False, center, axis=0, sign=-1,
        size=(11, 9, 11), walkable=lambda *_args: True,
        preferred=preferred,
    )

    assert access == ((5, 4, 6), (1, 4, 6), 0)


def test_top_hatch_only_replaces_one_glass_block():
    cells = dict(top_hatch_cells((8, 20, 8)))

    assert "trapdoor" in cells[(8, 20, 8)] and "open=false" in cells[(8, 20, 8)]
    assert len(cells) == 1


def test_top_hatch_requires_all_eight_horizontal_neighbours_to_be_glass():
    shell = np.zeros((7, 4, 7), dtype=bool)
    shell[2:5, 2, 2:5] = True

    class Source:
        size = shell.shape

        def name_at(self, pos):
            return "minecraft:glass" if shell[pos] else "minecraft:air"

    center = (3, 1, 3)
    apex = find_dome_apex(shell, (0, 0, 0), center, Source(), lambda _pos: False)
    assert apex == (3, 2, 3)

    shell[2, 2, 2] = False
    assert find_dome_apex(
        shell, (0, 0, 0), center, Source(), lambda _pos: False,
    ) is None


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
            "--max-depth", "20", "--droplet", "--droplet-spread", "0.8",
            "--outer-grass", "minecraft:sand", "--outer-dirt", "minecraft:sandstone",
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    final = tmp_path / "final.nbt"
    result = subprocess.run(
        [
            sys.executable, "-m", "structura_geo.dome_doors", str(pre_port), str(final),
            "--pod-masks", str(pod_masks), "--envelope-masks", str(envelope_masks),
            "--top-hatch",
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

    before = Structure(str(pre_port))
    structure = Structure(str(final))
    masks = np.load(pod_masks)
    footprint = masks["raw_footprint"]
    xs, zs = np.nonzero(footprint)
    center = (int(round(xs.mean())), int(masks["base_y"]), int(round(zs.mean())))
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
        assert (pos[axis] - center[axis]) * sign > 0, (
            f"{facing} door at {pos} is on the opposite side of center {center}. "
            "A buried wall must be found by lifting the outward ray, never by "
            "scanning through the dome until the opposite wall appears"
        )
        shell = masks["glass_dome"]
        def in_shell(point):
            return (
                all(0 <= value < limit for value, limit in zip(point, shell.shape))
                and bool(shell[point])
            )
        crossed = in_shell(pos)
        for step in range(1, max(structure.size) + 1):
            lower = list(pos)
            lower[axis] -= sign * step
            upper = lower.copy()
            upper[1] += 1
            assert all(0 <= value < limit for value, limit in zip(upper, structure.size))
            assert structure.name_at(tuple(lower)) in AIR_NAMES | {None}
            assert structure.name_at(tuple(upper)) in AIR_NAMES | {None}
            if crossed:
                break
            crossed = in_shell(tuple(lower))
        assert crossed, f"{facing} access never crossed the dome shell"

    assert any("trapdoor" in name for name in structure.palette)
    hatch_line = next(line for line in result.stdout.splitlines() if line.startswith("hatch top:"))
    hatch = ast.literal_eval(hatch_line.split(": ", 1)[1])
    assert "trapdoor" in structure.name_at(hatch)

    envelope = np.load(envelope_masks)
    shift = tuple(int(v) for v in masks["shift"])
    for point in np.argwhere(envelope["solid"]):
        pos = tuple(int(value + delta) for value, delta in zip(point, shift))
        assert structure.name_at(pos) == before.name_at(pos), (
            f"authored block {pos} changed from {before.name_at(pos)} to "
            f"{structure.name_at(pos)} while cutting access"
        )

    access = dome_metrics(structure, before, envelope, masks)
    assert access == {
        "side_accesses": len(door_lines), "top_hatches": 1,
        "blocked_accesses": 0, "dome_support_gaps": 0, "dry_leak": 0.0,
    }
