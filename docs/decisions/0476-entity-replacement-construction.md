# 0476. Отдельное создание полной замены сущностей

08.11.2026. Первый вариант K3: нельзя собрать полную замену сущностей вместе
с clipboard/patches или включить у неё изменение блоков. Новых типов и модулей нет.

| Реальный вход | Данные и уточнения |
|---|---|
| Paint/Erase — MaterialEditInput, BrushEditInput | state/pattern; cells, флаги удаления, пары и границы уточняются до подготовки |
| Fill/Replace — EditingSelection | state, matching/predicate/pattern; materialReplacement проверяет BlockFill |
| Paste/Move — PlacementPlan | clipboard, includeAir и сохранение ID; Document проверяет размеры и координаты |
| Одна сущность, группа и удаление выбранного NBT — EntityTransformPlan, EntitySelection, EntityNBTEdit | selection + entityPatch через patchingEntities |
| Грунт — EditingTerrain | clipboard + entityPatches; допустимая атомарная правка блоков и сущностей |
| Полная замена — EntityNBTEdit | selection + RegionEntityReplacement; отдельный конструктор |

RegionEdit.init(selection:replacingEntities:) использует существующий payload и
задаёт changesBlocks=false, пустые clipboard/patches. Обычный конструктор больше
не принимает entityReplacement. Эти пять полей неизменяемы; selection, cells,
pattern и остальные уточнения обычных команд сохранены. Erase передаёт тот же
флаг changesBlocks при создании MaterialEditInput-правки.

Document по-прежнему проверяет typed NBT, DataVersion, координаты и источники до
принятия. Удалён только недостижимый отказ конфликтующего сочетания параметров.
Представление полей, массивы, группировка по колонкам и плотные обходы не менялись.
Остальные сочетания RegionEdit остаются отдельными вариантами K3.

Приёмка: неверный ввод до чтения колонок и истории, typed empty lists, анонимные
корни, версии, Undo/Redo и Save/reopen; положительный контроль — перенос рельефа
с clipboard/patches и выборочный Erase. [Результат проверки](../../measurements/region-entity-replacement-api-2026-11-08.json).

Целевые Debug/Release, quick и девять компиляторных примеров пройдены.

## Чистый patch — 08.11

RegionEdit.init(selection:patchingEntities:) задаёт прежние state=.air и
changesBlocks=false через обычный конструктор. Пять чистых вызовов больше не
согласуют эти параметры вручную. Смешанные PlacementPlan и операции рельефа
сохраняют свои входы; layout, payload, группировка по колонкам и проверки Document
не меняются. [Проверка этого блока](../../measurements/region-entity-patch-api-2026-11-08.json)
отдельна от первой приёмки полной замены.
