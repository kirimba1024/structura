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
def test_davegr_fantasymedieval_base_y_one_below_the_walls(tmp_path):
    base_y = _base_y(tmp_path, DAVEGR_FANTASYMEDIEVAL, "--aura-radius", "0", "--cavern-aura-radius", "0")
    assert base_y == 5, (
        f"davegr_house has zero ground blocks of its own (no grass/path/"
        f"sand/... anywhere) -- its walls start directly at Y=6 with "
        f"nothing below them. detect_base_y's GROUND_MARKERS branch lands "
        f"base_y ON the ground block, with the building starting one above "
        f"it; the no-markers fallback used to land base_y ON the building's "
        f"own lowest block instead (Y=6), leaving no room for a floor -- "
        f"the pod's own ground surface butted straight up against the "
        f"walls with nothing to stand on. Expected base_y=5 (one below the "
        f"walls, matching the GROUND_MARKERS case), got {base_y}"
    )
