import numpy as np

from structura_geo.placement_report import (
    WORLDS, make_world, mask_metrics, place, report, score, side_cover,
)


def test_placement_follows_structure_nbt_semantics():
    world = np.zeros((9, 9, 9), dtype=bool)
    world[:, 0:4, :] = True
    piece = np.zeros((3, 3, 3), dtype=bool)
    piece[0, 0, 0] = True
    protected = np.zeros_like(piece)
    protected[2, 0, 2] = True

    placed = place(world, piece, protected, (3, 3, 3))

    assert placed[3, 3, 3], "a piece block overwrites the destination"
    assert not placed[5, 3, 5], "protected air carves the destination"
    assert placed[4, 3, 4], (
        "a MISSING block leaves the destination terrain alone -- the rule that "
        "forbids reading an empty column as 'there is ground here'"
    )


def test_every_world_builds_and_scores():
    piece = np.zeros((12, 12, 12), dtype=bool)
    piece[3:9, 3:9, 3:9] = True
    rows = report(piece, np.zeros_like(piece))

    assert {row["world"] for row in rows} == set(WORLDS)
    assert len(rows) == len(WORLDS) * 3, "five worlds at three heights each"
    assert all(0.0 <= row["plate"] <= 1.0 for row in rows)


def test_support_is_counted_on_the_authors_material_only():
    world = np.zeros((41, 41, 41), dtype=bool)
    piece = np.zeros((11, 11, 11), dtype=bool)
    piece[3:8, 5, 3:8] = True
    authored = np.zeros_like(piece)
    authored[3:8, 5, 3:8] = True
    envelope_only = np.zeros_like(piece)

    at = (15, 15, 15)
    placed = place(world, piece, np.zeros_like(piece), at)
    all_material, _ = score(placed, at, piece.shape)
    authors_only, _ = score(placed, at, piece.shape, authored)
    none_of_it, _ = score(placed, at, piece.shape, envelope_only)

    assert all_material == authors_only, "here every block IS the author's"
    assert none_of_it == 0, (
        "an envelope's own underside is unsupported by definition, so counting "
        "it makes a floating island read as a failure -- measured +2569 on a "
        "hovering castle at the moment the real defect was being fixed"
    )


def test_a_flat_cut_scores_badly_on_plate_and_perfectly_on_smoothness():
    world = np.zeros((30, 20, 30), dtype=bool)
    world[5:25, 0:8, 5:25] = True

    _, plate = score(world, (5, 0, 5), (20, 8, 20), skirt=0)

    assert plate > 0.9, (
        "a flat capture cut is the ugliest surface in the archive and is "
        "perfectly smooth. That is why the objective is the largest connected "
        "same-height patch and not neighbour-step size: tuning against "
        "smoothness tunes toward flatness"
    )
    assert make_world("cave", (20, 40, 20), 20).any()


def test_cave_scoring_looks_below_the_ceiling():
    world = np.zeros((40, 60, 40), dtype=bool)
    world[:] = True
    world[:, 20:40, :] = False
    piece = np.zeros((10, 10, 10), dtype=bool)
    piece[2:8, 0:6, 2:8] = True
    at = (15, 21, 15)
    placed = place(world, piece, np.zeros_like(piece), at)

    _, blind = score(placed, at, piece.shape)
    _, seeing = score(placed, at, piece.shape, roof=40)

    assert blind > 0.85, (
        "without a ceiling the cave's own rock roof dominates the window, so "
        "the score describes the cave and not the piece -- on real assets it "
        "read exactly 1.000 for every piece and every offset"
    )
    assert seeing < blind, "looking below the roof measures the piece instead"


def test_the_sticker_lip_is_measured_across_the_boundary_not_along_it():
    from structura_geo.placement_report import sticker_step

    world = np.zeros((60, 40, 60), dtype=bool)
    world[:, 0:20, :] = True
    piece = np.zeros((16, 8, 16), dtype=bool)
    piece[:, 0:8, :] = True

    proud = place(world, piece, np.zeros_like(piece), (22, 20, 22))
    sunk = place(world, piece, np.zeros_like(piece), (22, 13, 22))

    lip_proud = sticker_step(proud, (22, 20, 22), piece.shape, piece.any(axis=1))
    lip_sunk = sticker_step(sunk, (22, 13, 22), piece.shape, piece.any(axis=1))

    assert lip_proud > 6, (
        "a slab set on top of flat ground stands proud by its own height, and "
        "that lip all the way round is exactly what the eye reads as an "
        "object placed on a surface rather than part of it"
    )
    assert lip_sunk < lip_proud - 3, "sinking the same piece reduces the lip"

    from structura_geo.placement_report import score
    assert score(proud, (22, 20, 22), piece.shape)[1] > 0, (
        "the lip is a different defect from the plate and from support: a "
        "piece can be perfectly supported, perfectly smooth, and still read "
        "as a sticker"
    )


def test_shape_metrics_keep_flatness_and_roughness_separate():
    plate = np.ones((20, 6, 20), dtype=bool)
    varied = plate.copy()
    varied[:, 0, :] = np.indices((20, 20)).sum(axis=0) % 3 == 0

    flat = mask_metrics(plate)
    shaped = mask_metrics(varied)

    assert flat["bottom_plate"] == 1.0
    assert shaped["bottom_plate"] < flat["bottom_plate"]
    assert set(flat) == {
        "bottom_plate", "rim_thickness", "step_p95", "cliffs",
        "wall_patch", "wall_height",
    }


def test_wall_metrics_expose_the_planes_hidden_by_height_projections():
    wall = np.zeros((31, 31, 31), dtype=bool)
    wall[5:26, 4:27, 15:18] = True
    rounded = np.zeros_like(wall)
    points = np.indices(wall.shape)
    rounded[((points - 15) ** 2).sum(axis=0) <= 10 ** 2] = True

    flat = mask_metrics(wall)
    curved = mask_metrics(rounded)

    assert flat["wall_patch"] > curved["wall_patch"]
    assert flat["wall_height"] > curved["wall_height"]


def test_side_cover_measures_the_upper_half_of_the_capture_cut():
    class Source:
        size = (4, 6, 4)
        palette = ["minecraft:stone"]
        present = {
            (x, y, z): 0
            for x in range(4) for y in range(4) for z in range(4)
        }

    solid = np.pad(np.ones((4, 4, 4), dtype=bool), ((1, 1), (0, 2), (1, 1)))
    envelope = dict(
        shift=np.array((1, 0, 1)), solid=solid,
        interior_air=np.zeros_like(solid),
    )
    lower = np.zeros((8, 6, 8), dtype=bool)
    for y in range(2):
        lower[1, y, 2:6] = lower[6, y, 2:6] = True
        lower[2:6, y, 1] = lower[2:6, y, 6] = True
    full = lower.copy()
    for y in range(2, 4):
        full[1, y, 2:6] = full[6, y, 2:6] = True
        full[2:6, y, 1] = full[2:6, y, 6] = True

    low_score = side_cover(Source(), envelope, dict(shift=np.array((1, 0, 1)), pod=lower))
    full_score = side_cover(Source(), envelope, dict(shift=np.array((1, 0, 1)), pod=full))

    assert low_score["upper_side_cover"] == 0.0
    assert full_score["upper_side_cover"] == 1.0
    assert low_score["upper_side_reach"] == 0.0
    assert full_score["upper_side_reach"] == 1.0
