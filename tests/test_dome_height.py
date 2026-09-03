import subprocess
import sys
from pathlib import Path

import numpy as np
import pytest

from conftest import assert_one_connected_piece

ROOT = Path(__file__).resolve().parent.parent
NICEVILLAGETRAIN = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[AManofKent]NiceVillageTrain.nbt"
)
DAVEGR_FANTASYMEDIEVAL = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[DaveGR]FantasyMedieval.nbt"
)


@pytest.mark.skipif(not NICEVILLAGETRAIN.exists(), reason="canonical asset not checked out")
def test_glass_dome_height_not_inflated_by_buried_basement(tmp_path):
    dst = tmp_path / "out.nbt"
    masks = tmp_path / "masks.npz"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.envelope", str(NICEVILLAGETRAIN), str(dst),
            "--aura-radius", "0", "--cavern-aura-radius", "0",
            "--glass-dome", "--glass-layers", "1", "--masks", str(masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    radii = np.load(masks)["bubble_radii"]
    xz_max = max(radii[0], radii[2])
    assert radii[1] <= xz_max * 1.5, (
        f"glass dome Y-radius ({radii[1]:.1f}) is way out of proportion to its X/Z "
        f"radii ({radii[0]:.1f}, {radii[2]:.1f}) -- bubble_geometry's offsets/radii "
        f"used to be computed from every point in the protected volume, including "
        f"the structure's own buried-below-base_y solid (a basement/cellar), which "
        f"has nothing to do with how tall the above-ground dome should be "
        f"(regression: bubble_geometry must size itself from the above-ground "
        f"points only, points[:, 1] >= base_y)"
    )


@pytest.mark.skipif(not NICEVILLAGETRAIN.exists(), reason="canonical asset not checked out")
def test_glass_dome_shell_is_one_connected_piece(tmp_path):
    dst = tmp_path / "out.nbt"
    masks = tmp_path / "masks.npz"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.envelope", str(NICEVILLAGETRAIN), str(dst),
            "--aura-radius", "0", "--cavern-aura-radius", "0",
            "--glass-dome", "--glass-layers", "1", "--masks", str(masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    assert_one_connected_piece(np.load(masks)["glass_dome"], "glass dome shell")


@pytest.mark.skipif(not DAVEGR_FANTASYMEDIEVAL.exists(), reason="canonical asset not checked out")
def test_davegr_glass_dome_shell_is_one_connected_piece(tmp_path):
    dst = tmp_path / "out.nbt"
    masks = tmp_path / "masks.npz"
    subprocess.run(
        [
            sys.executable, "-m", "tools.datapack.envelope", str(DAVEGR_FANTASYMEDIEVAL), str(dst),
            "--aura-radius", "0", "--cavern-aura-radius", "0",
            "--glass-dome", "--glass-layers", "1", "--base-y", "-1", "--masks", str(masks),
        ],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    assert_one_connected_piece(np.load(masks)["glass_dome"], "glass dome shell")
