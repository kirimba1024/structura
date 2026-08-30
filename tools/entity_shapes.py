"""Hand-authored bounding shapes for vanilla blocks whose real geometry is
built by a Java BlockEntityRenderer, not the blockstate/model JSON system
block_model.py reads -- there is no local file for these to read, so the
boxes below are the block's well-established, long-unchanged real shape
(chest/skull hitboxes have been these dimensions since the entity-model
system was introduced), not a guess. Rendered as a plain flat color, not
textured -- the real per-family texture atlases (entity/chest, entity/skull)
aren't part of this project's data yet."""

CHEST_BOX = ((0.0625, 0.0, 0.0625), (0.9375, 0.875, 0.9375))
SKULL_BOX = ((0.25, 0.0, 0.25), (0.75, 0.5, 0.75))
WALL_SKULL_BOX = ((0.25, 0.25, 0.5), (0.75, 0.75, 1.0))

CHEST_NAMES = {"minecraft:chest", "minecraft:trapped_chest", "minecraft:ender_chest"}
SKULL_SUFFIXES = ("_skull", "_head")
WALL_SKULL_SUFFIXES = ("_wall_skull", "_wall_head")


def entity_shape(name, props):
    base = name.split(":", 1)[-1]
    if name in CHEST_NAMES:
        return CHEST_BOX
    if base.endswith(WALL_SKULL_SUFFIXES):
        return WALL_SKULL_BOX
    if base.endswith(SKULL_SUFFIXES):
        return SKULL_BOX
    return None
