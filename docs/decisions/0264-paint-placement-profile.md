# Paint: направление новых блоков по профилю 1.21.1

[0680](0680-stable-selected-paint-orientation.md) заменяет автоматическую ориентацию обычных блоков Place сохранением выбранного состояния; крепления и 0300 сохраняются.

28.10.2026. P1–P4 из отчёта Claude 28.10 подтверждены текущим кодом и локальным
клиентом 1.21.1, SHA-256 `499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99`.

SurfacePlacement остаётся единственным владельцем правил. Семь напольных голов
используют yaw игрока без прибавки 180°, таблички и флаги сохраняют прежний поворот.
Small/big dripleaf направлены против горизонтального взгляда, decorated pot и
calibrated sculk sensor — по взгляду. Четыре рельса выбирают ось взгляда.
Pointed dripstone на полу направлен вверх, на потолке — вниз; на стене направление
против вертикального взгляда уточнено в [0300](0300-wall-dripstone-look-direction.md).
Соседние опоры, толщина, стыки рельсов и обновления Minecraft здесь не моделируются.
Crafter получает front против взгляда и top из горизонтального направления:
при front=down — против него, при front=up — по нему, иначе up.

Явные свойства побеждают автоматическую постановку. Без поверхности возвращаются
точные состояния каталога; Fill/Replace/Paste, вода, листва и состав пар не меняются.
Hover и мазок получают одно правило, Apply принимает показанное состояние одним
Undo; Redo его восстанавливает. До Save исходный файл не меняется.

Источники: `SkullBlock` (`dnb`), `SmallDripleafBlock` (`dne`),
`BigDripleafBlock` (`dfv`), `DecoratedPotBlock` (`dhy`),
`CalibratedSculkSensorBlock` (`dgl`), `BaseRailBlock` (`dfn`),
`PointedDripstoneBlock` (`dlq`), `CrafterBlock` (`dhr`, `dhr$1`).
Команды javap, PID, логи и хеш клиента:
`build/investigations/2026-10-28-paint-placement-profile/bytecode-evidence.json`.

Проверки: PaintPlacementProfileTests, SurfacePlacementTests, PairedPlacementTests,
WaterPlacementTests, PlacementPreparationTests, PaintPlacementWorkflowTests и
SurfacePlacementWorkflowTests. Debug и Release прошли по 38 проверок Paint,
без пропусков. Общий снимок
`32819e7d0148`: Debug `20261028T160705.242218Z-d2b63a`,
Release `20261028T160801.203776Z-3594c4`; `check --quick` тоже прошёл.
Команды, PID, логи и хеши сохранены в
`build/investigations/2026-10-28-paint-placement-profile/verification.json`.
Физический ввод и обновления Minecraft этим автоматическим набором не проверены.
