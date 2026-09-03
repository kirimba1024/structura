import warnings

import numpy as np
from scipy import ndimage


def _connected_pieces(mask):
    _, count = ndimage.label(mask, structure=np.ones((3, 3, 3)))
    return count


def assert_one_connected_piece(mask, label):
    assert mask.any(), f"expected some {label} in this fixture"
    count = _connected_pieces(mask)
    assert count == 1, (
        f"{label} has {count} disconnected pieces under 26-connectivity "
        f"(face, edge AND corner neighbors all count as touching), "
        f"expected exactly 1 -- a real hole/gap, not just the diagonal-"
        f"only contacts that are normal for a single-voxel-thick curved "
        f"shell (26-connectivity treats those as touching too, which is "
        f"why this doesn't use scipy's default 6-connectivity -- that "
        f"one flags hundreds of components on any dome/pod and would "
        f"never catch a genuine gap)"
    )


def warn_if_not_one_connected_piece(mask, label):
    assert mask.any(), f"expected some {label} in this fixture"
    count = _connected_pieces(mask)
    if count != 1:
        warnings.warn(
            f"{label} has {count} disconnected pieces under 26-connectivity "
            f"-- not necessarily a bug (pits/geoid noise/wrap-taper can "
            f"legitimately pinch a pod's own shape thin enough to split it, "
            f"unlike a dome's shell), but worth a look",
            stacklevel=2,
        )
