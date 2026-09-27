# Structura

Structura provides Minecraft structure I/O, geometric analysis, rendering and optional editing.
Its publishing pipeline keeps each author's original structure unchanged.

The editor is moving entirely to one Apple-native Swift + Metal application in
[`swiftmetal/`](swiftmetal/README.md). The native app includes cubic LOD, maps, draft editing, clipboard tools, structure import/export and world-copy saving. Full migration remains in progress in the [migration plan](swiftmetal/PLAN.md). The Python components below remain as compatibility references until the
native application passes acceptance, then leave the active workspace.

## Publishing pipeline contract

- One input structure produces one output structure.
- Authored blocks, block states, entities, air, dimensions, and materials are
  not edited.
- No terrain, foundation, envelope, surface, sky, cave, or underwater variants
  are generated.

## Components

- [`structura-core`](https://github.com/kirimba1024/structura-core) — validated Structure NBT I/O and legacy conversion.
- [`structura-geo`](https://github.com/kirimba1024/structura-geo) — geometry, room/material metrics and placement preparation.
- [`structura-render`](https://github.com/kirimba1024/structura-render) — textured previews and 3D export.
- [`structura-edit`](https://github.com/kirimba1024/structura-edit) — Python editing API and
  optional desktop workbench with preview, undo/redo and native saves.
- `tools/pipeline.py` — byte-for-byte publishing and original-only rendering.

## Commands

Launch the editor after installing its GUI extra:

```bash
.venv-edit/bin/structura-edit
```

Editing is explicit and separate from the original-only publishing commands below.

Publish the original NBT:

```bash
.venv/bin/python tools/pipeline.py publish input.nbt --name example
```

Render the original NBT to USDZ:

```bash
.venv/bin/python tools/pipeline.py render input.nbt output.usdz
```

Generate one structure's review folder. When no output directory is supplied,
the canonical path is mirrored automatically under `renders/`. The folder
contains `structure.usdz`, `projections.png`, `renders.png` (four textured 3D
views including the underside), and reproducible `metrics.txt`:

```bash
.venv/bin/python tools/pipeline.py generate canonical/path/to/input.nbt
```

Generate the same review folder for every NBT under a directory:

```bash
.venv/bin/python tools/pipeline.py generate-tree canonical/schematics-structpro
```

Publishing verifies that the output bytes exactly match the input.

## Development

Each library is a separate Git repository connected under `libs/` as a submodule.
Clone with `git clone --recurse-submodules https://github.com/kirimba1024/structura.git`.
For an existing checkout, run `git submodule update --init --recursive` after pulling
the workspace to select its pinned library commits.

Commit and push a changed library first, then commit its new submodule revision
in this workspace. Legacy editor setup and shared acceptance targets live in the editor repository;
the active implementation queue is the Swift + Metal migration plan above.

Project-wide coding rules are defined in [AGENTS.md](AGENTS.md).
Quick launch, debugging and verification commands are in [DEVELOPMENT.md](DEVELOPMENT.md).

Install the local packages together with `pip install -r requirements-dev.txt`.
The review pipeline obtains metrics from structura-geo.
