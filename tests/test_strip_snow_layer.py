import subprocess
import sys
from pathlib import Path

import pytest

from structura_core.nbt import Structure

ROOT = Path(__file__).resolve().parent.parent
MOUNTIANCASTLE = (
    ROOT / "canonical/schematics-structpro/Common/Castle/Normal"
    "/[Arolas]MountianCastle.nbt"
)


@pytest.mark.skipif(not MOUNTIANCASTLE.exists(), reason="canonical asset not checked out")
def test_strip_snow_layer_removes_only_the_thin_layer_block(tmp_path):
    before = Structure(str(MOUNTIANCASTLE))
    before_counts = {
        name: sum(1 for pos, idx in before.present.items() if before.palette[idx] == name)
        for name in ("minecraft:snow", "minecraft:snow_block", "minecraft:ice")
    }
    assert before_counts["minecraft:snow"] > 0, (
        "expected this fixture to contain minecraft:snow (the thin layer) -- "
        "if it no longer does, this test needs a different fixture to be "
        "meaningful"
    )

    dst = tmp_path / "stripped.nbt"
    subprocess.run(
        [sys.executable, "-m", "tools.datapack.strip_snow_layer", str(MOUNTIANCASTLE), str(dst)],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    after = Structure(str(dst))
    after_counts = {
        name: sum(1 for pos, idx in after.present.items() if after.palette[idx] == name)
        for name in ("minecraft:snow", "minecraft:snow_block", "minecraft:ice")
    }

    assert after_counts["minecraft:snow"] == 0, (
        f"{after_counts['minecraft:snow']} minecraft:snow block(s) survived -- "
        f"every thin snow layer must be stripped, it's weather, not an "
        f"authored choice"
    )
    assert after_counts["minecraft:snow_block"] == before_counts["minecraft:snow_block"], (
        "minecraft:snow_block count changed -- a deliberately placed solid "
        "snow block is authored and must never be touched"
    )
    assert after_counts["minecraft:ice"] == before_counts["minecraft:ice"], (
        "minecraft:ice count changed -- frozen water is authored and must "
        "never be touched"
    )
