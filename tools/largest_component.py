"""Optional destructive cleanup. Not used by the pipeline."""
import numpy as np
from scipy import ndimage


def keep_largest_component(blocks):
    """Keep the largest 6-connected block component."""
    if not blocks:
        return blocks, 0

    positions = np.asarray([block[0] for block in blocks], dtype=np.int32)
    offset = positions.min(axis=0)
    local = positions - offset
    mask = np.zeros(tuple(local.max(axis=0) + 1), dtype=bool)
    mask[tuple(local.T)] = True

    labels, count = ndimage.label(
        mask, structure=ndimage.generate_binary_structure(3, 1),
    )
    if count <= 1:
        return blocks, 0

    sizes = np.bincount(labels.ravel())
    largest = int(np.argmax(sizes[1:]) + 1)
    keep = {
        tuple(position)
        for position in positions[labels[tuple(local.T)] == largest]
    }
    filtered = [block for block in blocks if block[0] in keep]
    return filtered, len(blocks) - len(filtered)
