# 0728. Paste сохраняет корни сущностей за рамкой блоков

Статус: принято; BUG23-16 исправлен.

Нативная структура может содержать корень сущности за size блоков. Reader его
сохранял, но Document требовал попадания в selection clipboard и отказывал даже
при доступном назначении. Расширение одной selection сдвинуло бы блоковый origin
и нарушило соответствие размера clipboard области вставки.

Document.EditPreparation.Inputs готовит отдельно область блоков и bounds всего
размещения, добавляя клетки корней. Последние определяют проверку координат,
высоты и границ документа; рост разрешён только явным expandsStructure.
Колонки хранения корней входят в общий лимит EditLimits до чтения назначения,
Sources и Preview. Отдельный чанк сущности получает проверку Entity DataVersion
и целое дерево, сохраняя прежние блоки и сущности. Пассажиры остаются в дереве
контейнера корня; их сырые позиции не запрашивают отдельные колонки хранения.

Блочные origin/selection и маски удаления не меняются. Fill и замена группы
по-прежнему ограничены своей областью; исключение относится к payload Paste.
Creatures=false исключает дерево до подготовки. Copy назначает новые UUID,
Move использует прежнее правило идентичности; Save/Undo/Redo принимают один
результат, включая рост и созданные колонки. Недоступное или несовместимое
назначение отказывает всей операции без изменения данных и истории.

Проверки: Import/Paste NBT, Sponge и Litematic; внешнее дерево с пассажиром,
положительные/отрицательные стыки колонок, typed NBT, реальные Save/reopen,
Undo/Save/Redo/Save. Offscreen Paste file проходит Preview и Immediate; stamp
проверяет рост и возврат прежнего extent. Отказы покрывают координаты, высоту,
фиксированные границы, отсутствующую колонку, версию и общий бюджет.
Native StructureTemplate 1.21.1 загружает сохранённые файлы и проверяет блоки,
пассажиров, позиции, точные long и UUID. Живой ввод и world tick не запускались.
[Команды, хеши и результат](../../measurements/external-entity-placement-2026-11-26.json).

Прошли 33 пакетных + 3 offscreen Debug и столько же ASan, затем 27 native
Save/Undo/Redo. Три остановки компиляции исправляли только новые тесты; уже
пройденный Debug-пакет не повторялся после правки Shell-теста. Код Document
не менялся между попытками; границы и команды сохранены в отчёте.

28.11. При Paste только сущностей исходная рамка сохраняет привязку.
Раньше её верхняя грань могла остановить допустимую вставку, а лишние
колонки попадали в Preview и рост Isolate. Document теперь использует
позиции корней для проверки высоты и роста. Preview собирает окружение
в местах размещения этих деревьев.

Пакетный набор прошёл 43/43 на неизменном снимке. Проверены Preview, Apply и Undo
на Y=318, у границы Isolate и при росте за неё, а также колонки чтения,
координаты и typed NBT корня и пассажира. PID 86142, SHA-256 снимка
`25baea80e5d92b2546ce770e108ec8b276177ba0c671077d21c6008ba6d15af9`.

```sh
./dev test EntityColumnPreviewWorkflowTests ExternalEntityPlacementLimitsTests EntityStructureGrowthTests BlockEditKernelTests CopyContentOwnershipTests PreparedPlacementCommandTests StampPreviewContinuityTests ExternalEntityPlacementBugTests/testInsideAndExplicitBlocksOnlyControlsKeepTheSameSaveHistory --package-build-system native
```
