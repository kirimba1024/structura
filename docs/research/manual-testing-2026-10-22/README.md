# Проверка редактора и batch 22 октября 2026

На снимке `755004c64da1822cc4e3090d8718bf034d872176` воспроизведены три проблемы:
неверное поле блоков становится пустой структурой и теряется при Save; batch пишет
Vanilla NBT с расширением `.litematic`; при высоте 480 pt нельзя выбрать Effects.
Это отчёт проверки, а не выполненные исправления или новая очередь задач.

Использован существующий подход: настоящий `DocumentSession`, `NSHostingView`,
`MetalViewport.sceneFrame` и `SceneCapture` без окна; сценарии через команды
редактора; отдельный batch-процесс; независимый читатель NBT из
`tools/world_contracts.py`. Все входы синтетические. Пользовательские миры,
preferences и session.lock не менялись. Живые мышь, фокус, прокрутка и native sheets
этим проходом не проверялись. Чёрный Metal-слой в старых Interface-снимках и
ранний индикатор terrain не учитывались как дефекты.

## Подтверждённые проблемы

### MT22-01 P1 Неверный тип blocks принимается и теряется при сохранении

1. Открыть [вход редактора](evidence/malformed-editor-source.nbt): корректные
   `DataVersion`, `size` и `palette`, но `blocks` имеет тип TAG_String со значением
   `unrecognized block payload`.
2. Редактор принимает документ и показывает пустой объём 2 × 1 × 1.
3. Выбрать клетку (0, 0, 0), Fill золотом → Apply → Save structure.
4. В [записанном файле](evidence/malformed-after-editor.nbt) поле `blocks` уже
   TAG_List с одной записью; исходная строка исчезла. Ошибки о типе `blocks` нет.

То же воспроизводится в batch: `analyze` и `fill` завершаются с кодом 0.
`fill` заменяет непонятное содержимое обычными блоками в выходном файле.
Batch сохраняет исходный вход; GUI Save перезаписывает открытый файл.

Ожидается явный отказ чтения/правки с причиной. Неизвестное содержимое нельзя
объявлять пустым и затем заменять при обычном Save.

Механизм: [StructureFormat.read](../../../Modules/Engine/Formats/Sources/StructureFormat.swift)
использует `root["blocks"]?.items ?? []`; `NBT.items` для TAG_String возвращает
пустой массив. При записи `StructureSource.updatedRoot` заменяет поле новым списком.
Тестировать нужно бинарный NBT и SNBT, GUI и batch, с сохранностью входа при отказе.

[До Save — сырой материал снят с хранения](../../decisions/0343-compact-development-history.md) ·
[После Save — сырой материал снят с хранения](../../decisions/0343-compact-development-history.md) ·
[Наблюдения](evidence/malformed-observations.json) ·
[Issues после Open](evidence/malformed-open-issues.json).

### MT22-02 P2 Batch fill создаёт файл с неверным форматом

На валидном Java `.nbt` выполнить:

```sh
"$APP" --batch fill --input source.nbt --output filled.litematic --block gold_block
```

Код выхода 0, предупреждений нет. В [результате](evidence/mislabelled.litematic)
сохраняется корень Vanilla NBT с `blocks`, `size`, `palette`; `Regions` отсутствует.
Это не файл Litematic. Выход с произвольным расширением `.garbage` также принимается.

Контроль: `--batch convert --allow-loss` создаёт
[настоящую Litematic-структуру](evidence/proper-conversion.litematic) с `Regions`.
Таким образом, проблема относится к маршруту редактирования и экспорта результата.

Ожидается отказ с объяснением сохраняемого формата либо настоящая конверсия
по выбранному расширению с действующей проверкой потерь.

Механизм: [NativeBatch.run](../../../Modules/Features/Batch/Sources/NativeBatch.swift)
после правки вызывает `source.export`.
[StructureSource.updatedRoot](../../../Modules/Engine/WorldFiles/Sources/StructureSource.swift)
для Vanilla проверяет отличие от `.schem`, но допускает `.litematic` и посторонние
расширения; `encodedRoot` записывает прежний корень без проверки Litematic-схемы.

### MT22-03 P2 Effects недоступны при минимальной высоте

1. Открыть структуру, задать рабочей области 1040 × 480 pt.
2. Paint → Effects, без поискового запроса и без открытых ошибок.
3. Видны поиск, фильтр и счётчик `3 · 1/1`, но карточек эффектов нет.
4. При высоте 700 pt появляются Area Effect Cloud, Firework Rocket и Lightning Bolt.

В [кадре 480 pt — сырой материал снят с хранения](../../decisions/0343-compact-development-history.md) не создано ни одной цели HoverHint
для трёх ID эффектов. В [кадре 700 pt — сырой материал снят с хранения](../../decisions/0343-compact-development-history.md) созданы три
карточки 73 × 44 pt, начиная с Y=406. Измерения:
[480](evidence/effects-480-layout.json), [700](evidence/effects-700-layout.json).
В соседней [Entities при 480 pt — сырой материал снят с хранения](../../decisions/0343-compact-development-history.md) первый ряд тоже обрезан:
области сетки остаётся 37 pt при высоте карточки 44 pt.

Ожидается минимум один полный выбираемый ряд в каждой вкладке при разрешённом
размере окна. Сейчас постоянные строки над каталогом оставляют сетке нулевую
высоту. Затронуты [WorkspaceInspector.paintPanel](../../../Modules/Shell/Sources/App/WorkspaceInspector.swift),
[ScenePalette](../../../Modules/Shell/Sources/App/ScenePalette.swift) и
[ResourceBrowser](../../../Modules/UI/DataUI/Sources/ResourceBrowser.swift).
Сопутствующая неточность: Effects подписан `All entities`.

## Что прошло и как воспроизвести

70 штатных проверок `InterfaceTests`, `DirectEditingExperienceTests`,
`InputBoundaryTests`, `NativeOperationsTests` прошли. Первый дополнительный тур
остановился на ошибочном вызове Save As в проверочном коде; он сохранён красным.
После замены вызова обычным Save отдельно выполнены два исследовательских метода,
затем один точечный метод для высоты Effects. Полные наборы повторно не запускались.
У исследовательских методов успешный XCTest означает завершение съёмки;
отрицательные наблюдения MT22-01 сохранены отдельно и не считаются успехом продукта.

Проверены отказ неверного количества без записи, сохранность непринятого предмета
при смене выбора, сохранность документа после неудачного Open, исправление ввода
и Save, Copy/Paste сундука в отрицательные координаты, четыре поворота и два
зеркалирования области 3 × 2 × 4, Apply, Undo/Redo, Save расширенной структуры.
[Независимое чтение](evidence/independent-verification.json) подтвердило `count:7`
как TAG_Int, `Slot:2` как TAG_Byte, чужой TAG_Long, остальные поля сундука и сущности;
после расширения сохранены оба сундука и origin (-4, 0, -3).

Первичный batch-поиск содержал 24 граничных случая. Сохранён
[исходный результат](evidence/batch-initial-results.json), включая отклонённые
кандидаты: будущий DataVersion сам по себе не объявлен дефектом структур;
первоначальный случай existing-output не создавал существующий файл.
[Точечный контроль](evidence/batch-followup-results.json) подтвердил отказ перезаписи
с сохранением sentinel и отказ выбора за пределами структуры.

Для двух batch-дефектов сохранён отдельный воспроизводитель с семью запусками:

```sh
python3 docs/research/manual-testing-2026-10-22/harness/reproduce_batch.py \
  --app /path/to/Structura.app/Contents/MacOS/Structura \
  --output /private/tmp/structura-manual-reproduction-new
```

Он создаёт только новый каталог. [Результат](evidence/reproduction-result.json)
`defects_reproduced` означает воспроизведение известных ошибок;
[команды, PID и логи](evidence/reproduction-commands.json) сохранены рядом.
Контрольные convert, отказ неизвестного блока, сохранность существующего выхода
и исходников прошли.

## Снимок и границы доказательств

Сохранены 183 PNG; вручную осмотрены 14 выбранных кадров. В этом пакете оставлены
пять кадров, доказывающих находки. Полные PNG, `.xcresult`, сборки, точные команды,
PID и журналы находятся в `build/dev/reviews/manual-exploration-20261022T065920Z`.
Точные версии исследовательского кода (`docs/research/manual-testing-2026-10-22/harness/ManualExplorationTests.swift`, [Git e4205206](../../decisions/0411-current-rules-and-targeted-checks.md)),
[первый прогон](evidence/run.json), [проверка данных](evidence/followup-run.json),
[проверка палитры](evidence/palette-run.json) и [хеши](provenance.json) сохранены.

973 файла продукта в изолированной копии не менялись. SHA-256 снимка:
`a67455d7381b2c8017c5c46c4c51249d0b90f2ab099141c105f3fe4bc8f3b4a6`.
Архив исходников `product-snapshot.tar.gz` лежит в полном каталоге прогона.
В основной папке во время проверки другой работой изменены `WorldSavePlan.swift`
и `WorldSavePreservationTests.swift`; поэтому сырые отчёты имеют
`original_product_unchanged: false`. Это сравнение с основной папкой, а не изменение
проверяемой копии. [Отдельная сверка](evidence/source-verification.json) подтверждает
`snapshot_changed: []`. Эти чужие изменения не трогались.
