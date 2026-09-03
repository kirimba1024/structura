import subprocess
import sys
from pathlib import Path

import numpy as np
import pytest

ROOT = Path(__file__).resolve().parent.parent
NICEVILLAGETRAIN = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[AManofKent]NiceVillageTrain.nbt"
)
DAVEGR_FANTASYMEDIEVAL = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[DaveGR]FantasyMedieval.nbt"
)


def _base_y(tmp_path, src, *envelope_args):
    dst = tmp_path / "enveloped.nbt"
    masks = tmp_path / "masks.npz"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.envelope", str(src), str(dst),
            "--masks", str(masks), *envelope_args,
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    return int(np.load(masks)["base_y"])


@pytest.mark.skipif(not NICEVILLAGETRAIN.exists(), reason="canonical asset not checked out")
def test_base_y_independent_of_aura_radius(tmp_path):
    low_aura = _base_y(tmp_path / "low", NICEVILLAGETRAIN, "--aura-radius", "0", "--cavern-aura-radius", "0")
    high_aura = _base_y(tmp_path / "high", NICEVILLAGETRAIN, "--aura-radius", "1.0")
    assert low_aura == high_aura, (
        "base_y must not depend on --aura-radius/--cavern-aura-radius -- it "
        "describes the building, not the envelope pass generating it "
        "(regression: detect_base_y used to scan a margin-padded solid "
        "array with an unpadded base_y, so a bigger aura margin dragged "
        "base_y up and buried more of the building)"
    )


@pytest.mark.skipif(not NICEVILLAGETRAIN.exists(), reason="canonical asset not checked out")
def test_nicevillagetrain_base_y_matches_entrance_floor(tmp_path):
    base_y = _base_y(tmp_path, NICEVILLAGETRAIN, "--aura-radius", "0", "--cavern-aura-radius", "0")
    assert base_y == 15, (
        f"expected base_y=15 (the oak_planks floor level at the front "
        f"doors, confirmed independently via the door blocks themselves "
        f"and the natural-stone step just outside them), got {base_y} -- "
        f"regression in detect_base_y/_extend_through_plinth's "
        f"dip-then-recover plateau walk"
    )


@pytest.mark.skipif(not DAVEGR_FANTASYMEDIEVAL.exists(), reason="canonical asset not checked out")
def test_davegr_fantasymedieval_has_no_ground_markers(tmp_path):
    from structura_core import Structure
    from tools.datapack.envelope import GROUND_MARKERS, _topmost_per_column

    src = Structure(str(DAVEGR_FANTASYMEDIEVAL))
    by_column = _topmost_per_column(src, lambda name: name in GROUND_MARKERS)
    assert not by_column, (
        f"davegr_house has {len(by_column)} grass/path/sand/... columns of "
        f"its own now -- detect_base_y's preferred GROUND_MARKERS branch "
        f"applies here after all, so the --base-y=-1 override in "
        f"NAMED_HOUSES (and this test's own reasoning) needs revisiting"
    )


@pytest.mark.skipif(not DAVEGR_FANTASYMEDIEVAL.exists(), reason="canonical asset not checked out")
def test_davegr_fantasymedieval_bottommost_column_is_multimodal(tmp_path):
    from collections import Counter

    from structura_core import AIR_NAMES, Structure
    from tools.datapack.envelope import _bottommost_per_column

    src = Structure(str(DAVEGR_FANTASYMEDIEVAL))
    by_column = _bottommost_per_column(src, lambda name: name not in AIR_NAMES)
    counts = Counter(by_column.values())
    lowest_y = min(counts)
    lowest_y_columns = counts[lowest_y]
    assert lowest_y == 0 and lowest_y_columns >= 90, (
        f"davegr_house's own lowest solid row is expected at Y=0 with "
        f"~97 columns bottoming out there -- a real, substantial tier of "
        f"the building (not the 1-2 column outlier -- a doorstep, a "
        f"lamp-post -- the median heuristic is designed to filter out), "
        f"got lowest_y={lowest_y} with {lowest_y_columns} columns. If this "
        f"changed, detect_base_y's plain median might now be trustworthy "
        f"here and the --base-y=-1 override in NAMED_HOUSES may no longer "
        f"be needed"
    )
    assert counts[6] < lowest_y_columns, (
        "Y=6 (detect_base_y's median fallback result) has as many or more "
        "columns than Y=0 (this building's real lowest tier) -- the median "
        "would no longer be a poor stand-in for a coherent floor level here"
    )


@pytest.mark.skipif(not DAVEGR_FANTASYMEDIEVAL.exists(), reason="canonical asset not checked out")
def test_davegr_fantasymedieval_explicit_base_y_negative_one(tmp_path):
    base_y = _base_y(
        tmp_path, DAVEGR_FANTASYMEDIEVAL, "--aura-radius", "0", "--cavern-aura-radius", "0",
        "--base-y", "-1",
    )
    assert base_y == -1, (
        f"davegr_house has no floor of its own at all -- its lowest solid "
        f"row (Y=0, see test_davegr_fantasymedieval_bottommost_column_is_"
        f"multimodal) IS the wall, not ground standing under it, so ground "
        f"is one row below the whole structure's own lowest point, not "
        f"below some auto-detected (and here, unreliable) median. "
        f"--base-y -1 must round-trip through envelope.py's own validation "
        f"and margin math unchanged, got {base_y}"
    )


def test_scattered_by_column_warns_on_stderr(capsys):
    from tools.datapack.envelope import _warn_if_scattered

    _warn_if_scattered({(0, 0): 0, (1, 0): 6}, "bottommost-solid fallback")

    err = capsys.readouterr().err
    assert "base_y auto-detect" in err and "bottommost-solid fallback" in err, (
        "a 6-block spread between columns is exactly the kind of multimodal "
        "distribution that broke davegr_house's auto-detect -- detect_base_y "
        "should surface this instead of silently trusting the median"
    )


def test_tight_by_column_does_not_warn(capsys):
    from tools.datapack.envelope import _warn_if_scattered

    _warn_if_scattered({(0, 0): 4, (1, 0): 5, (2, 0): 4}, "ground markers")

    assert capsys.readouterr().err == ""


def test_davegr_house_pipeline_entry_pins_base_y_negative_one():
    from tools.pipeline import NAMED_HOUSES

    assert NAMED_HOUSES["davegr_house"].base_y == -1, (
        "davegr_house's own median-bottommost-column is multimodal (see "
        "test_davegr_fantasymedieval_bottommost_column_is_multimodal) -- "
        "detect_base_y's auto fallback can't summarize it as one floor "
        "level, so the pipeline must pin --base-y=-1 explicitly rather "
        "than trust auto-detection for this specific house"
    )
