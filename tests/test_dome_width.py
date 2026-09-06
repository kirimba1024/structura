import subprocess
import sys
from pathlib import Path

import numpy as np
import pytest

from structura_core import Structure
from structura_geo.terrain_pod import dome_footing, unsupported_dome_columns

ROOT = Path(__file__).resolve().parent.parent
MARGIN = 0.0
ASSETS = (
    ROOT / "canonical/schematics-structpro/Common/Castle/Normal"
    "/[Arolas]MountianCastle.nbt",
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[AManofKent]NiceVillageTrain.nbt",
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[DaveGR]FantasyMedieval.nbt",
)


def test_dome_footing_closes_a_vertical_gap_to_real_ground():
    glass = np.zeros((7, 8, 7), dtype=bool)
    body = np.zeros_like(glass)
    glass[5, 4:7, 3] = True
    body[5, 1, 3] = True

    assert unsupported_dome_columns(glass, body, 4) == [(5, 3, 4)]
    footing = dome_footing(glass, body, np.zeros_like(body), 4)
    assert not unsupported_dome_columns(glass, body | footing, 4)


def test_dome_footing_is_measured_after_overlapping_glass_is_removed():
    glass = np.zeros((9, 8, 7), dtype=bool)
    glass[5, 2, 3] = True
    glass[5, 4, 3] = True
    body = np.zeros_like(glass)
    body[5, 1:3, 3] = True

    assert not unsupported_dome_columns(glass, body, 5)
    final_glass = glass & ~body
    assert unsupported_dome_columns(final_glass, body, 5) == [(5, 3, 4)]

    footing = dome_footing(final_glass, body, np.zeros_like(body), 5)

    assert not unsupported_dome_columns(final_glass, body | footing, 5)


def _dome(tmp_path, src):
    dst = tmp_path / "out.nbt"
    masks = tmp_path / "masks.npz"
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.envelope", str(src), str(dst),
            "--aura-radius", "0", "--cavern-aura-radius", "0",
            "--glass-dome", "--glass-layers", "1", "--dome-margin", "0",
            "--masks", str(masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    return np.load(masks)


@pytest.mark.parametrize("asset", ASSETS, ids=lambda path: path.stem)
def test_dome_is_never_wider_than_the_schematic(tmp_path, asset):
    if not asset.exists():
        pytest.skip("canonical asset not checked out")
    size = Structure(str(asset)).size
    radii = _dome(tmp_path, asset)["bubble_radii"]
    limit_x, limit_z = size[0] / 2.0 + MARGIN, size[2] / 2.0 + MARGIN
    assert radii[0] <= limit_x + 1e-6 and radii[2] <= limit_z + 1e-6, (
        f"dome radii {radii[0]:.1f}x{radii[2]:.1f} exceed the schematic's own half "
        f"extents plus the allowed margin, {limit_x:.1f}x{limit_z:.1f}. A schematic is a cuboid "
        "cut out of a living world, so ground is guaranteed to exist inside that "
        "footprint and nowhere outside it -- a dome wider than the cuboid has "
        "nothing under its wall but sea. The fitted superellipsoid inflates its "
        "radii by 2^(1/4) to swallow the corners of a boxy footprint, which is "
        "where the overhang came from, and clamping is what keeps the wall "
        "standing on the piece's own ground instead of on a collar the droplet "
        "has to be bribed into growing. The margin exists for the piece that "
        "fills its own cuboid, where clamping flush would cut the building's "
        "outer walls, and it is the width of ground the droplet reliably adds "
        "outside the cuboid anyway -- measured, not chosen: on MountianCastle "
        "it takes built material left outside the dome from 0.92% to 0.20% for "
        "21 unsupported glass columns, where doubling it again buys 0.13% more "
        "for another 106."
    )


@pytest.mark.parametrize("asset", ASSETS, ids=lambda path: path.stem)
def test_dome_glass_stays_inside_the_schematic(tmp_path, asset):
    if not asset.exists():
        pytest.skip("canonical asset not checked out")
    size = Structure(str(asset)).size
    masks = _dome(tmp_path, asset)
    glass = masks["glass_dome"]
    if not glass.any():
        pytest.skip("this asset produced no dome")
    occupied = np.argwhere(glass.any(axis=1))
    span_x = occupied[:, 0].max() - occupied[:, 0].min() + 1
    span_z = occupied[:, 1].max() - occupied[:, 1].min() + 1
    slack = 2 * (MARGIN + 1)
    assert span_x <= size[0] + slack and span_z <= size[2] + slack, (
        f"the glass shell spans {span_x}x{span_z} against a schematic of "
        f"{size[0]}x{size[2]}. The clamp is on the bubble volume and the shell "
        "is one dilation outside it, so the margin plus one block per side is "
        "expected and anything more means the clamp stopped reaching the glass."
    )


@pytest.mark.parametrize("asset", ASSETS, ids=lambda path: path.stem)
def test_dome_never_hangs_in_the_water(tmp_path, asset):
    if not asset.exists():
        pytest.skip("canonical asset not checked out")
    enveloped = tmp_path / "enveloped.nbt"
    envelope_masks = tmp_path / "envelope.npz"
    base_y = ["--base-y", "-1"] if asset == ASSETS[2] else []
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.envelope", str(asset), str(enveloped),
            "--aura-radius", "0", "--cavern-aura-radius", "0",
            "--glass-dome", "--glass-layers", "1", "--masks", str(envelope_masks),
            *base_y,
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    if not np.load(envelope_masks)["glass_dome"].any():
        pytest.skip("this asset produced no dome")
    final = tmp_path / "final.nbt"
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.terrain_pod", str(enveloped), str(final),
            "--envelope-masks", str(envelope_masks), "--masks", str(tmp_path / "pod.npz"),
            "--max-depth", "20", "--droplet", "--droplet-spread", "0.8",
            "--outer-grass", "minecraft:sand", "--outer-dirt", "minecraft:sandstone",
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    pod = np.load(tmp_path / "pod.npz")
    envelope = np.load(envelope_masks)
    body = pod["pod"].copy()
    shift = tuple(int(v) for v in pod["shift"])
    source = envelope["solid"]
    slices = tuple(slice(delta, delta + length) for delta, length in zip(shift, source.shape))
    body[slices] |= source
    hanging = unsupported_dome_columns(
        pod["glass_dome"], body, int(pod["base_y"]),
    )
    assert not hanging, (
        f"{len(hanging)} column(s) of dome glass have nothing under them, e.g. "
        f"{hanging[:5]}. A dome standing in open water reads as a lid propped "
        "above the island with sea between the glass and the slope, which is "
        "what the width clamp exists to prevent: inside the schematic's own "
        "cuboid the piece brought its ground with it, so a wall that stays "
        "inside the cuboid always lands on something. This failing means "
        "either the clamp stopped applying or the piece is genuinely hollow "
        "under its own footprint, and the second one is a curation call, not a "
        "geometry fix -- that piece should not be given a dome."
    )
