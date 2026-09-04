# Structura

Curated Minecraft Java 1.21.1 structures and reproducible datapack recipes.

The reusable implementation is split into two published libraries:

- `libs/structura-core` — NBT I/O, validation, legacy conversion and voxel
  geometry ([PyPI](https://pypi.org/project/structura-core/));
- `libs/structura-render` — block models, textures, PNG and 3D export
  (USDZ/glTF/OBJ/STL) ([PyPI](https://pypi.org/project/structura-render/));
- `libs/structura-geo` — terrain reconstruction around a captured structure:
  envelope, per-column ground height, and the additive pod that completes a
  cut-out landscape.

`tools/` holds this project's own utilities, including `tools/datapack/` —
the envelope/terrain-pod/loot/worldgen pipeline that turns a structure into
a spawnable datapack feature, which is project-specific rather than generic
NBT tooling and so isn't part of either published library. Reusable commands
run directly from the library modules, so there is no compatibility wrapper
layer to navigate or maintain.

## Setup

```bash
git submodule update --init --recursive
python3 -m venv .venv
.venv/bin/pip install -r requirements-dev.txt
```

The two library submodules are private and require GitHub access granted to
the same account as this repository.

Minecraft models and textures remain project data, not package data. External
consumers of the rendering library set `STRUCTURA_MINECRAFT_ASSETS` to an
extracted `assets/minecraft` directory.

## Build

`tools/pipeline.py` is the whole asset pipeline: recipe, batch runner, and
the registry of every source folder and named house it applies to.

Build the complete datapack from a clean stage:

```bash
.venv/bin/python tools/pipeline.py build-all
```

Pass a Minecraft world name to deploy the clean result:

```bash
.venv/bin/python tools/pipeline.py build-all MyWorld
```

Regenerate every asset across the whole archive (review only, no deploy):

```bash
.venv/bin/python tools/pipeline.py regenerate-all
```

Or run one source folder / one named house on its own:

```bash
.venv/bin/python tools/pipeline.py batch stone
.venv/bin/python tools/pipeline.py house half_timbered_house
```

`build-all` deploys only the two named houses in `NAMED_HOUSES`; `batch`
jobs are reproducible previews under `renders/`, not deployed until a human
decision moves that call into `NAMED_HOUSES` (see notes/ per asset).
