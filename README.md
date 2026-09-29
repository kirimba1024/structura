# Structura

One native macOS application for Minecraft worlds and structures, written in Swift
with a Metal viewport. Editing, maps, format conversion, geometry analysis and
publication share the same document operations.

Double-click **`Structura.command`** or open
[`swiftmetal/build/package/Structura.app`](swiftmetal/build/package/Structura.app).
The welcome screen lists installed Minecraft worlds; **Open A** opens world A
directly. **Open…** starts in Minecraft's `saves` folder. The app does not require
Python. Building from source requires Xcode; texture resources come from the
installed Minecraft Java 1.21.1 client or an explicitly selected resource archive.

The [native guide](swiftmetal/README.md) covers editing, formats and batch options.
Remaining compatibility and acceptance work is tracked only in the
[migration plan](swiftmetal/PLAN.md).

## Commands

Build and launch from source:

```bash
./swiftmetal/run.sh
```

The packaged executable also runs without a window:

```bash
swiftmetal/build/package/Structura.app/Contents/MacOS/Structura --batch generate \
  --input canonical/path/to/input.nbt --output renders/example
```

`generate` and `publish` produce a review folder containing the byte-identical
`original.nbt`, `structure.usdz`, `projections.png`, `renders.png` (four textured
perspectives including the underside), `metrics.txt`, JSON metrics, individual
PNG/WebP views, vector plans and additional 3D formats. Unsupported geometry is
rejected in strict mode; `--allow-loss` explicitly permits approximations listed
in `manifest.json`. The source file is never rewritten.

Generate a review folder for every supported structure in a directory:

```bash
swiftmetal/build/package/Structura.app/Contents/MacOS/Structura --batch generate-tree \
  --input canonical/schematics-structpro --output renders/structpro
```

Convert a structure or recover an old project into a new file:

```bash
swiftmetal/build/package/Structura.app/Contents/MacOS/Structura --batch convert \
  --input source.litematic --output converted.nbt --region Selection
swiftmetal/build/package/Structura.app/Contents/MacOS/Structura --batch recover-draft \
  --input project.sqlite --output recovered.nbt
```

Recovery imports the selected stored view. The original project and its history
remain intact. Use new output paths for all batch commands.

## Publishing pipeline contract

- One input structure produces one unchanged original structure.
- Authored blocks, states, entities, air, dimensions and materials are preserved.
- No terrain, foundation, envelope, sky, cave or underwater variants are generated.
- Publication verifies the original's SHA-256 before and after producing outputs.

Editing and cleanup are explicit operations, separate from publication.

## Development

Start with [EXPERIENCE.md](EXPERIENCE.md), [DEVELOPMENT.md](DEVELOPMENT.md),
[UI.md](UI.md) and [AGENTS.md](AGENTS.md). The sole implementation queue is
[M0–M5](swiftmetal/PLAN.md). Build/package with `./swiftmetal/package.sh`.

`libs/` and `tools/pipeline.py` remain compatibility references and fixtures until
the native acceptance matrix is complete; they are not app runtime dependencies.
The legacy libraries are Git submodules. Clone with `--recurse-submodules` or run
`git submodule update --init --recursive` when reference fixtures are needed.
