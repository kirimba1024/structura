import subprocess
import sys
from pathlib import Path

import numpy as np
import pytest

from conftest import warn_if_not_one_connected_piece
from structura_core.nbt import Structure

ROOT = Path(__file__).resolve().parent.parent
NICEVILLAGETRAIN = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[AManofKent]NiceVillageTrain.nbt"
)
DAVEGR_FANTASYMEDIEVAL = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[DaveGR]FantasyMedieval.nbt"
)
HALF_TIMBERED_HOUSE = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[Otium]HalfTimberedHouse.nbt"
)
MAX_ADJACENT_WIDTH_JUMP = 10


@pytest.mark.skipif(not NICEVILLAGETRAIN.exists(), reason="canonical asset not checked out")
def test_cave_pod_tapers_without_a_cliff(tmp_path):
    enveloped = tmp_path / "enveloped.nbt"
    envelope_masks = tmp_path / "envelope.npz"
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.envelope", str(NICEVILLAGETRAIN),
            str(enveloped), "--aura-radius", "1.0", "--masks", str(envelope_masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    final = tmp_path / "final.nbt"
    pod_masks = tmp_path / "pod.npz"
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.terrain_pod", str(enveloped), str(final),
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
            sys.executable, "-m", "structura_geo.envelope", str(NICEVILLAGETRAIN),
            str(enveloped), "--aura-radius", "0", "--cavern-aura-radius", "0",
            "--masks", str(envelope_masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    final = tmp_path / "final.nbt"
    pod_masks = tmp_path / "pod.npz"
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.terrain_pod", str(enveloped), str(final),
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


def test_dome_ring_footprint_uses_row_zero_for_negative_base_y():
    from structura_geo.terrain_pod import dome_ring_footprint

    glass_dome = np.zeros((5, 6, 5), dtype=bool)
    glass_dome[2, 0, 2] = True
    glass_dome[2, 5, 2] = True

    ring = dome_ring_footprint(glass_dome, base_y=-1)

    assert ring[2, 2], (
        "row 0 (the only real row available for a structure with no floor "
        "of its own, base_y=-1) must count towards the dome's ground-level "
        "footprint"
    )
    assert ring.sum() == 1, (
        f"got {ring.sum()} footprint cells, expected exactly 1 -- "
        f"glass_dome[:, base_y, :] with base_y=-1 used to be a bare numpy "
        f"index, which silently wraps to the LAST row (here picking up the "
        f"apex at row 5 instead of the ground-level row 0), giving the "
        f"pod's footprint the dome's narrow apex width instead of its wide "
        f"base -- exactly why the pod ended up smaller than the dome"
    )


@pytest.mark.skipif(not DAVEGR_FANTASYMEDIEVAL.exists(), reason="canonical asset not checked out")
def test_davegr_underwater_dome_ring_is_the_wide_base_not_the_narrow_apex(tmp_path):
    from structura_geo.terrain_pod import dome_ring_footprint

    enveloped = tmp_path / "enveloped.nbt"
    envelope_masks = tmp_path / "envelope.npz"
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.envelope", str(DAVEGR_FANTASYMEDIEVAL),
            str(enveloped), "--aura-radius", "0", "--cavern-aura-radius", "0",
            "--glass-dome", "--glass-layers", "1", "--base-y", "-1",
            "--masks", str(envelope_masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )

    masks = np.load(envelope_masks)
    base_y = int(masks["base_y"])
    glass_dome = masks["glass_dome"]
    assert glass_dome.any(), "expected a glass dome in this fixture"

    ring = dome_ring_footprint(glass_dome, base_y)
    old_buggy_ring = glass_dome[:, base_y, :]

    assert old_buggy_ring.sum() == 0, (
        f"got {int(old_buggy_ring.sum())} cells from the old "
        f"glass_dome[:, base_y, :] indexing -- if this fixture no longer "
        f"reproduces base_y wrapping to an empty/near-empty row, this "
        f"test's whole premise (and the bug it guards) needs revisiting"
    )
    assert ring.sum() > 0, (
        "dome_ring_footprint(glass_dome, base_y=-1) found nothing at all -- "
        "row 0 should hold the dome's real ground-level ring for this "
        "fixture (see test_dome_ring_footprint_uses_row_zero_for_negative_"
        "base_y for the isolated, synthetic version of this check)"
    )


@pytest.mark.skipif(not HALF_TIMBERED_HOUSE.exists(), reason="canonical asset not checked out")
def test_half_timbered_house_pod_does_not_balloon(tmp_path):
    from tools.pipeline import NAMED_HOUSES, TERRAIN_POD_COMMON

    house = NAMED_HOUSES["half_timbered_house"]
    common = dict(zip(TERRAIN_POD_COMMON[::2], TERRAIN_POD_COMMON[1::2]))
    top_radius, bulge = float(common["--top-radius"]), float(common["--bulge"])

    enveloped = tmp_path / "enveloped.nbt"
    envelope_masks = tmp_path / "envelope.npz"
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.envelope", str(HALF_TIMBERED_HOUSE),
            str(enveloped), "--aura-radius", "0", "--cavern-aura-radius", "0",
            "--masks", str(envelope_masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    final = tmp_path / "final.nbt"
    pod_masks = tmp_path / "pod.npz"
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.terrain_pod", str(enveloped), str(final),
            "--envelope-masks", str(envelope_masks), "--masks", str(pod_masks),
            "--max-depth", str(house.max_depth),
            *(str(a) for a in TERRAIN_POD_COMMON),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )

    envelope_shape = np.load(envelope_masks)["envelope"].shape
    masks = np.load(pod_masks)
    pod, profile = masks["pod"], masks["profile"]

    assert profile.max() <= top_radius + bulge + 2.0, (
        f"pod radius peaks at {profile.max():.1f}, expected close to "
        f"top_radius+bulge={top_radius + bulge:.1f} -- this house is square "
        f"and has no authored plinth of its own (base_y sits right at its "
        f"ground floor, base_y=0), so a wrap/reach scan that includes the "
        f"floor row itself mistakes the whole building footprint for a wide "
        f"plinth needing an extra-wide organic collar. This exact house has "
        f"ballooned this way repeatedly (regression: deepest_plinth_inradius/"
        f"plinth_reach_profile/plinth_wrap must scan strictly below base_y, "
        f"not through base_y+1) -- its pod should round this square footprint "
        f"off gently, not inflate around it"
    )
    assert pod.shape[0] <= envelope_shape[0] + 25 and pod.shape[2] <= envelope_shape[2] + 25, (
        f"pod footprint is {pod.shape[0]}x{pod.shape[2]}, envelope is "
        f"{envelope_shape[0]}x{envelope_shape[2]} -- the pod has bloated far "
        f"wider/longer than this square house's own footprint (see this "
        f"test's other assertion for why this house specifically is prone "
        f"to it)"
    )
    assert len(profile) <= house.max_depth + 5, (
        f"the radius profile is {len(profile)} layers deep, expected close to "
        f"max_depth={house.max_depth} -- depth scales with the same "
        f"(possibly phantom-plinth-inflated) inradius as the width/length "
        f"checks above. Measured on the profile rather than pod.shape[1] "
        f"because the array legitimately grows below it now: repose_keel "
        f"closes the underside at the angle of repose and asks for whatever "
        f"headroom that needs, which is the whole point of the silhouette no "
        f"longer being --max-depth's decision"
    )


@pytest.mark.skipif(not NICEVILLAGETRAIN.exists(), reason="canonical asset not checked out")
def test_cave_pod_connectivity(tmp_path):
    enveloped = tmp_path / "enveloped.nbt"
    envelope_masks = tmp_path / "envelope.npz"
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.envelope", str(NICEVILLAGETRAIN),
            str(enveloped), "--aura-radius", "1.0", "--masks", str(envelope_masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    final = tmp_path / "final.nbt"
    pod_masks = tmp_path / "pod.npz"
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.terrain_pod", str(enveloped), str(final),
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
    warn_if_not_one_connected_piece(np.load(pod_masks)["pod"], "cave pod")
