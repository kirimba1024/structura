import numpy as np

from structura_geo.terrain_pod import pod_extent, trim_unused_rows
from structura_geo.treatment import COMPLETE, envelope


def test_uncut_piece_gets_no_envelope():
    solid = np.zeros((20, 20, 20), dtype=bool)
    solid[6:14, 6:14, 6:14] = True
    reserved = np.zeros_like(solid)

    added, kind = envelope(solid, reserved, reserved, COMPLETE)

    assert kind == COMPLETE
    assert not added.any(), "an uncut piece has no cut to repair"


def test_empty_pod_gives_back_every_headroom_row():
    pod = np.zeros((5, 12, 5), dtype=bool)

    trimmed, shift_y = trim_unused_rows(pod, 9)

    assert shift_y == 0, (
        "with nothing built below the piece there is nothing to make room "
        "for; keeping the headroom would raise the spawn height by it and "
        "pad the saved structure with an empty band"
    )
    assert trimmed.shape[1] == 3


def test_empty_pod_extent_is_the_source_box():
    empty = np.zeros((30, 30), dtype=bool)

    assert pod_extent(empty, 4, (10, 7, 12)) == (4, 13, 4, 15)


def test_extent_grows_to_cover_a_pod_outside_the_source_box():
    occupied = np.zeros((30, 30), dtype=bool)
    occupied[1, 20] = True

    assert pod_extent(occupied, 4, (10, 7, 12)) == (1, 13, 4, 20)
