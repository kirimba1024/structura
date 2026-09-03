import numpy as np

from tools.datapack.terrain_pod import pod_blocks, weighted_palette


def test_pod_blocks_switches_material_exactly_at_the_footprint_boundary():
    pod = np.ones((5, 1, 1), dtype=bool)
    footprint = np.array([[True], [True], [True], [False], [False]])
    outer_grass = weighted_palette(["minecraft:sand"])

    materials = {
        (x, y, z): material
        for (x, y, z), material in pod_blocks(
            pod, soil_depth=0, grass="minecraft:grass_block", dirt="minecraft:dirt",
            stone="minecraft:stone", footprint=footprint, outer_grass=outer_grass,
        )
    }

    for x in (0, 1, 2):
        assert materials[(x, 0, 0)] == "minecraft:grass_block", (
            f"x={x} is inside the footprint -- expected the plain --grass "
            f"material, got {materials[(x, 0, 0)]}"
        )
    for x in (3, 4):
        assert materials[(x, 0, 0)] == "minecraft:sand", (
            f"x={x} is outside the footprint -- expected --outer-grass "
            f"(minecraft:sand), got {materials[(x, 0, 0)]}"
        )


def test_pod_blocks_outer_grass_is_a_noop_when_not_requested():
    pod = np.ones((5, 1, 1), dtype=bool)
    footprint = np.array([[True], [True], [True], [False], [False]])

    materials = {
        (x, y, z): material
        for (x, y, z), material in pod_blocks(
            pod, soil_depth=0, grass="minecraft:grass_block", dirt="minecraft:dirt",
            stone="minecraft:stone", footprint=footprint,
        )
    }

    assert set(materials.values()) == {"minecraft:grass_block"}, (
        "without --outer-grass, every variant (terrain/sky/cave) must keep "
        "using plain --grass everywhere, footprint or not -- regression "
        "would change their look for a feature they never asked for"
    )


def test_weighted_palette_weights_by_occurrence_count():
    names, cumulative = weighted_palette(
        ["minecraft:sand", "minecraft:sand", "minecraft:sand", "minecraft:gravel"]
    )
    assert names == ["minecraft:sand", "minecraft:gravel"]
    assert cumulative[0] == 0.75
    assert cumulative[1] == 1.0


def test_weighted_palette_of_nothing_is_none():
    assert weighted_palette(None) is None
    assert weighted_palette([]) is None
