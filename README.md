# Structura

Curated Minecraft Java 1.21.1 structures and reproducible datapack recipes.

The reusable implementation is split into two libraries:

- `libs/structura-structures` — NBT, validation, conversion, geometry and worldgen;
- `libs/structura-rendering` — block models, textures, PNG and USDZ rendering.

The scripts under `tools/` are project-only utilities. Reusable commands run
directly from one of the two library modules, so there is no compatibility
wrapper layer to navigate or maintain.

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

Build the complete datapack from a clean stage:

```bash
bash pipelines/build_all.sh
```

Pass a Minecraft world name to deploy the clean result:

```bash
bash pipelines/build_all.sh MyWorld
```

Asset-specific scripts remain useful for previews, but deployment is centralized
in `build_all.sh` so removed structures cannot survive as stale generated files.
