import numpy as np

from structura_geo.treatment import BARE, COMPLETE, GROUNDED, classify, envelope, is_cut


def _piece(cut):
    solid = np.zeros((21, 21, 21), dtype=bool)
    if cut:
        solid[:, 0:6, :] = True
    else:
        solid[6:15, 6:15, 6:15] = True
    return solid


def test_two_questions_decide_three_treatments():
    assert classify(_piece(cut=False), 0.9) == COMPLETE, (
        "an uncut piece was never sliced, so there is no defect to repair "
        "and any envelope is an intrusion"
    )
    assert classify(_piece(cut=False), 0.0) == COMPLETE, "uncut is uncut"
    assert classify(_piece(cut=True), 0.9) == GROUNDED
    assert classify(_piece(cut=True), 0.0) == BARE, (
        "a build the selection sliced that brought no ground of its own: "
        "growing terrain off its walls makes a mound with a house buried in "
        "it, measured at soil climbing 5 to 12 blocks up the outside"
    )


def test_is_cut_must_see_the_pieces_own_box():
    piece = _piece(cut=True)
    assert is_cut(piece)
    assert not is_cut(np.pad(piece, 4)), (
        "padding is exactly what stops material reaching a face, so a padded "
        "array reports no cut for anything. This silently classified every "
        "piece in the archive as COMPLETE until it was caught, which is why "
        "envelope() takes the class rather than deriving it"
    )


def test_the_class_chooses_the_budget():
    solid = np.pad(_piece(cut=True), ((10, 10), (14, 6), (10, 10)))
    empty = np.zeros_like(solid)

    nothing, kind = envelope(solid, empty, empty, COMPLETE)
    assert kind == COMPLETE and nothing.sum() == 0, "complete gets nothing at all"

    base, _ = envelope(solid, empty, empty, BARE, natural_fraction=0.0)
    full, _ = envelope(solid, empty, empty, GROUNDED, natural_fraction=0.9)
    assert 0 < base.sum() < full.sum(), (
        "a bare build gets a tidy foundation and a grounded one gets the "
        "droplet; the ordering is the whole point of classifying at all"
    )


def test_the_ground_axis_ramps_because_its_distribution_has_no_gap():
    from structura_geo.treatment import budget_for

    ramp = [budget_for(value) for value in (0.0, 0.05, 0.15, 0.30, 0.9)]
    assert ramp == sorted(ramp), "more ground earns more envelope, monotonically"
    assert ramp[0] < ramp[-1]
    span = budget_for(1.0) - budget_for(0.0)
    assert abs(budget_for(0.09) - budget_for(0.11)) < 0.1 * span, (
        "nothing may jump at 0.10. Max face solidity IS bimodal across the "
        "archive -- 17 pieces near zero, 59 above 0.9, only 7% near the line "
        "-- so 'was it cut' is a boundary the data has. Natural fraction is a "
        "smooth decay with 25% of the archive within 0.05 of any line drawn "
        "there, so a threshold would flip a quarter of everything on a nudge"
    )


def test_a_linear_piece_is_flagged_as_outside_validated_territory():
    from structura_geo.treatment import footprint_elongation, outside_validated_shape

    bridge = np.zeros((80, 10, 8), dtype=bool)
    bridge[:, 0:4, 2:6] = True
    cottage = np.zeros((24, 10, 24), dtype=bool)
    cottage[4:20, 0:8, 4:20] = True

    assert footprint_elongation(bridge) > 2.5 > footprint_elongation(cottage)
    assert outside_validated_shape(bridge), (
        "the envelope has only ever been validated on compact footprints -- "
        "PCA elongation runs a median of 1.09 and a maximum of 2.13 across "
        "this archive, and nothing linear exists in it. A blob around a "
        "bridge is a sausage, and the honest response to an unmeasurable "
        "case is to say so rather than to guess or to refuse"
    )
    assert not outside_validated_shape(cottage)
