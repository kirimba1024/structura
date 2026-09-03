import subprocess
import sys
from pathlib import Path

import numpy as np
import pytest
from scipy import ndimage

ROOT = Path(__file__).resolve().parent.parent
NICEVILLAGETRAIN = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[AManofKent]NiceVillageTrain.nbt"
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
    glass_dome = np.load(masks)["glass_dome"]
    assert glass_dome.any(), "expected a glass dome in this fixture"

    labeled, count = ndimage.label(glass_dome, structure=np.ones((3, 3, 3)))
    assert count == 1, (
        f"glass dome shell has {count} disconnected pieces under 26-"
        f"connectivity (face, edge AND corner neighbors all count as "
        f"touching), expected exactly 1 -- a real hole in the shell, not "
        f"just the diagonal-only contacts that are normal for a single-"
        f"voxel-thick curved shell (26-connectivity treats those as "
        f"touching too, which is why this doesn't use scipy's default "
        f"6-connectivity -- that one flags hundreds of components on any "
        f"dome and would never catch a genuine gap)"
    )
