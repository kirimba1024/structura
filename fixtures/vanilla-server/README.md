# Vanilla server inputs

`1.21.1-r3` is a four-chunk world extracted from vanilla Minecraft 1.21.1.
The six files total 60,589 bytes. `provenance.json` records the server hash,
generation command and exact chunk payload hashes. It contains a chest with
all twelve NBT payload types in item custom data, a sign, and three entities
including one passenger. The parent crosses the X 511/512 region boundary.

Use `tools/server-check.py check --sequence --version 1.21.1 --world fixtures/vanilla-server/1.21.1-r3`
with the required local Java, server JAR, accepted EULA and oracle paths from
[the harness instructions](../../tools/README.md). Check edits a new marked copy.

[R3 acceptance and limits](../../measurements/r3-game-rewrite-2026-11-08.json).

`./dev test fast` includes `NativeWorldCorpusTests` from WorldFiles: the pinned
files, twelve NBT types, passengers, and Save/Undo/Redo/reopen are checked without
starting Java. Writes use one temporary 60 KB copy; the recorded source stays unchanged.
This does not replace the separate game tick checks or cover other game versions.

`1.21.1-semantics` is a separate four-chunk vanilla input for physical relighting,
Paint connections, paired plants and water flow. It contains the unedited
glowstone room, connection neighbours, farmland and water tray.
Run `tools/server-check.py check --semantics --version 1.21.1 --world fixtures/vanilla-server/1.21.1-semantics`
with the same required local Java, server JAR, accepted EULA and oracle options.
The check edits a marked temporary copy and compares it with native setblock
and 200 ticks using an independent reader. No mods or downloads are involved.
[Input hashes, results and limits](../../measurements/game-semantics-and-display-2026-11-08.json).

The same unmodified input receives 32 isolated trays for every water/lava level
from 0 through 15. All 107 temporary edits pass Undo/Redo and Save/reopen.
An independent reader verifies each saved state before Java starts. Native
`fill`/`setblock` provides the reference; observed updates precede a further
200 ticks. Both sources fill nine cells and the 30 non-source states drain.
[Current checks and limits](../../measurements/fluid-levels-2026-11-09.json);
[the earlier three-case check](../../measurements/fluid-semantics-2026-11-09.json).

`1.21.1-nether-semantics` and `1.21.1-end-semantics` are separate genuine vanilla
inputs, about 60 KB each, with four selected chunks under `DIM-1`/`DIM1` and shared
`level.dat`. A bounded enclosure isolates the scene; a native light source keeps
the crop placement valid. Use the same check command with `--dimension nether`
or `--dimension end` and the corresponding corpus root as `--world`.
[Dimension checks, initial lighting mismatch and limits](../../measurements/dimension-fluid-semantics-2026-11-09.json).
