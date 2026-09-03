import numpy as np

from structura_render.projections import zero_below_ground
from tools.datapack.terrain_pod import base_footprint


def test_base_footprint_with_deeply_negative_base_y_stays_empty():
    envelope = np.zeros((3, 20, 3), dtype=bool)
    envelope[1, 15:19, 1] = True

    footprint = base_footprint(envelope, base_y=-4)

    assert not footprint.any(), (
        "base_y=-4 means ground sits 4 rows below this envelope's own Y=0 "
        "-- there is nothing near it to sample, so the footprint should be "
        "empty. Got a non-empty footprint, which means base_y-tolerance+1 "
        "went negative and was read as a Python negative index (wrapping "
        "the slice to 'almost the whole array') instead of clamping to 0"
    )


def test_base_footprint_window_still_works_for_small_negative_base_y():
    envelope = np.zeros((3, 20, 3), dtype=bool)
    envelope[1, 0, 1] = True

    footprint = base_footprint(envelope, base_y=-1)

    assert footprint[1, 1], (
        "base_y=-1 (davegr_house: no floor of its own, ground one row "
        "below its lowest solid block) must still see the structure's own "
        "bottom row through its small lookback/tolerance window"
    )


def test_zero_below_ground_is_a_noop_for_negative_ground_y():
    mask = np.ones((2, 5, 2), dtype=bool)

    zero_below_ground(mask, ground_y=-3)

    assert mask.all(), (
        "ground_y=-3 means ground is below this mask's own Y=0 -- nothing "
        "in the mask should be blanked. A bare mask[:, :-3, :] = False "
        "would instead wrap and blank every row except the last 3"
    )


def test_zero_below_ground_blanks_rows_up_to_ground_y():
    mask = np.ones((2, 5, 2), dtype=bool)

    zero_below_ground(mask, ground_y=2)

    assert not mask[:, :2, :].any()
    assert mask[:, 2:, :].all()
