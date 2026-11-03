# Расширенная проверка сценариев и удобства 22 октября 2026

На снимке `29f7eb54023e1823de2bac36876ec66fcdc654a6` найдены три новых дефекта:
batch trim/cleanup теряют данные документа без предупреждения, поиск расширяет
область после снятия выделения, World diagnostics обрезает подписи. Ещё два
замечания относятся к понятности результата экспорта и доступности поиска игроков.
Находки [первого прохода](../manual-testing-2026-10-22/README.md) здесь не повторяются.
Исправления продукта в этот проход не вносились.

Использован существующий подход проекта: настоящие `DocumentSession` и команды,
`NSHostingView`, отдельная съёмка Metal через `SceneCapture`, batch-процессы и
независимый Python-читатель NBT. Окна не открывались; входы, структуры и профиль
игрока синтетические. Пользовательские миры и исходники не менялись.

## Подтверждённые дефекты

### MV22-01 P2 Trim и Cleanup молча теряют поля, варианты и регионы

1. Взять [Java-вход](evidence/batch-variants.nbt): размер 4 × 1 × 1, две
   альтернативные палитры, блоки air/stone/chest/air, поля `Foreign` и `author`.
2. Выполнить `--batch trim --input variants.nbt --output trimmed.nbt` либо
   `--batch cleanup --input variants.nbt --output cleaned.nbt`.
3. Обе команды завершаются с кодом 0 и `warnings: []`. В выходах
   [trim](evidence/batch-trim-variants.nbt) и
   [cleanup](evidence/batch-cleanup-variants.nbt) остаются только
   `DataVersion`, `blocks`, `entities`, `palette`, `size`: вторая палитра и чужие
   корневые поля потеряны.

На [Litematic-входе](evidence/batch-two-regions.litematic) с двумя соседними
занятыми клетками, без свободного края для обрезки, тот же trim превращает
`Left wing` и `Right wing` в один регион `Selection`. В
[результате](evidence/batch-trim-two-regions.litematic) имя проекта заменено на
`Structura`, автор пустой, `ForeignRoot`, `CustomMeta`, `ForeignRegion` исчезли,
исходное положение регионов не сохранено. Предупреждений нет.

Контрольные fill и largest сохраняют чужие поля и альтернативные палитры Java;
fill и convert того же Litematic сохраняют оба региона и метаданные. Обычный
строгий convert Java → Litematic правильно отказывается со словами
`Only alternate palette 0 is exported; Document fields are omitted: Foreign, author`.
[Команды, PID, stdout, stderr и разобранные корни](evidence/batch-results.json)
сохранены. [Оба исходных файла остались побайтно прежними](evidence/batch-source-preservation.json):
потеря относится к выходной копии, а не к перезаписи входа.

Ожидается сохранение поддерживаемых данных либо явный отказ/подтверждённый режим
потерь с объяснением. Обрезка пустого края не должна незаметно выбирать один
вариант структуры и стирать сведения об авторе.

Механизм: ветка `.cleanup, .trim` в
[NativeBatch.run](../../../Modules/Features/Batch/Sources/NativeBatch.swift)
пишет `StructureFormat.write(result.value, ...)`, минуя `source.export` и проверку
потерь конверсии. Два формата показывают одну проблему этого маршрута записи.

### MV22-02 P2 Отмеченный In selection после deselect ищет во всей структуре

1. В структуре с полом 32 × 16 открыть Search → Blocks → `stone`: 512 результатов.
2. Выделить (0, 0, 0)…(1, 0, 1), включить `In selection`, Find:
   [четыре результата — сырой материал снят с хранения](../../decisions/0343-compact-development-history.md).
3. Вернуться в сцену, снять выделение, снова открыть Search и нажать Find.
4. `In selection` остаётся отмеченным, но уже недоступен. Поиск выдаёт
   [512 результатов во всей структуре — сырой материал снят с хранения](../../decisions/0343-compact-development-history.md).

Состояние зафиксировано независимо от кадра:
`inSelection=true, selection=nil, total=512` в
[наблюдениях поиска](evidence/search-observations.json).
Ожидается предложение выбрать область или явное снятие ограничителя. Сейчас
значение элемента управления расходится с областью выполненного поиска.

Механизм: [ObjectSearchPanel](../../../Modules/Features/Inspection/Composition/ObjectSearchPanel.swift)
только выключает доступность Toggle при `selection == nil`;
[ObjectSearchSession.find](../../../Modules/Features/Inspection/Sources/ObjectSearchSession.swift)
передаёт `region: inSelection ? selection : nil`. Отсутствующая область затем
обрабатывается как обычный поиск по документу.

### MV22-03 P2 World diagnostics трудно прочитать при любом размере окна

Открыть мир → Tools → World diagnostics. В
[рабочей области 1040 × 480 pt — сырой материал снят с хранения](../../decisions/0343-compact-development-history.md) кнопки
`Open report…` и `Find locations` обрезаны до `Open re…` и `Find lo…`.
`Use current dimension when unspecified` занимает несколько узких строк с
переносом внутри слов. При
[1480 × 800 pt — сырой материал снят с хранения](../../decisions/0343-compact-development-history.md) проблема сохраняется:
панель остаётся шириной 320 pt.

Ожидаются читаемые названия действий и пояснение без разрыва слов.
[CrashReportPanel](../../../Modules/Shell/Sources/App/CrashReportPanel.swift)
помещает две текстовые кнопки и длинный Toggle в одну строку. Разнести действия
и настройку на строки можно в существующей ширине панели. Диалог выбора файла
в этом проходе не запускался; проверена вёрстка самой панели.

## Замечания по удобству

### MV22-04 P2 Причину отказа Export приходится искать в Issues

После успешного экспорта и после отказа sparse-структуры в `.schem` панель Files
практически одинакова: кнопки экспорта, `Changed files · 0`, обычный значок
состояния документа. Причина отказа появляется в Issues, но рядом с Export её
нет. Подсказка нижнего статуса продолжает говорить `Terrain ready`.

Сравнение: [успех — сырой материал снят с хранения](../../decisions/0343-compact-development-history.md),
[отказ sparse — сырой материал снят с хранения](../../decisions/0343-compact-development-history.md),
[неподдерживаемый .png для модели — сырой материал снят с хранения](../../decisions/0343-compact-development-history.md).
Последний случай также корректно отклонён до создания файла.
[Наблюдения](evidence/files-observations.json) содержат настоящие причины:
`export it as .nbt to preserve them` и `Choose a .usdz, .obj, .glb, .stl, .vox file`.

Это проблема обратной связи, не порча файла: оба защитных отказа сработали.
Ожидается видимый результат последней файловой операции и подсказка следующего
действия. В компактном [ActionBar](../../../Modules/Features/Editing/Composition/ActionBar.swift)
строка с `statusModel.fileMessage` скрыта, а
[LoadingStatusBar](../../../Modules/Shell/Sources/App/LoadingStatusBar.swift)
не включает это поле в детали. Вывод причины в Files или существующих деталях
поможет понять, почему результата на диске нет. Сам значок отражает документ,
его наличие не трактуется здесь как обещание успешного экспорта.

### MV22-05 P3 Players в структуре сообщает об отсутствии совпадений без источника

Открыть самостоятельную структуру → Search → только Players → Find.
[Категория доступна, ответ — No matches in saved player profiles — сырой материал снят с хранения](../../decisions/0343-compact-development-history.md),
хотя `session.players.world == nil` и профили не читались. Основной вход Players
в таком документе уже недоступен с объяснением про world documents.

Ожидается та же доступность в Search либо сообщение «Open a world to search saved
players». В `ObjectSearchPanel` категории создаются без проверки источника;
`ObjectSearchSession` задаёт текст области profiles-only и пропускает чтение при
nil world. Это неточное объяснение пользователю, не доказательство потери профиля.

## Что проверено

60 существующих тестов из `SearchWorkspaceTests`, `WorkspaceNavigationTests`,
`MapNavigationTests`, `MapSlicePresentationTests`, `NavigationRegressionTests`,
`ResourceBrowserWorkflowTests`, `ExportPublicationTests`, `IndividualWorkflowTests`,
`UserConvenienceTests` прошли. Завершились восемь дополнительных исследовательских
методов: пять основного тура и три точечных сценария. В основном XCTest summary
65 passed, в дополнительном 3 passed.

Зелёный исследовательский XCTest означает, что сценарий и съёмка завершились.
Он не утверждает отсутствие дефектов: из 48 записанных смысловых наблюдений 47
положительны, одно отрицательно — MV22-02. Визуальные находки и потери batch
учтены отдельно. Выполнены 12 разных batch-команд; ожидаемые отказы считаются
контролями, а не падениями приложения.

| Сценарий | Результат |
|---|---|
| Search: страницы, пустой и слишком длинный запрос, возврат в сцену | 512 совпадений и восемь страниц; вторая содержит 64 строки; длинный запрос отвергнут без старых результатов |
| Поиск вложенного предмета → Inspect | Найден diamond ×7; Fields открывает точный `Items[0].tag.BlockEntityTag.Items[0].Count`, документ чистый |
| Карты Surface/Slice/Projection, возврат, Fit local | Режим и масштаб сохраняются; выбор клетки точный; пустой срез объяснён; Fit уменьшает span с 272 до 32 для ширины 32 |
| Structure workshop, родительский draft, история | Три установки дают три Undo; непринятый draft родителя сохранён; Save/Undo/Redo корректно меняют dirty; непринятая копия не переносится |
| Raw NBT и Individual | Неверный NBT сохраняет документ; настоящий ввод Quantity `many` отклонён, после исправления на 3 предмет размещается |
| Import и export | Ошибка импорта сохраняет прежний preview и исходник; выбранный сундук экспортирован в NBT/SNBT/Schem/Litematic; OBJ/GLB/STL/VOX созданы с пробелами и α в имени |
| Профиль игрока, Inventory и Ender chest | NaN отвергнут с сохранением draft; дробный Move → Undo → Redo → Save записывает временный профиль |
| Независимое чтение файлов | 14 проверок прошли: размер выбранного сундука 1³, NBT-типы, точные double и long игрока, инвентари, byte-array, базовая целостность 3D-файлов |

[Проверка сохранённых данных](evidence/independent-verification.json) не заменяет
визуальную проверку модели в стороннем просмотрщике: у GLB/STL/OBJ/VOX проверены
заголовки, длины и ссылки на материал. Первое сравнение byte-array в читателе
ошибочно ожидало bytes вместо массива знаковых чисел. Сохранены
[исходный результат](evidence/independent-verification-initial.json) и
исправленный проверяющий код (`docs/research/manual-variety-2026-10-22/harness/verify_saved.py`, [Git e4205206](../../decisions/0411-current-rules-and-targeted-checks.md)); повторно читались те же
файлы, приложение для этого не запускалось. `0, -128, -1` правильно сохраняет
исходные байты `0, 128, 255`.

Первая сборка исследовательского кода не прошла из-за попытки менять неизменяемые
поля BlockClipboard. Лог (локально) и
[состояние](evidence/harness-build-failure.json) сохранены. После пересоздания
значения обе сборки и туры прошли; код продукта не менялся. Дополнение проверяло
реального владельца ввода Quantity и Fit local, чтобы не выдавать промежуточные
подозрения за дефекты. Полные исходные наборы повторно не запускались.

## Воспроизведение и снимок

Точные команды, PID, логи и summary:
[основной тур](evidence/run.json), [дополнение](evidence/supplement-run.json),
[batch](evidence/batch-results.json). Основной test PID 68660, дополнительный
70664. Исследовательские версии сохранены в harness (`docs/research/manual-variety-2026-10-22/harness/VarietyTourTests.swift`, [Git e4205206](../../decisions/0411-current-rules-and-targeted-checks.md));
основной тур выполнялся версией main (`docs/research/manual-variety-2026-10-22/harness/VarietyTourTests-main.swift`, [Git e4205206](../../decisions/0411-current-rules-and-targeted-checks.md)).
Скрипты run/supplement сохраняют исходные пути и рассчитаны на изолированную копию.

Для batch подготовлена параметризованная версия выполненного скрипта:

```sh
python3 docs/research/manual-variety-2026-10-22/harness/reproduce_batch.py \
  --repo . --app /path/to/Structura.app/Contents/MacOS/Structura \
  --output /private/tmp/structura-variety-reproduction-new
```

Она создаёт новый каталог, синтетические входы и 12 команд; существующий каталог
не перезаписывает. Входы и результаты выполненного прохода лежат в `evidence`
с префиксом `batch-`. Параметризованная копия проверена на синтаксис; сохранённый
batch_variety.py (`docs/research/manual-variety-2026-10-22/harness/batch_variety.py`, [Git e4205206](../../decisions/0411-current-rules-and-targeted-checks.md)) — точный выполненный код.

Сохранён 61 PNG: 50 кадров тура и 11 кадров существующих тестов. Вручную осмотрены
27 разных кадров; [список](evidence/reviewed-images.json) сохранён. В пакет включены
11 выбранных кадров. Полный каталог —
`build/dev/reviews/manual-variety-20261022T072410Z`: все PNG, `.xcresult`, выходные
модели, архив снимка продукта и сырые журналы.

Проверялись кадры 1040 × 480, 1040 × 700 и 1480 × 800 pt. Карты отдельно снимались
через `MapWorkspace(usesMetal: false)`. Боковые карты, Individual preview и
isometric используют native-слои, которые hosted-съёмка полностью не сохраняет;
пустота этих слоёв не записана как дефект. Живые мышь, фокус, клавиатурная
навигация, прокрутка, системные диалоги и работа в Minecraft остаются за границами
этого безоконного прохода.

973 файла проверяемой копии не менялись, SHA-256 перечня фактических файлов:
`aa9cad71b3c349c2c2d619340f73467b4a9cf699ecae6eb023e3f08a9fe73bba`.
[Сверка источников](evidence/source-verification.json) содержит `snapshot_changed: []`.
Текущая основная ветка менялась параллельной работой; этот отчёт относится к
зафиксированному снимку, а не подтверждает состояние позднейших правок.
[Хеши пакета и архива](provenance.json) позволяют проверить доказательства.
