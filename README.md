# Structura

One native macOS application for Minecraft worlds and structures, written in Swift
with a Metal viewport. Editing, maps, format conversion, geometry analysis and
export share the same document operations.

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

In the editor, **Export structure…** saves the selection in a chosen structure
format and **Export 3D model…** saves it as one USDZ, OBJ (with MTL and a texture
folder), GLB, STL or VOX file. The selection view on the right turns the selection
in 3D or shows it from six sides with envelope, aura, cavern and ground overlays.
**Issues…** in the status bar keeps full error details with **Copy details**.

The packaged executable also runs without a window; the output extension selects
the 3D format:

```bash
swiftmetal/build/package/Structura.app/Contents/MacOS/Structura --batch export \
  --input canonical/path/to/input.nbt --output house.usdz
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

## Development

Start with [EXPERIENCE.md](EXPERIENCE.md), [DEVELOPMENT.md](DEVELOPMENT.md),
[UI.md](UI.md) and [AGENTS.md](AGENTS.md). The sole implementation queue is
[M0–M5](swiftmetal/PLAN.md). Build/package with `./swiftmetal/package.sh`.

`libs/structura-core` and `libs/structura-render` are separate Python libraries
for the community (Git submodules). The app does not depend on them; the scripts in
`swiftmetal/Tools` use them only to regenerate bundled tables and models. The former
Python editor, the geo package, the publication pipeline and the schematic sources
were removed from this workspace on 30 September 2026; their history stays in Git.
`canonical/` holds the structures used by the native tests.
