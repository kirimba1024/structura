import numpy as np

from structura_geo.fields import patch_noise


def test_noise_is_a_function_of_position_not_of_array_size():
    small = patch_noise((40, 40), 9, 7)
    large = patch_noise((90, 70), 9, 7)

    assert np.allclose(large[:40, :40], small), (
        "the same world column must get the same noise however much scratch "
        "space the caller allocated; scipy's zoom stretches a lattice to fit "
        "the array's endpoints, so growing the padding silently rescaled the "
        "cell size and moved every bump"
    )


def test_noise_shifts_with_its_origin():
    plain = patch_noise((40, 40), 9, 7)
    shifted = patch_noise((60, 60), 9, 7, origin=(-10, -10))

    assert np.allclose(shifted[10:50, 10:50], plain)


def test_noise_stays_in_unit_range_and_varies_smoothly():
    field = patch_noise((60, 60), 9, 7)

    assert 0.0 <= field.min() and field.max() <= 1.0
    assert np.abs(np.diff(field, axis=0)).max() < 1.0 / 9 * 1.001
