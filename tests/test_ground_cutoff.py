import numpy as np

from tools.datapack.envelope import compute_masks, ground_cutoff


def test_ground_cutoff_falls_back_to_flat_base_y_without_a_height_field():
    cutoff = ground_cutoff((3, 4), base_y=7, height_field=None)

    assert cutoff.shape == (3, 4)
    assert np.all(cutoff == 7)


def test_ground_cutoff_follows_the_height_field_per_column():
    height_field = np.array([[5.4, 10.0], [7.6, 3.2]], dtype=np.float32)

    cutoff = ground_cutoff((2, 2), base_y=7, height_field=height_field)

    assert cutoff.tolist() == [[5, 10], [8, 3]]


def test_aura_follows_the_taller_per_column_ground_not_the_flat_base_y():
    solid = np.zeros((9, 20, 9), dtype=bool)
    solid[4, 5, 4] = True
    height_field = np.full((9, 9), 5.0, dtype=np.float32)
    height_field[1, 4] = 11.0
    common = dict(envelope_radius=1.0, aura_radius=6.0, cavern_radius=0.0, base_y=5)

    _, _, _, flat_aura, _ = compute_masks(solid, **common)
    _, _, _, draped_aura, _ = compute_masks(solid, height_field=height_field, **common)

    assert flat_aura[1, 8, 4], (
        "sanity check: with the old flat base_y=5 cutoff, aura is free to "
        "exist at y=8 even under the hillside column"
    )
    assert not draped_aura[1, 8, 4], (
        "a column whose own predicted ground (11) sits well above base_y "
        "must keep the aura clearance buffer out of the ground under it "
        "(y=8 is still buried dirt there, not clearance air) -- the per-"
        "column height field, not the single flat base_y, decides where "
        "'below ground' starts for aura/cavern_aura"
    )
    assert draped_aura[6, 8, 4] == flat_aura[6, 8, 4], (
        "a column that reads at the flat base_y is unaffected -- this is a "
        "targeted fix for hillier columns, not a wholesale behavior change"
    )
