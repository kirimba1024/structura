# 0469 — модели неполных legacy-блоков и порядок расширенных ID

07.11.2026. COL03: автоматически разобраны 141 файла с numeric-заглушками из
среза 0466. В 67 файлах этих заглушек больше нет; ещё пять получили исправленный
показ ванильных частей рядом с модовыми. Всего показ восстановлен для 1568 клеток.

AddBlocks имеет два исторических порядка полубайтов. MCEdit/Schematica узнаются
по Biomes, Icon, BlockIDs или SchematicaMapping и читаются старшим полубайтом
вперёд; без этих признаков сохраняется вариант WorldEdit с младшим первым.
Основания: [MCEdit](https://github.com/mcedit/pymclevel/blob/master/schematic.py),
[MCEdit 2](https://github.com/mcedit/mcedit2/blob/master/src/mceditlib/schematic.py),
[Schematica](https://github.com/Lunatrius/Schematica/blob/master/src/main/java/com/github/lunatrius/schematica/world/schematic/SchematicAlpha.java)
и [WorldEdit](https://github.com/EngineHub/WorldEdit/blob/version/7.4.x/worldedit-core/src/main/java/com/sk89q/worldedit/extent/clipboard/io/MCEditSchematicReader.java).

Formats владеет чистым displayState: сохранённый numeric-маркер → состояние для
показа. 128 неполных дверей/растений сверены с native chunk DataFixer 1.21.1.
Для головы без NBT показывается нейтральный skeleton skull; исходный тип не
объявляется восстановленным. Native DFU удаляет такие головы, поэтому его air
в документ не переносится. Подпись chained_command_block при ID 211 получает
только preview-эквивалент chain_command_block; исходная запись остаётся целой.
Геометрия, объектные модели, превью, имена текстур и цвета используют один перевод.
Issues и запрет игровой записи неподтверждённых numeric-состояний сохранены.

Чужой block entity сохраняет исходный id. При столкновении модового блока с
vanilla numeric ID его тип NBT остаётся в маркере; ванильная модель ему не
приписывается. Найдены 25 дополнительных файлов с прежней ложной vanilla-идентичностью.

В 74 исходных и 25 дополнительных файлах остаётся 16464 клетки без подтверждённых
ресурсов или registry. Их ID, имена из NBT и пути перечислены в
[компактном итоге](../../measurements/legacy-display-2026-11-07.json).
Все 2884/2884 открываются через StructureSource и проходят exact block/typed NBT
round-trip; полный Release-проход — 78,98 s. Native-эталон расширен до 294 случаев;
геометрия и текстуры восстановленного показа проверены на локальном клиенте.
Целевые Release и ASan пройдены на одном неизменном снимке; ручные действия,
скачивание ресурсов, полная item/entity-миграция и игровые тики в блок не входят.
