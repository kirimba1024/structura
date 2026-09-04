import math
import subprocess
import sys
from pathlib import Path

import numpy as np
import pytest

from structura_core.nbt import AIR_NAMES, Structure
from structura_geo.envelope import GROUND_MARKERS
from structura_geo.terrain_pod import (
    NO_CEILING, clamp_pod_ceiling, clamp_pod_to_ground, drape_to_height, structure_ceiling,
    subtract_reserved,
)

ROOT = Path(__file__).resolve().parent.parent
NICEVILLAGETRAIN = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[AManofKent]NiceVillageTrain.nbt"
)
HALF_TIMBERED_HOUSE = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[Otium]HalfTimberedHouse.nbt"
)
MOUNTIANCASTLE = (
    ROOT / "canonical/schematics-structpro/Common/Castle/Normal"
    "/[Arolas]MountianCastle.nbt"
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


def test_structure_ceiling_is_the_lowest_solid_block_per_column_not_the_topmost():
    solid = np.zeros((2, 12, 1), dtype=bool)
    solid[0, 3, 0] = True
    solid[0, 8, 0] = True

    ceiling = structure_ceiling(solid)

    assert ceiling[0, 0] == 3, (
        "a column's ceiling must be its lowest authored block (the one "
        "resting on/embedded in the ground) -- a higher, disconnected block "
        "in the same column (a wall-mounted decoration, an upper floor) "
        "must not raise the ceiling and let pod material climb underneath it"
    )
    assert ceiling[1, 0] == NO_CEILING, (
        "a column with no authored block at all is unconstrained"
    )


def test_clamp_pod_ceiling_never_lets_pod_reach_or_pass_the_lowest_authored_block():
    pod = np.ones((1, 20, 1), dtype=bool)
    solid = np.zeros((1, 20, 1), dtype=bool)
    solid[0, 12, 0] = True
    shift_y = 0

    clamped = clamp_pod_ceiling(pod, solid, shift_y)

    assert clamped[0, :12, 0].all(), "below the authored block, pod is untouched"
    assert not clamped[0, 12:, 0].any(), (
        "at or above the authored structure's own lowest block in this XZ "
        "column, every pod voxel must be cleared -- pod only ever sits "
        "beside or below the authored build, never above it"
    )


def test_clamp_pod_ceiling_is_a_noop_with_no_solid_in_the_column():
    pod = np.ones((1, 20, 1), dtype=bool)
    solid = np.zeros((1, 20, 1), dtype=bool)

    clamped = clamp_pod_ceiling(pod, solid, shift_y=5)

    assert np.array_equal(clamped, pod)


def test_clamp_pod_ceiling_honors_shift_y_between_solid_and_pod_frames():
    pod = np.ones((1, 20, 1), dtype=bool)
    solid = np.zeros((1, 20, 1), dtype=bool)
    solid[0, 4, 0] = True
    shift_y = 3

    clamped = clamp_pod_ceiling(pod, solid, shift_y)

    assert clamped[0, :7, 0].all()
    assert not clamped[0, 7:, 0].any()


def test_subtract_reserved_clears_pod_only_inside_the_reserved_volume():
    pod = np.ones((1, 10, 1), dtype=bool)
    reserved = np.zeros((1, 10, 1), dtype=bool)
    reserved[0, 4:7, 0] = True

    kept = subtract_reserved(pod, reserved, shift_y=0)

    assert kept[0, :4, 0].all() and kept[0, 7:, 0].all()
    assert not kept[0, 4:7, 0].any()


def test_subtract_reserved_is_a_noop_past_the_reserved_arrays_own_height():
    pod = np.ones((1, 10, 1), dtype=bool)
    reserved = np.zeros((1, 3, 1), dtype=bool)

    kept = subtract_reserved(pod, reserved, shift_y=0)

    assert np.array_equal(kept, pod)


def test_clamp_pod_to_ground_keeps_the_predicted_ground_row_itself():
    pod = np.ones((1, 10, 1), dtype=bool)
    height_field = np.array([[6.0]], dtype=np.float32)

    clamped = clamp_pod_to_ground(
        pod, height_field, np.full_like(height_field, float(NO_CEILING)), shift_y=0,
    )

    assert clamped[0, 6, 0], (
        "the boundary must be inclusive -- height_field's own row is where "
        "the pod's surface is SUPPOSED to land, not reserved space; an "
        "earlier version of this fix borrowed aura/cavern_aura's own "
        "'>= cutoff is reserved' convention here and it stripped the pod's "
        "legitimate top row on every column, reading as holes in the "
        "ground instead of a fix"
    )
    assert clamped[0, :6, 0].all(), "at and below the predicted ground is untouched"
    assert not clamped[0, 7:, 0].any(), "strictly above the predicted ground is cleared"


def test_clamp_pod_to_ground_is_a_true_noop_on_flat_ground():
    pod = np.zeros((1, 10, 1), dtype=bool)
    pod[0, 3:8, 0] = True
    height_field = np.array([[7.0]], dtype=np.float32)

    clamped = clamp_pod_to_ground(
        pod, height_field, np.full_like(height_field, float(NO_CEILING)), shift_y=0,
    )

    assert np.array_equal(clamped, pod), (
        "a column whose own template never reaches above its own "
        "height_field row (the normal case -- build_pod's top row is "
        "drape_to_height's own target by construction) must be completely "
        "untouched, byte-identical"
    )


def test_clamp_pod_to_ground_honors_shift_y():
    pod = np.ones((1, 10, 1), dtype=bool)
    height_field = np.array([[2.0]], dtype=np.float32)

    clamped = clamp_pod_to_ground(
        pod, height_field, np.full_like(height_field, float(NO_CEILING)), shift_y=4,
    )

    assert clamped[0, :7, 0].all() and not clamped[0, 7:, 0].any()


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
    from structura_geo.envelope import terrain_height_field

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
@pytest.mark.parametrize("extra", [
    pytest.param([], id="drape"),
    pytest.param(["--repose-angle", "37"], id="drape+cone"),
    pytest.param(
        ["--repose-angle", "37", "--repose-toe-angle", "27", "--repose-concavity", "12"],
        id="drape+talus",
    ),
])
def test_terrain_drape_never_touches_an_authored_block(tmp_path, extra):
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
            sys.executable, "-m", "structura_geo.terrain_pod", str(enveloped), str(final),
            "--envelope-masks", str(envelope_masks), "--masks", str(pod_masks),
            "--max-depth", "20", "--top-radius", "2", "--bulge", "4",
            "--wrap-radius", "3.0", "--wrap-smoothing", "2.0", "--wrap-taper", "0.15",
            "--terrain-drape", *extra,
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
        f"--terrain-drape {' '.join(extra)}, e.g. {mismatches[:5]} (pos, was, now) -- "
        f"terrain_drape's safety net (pod intersected with ~solid & "
        f"~interior_air after draping) must guarantee every position the "
        f"source structure already occupied comes through completely "
        f"unchanged, exactly like every other additive mechanism in "
        f"terrain_pod.py"
    )


@pytest.mark.skipif(not MOUNTIANCASTLE.exists(), reason="canonical asset not checked out")
@pytest.mark.parametrize("extra", [
    pytest.param([], id="drape"),
    pytest.param(
        ["--repose-angle", "37", "--repose-toe-angle", "27", "--repose-concavity", "12"],
        id="drape+talus",
    ),
])
def test_terrain_drape_never_fills_interior_air_on_a_real_hilly_castle(tmp_path, extra):
    enveloped = tmp_path / "enveloped.nbt"
    envelope_masks = tmp_path / "envelope.npz"
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.envelope", str(MOUNTIANCASTLE),
            str(enveloped), "--aura-radius", "0", "--cavern-aura-radius", "0",
            "--masks", str(envelope_masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    masks = np.load(envelope_masks)
    height_field = masks["height_field"]
    assert not np.all(np.isnan(height_field)), "MountianCastle should have GROUND_MARKERS"
    interior_air = masks["interior_air"]
    assert interior_air.any(), (
        "expected MountianCastle to have real interior_air (an enclosed "
        "room/courtyard) -- if this fixture no longer does, swap in one "
        "that does; NiceVillageTrain's own copy of this test (above) "
        "passed even while this exact regression was live in terrain_pod.py, "
        "because its interior_air didn't happen to sit under this session's "
        "particular drape delta -- this asset is the one that caught it"
    )

    final = tmp_path / "final.nbt"
    pod_masks = tmp_path / "pod.npz"
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.terrain_pod", str(enveloped), str(final),
            "--envelope-masks", str(envelope_masks), "--masks", str(pod_masks),
            "--max-depth", "20", "--top-radius", "2", "--bulge", "4",
            "--wrap-radius", "3.0", "--wrap-smoothing", "2.0", "--wrap-taper", "0.15",
            "--terrain-drape", *extra,
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )

    pod = np.load(pod_masks)["pod"]
    dx, dy, dz = (int(v) for v in np.load(pod_masks)["shift"])
    placed_interior_air = np.zeros(
        (
            max(pod.shape[0], dx + interior_air.shape[0]),
            max(pod.shape[1], dy + interior_air.shape[1]),
            max(pod.shape[2], dz + interior_air.shape[2]),
        ),
        dtype=bool,
    )
    placed_interior_air[
        dx:dx + interior_air.shape[0], dy:dy + interior_air.shape[1], dz:dz + interior_air.shape[2],
    ] = interior_air
    placed_pod = np.zeros_like(placed_interior_air)
    placed_pod[:pod.shape[0], :pod.shape[1], :pod.shape[2]] = pod

    before = Structure(str(enveloped))
    after = Structure(str(final))
    solid = masks["solid"]
    has_solid = solid.any(axis=1)
    topmost = np.where(
        has_solid, solid.shape[1] - 1 - np.argmax(solid[:, ::-1, :], axis=1), -1,
    )
    top_name = {
        (x, z): before.palette[i]
        for (x, y, z), i in before.present.items()
        if before.palette[i] not in AIR_NAMES and y == topmost[x, z]
    }
    buried = [
        (x, y, z) for (x, y, z), i in before.present.items()
        if before.palette[i] in AIR_NAMES
        and has_solid[x, z] and y > topmost[x, z]
        and top_name.get((x, z)) in GROUND_MARKERS
        and after.name_at((x + dx, y + dy, z + dz)) != before.palette[i]
    ]
    assert not buried, (
        f"{len(buried)} block(s) of pod/collar/talus material were piled on "
        f"top of an authored GROUND_MARKER (grass, path, sand -- the surface "
        f"the builder themselves declared), e.g. {buried[:5]} -- that is the "
        f"one outcome this system must never produce, whatever the "
        f"interpolated height field thinks the grade should be there"
    )

    overlap = int((placed_pod & placed_interior_air).sum())
    assert overlap == 0, (
        f"{overlap} pod block(s) sit inside the structure's own enclosed "
        f"interior_air (a courtyard, a room behind an opening) -- pod must "
        f"never bury any part of the authored build, only sit beside or "
        f"below it; regression of the 2026-09-04 fix that dropped "
        f"~plinth_interior_air from the drape safety net while reworking "
        f"it to also (wrongly) subtract aura/cavern_aura"
    )


@pytest.mark.skipif(not HALF_TIMBERED_HOUSE.exists(), reason="canonical asset not checked out")
def test_terrain_drape_is_a_full_pipeline_noop_on_flat_ground(tmp_path):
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
            sys.executable, "-m", "structura_geo.terrain_pod", str(enveloped), str(flat_final),
            "--envelope-masks", str(envelope_masks), *common_args,
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    draped_final = tmp_path / "draped_final.nbt"
    subprocess.run(
        [
            sys.executable, "-m", "structura_geo.terrain_pod", str(enveloped), str(draped_final),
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


def test_radius_profile_without_talus_is_unchanged():
    from structura_geo.terrain_pod import radius_profile

    plain = radius_profile(26.0, 2.0, 4.0, 20)
    explicit_off = radius_profile(26.0, 2.0, 4.0, 20, talus=0.0)

    assert np.array_equal(plain, explicit_off), (
        "--talus-taper 0 must reproduce the pre-existing bulge-only profile "
        "byte for byte -- every pod already built in the archive depends on it"
    )


def test_radius_profile_flank_never_falls_inside_the_repose_cone():
    from structura_geo.terrain_pod import radius_profile

    talus, top_radius = 1.19, 2.0
    profile = radius_profile(26.0, top_radius, 4.0, 20, talus=talus)
    shoulder = int(np.argmax(profile)) + 1
    cone = np.minimum(top_radius + talus * np.arange(shoulder), profile.max())

    assert profile[-1] < profile.max(), (
        "the teardrop must still close under itself below the belly -- the "
        "repose cone applies to the widening flank only; letting it hold the "
        "whole profile at peak width turns the pod into a cylinder that never "
        "closes (measured as radius 2.0->15.0->15.0 when this was wrong)"
    )
    assert (profile[:shoulder] >= cone - 1e-9).all(), (
        "at every depth the pod must be at least as wide as a straight "
        "repose-angle cone dropped from its own rim -- anywhere it is "
        "narrower, the flank is locally steeper than loose rock stands and "
        "reads as a wall wherever the world's ground sits lower than the "
        "pod's top. (Flattening AT the peak is fine and expected: a hill "
        "rounds off at the shoulder, it just must not undercut on the way "
        "there.)"
    )

    plain = radius_profile(26.0, top_radius, 4.0, 20)
    plain_shoulder = int(np.argmax(plain)) + 1
    plain_cone = np.minimum(top_radius + talus * np.arange(plain_shoulder), plain.max())
    assert not (plain[:plain_shoulder] >= plain_cone - 1e-9).all(), (
        "sanity check on the baseline this fixes: the bulge-only profile "
        "really does sit inside the repose cone somewhere"
    )


def test_column_top_is_per_column_not_a_global_row():
    from structura_geo.terrain_pod import column_top

    mask = np.zeros((3, 8, 1), dtype=bool)
    mask[0, 2, 0] = True
    mask[1, 5, 0] = True

    top = column_top(mask)

    assert top[0, 0] == 2 and top[1, 0] == 5, (
        "each column reports its own surface -- pod.shape[1]-1 stopped being "
        "the surface for every column --terrain-drape lowered, which silently "
        "broke torch placement and the hidden-top grass mask"
    )
    assert top[2, 0] == -1, "an empty column has no top"


def test_repose_fill_is_additive_and_leaves_no_face_steeper_than_the_angle():
    from structura_geo.terrain_pod import repose_fill

    slope = 0.839
    height = np.zeros((9, 9))
    height[4, 4] = 10.0

    filled = repose_fill(height, slope)

    assert (filled >= height - 1e-9).all(), "never removes -- additive by construction"
    columns = np.argwhere(np.ones_like(filled, dtype=bool))
    for a in columns:
        for b in columns:
            span = float(np.hypot(*(a - b)))
            assert filled[tuple(a)] - filled[tuple(b)] <= slope * span + 1e-9, (
                "no face in ANY direction may exceed tan(angle of repose). "
                "Checking only the four orthogonal steps is what let the old "
                "chamfer relaxation pass while its cone was a visible octagon, "
                "10.6% steeper than the requested angle at 22.5 degrees"
            )


def test_repose_fill_is_pointwise_minimal():
    from structura_geo.terrain_pod import repose_fill

    slope = 0.839
    rng = np.random.default_rng(7)
    height = rng.integers(0, 6, size=(7, 7)).astype(float)

    filled = repose_fill(height, slope)

    raised = np.argwhere(filled > height + 1e-9)
    assert len(raised) > 0, "the fixture must actually exercise a raise"
    sources = np.argwhere(np.ones_like(height, dtype=bool))
    for cell in raised:
        witness = max(
            height[tuple(q)] - slope * float(np.hypot(*(cell - q))) for q in sources
        )
        assert abs(filled[tuple(cell)] - witness) < 1e-9, (
            f"cell {tuple(cell)} was raised to {filled[tuple(cell)]:.3f} but the "
            f"highest any real source can force it to is {witness:.3f}. Every "
            "raised column must be pinned by an actual source at exactly the "
            "repose profile -- that equality IS the certificate that H is the "
            "smallest admissible surface, i.e. the fewest possible added blocks"
        )


def test_repose_fill_matches_the_analytic_cone_in_every_direction():
    from structura_geo.terrain_pod import repose_fill, talus_drop

    slope, toe, concavity = 0.75, 0.47, 9.0
    size, centre = 61, 30
    height = np.zeros((size, size))
    height[centre, centre] = 24.0

    filled = repose_fill(height, slope, toe_slope=toe, concavity=concavity)

    grid = np.arange(size) - centre
    distance = np.hypot(grid[:, None], grid[None, :])
    analytic = 24.0 - talus_drop(distance, slope, toe, concavity)
    reached = analytic > 0
    assert np.abs(filled[reached] - analytic[reached]).max() < 1e-9, (
        "the level-set construction is exact, not an approximation: it must "
        "reproduce the analytic talus profile to machine precision in every "
        "direction, which is what makes the apron round instead of faceted"
    )


def test_talus_profile_is_concave_and_degenerates_to_a_straight_cone():
    from structura_geo.terrain_pod import talus_drop

    distance = np.linspace(0.0, 60.0, 601)
    straight = talus_drop(distance, 0.75, 0.75, 12.0)
    assert np.allclose(straight, 0.75 * distance), (
        "toe == crest must give back the plain cone exactly, so every existing "
        "recipe keeps its measured shape"
    )
    assert np.allclose(talus_drop(distance, 0.75, 0.47, 0.0), 0.75 * distance), (
        "zero concavity disables the profile whatever the toe angle says"
    )

    concave = talus_drop(distance, 0.75, 0.47, 12.0)
    gradient = np.diff(concave) / np.diff(distance)
    assert gradient[0] == pytest.approx(0.75, abs=2e-3), "starts at the crest angle"
    assert gradient[-1] == pytest.approx(0.47, abs=2e-3), "relaxes to the toe angle"
    assert (np.diff(gradient) <= 1e-12).all(), (
        "monotonically shallowing -- a talus profile has a concave basal zone "
        "and no angle anywhere along it"
    )


def test_repose_apron_never_buries_the_architecture_it_stands_beside():
    from structura_geo.terrain_pod import (
        NO_GROUND, cut_rim, ground_surface, repose_apron,
    )

    size, span, tower_top = 41, 20, 26
    solid = np.zeros((size, 32, size), dtype=bool)
    solid[:, 0:3, :] = True
    solid[span - 2:span + 3, 3:tower_top, span - 2:span + 3] = True
    interior = np.zeros_like(solid)

    ground = ground_surface(solid, interior)
    assert ground[span, span] == tower_top - 1, (
        "a tower with no rooms in it reads as ground, and that is the honest "
        "answer from geometry alone -- which is safe here precisely because "
        "being ground is not what makes something a source"
    )
    rim = cut_rim(ground)
    assert (rim[0, :] > NO_GROUND).all(), (
        "the slab runs to its own bounding box, so its outline is a capture "
        "cut and must be found without asking what it is made of"
    )
    assert rim[span, span] == NO_GROUND, "an interior column is not a cut"

    apron = repose_apron(np.zeros_like(solid), ground, solid, interior, 0, 0.839)

    assert apron.sum() == 0, (
        "a flat slab cut at its own edge has no face to fill: the cut height "
        "and the surface beside it are the same, so the minimal fill is "
        "nothing. The tower is ground by the geometric test and stands 23 "
        "blocks over everything, yet it is not on the cut and therefore never "
        "radiates -- sourcing from all ground instead banks a cone against it"
    )


def test_conic_erode_removes_a_lone_bump_and_leaves_a_real_slope():
    from structura_geo.terrain_pod import conic_erode

    slope = 0.75
    drop = lambda run: slope * run

    bumped = np.zeros((9, 9))
    bumped[4, 4] = 1.0
    settled = conic_erode(bumped, drop)
    assert settled[4, 4] == pytest.approx(slope), (
        "a column standing a whole block over every neighbour has four "
        "vertical sides, so it breaks the very angle the fill enforces. "
        "Erosion pulls it down to what its neighbours actually support -- "
        "under one block, so it is not placed at all"
    )

    ramp = np.arange(9)[:, None] * slope * np.ones((1, 9))
    assert conic_erode(ramp, drop) == pytest.approx(ramp), (
        "a slope already at the angle is its own erosion: nothing legitimate "
        "is touched, which is what makes this the constraint rather than a "
        "filter with a threshold in it"
    )


def test_authored_sky_reserves_everything_that_would_bury_the_build():
    from structura_geo.terrain_pod import authored_sky

    solid = np.zeros((3, 8, 1), dtype=bool)
    solid[0, 2, 0] = True
    solid[1, 1, 0] = True
    solid[1, 2, 0] = True
    solid[2, 0, 0] = True
    solid[2, 4, 0] = True

    reserved = authored_sky(solid)

    assert not (reserved & solid).any(), "never reserves the author's own blocks"
    assert reserved[0, 3:, 0].all(), "nothing may sit above a column's topmost block"
    assert not reserved[0, :3, 0].any(), "below it stays free -- that is where a pod goes"
    assert reserved[2, 1, 0], (
        "a block the source left exposed is protected even with more of the "
        "author's work higher up the same column -- the terraced case, where "
        "a topmost-marker lid looks at the wrong row entirely"
    )
    assert reserved[2, 5:, 0].all() and not reserved[2, 2:4, 0].any(), (
        "the gap between two authored blocks is fillable; the sky above the "
        "upper one is not"
    )


def test_grade_falloff_is_continuous_signed_and_reaches_plain_grade():
    from structura_geo.terrain_pod import grade_falloff

    base_y, margin, slope = 20.0, 12, 0.75
    field = np.full((4, 4), 32.0)
    field[:, 0] = 8.0

    padded = grade_falloff(field, base_y, margin, slope)

    assert padded[margin:-margin, margin:-margin] == pytest.approx(field), (
        "the real readings are never touched -- only the ring is invented"
    )
    edge_high = padded[margin, margin + 2]
    assert padded[margin - 1, margin + 2] == pytest.approx(edge_high - slope), (
        "continuous across the boundary: the first ring column is one talus "
        "step below its own neighbour, not a plateau at the boundary height "
        "and not a jump down to grade"
    )
    assert padded[margin - 1, margin] == pytest.approx(8.0 + slope), (
        "signed: where the captured ground runs BELOW base_y the ring rises "
        "toward grade at the same angle instead of snapping up to it"
    )
    assert padded[0, 0] == pytest.approx(base_y), (
        "far enough out it is plain grade, so no shelf can extend past the "
        "run the offset itself pays for"
    )
    assert padded.min() >= min(base_y, field.min()) - 1e-9


def test_repose_keel_closes_the_underside_with_the_same_proof():
    from structura_geo.terrain_pod import repose_keel

    slope = 0.75
    pod = np.zeros((15, 20, 1), dtype=bool)
    pod[:, 10:14, 0] = True
    pod[7, 2:14, 0] = True

    filled, shift = repose_keel(pod, np.zeros((15, 0, 1), dtype=bool),
                                np.zeros((15, 0, 1), dtype=bool), 0, slope)
    grown = filled.shape[1] - pod.shape[1]
    assert (filled[:, grown:, :] | pod == filled[:, grown:, :]).all(), (
        "additive only: every block the pod had is still there"
    )
    assert shift == grown, "the caller is told how far the array grew downwards"
    underside = np.argmax(filled, axis=1)[:, 0]
    step = np.abs(np.diff(underside.astype(float)))
    assert step.max() <= math.ceil(slope), (
        "the underside is a capture cut like any other face, and closing it "
        "is the same operator mirrored -- the deep column must be joined to "
        "its neighbours at the angle of repose, not left as a spike. The "
        "bound is a whole block rather than the angle itself because block "
        "rows are integers and 0.75 of one is not expressible; the continuous "
        "surface is checked exactly in the minimality test"
    )
    assert step.max() < 11, "without the keel this column drops 11 blocks at once"
    assert underside[7] == 2 + grown, "the deepest column is never raised"


def test_repose_keel_is_pointwise_minimal():
    from structura_geo.terrain_pod import conic_erode

    slope = 0.75
    drop = lambda run: slope * run
    rng = np.random.default_rng(3)
    underside = rng.integers(0, 6, size=(7, 7)).astype(float)

    settled = conic_erode(underside, drop)

    assert (settled <= underside + 1e-9).all(), "only ever digs downward"
    sources = np.argwhere(np.ones_like(underside, dtype=bool))
    for cell in np.argwhere(settled < underside - 1e-9):
        witness = min(
            underside[tuple(q)] + slope * float(np.hypot(*(cell - q))) for q in sources
        )
        assert abs(settled[tuple(cell)] - witness) < 1e-9, (
            "every deepened column is pinned by a real neighbour at exactly "
            "the repose profile, so this is the LARGEST admissible surface "
            "under the body and therefore the fewest possible added blocks -- "
            "the same one-line proof as the upward fill, mirrored"
        )
