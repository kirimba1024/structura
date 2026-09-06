import numpy as np
import pytest
from scipy import ndimage

from structura_geo.droplet import (droplet, droplet_for_budget, flow_target,
                                   ground_lid, sag_kernel, vertical_reach)


def test_ground_lid_is_geometry_not_block_names():
    solid = np.zeros((3, 10, 1), dtype=bool)
    air = np.zeros_like(solid)
    solid[0, 0:4, 0] = True
    solid[1, 0:2, 0] = True
    solid[1, 5:8, 0] = True
    air[1, 3, 0] = True

    lid = ground_lid(solid, air)

    assert lid[0, 0] == 3, "an unroofed column's lid is its own topmost block"
    assert lid[1, 0] == 1, (
        "material above enclosed air is a building, not ground: the lid stops "
        "below the room. Geology has no rooms under it, and this is decidable "
        "for blocks this file has never heard of"
    )
    assert lid[2, 0] == lid[1, 0], (
        "a column with no material of its own still has a ground level: the "
        "one its neighbours have. Leaving it unconstrained is what let soil "
        "pile against the OUTSIDE of walls until the build sat in a mound"
    )


def test_droplet_never_touches_or_buries_anything():
    solid = np.zeros((41, 41, 41), dtype=bool)
    solid[14:27, 8:21, 14:27] = True
    reserved = np.zeros_like(solid)
    reserved[16:25, 21:24, 16:25] = True

    added = droplet(solid, reserved, reserved, threshold=0.30)

    assert not (added & solid).any(), "never overwrites the author's blocks"
    assert not (added & reserved).any(), "never fills reserved air"
    rows = np.arange(41)[None, :, None]
    lid = ground_lid(solid, reserved)[:, None, :]
    assert not (added & (rows > lid)).any(), (
        "nothing may sit above the authored ground -- that is where every "
        "block the builder placed lives"
    )


def test_droplet_hangs_rather_than_coats():
    solid = np.zeros((41, 41, 41), dtype=bool)
    solid[14:27, 14:27, 14:27] = True
    empty = np.zeros_like(solid)

    hanging = droplet(solid, empty, empty, sag=5.0, threshold=0.30)
    coating = droplet(solid, empty, empty, sag=1e-6, threshold=0.30)

    def split(mask):
        return int(mask[:, :14, :].sum()), int(mask[:, 27:, :].sum())

    below_h, above_h = split(hanging)
    below_c, above_c = split(coating)
    assert below_h > 0, "the fixture must actually produce a droplet"
    assert below_h / max(above_h, 1) > below_c / max(above_c, 1), (
        "gravity is the whole difference between a droplet and a shrink-wrap: "
        "with sag the field accumulates under mass, without it the blur is "
        "symmetric and leaves the underside as flat as it found it"
    )


def test_droplet_merges_separate_bodies():
    solid = np.zeros((61, 31, 31), dtype=bool)
    solid[14:27, 9:22, 9:22] = True
    solid[34:47, 9:22, 9:22] = True
    empty = np.zeros_like(solid)

    added = droplet(solid, empty, empty, sigma=4.0, threshold=0.20, wobble=0.0)

    from scipy import ndimage
    _, count = ndimage.label(solid | added)
    assert count == 1, (
        "two lumps within each other's blur radius must meld into one body -- "
        "the metaball property, and the reason this needs no special case for "
        "the 6% of archive pieces that are not a single blob"
    )


def test_sag_kernel_is_one_sided_and_normalised():
    kernel = sag_kernel(4.0)
    middle = len(kernel) // 2
    assert kernel[middle] == pytest.approx(1.0), "a cell fully supports itself"
    assert (kernel[middle + 1:] == 0).all(), (
        "support comes from mass ABOVE only -- material does not hold itself up "
        "from below, which is what makes the field sag instead of inflate"
    )
    assert (np.diff(kernel[:middle + 1]) >= 0).all(), "monotone with distance"


def _cube(size, span):
    solid = np.zeros((size, size, size), dtype=bool)
    lo = (size - span) // 2
    solid[lo:lo + span, lo:lo + span, lo:lo + span] = True
    return solid


def test_threshold_means_the_same_thing_at_every_scale():
    small, big = _cube(61, 13), _cube(101, 33)
    ratios = []
    for solid in (small, big):
        empty = np.zeros_like(solid)
        added = droplet(solid, empty, empty, hang=0.0, spread=0.0, wobble=0.0)
        ratios.append(added.sum() / solid.sum())

    assert max(ratios) / min(ratios) < 2.5, (
        f"added/authored came out {ratios[0]:.2f} and {ratios[1]:.2f} across a "
        "16x mass difference. The field must be normalised against a fully "
        "solid neighbourhood, never against its own peak: peak-normalisation "
        "makes the threshold hug a massive body and reach far out around a "
        "small one, which measured as 137% versus 9% on real assets"
    )


def test_hang_makes_the_underside_a_teardrop_not_a_plate():
    solid = _cube(121, 41)
    empty = np.zeros_like(solid)

    def drop_across(hang):
        added = droplet(solid, empty, empty, hang=hang, spread=0.0, wobble=0.0)
        body = solid | added
        footprint = body.any(axis=1)
        under = np.where(footprint, np.argmax(body, axis=1), 0)
        from scipy import ndimage
        inward = ndimage.distance_transform_edt(footprint)
        deep = under[footprint & (inward > inward.max() * 0.6)]
        edge = under[footprint & (inward < 2)]
        return float(edge.mean() - deep.mean())

    assert drop_across(0.5) > drop_across(0.0) + 3, (
        "blur is a local operator and cannot produce global depth: however "
        "hard a wide piece is smoothed its underside stays flat. The distance "
        "transform of the footprint is what knows the radius the depth has to "
        "scale with"
    )


def test_spread_thins_the_rim_that_blur_cannot():
    solid = _cube(141, 41)
    empty = np.zeros_like(solid)

    def rim_thickness(spread):
        added = droplet(solid, empty, empty, hang=0.0, spread=spread, wobble=0.0)
        body = solid | added
        footprint = body.any(axis=1)
        from scipy import ndimage
        inward = ndimage.distance_transform_edt(footprint)
        return float(np.median(body.sum(axis=1)[footprint & (inward < 2)]))

    assert rim_thickness(1.0) < rim_thickness(0.0), (
        "a body the capture sliced thick keeps a thick rim however much it is "
        "blurred -- measured 9 blocks one column in on a real mountain. Blur "
        "cannot thin what the author cut thick; only running out sideways can, "
        "which is the other half of what a viscous drop does"
    )


def test_generated_clearance_cannot_cut_the_terrain_envelope():
    from types import SimpleNamespace

    from structura_geo.terrain_pod import terrain_reserved_air

    shape = (5, 5, 5)
    masks = {
        "solid": np.zeros(shape, dtype=bool),
        "interior_air": np.zeros(shape, dtype=bool),
        "aura": np.zeros(shape, dtype=bool),
        "cavern_aura": np.zeros(shape, dtype=bool),
    }
    masks["interior_air"][1, 1, 1] = True
    masks["aura"][2, 2, 2] = True
    masks["cavern_aura"][3, 3, 3] = True
    src = SimpleNamespace(
        present={(0, 0, 0): 0, (2, 2, 2): 0, (3, 3, 3): 0},
        palette=["minecraft:air"],
    )

    reserved = terrain_reserved_air(src, masks)

    assert reserved[0, 0, 0], "authored explicit air remains protected"
    assert reserved[1, 1, 1], "enclosed author space remains protected"
    assert not reserved[2, 2, 2] and not reserved[3, 3, 3], (
        "placement clearance is generated after the author and must yield to "
        "the generated terrain instead of carving its silhouette"
    )


def test_side_slope_starts_at_the_local_ground_crest():
    solid = np.zeros((16, 18, 12), dtype=bool)
    solid[5:11, 2:14, 3:9] = True
    interior = np.zeros_like(solid)
    lid = ground_lid(solid, interior)

    target = flow_target(solid, hang=0.35, spread=0.8, lid=lid)
    outside = np.flatnonzero(target[4, :, 6])

    assert outside.max() >= lid[5, 6] - 2, (
        "the apron must descend from the local ground crest immediately; "
        "starting halfway down leaves the captured terrain as a tall cliff"
    )


def test_side_slope_uses_ground_lid_instead_of_a_building_roof():
    solid = np.zeros((16, 20, 12), dtype=bool)
    solid[5:11, 2:6, 3:9] = True
    solid[5:11, 16, 3:9] = True
    interior = np.zeros_like(solid)
    interior[5:11, 6:16, 3:9] = True
    lid = ground_lid(solid, interior)

    target = flow_target(solid, hang=0.35, spread=0.8, lid=lid)
    outside = np.flatnonzero(target[4, :, 6])

    assert outside.max() <= lid[5, 6], (
        "a roof above enclosed author space is not a terrain crest and must "
        "not grow a soil ramp"
    )

def test_budget_turns_cost_from_an_outcome_into_a_promise():
    from structura_geo.droplet import droplet_for_budget

    solid = _cube(101, 31)
    empty = np.zeros_like(solid)

    lean = droplet_for_budget(solid, empty, empty, budget=0.3, wobble=0.0)
    rich = droplet_for_budget(solid, empty, empty, budget=1.0, wobble=0.0)

    assert lean.sum() < rich.sum(), "a bigger budget buys a bigger droplet"
    assert 0.15 < lean.sum() / solid.sum() < 0.55, (
        "asking for 0.3 must land near 0.3. A fixed isolevel cannot: the same "
        "settings measured 71% to 286% of authored mass across a random "
        "sample, and no cheap property predicted which -- rim, mass, "
        "footprint fill and thickness all correlate at |r| <= 0.21"
    )


def test_the_envelope_has_no_preferred_axis():
    solid = np.zeros((61, 41, 61), dtype=bool)
    solid[18:34, 14:27, 20:44] = True
    solid[26:31, 27:33, 28:36] = True
    empty = np.zeros_like(solid)

    straight = np.rot90(droplet(solid, empty, empty, wobble=0.0), 1, axes=(0, 2))
    turned = droplet(
        np.rot90(solid, 1, axes=(0, 2)), np.rot90(empty, 1, axes=(0, 2)),
        np.rot90(empty, 1, axes=(0, 2)), wobble=0.0,
    )

    overlap = int((straight & turned).sum()) / max(int((straight | turned).sum()), 1)
    assert overlap > 0.999, (
        f"rotating the piece and rotating its envelope agreed only {overlap:.3f} "
        "of the time. A capture box is axis-aligned and so is every artefact it "
        "leaves, so an envelope with a preferred axis makes the four rotations "
        "of a piece look like one thing turned -- which is worse variety than "
        "not rotating at all. Isotropy is why a blur was chosen over any "
        "per-column rule, and it has to actually hold"
    )


def test_lean_makes_the_body_hang_deeper_downhill():
    from structura_geo.droplet import downhill

    solid = np.zeros((81, 61, 81), dtype=bool)
    ramp = np.linspace(6, 26, 81).astype(int)
    for x in range(81):
        solid[x, 20:20 + ramp[x], 20:61] = True
    empty = np.zeros_like(solid)

    direction = downhill(solid)
    assert direction is not None and direction[0] < -0.8, (
        "the surface rises with x, so it drains toward -x"
    )

    def asymmetry(lean):
        added = droplet(solid, empty, empty, lean=lean, wobble=0.0)
        body = solid | added
        footprint = body.any(axis=1)
        under = np.where(footprint, np.argmax(body, axis=1), np.nan).astype(float)
        rows = np.indices(footprint.shape)[0].astype(float)
        rows -= rows[footprint].mean()
        low = under[footprint & (rows < -12)]
        high = under[footprint & (rows > 12)]
        return float(np.nanmean(high) - np.nanmean(low))

    assert asymmetry(1.0) > asymmetry(0.0) + 0.5, (
        "a drop that FLOWED is not a drop that sagged: a sag is symmetric and "
        "passive, a flow runs off the high ground and hangs deeper where it "
        "ended up. Two placements differing by flow direction read as "
        "different histories; two differing by a noise seed read as the same "
        "thing twice"
    )


def test_lean_does_not_cost_the_isotropy_that_makes_rotation_free():
    solid = np.zeros((61, 41, 61), dtype=bool)
    solid[18:34, 8:26, 20:44] = True
    solid[26:31, 26:32, 28:36] = True
    empty = np.zeros_like(solid)

    straight = np.rot90(droplet(solid, empty, empty, lean=0.8, wobble=0.0), 1, axes=(0, 2))
    turned = droplet(
        np.rot90(solid, 1, axes=(0, 2)), np.rot90(empty, 1, axes=(0, 2)),
        np.rot90(empty, 1, axes=(0, 2)), lean=0.8, wobble=0.0,
    )
    overlap = int((straight & turned).sum()) / max(int((straight | turned).sum()), 1)
    assert overlap > 0.999, (
        "the drainage direction is taken from the PIECE, never from the world. "
        "A lean fixed in world coordinates would make the four rotations of a "
        "piece look like one thing turned, which is worse variety than not "
        "rotating at all"
    )


def test_the_lid_outranks_the_no_bubbles_rule_where_they_conflict():
    solid = np.zeros((41, 41, 41), dtype=bool)
    solid[14:27, 8:21, 14:27] = True
    solid[18:23, 21:26, 18:23] = True
    empty = np.zeros_like(solid)

    from structura_geo.droplet import ground_lid
    added = droplet(solid, empty, empty, wobble=0.0)
    rows = np.arange(41)[None, :, None]
    lid = ground_lid(solid, empty)[:, None, :]

    assert not (added & (rows > lid)).any(), (
        "the two invariants -- nothing above the author's ground, and no "
        "sealed air pockets -- genuinely conflict on a handful of cells, "
        "because filling an enclosed void can only be done by placing "
        "material where the lid forbids it. The lid wins: it protects the "
        "author's work, while a sealed pocket is cosmetic and only visible "
        "underwater"
    )


def test_droplet_depends_on_the_piece_not_on_the_padding():
    body = np.zeros((24, 18, 20), dtype=bool)
    body[6:18, 2:12, 5:15] = True
    body[9:15, 12:16, 8:12] = True
    reserved = np.zeros_like(body)

    def envelope_at(pad):
        solid = np.pad(body, pad)
        air = np.pad(reserved, pad)
        return droplet(solid, air, air, threshold=0.30)

    room = vertical_reach(
        ndimage.distance_transform_edt(body.any(axis=1)).max(),
    )
    tight, roomy = envelope_at(room), envelope_at(room + 10)
    core = roomy[10:10 + tight.shape[0], 10:10 + tight.shape[1],
                 10:10 + tight.shape[2]]

    assert np.array_equal(core, tight), (
        "scratch space is an implementation detail: giving the same piece a "
        "wider working volume must not move a single block of its envelope"
    )


def test_vertical_reach_is_enough_headroom_for_the_sag():
    body = np.zeros((72, 20, 72), dtype=bool)
    body[6:66, 10:18, 6:66] = True
    reserved = np.zeros_like(body)
    inradius = ndimage.distance_transform_edt(body.any(axis=1)).max()

    def hits_the_floor(room):
        solid = np.pad(body, ((0, 0), (room, 0), (0, 0)))
        air = np.pad(reserved, ((0, 0), (room, 0), (0, 0)))
        return droplet(solid, air, air, threshold=0.30)[:, 0, :].any()

    assert hits_the_floor(4), (
        "this fixture must be one that CAN be cut off, or the check below "
        "passes for a body that never sags far enough to touch anything"
    )
    assert not hits_the_floor(vertical_reach(inradius)), (
        "the drop must hang free inside its working volume; touching the "
        "bottom row means it was cut flat there, which is the one defect "
        "this whole envelope exists to remove"
    )


def test_budget_is_a_ceiling_when_no_isolevel_can_meet_it():
    shell = np.zeros((60, 34, 60), dtype=bool)
    shell[10:50, 4, 10:50] = True
    shell[10:50, 26, 10:50] = True
    shell[10:50, 4:27, 10] = True
    shell[10:50, 4:27, 49] = True
    shell[10, 4:27, 10:50] = True
    shell[49, 4:27, 10:50] = True
    inside = ndimage.binary_fill_holes(shell) & ~shell

    added = droplet_for_budget(shell, inside, inside, budget=0.12, hang=0.0,
                               spread=0.0)

    assert added.sum() <= 0.12 * shell.sum(), (
        "a thin-walled hollow build gives the field nothing to hang from, so "
        "its mass-against-isolevel curve is a step: one side buries the piece "
        "and the other adds nothing. The bisection must take the side under "
        "the budget -- taking the last isolevel it happened to try put 4.59x "
        "the piece's own mass of soil around a cathedral"
    )
