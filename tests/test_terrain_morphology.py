import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
HALF_TIMBERED_HOUSE = (
    ROOT / "canonical/schematics-structpro/Village/MedivalTown/Stone"
    "/[Otium]HalfTimberedHouse.nbt"
)


@pytest.mark.skipif(not HALF_TIMBERED_HOUSE.exists(), reason="canonical asset not checked out")
def test_terrain_morphology_reports_flat_ground_as_flat():
    result = subprocess.run(
        [sys.executable, "-m", "structura_geo.terrain_morphology", str(HALF_TIMBERED_HOUSE)],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )

    assert "base_y=0" in result.stdout, result.stdout
    assert "min=0.0" in result.stdout and "max=0.0" in result.stdout, (
        f"expected this fixture's own ground to read as perfectly flat "
        f"(min==max==0.0, matching its own base_y=0), got:\n{result.stdout}"
    )
