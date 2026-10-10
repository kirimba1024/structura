# История проверок Structura 04–09.10.2026

Это сохранённая прежняя часть README. Описанные здесь режимы M, мировой обзор,
кэши и числа относятся к датированным проходам; они не задают текущее поведение.
Актуальная приёмка — [README](../../swiftmetal/README.md#графика-и-проверка),
очередь — [PLAN](../../swiftmetal/PLAN.md). Команды выполнялись из корня проекта.

Последний парный CPU-замер R512 на A, Release/M4 Pro: 3346 точных колонок,
пустой производный кэш — 4,734 → 3,222 с после числовых масок occlusion и общего
кэша описаний блоков. Общий объём geometry одинаков: 221341488 байт; сверка
всех 3346 packets побайтовая, без различий. Это одна пара, OS cache
не очищался; GPU/presentation/полёт в эти секунды не входят. Ресурсы отдельно ~0,65 с.
Xcode Run теперь Release: одинаковые 169 колонок заняли 4,748 с в Debug и 0,236 с
в Release. Этот эффект -Onone не приписываем изменению алгоритма. Старые измерения
сохранены в [M2 / exact_terrain_phase](../../swiftmetal/measurements/m2-throughput.json).

Открытие M проверено offscreen на копии A над рельефом: новый документ начинает
с Surface, готовое покрытие появляется сразу по мере чтения, завершение не ждёт
дискового writer. Вертикальный срез охватывает высоту мира и следует X/Z камеры;
последний запрос движения не ждёт устаревший. При готовых колонках A: миникарта
144,7 мс, 12 последовательных срезов — медиана 1,92, максимум 2,23 мс, без новых чтений.
Caves — 47,1 мс, повторный готовый вид — 0,032 мс. Это подготовка изображений,
не latency физического экрана. Отдалённый Slice читает указанную плоскость из
точных страниц, вместо representative соседних четырёх слоёв.

Завершение terrain публикуется после снятия последней активной задачи: заливка
и часы исчезают при готовности, статус остаётся в закреплённой строке. Название
внутри полосы, Monocraft с чёткими краями; Elapsed / Left с единицами h/m/s.
Оценка Left появляется только после измеренного продвижения и сбрасывается при
смене объёма работы. 100% не обрезается многоточием.

`Water and lava fog` внизу панели и в View включён по умолчанию и сохраняется в
preferences. Это линейный туман среды в основном terrain/object pass, без нового
полноэкранного прохода. Вода — цвет биома и дальность 60 блоков, лава — 2 блока;
высота жидкости и waterlogging учитываются. Карта, контуры и preview не затемняются.
A/R512, 1920×1080, 20 чередующихся пар одного ракурса: GPU median 5,127 мс выключено /
5,206 мс включено; max 5,485 / 5,398 мс. Это +0,079 мс в данном измерении, не обещание
«0 замедления». `TEST_RUNNER_STRUCTURA_FLUID_WORLD=/path/to/copy-A` включает этот
офскрин-маршрут в FluidRenderingTests; PNG и отчёт сохраняются в /tmp/structura-fluid-world-*.

Store/Products/Document общие для окна и batch; данные не зависят от Metal.
Recipe16/STQ4, source/8-column halo/assets/edits receipts; camera не входит в ключ.
Store256MiB, packets128MiB, GPU768MiB, disk2GiB; отдельно материалы/history/preview.
I/O pool2, terrain4, карты/правки/preview1. Три кадра в полёте, reversed-Z,
CAMetalDisplayLink, mipmaps/alpha coverage; только точные меши без LOD.
В горячем проходе tint используются числовые виды/ключи вместо строк; 5×5 blend,
биомные границы, высотные полосы и болотный шум сохраняются.

Модели/статические объекты, .mcmeta animations, biome colormaps/overrides и 5×5
blending, AO полных кубов и fluid levels/slopes/waterlogging. По уточнению пользователя
30.09 освещённость всегда максимальна: SkyLight/BlockLight не загружаются в модель
чанка и не участвуют в мешах/шейдере. Переключателя, возвращающего свет мира, нет.
AO и постоянное оттенение граней остаются; после сохранения правок свет пересчитывает игра. Трава болот берёт один из двух цветов по тому же
simplex-шуму biome info, что игра (seed 2345, сверено с клиентом 1.21.1 бит-в-бит);
лоза, сахарный тростник, стебли pink petals и вода в котле окрашиваются биомом. Font providers: bitmap/reference/space/legacy_unicode,
Unihex ZIP и TTF/CoreText; atlas ограничен 128 MiB. Unifont 1.21.1 лежит не в
client JAR, а в asset index; он сознательно не подключается: ~57 тыс. глифов подняли бы
атлас объектов с 34 до 128 МиБ ради редких знаков. Латиница, кириллица и греческий
покрыты bitmap-шрифтами игры.
Articulated armor-stand poses, small/invisible, head pitch, armor/leather dye,
палитры armor trims, collars/saddles и объёмные предметы в обеих руках.
48 слоёв детёнышей извлечены из рендера Minecraft1.21.1; 42 имеют hierarchy для
поз и оборудования. Особые позы (сидя/сон) и display transforms у display entities не
рисуются, как и в прежнем редакторе; игра не симулируется.
[Происхождение данных](../../swiftmetal/Tools/README.md).

```sh
xcodebuild -destination 'platform=macOS,arch=arm64' -project swiftmetal/Structura.xcodeproj -scheme Structura -configuration Debug -derivedDataPath swiftmetal/build CODE_SIGNING_ALLOWED=NO test
./swiftmetal/run.sh --world /path/to/synthetic-world --edit-smoke --duration 15 --no-cache --drafts /tmp/fresh-draft --output /tmp/edit.json --screenshot /tmp/edit.png
```

Панели проверяются без окна: `TEST_RUNNER_STRUCTURA_INTERFACE_SNAPSHOTS=/tmp/ui` перед
той же командой `test -only-testing:StructuraTests/InterfaceTests` сохраняет их PNG.
Перед запуском создать каталог снимков: `mkdir -p /tmp/ui`.

Исправление пустого Slice 04.10: вход из Surface начинает с вертикального XY и
масштаба правого среза; выбор направления сохраняет Slice/Projection. Боковой
raster содержит высоту мира, а окно показа ограничивается высотой его блоков,
когда камера выше рельефа. Высота камеры остаётся у маркера. Top — точный слой Y;
известная пустота подписана No blocks on this plane. Готовый кадр прочитанной
области завершает Loading независимо от непрочитанных чанков.
`MapSlicePresentationTests` проверяет оба минисреза, четыре направления M,
горизонтальный слой и пустую плоскость, без новых source reads. Для повторения на
мире: `TEST_RUNNER_STRUCTURA_MAP_SLICE_WORLD='/path/to/world'` перед XCTest;
снимки — через `TEST_RUNNER_STRUCTURA_INTERFACE_SNAPSHOTS`. Мир только читается,
draft находится во временном каталоге. На A проверена позиция X=66,3 / Y=175,4 /
Z=94,1 из журнала жалобы; это offscreen-показ, интерактивные жесты не проверялись.
Итоговые Debug/Release/AddressSanitizer — по 431 passed, без failures, skips и
runtime warnings. Обновлённый app/ZIP собран и подписан; архив проверен,
XCTest и sanitizer runtime в пакет не входят. Рабочее окно не запускалось.

03.10, прежний проход: Debug, Release и AddressSanitizer — по 401 XCTest passed,
без failures/skips/runtime warnings. Release проверяет M на копии A с сохранённым
radius 1 051 118,283: до исправления terrain не виден, после нормализации карта
видна в уже открытом Canvas. Четыре регрессии MapPresentationTests проверяют
публикацию полных срезов, покрытие при движении, выбранную структуру в левой форме
при постоянных трёх картах справа и неизменный размер центральной сцены.
Восемь EntitySelectionTests проверяют общий hover/click, текстуры шести сторон и 3D,
предмет с количеством, Move/Remove/Undo без изменения соседа, пассажиров и границу чанка.
Четыре CompassLayoutTests проверяют ±X/±Y/±Z, раздельные подписи при полном повороте,
заполнение миникартами всей колонки и офскрин-снимок направлений.
На копии A участок Surface 1040 блоков, 520 точек по ширине: первый кадр
487,15 мс, подробный 5337,92 мс; повтор 0,047 мс без новых чтений. Это подготовка данных с пустым
WorldStore и без дискового map cache; кэш ОС не очищался, ресурсы загружены заранее.
Не замер экрана/полёта и не обещание первого полного уточнения менее секунды.
Первый грубый кадр ранее ждал полную выборку 4,781 с; ограничение первого
прохода убрало эту задержку. Условия и результаты — map-reuse.json →
surface_detail_navigation_2026_10_03.
Четыре MapNavigationTests проверяют уточнение Surface при radius > 16, повтор
без новых чтений, очистку экстраполированной подложки, повтор после ошибки
чтения и перенос камеры в область без блоков.
Дополнительная GPU-регрессия AO воспроизводит неверную диагональ (яркость центра
238 вместо затенённого контакта), проверяет исправление, UV и выключение AO.
Открытие копии A через EditorSession без окна проверялось предыдущим проходом.
Release отдельно отрисовал M над рельефом A и сцену под водой в память. GPU-проверка
сравнила воду/лаву и убедилась, что выключение возвращает исходные пиксели. Полный
набор проверяет последнюю публикацию terrain с active=0, обновление среза в полёте,
точную плоскость отдалённого Slice, независимость углов A/B, pinch-scale и ошибку sync.
В раннем полном Release случился task-allocator abort в DeferredWorkTests; после
уточнения ожидания финального кадра он не повторился в полных Debug/Release/ASan,
точная причина в Swift 6.4 не установлена. Интерактивные жесты и показ на экране
без Computer Use не проверялись. App/ZIP пересобраны после этого набора;
401 проверка включает два независимых среза, Cutaway/цвета и уровни кэша,
локальную инвалидацию, известную пустоту, немедленное покрытие M и отмену
поздней подготовки изображений. Ранее Save/backup прошли 190 выполнений
(19 сценариев × 10), packaged batch — fill → reread → analyze на временной структуре.
Предыдущий проход 328 тестов
включал чтение A; прежний Release 327 проходил дважды, Move/Undo — ещё 20 повторений.
Первый проход добавил 16 проверок lifetime/снимков/preferences/диагностики; продолжение —
27 проверок восстановления UUID/пассажиров/конфликтов/growth/Save/reopen/Undo,
границ и повреждённых entity metadata, wheel/trackpad/coalescing, RSS и обзора после resize,
зависимостей чтения, освобождения блокировок и отмены точного клика карты.
Офскрин-панели 680/1200 и workbench 1040/1512 проверены; слои шести проекций имеют полные названия.
Для Release-тестов заменить `Debug` на `Release` и добавить `ENABLE_TESTABILITY=YES`.
Архитектурные границы проверяются `python3 swiftmetal/Tools/check-architecture.py`;
правила проверяются `python3 swiftmetal/Tools/test_architecture.py` (5 проверок).
Интерфейсы владельцев перечислены в [PLAN: OWNERS](../../swiftmetal/PLAN.md#owners-одно-приложение-явные-обязанности).
Карты сверяются с точным обходом блоков во всех шести направлениях и режимах,
включая разрывы секций, omitted, шаги 1/2/4 и плоскости вне границ
([MapSurfaceRasterTests](../../swiftmetal/Tests/MapSurfaceRasterTests.swift)). Отдельно проверены
сохранение перекрытия миникарты и повторное открытие каждого готового вида
без чтений мира ([MapContinuityTests](../../swiftmetal/Tests/MapContinuityTests.swift)).
Реализация исследования 02.10 добавляет локальные зависимости preview/карт,
переиспользование слоя после 100 переключений, точные тайлы, маску известности,
очистку пустоты поверх parent и проверку клика по Caves/Slice
([MapReuseTests](../../swiftmetal/Tests/MapReuseTests.swift), [PreviewReuseTests](../../swiftmetal/Tests/PreviewReuseTests.swift)).
`DeferredWorkTests` блокирует writer/cleanup и проверяет, что карта и durable Save
всё равно завершаются; `BackupTests` дожидается отдельной уборки и проверяет retention.

Картография 03.10, Release/M4 Pro на копии A: Surface + XY + ZY, 24 последовательных
шага XYZ, 435 колонок заранее декодированы. Первая подготовка трёх видов 33,65 мс;
дальше median 15,99 / sample p95 20,37 / max 21,75 мс; новые reads/decode — 0/0.
Height + Contours — 0,71 мс; выбор готовых изображений при разных масштабах —
среднее 0,00108 мс на 1000 запросов. Последнее число — поиск в памяти, не время
загрузки/показа карты. Кэш держал 3 покрытия / 9 изображений / 2,11 MiB учтённых
данных. Это CPU/publication без drawable/present и холодного диска. Данные и
точная команда — `map_hierarchy_2026_10_03` в [map-reuse.json](../../swiftmetal/measurements/map-reuse.json).
Повторить только этот маршрут без окна:

```sh
TEST_RUNNER_STRUCTURA_MAP_LATENCY_WORLD=/tmp/copy-of-A xcodebuild -quiet -destination 'platform=macOS,arch=arm64' -project swiftmetal/Structura.xcodeproj -scheme Structura -configuration Release -derivedDataPath /tmp/structura-map-check CODE_SIGNING_ALLOWED=NO ENABLE_TESTABILITY=YES -only-testing:StructuraTests/MapCartographyPerformanceTests test
```

Парный Release-замер на M4 Pro: 20 сдвигов на один блок, 272² блока, шаг 2,
высота 384, синтетические каменные колонки в RAM. Медиана прямого raster 0,636 мс,
переиспользования тайлов 0,171 мс (3,7×); максимум 0,675/0,366 мс. Первый полный
набор тайлов — один замер 3,044 мс; он делает больше работы, чем одна прямая выборка.
Кэш в конце — 323 тайла / около 0,79 MiB учтённых данных, 6069 hits.
RGBA, depths и известность совпали во всех парах. Это CPU preparation, не presentation,
не OS-cold мир и не обещание полной карты за секунду. [Сырые отсчёты, условия и команда](../../swiftmetal/measurements/map-reuse.json).
В том же Release на малом fixture: первый готовый preview 3³ — 1,30 мс;
тёплая миникарта 0,579 мс, движущийся Slice — медиана 0,950 мс, без новых чтений.
Один durable Save изменённого блока — 57,43 мс. Это единичные сценарные измерения,
не p99 и не гарантия «несколько миллисекунд» для Save произвольного мира.
12 новых регрессий покрывают откат экспортного набора, отдельную alpha mask OBJ,
повреждённые overview bounds/columns, замену документа и обновление среза на месте,
переполнение RGBA-размеров и строгий разбор batch-координат. Пиксели тёплого overview
получают текущую ревизию документа. Подготовка морфологии теперь имеет тот же Cancel,
что другие пробные команды; поздний выбор Litematic-региона отбрасывается после нового Open.
Debug проверяется отдельно: падение `swift::StackAllocator::alloc` при открытии
воспроизвелось в `StreamingTests.testDocumentPublicationAndReorderedEditEvents`
на `TerrainCoordinator.update`. Замена фильтрации готового множества после
`await retain` на явное исключение устаревших уровней устранила воспроизведение;
оптимизации и проверки памяти не отключались. Причина на уровне компилятора
не доказана.
Полный AddressSanitizer выявил ещё переполнения сгенерированных async-контекстов
длинных XCTest-сценариев чтения выделения, entities, history, brush, map latency и Move/Undo.
Снимок выделения хранится в immutable Sendable-объекте; entities/brush/Move/Undo используют общее
чтение, большие локальные значения не переносятся между фазами, history разделён.
Release отдельно выявил `freed pointer was not the last allocation` в Move/Undo:
локальный BlockClipboard заменён общим immutable-снимком; проверки перекрытия,
результата и Undo сохранены. После замены — 20 повторений и полные прогоны.
Все проверки результата сохранены, `-Onone` и AddressSanitizer включены.
Новые сценарии MapPresentationTests также выявили переполнения async-контекстов
в Release+ASan. Данные перенесены в reference fixtures, синхронная подготовка
и проверки отделены от ожиданий. Четыре регрессии после этого проходят Release+ASan;
полные Debug/Release/Debug+ASan тоже проходят. Это изменение устройства тестов,
а не доказанный дефект WorldStore или обещание исправленного компилятора.
Точная причина в Swift 6.4 не установлена;
зелёный короткий набор не заменяет полный Debug/ASAN после изменения async lifetime.
06.10 новый Material layer сценарий выявил запись за границей сгенерированного
async-контекста теста при finish. Фазы перенесены в reference fixture, чтение
использует существующий immutable CapturedSelection, проверки значений синхронны.
Проверки маски, NBT, сущностей и Undo сохранены; финальные полные
Debug/Release/AddressSanitizer проходят. Это устранение воспроизведения,
а не доказанная причина на уровне компилятора.
При добавлении конкретной сущности к SelectionRequest полный Release воспроизвёл
падения чтения области, а ASan показал переполнение сгенерированных async-контекстов
Copy и NBT-редактирования. Данные цели перенесены в immutable Sendable-снимок;
Inspector хранит тот же SelectionRequest. Проверки результата и оптимизация сохранены.
Это устранение воспроизведения, причина на уровне компилятора не доказана.
`OpeningTests` открывает весь EditorSession, повторяет открытие и проверяет ошибку
следующего документа и Cancel. Мир для чтения можно указать без окна:

```sh
TEST_RUNNER_STRUCTURA_AUDIT_WORLD='/path/to/world' xcodebuild -quiet -destination 'platform=macOS,arch=arm64' -project swiftmetal/Structura.xcodeproj -scheme Structura -configuration Debug -derivedDataPath /tmp/structura-audit-asan CODE_SIGNING_ALLOWED=NO -enableAddressSanitizer YES test
```

Для этого теста — временный draft и отключённый дисковый кэш; пользовательский мир
читается, записи/Save нет. Материалы берутся из установленного Minecraft client.
В журнале полного открытия подтверждён источник `minecraft/saves/A`. Малый маршрут
TerrainCoordinator проверяет установку и повторное использование участков при R16.
Это открытие без окна, не проверка показанных кадров и живого полёта.
Чтение фона выделения не занимает операцию редактирования и отбрасывает результат
при изменении зависимых страниц, существ или границ. Правки вне этих зависимостей
не отменяют чтение. Подготовка Copy/Transform/NBT/материала/морфологии проходит через один
отменяемый маршрут; принятый Apply завершается как целая команда. Поздние ответы
карты/поиска/hover и старого Open не меняют новый документ. Continue сохраняет preview,
No-op/Undo показывают фактическую сохранённость. Неверные координаты регионов,
Litematic, legacy-проектов и данные draft проверяются до арифметики и рендера.
Длинные сеансы используют кольцо последних 20000 измерений; прежнее ограничение
оставляло первые отсчёты навсегда. FPS по-прежнему относится ко всему сеансу.
Добавлены 10 проверок recovery: конфликт блока, block NBT и существ, одинаковый
результат, последняя сохранённая ревизия, Undo после Save, изменение preview,
старый draft без базы и повреждённая история. Старые проверки обновлены: соседняя
внешняя правка сохраняется, отсутствие исходных данных не разрешает замену секции.
В предыдущем проходе на M4 Pro: offscreen pan карты с 4096 маркерами median 6,76/p95 7,23 мс
вместо прежних 464/469 мс; Save одного изменённого блока в fixture — 57,85 мс.
На A при заранее прочитанных 169 колонках WorldStore: первая детальная миникарта
136,7 мс, 12 соседних боковых срезов median 1,45/max 1,53 мс, новых чтений 0.
Это отдельные операции на тёплых данных, не замер input-to-present в живом полёте.
Офскрин-снимки InterfaceTests проверены на ширинах 680/1200. No-op Save,
игнорирование света, alpha травы в Metal, подготовка/кэш/масштаб карт покрыты
отдельными регрессиями. Независимые format checks из прежней приёмки сохраняются.
Release app и ZIP пересобраны после архитектурного прохода 02.10 через package.sh;
ad-hoc подпись, целостность ZIP и отсутствие тестовых bundles в пакете проверены.
16 пар Java форматов проходят три цикла возврата; 884736 блоков Apply/Undo/Redo
одной командой; cancellation во время I/O не принимает поздние страницы.
1620 состояний 18 исторических Bedrock схем независимо проверены Python decoder.
World/structure smoke выполнил revision6/Undo/Save as/reopen, без GPU validation
errors. Прежний нулевой presentedTime не засчитывается как visual gate.
Числа и условия того прогона — [editor-pass.json](../../swiftmetal/measurements/editor-pass.json).
Повторный живой маршрут после регрессий пользователь проверяет самостоятельно
в Xcode; в текущем проходе нет проверки реального ввода и presentation.
Computer Use отключён по просьбе пользователя. Исходный мир A не изменялся.
Это functional fixtures, не полный performance gate; раскрытые панели,
gestures/узкое окно и ручной маршрут не приняты.
[Прежний M2 профиль](../../swiftmetal/measurements/m2-throughput.json) не выдаётся за новый замер.

Спецификации: [Sponge3](https://github.com/SpongePowered/Schematic-Specification/blob/master/versions/schematic-3.md),
[Java LZ4](https://github.com/lz4/lz4-java/blob/master/src/java/net/jpountz/lz4/LZ4BlockInputStream.java),
[USDZ](https://openusd.org/release/spec_usdz.html).

Алгоритм поверхности 03.10 использует взвешенное усреднение по площади источника,
как [GDAL overviews](https://gdal.org/en/stable/programs/gdaladdo.html), и отдельные
тайлы/уровни для ограниченной выборки, как в [OGC COG](https://docs.ogc.org/is/21-026/21-026.html).
GDAL/GeoTIFF не добавлены в приложение. В текущем маршруте Surface каждый посещённый чанк хранится целиком; выборочного обзора мира при M нет.
В 3D-preview блока отсекается обратная непрозрачная грань: две совпадающие стороны
cross-модели травы больше не перезаписывают друг друга. Односторонние модели объектов
и прозрачная вода сохраняют двусторонний показ.

Текущий проход по жалобам 03–04.10: Debug, Release и AddressSanitizer — по 428
XCTest passed, без failures/skips/runtime warnings. Архитектурные границы: 276 Swift-файлов, 5 тестов проверяющего
инструмента. Полный список жалоб и выполненные механизмы — PLAN.

Слева одна прокручиваемая форма без Overview/Tools/Cursor вкладок: имя, одиночный
XYZ либо Center/From/To, preview, Copy/Move/Duplicate/Stamp, bounds, geometry,
inventory, справка, hover и Blocks/Objects/History/Files. Overlay hover не накрывает
поля. Полная строка disclosure нажимается. Подпись выбранной сущности — имя с тенью.
Quit и красный крестик не ждут settlement; только Save and quit сохраняет.

Map Surface хранит посещённые состояния/биом, цвета и высоты; ближний zoom имеет
текстуры без нового чтения мира. Вместо повторной перекомпозиции по каждой группе
тайлов выполняется один расчёт готового окна. Локальные виды работают с R32,
сжатый объём 64 MiB сохраняет источники после decoded eviction. XY/ZY: +/−/scroll,
default span 192, пределы 16–1024; M открывает ту же плоскость. Готовые изображения
публикуются вместе с геометрией, nearest без смешанных грубых участков. Старые
Surface-записи без состояний используют цвета до повторного посещения.

World → Find nearby object: подсказки по имени/ID, поиск блоков/существ/dropped items,
ближайшие первыми, двойной клик → Go to. World → Players отображает стандартную
модель игрока перед камерой. Контейнер: Open inventory, сетка слотов и комбинированный
поиск предмета с иконками; компоненты и raw NBT сохраняются. Resources → Minecraft
reference содержит 1626 ресурсов клиента, собственные специальные/семейные краткие
пояснения, категории, состояния и ссылку Wiki. Полная Wiki не зеркалируется.
В справку не импортируются непроверенные игровые числа, история правок статьи и
сведения другой версии/редакции. Факты выбранного экземпляра берутся из NBT.

Import / Geometry → Remove ground дают виртуальную структуру с preview/transform/
copy/place/export. Мир не меняется до Apply. Boundary flood защищает building details,
связанные брёвна, замкнутые комнаты/подвал и стенку 1–4 блока. Natural stone alone
не распознаётся вслепую; результат эвристический и требует осмотра. Frame уже существует.
Щель у лавы исправлена: жидкость не скрывает целую соседнюю стенку. Terrain recipe 19.

Тёплый headless Release на временной копии A, 519 предварительно декодированных
колонок: 24 последовательных перемещения XYZ, Surface+XY+ZY; median 41,70/max
103,25 мс, первый результат 194,72 мс. Отдельные 12 плоскостей среза: median
2,64/max 3,76 мс; до пропуска пустых пикселей и прямого показа одного слоя —
5,96/6,73 мс. Новые source reads, обычные и retained-volume decodes — 0.
Это подготовка/публикация CPU, не FPS и не input-to-present. Условия и сырые числа —
[map-reuse.json](../../swiftmetal/measurements/map-reuse.json), followthrough_2026_10_04. Старый сеанс:
53,38 FPS за всё время, interval p95 158,33 мс, 110187 source reads. Новые живые FPS
без разрешения запуска окна не измерены. Offscreen-снимки проверяют раскладку и
иконки; реальная мышь, фокус и длительный полёт требуют ручной приёмки.
Пакет app/ZIP пересобран и проверен: локальная ad-hoc подпись, архив цел, без XCTest
и ASan runtime. Окно приложения не запускалось.

## Проверки до поиска вложенных предметов и CPU-кэша 05.10

Текущий проход частичных GPU-обновлений 05.10: полные Debug/Release/AddressSanitizer —
по 513 passed, без failures/skips/runtime warnings. Итоги —
`/tmp/structura-tiles-{debug,release,asan}/Logs/Test/`, прогоны `09-45-15`,
`09-45-21`, `09-45-25` соответственно (+0300). Проверены сохранение соседнего
покрытия, удаление, перестановка палитры, рост/переполнение атласа, неполные края,
140 GPU-обновлений подряд, смена размера, отказ устаревшему плану и доставка
маркеров/picking вместе с принятым кадром. Архитектура — 315 Swift-файлов,
самопроверка — 5 passed. Release app/ZIP пересобраны без запуска окна;
локальная ad-hoc подпись и целостность ZIP проверены, XCTest/ASan runtime отсутствует.

Предыдущий проход карт и редактора 05.10: полные Debug/Release/AddressSanitizer —
по 503 passed, без failures/skips/runtime warnings. Итоги —
`/tmp/structura-maps-{debug,release,asan}/Logs/Test/`, прогоны `02-01-28`,
`02-02-32`, `02-08-35` соответственно (+0300). Проверены упакованный объём карт,
точные текстуры шести направлений, числовой terrain brush, очистка foliage,
добавление сущностей/предметов, отмена, Undo и Save/reopen мастерской. Offscreen
снимки новых форм и основного интерфейса — `/tmp/structura-interface-current/`.
Архитектурные границы — 313 Swift-файлов, самопроверка — 5 passed.
Release app/ZIP пересобраны 05.10 в 02:10 без запуска окна; локальная ad-hoc подпись
и целостность ZIP проверены. Пакет — `build/package/Structura.app` и
`build/package/Structura-macOS-arm64.zip`, без XCTest/ASan runtime.

Базовая проверка до нового интерфейса 04.10: Debug/Release/AddressSanitizer — по 464 теста, без
failures/skips/runtime warnings. Архитектурные границы — 284 Swift-файла, 5 проверок.
Прямой Stamp проверен через клик, Spacing, очередь быстрых кликов, стабильную
поверхность протягивания, Undo и отмену позднего чтения. Старые atlas/cache тесты
заменены проверками действующего локального R32; атомарность выбора и общие
ограничения команд имеют отдельные регрессии. App/ZIP пересобраны без запуска окна,
локальная подпись и целостность ZIP проверены; XCTest/ASan runtime в пакет не входят.
FillPreview заменён явными вариантами EditProposal; PlacementPlan хранит параметры
Paste/Move/Repeat, PlacementSession — ввод, режимы и отмену через LatestTask.
Правка с clipboard остаётся в своей области даже при Keep placing и произвольном
названии операции. Рост использует предел документа; восстановление пустого чанка
проверено через Apply, перенос сохранённого файла и один Undo.
Полные результаты: `/tmp/structura-simplify-{debug,release,asan}/Logs/Test/`,
прогоны `20-15-58`, `20-15-55`, `20-15-59` соответственно, 04.10.2026 (+0300).
Ранее выполненный выборочный ThreadSanitizer: Opening, Execution, Local maps, Save responsiveness
и Cached terrain maps — 19 passed, без сообщений о гонках; это не полный TSan gate.
Offscreen проверены оригинальные текстуры, mip-усреднение полосатого рисунка,
равный масштаб осей, локальный zoom без I/O, согласованные маркеры и Save без
ожидания сцены. Region переиспользует секторы, NaN переживает draft/Save/reopen,
SNBT соответствует quoting Brigadier. Python backups v2/v3 читаются приложением;
общие страницы проверяются по хешам до установки, созданные файлы удаляются при
восстановлении. Повреждённая страница не меняет мир.
Действующие контракты — [ARCHITECTURE](../../swiftmetal/ARCHITECTURE.md).
Окно приложения не запускалось; живые FPS и input-to-present отдельно не приняты.


## Проверки до ускорения текстур карт 05.10

Предыдущая сверка 05.10: полные Debug/Release/AddressSanitizer — по 534 passed, без
failures/skips/runtime warnings. Итоги — `/tmp/structura-remaining-{debug,release,asan}/Logs/Test/`,
последние прогоны `10-59-01` / `10-59-05` / `11-00-36` (+0300). Проверены вложенные стеки и пассажиры, точные пути и NBT-типы,
Keep/Remove и диапазоны Y с защищёнными данными, разбор отчёта, постоянные интервалы
плотности, точность Surface/боковых участков на обрезанных краях и обратных осях,
ограничения кэша и сохранение зарезервированного продукта при вытеснении. Отдельная
офскрин-регрессия проверяет смену Count 7 → 64 в уже открытой форме. Архитектура —
323 Swift-файла; самопроверка — 5 passed. Итоговый app/ZIP собран и проверен
без запуска окна; ad-hoc подпись и целостность ZIP корректны, XCTest/ASan runtime
в пакет не входят.

## Проверки до выделения общих значений 05.10

Текущая сверка 05.10: полные Debug/Release/AddressSanitizer — по 541 passed, без
failures/skips/runtime warnings. Итоги — `/tmp/structura-remaining-{debug,release,asan}/Logs/Test/`,
прогоны `12-31-42` / `12-31-39` / `12-31-41` (+0300). Новые проверки сравнивают
все шесть направлений моделей, биомы и покрытые жидкости с независимым raster,
прозрачные слои и их порядок, смену материалов, переполнение кэша и таблицы
идентичностей. После её очистки прежний ID не переиспользуется. Проверены общий
лимит памяти порции Store, точный учёт после замены и прежние cancel/refresh/смена
центра; отдельный сценарий разделяет восстановление, raster и текстуры карты.
Остальные регрессии вложенных предметов, грунта, диагностики, карт и сохранения
входят в полный набор. Архитектура — 324 Swift-файла; самопроверка — 5 passed.
App/ZIP собран без окна, локальная ad-hoc подпись и целостность ZIP проверены,
XCTest/ASan runtime в пакет не входят.

## Проверки до отделения вычислений правок 05.10

Текущая сверка 05.10: полные Debug/Release/AddressSanitizer — по 541 passed, без
failures/skips/runtime warnings. Итоги — `/tmp/structura-remaining-{debug,release,asan}/Logs/Test/`,
прогоны `13-05-25` / `13-05-34` / `13-05-30` (+0300). После выделения общих значений
проверены прежние сценарии выбора, моделей и шести проекций, вложенного NBT и предметов,
правок, Cancel/Undo, открытия, Save и восстановления. Алгоритмы и форматы сохраняют
прежние контракты. Model (9 файлов) отдельно проходит Swift 6 typecheck без остальных
частей приложения. Архитектура — 329 Swift-файлов, 21 самопроверка; матрица и сокращаемые
исключения запрещают новые обратные ссылки, расширения чужих типов, ObservableObject
и увеличение числа WorkPool в файле. `--graph` показывает одну оставшуюся циклическую
группу ядра и 127 известных обратных ссылок. Это не полный разрез ядра; действующая
карта — PLAN, ARCHITECTURE остаётся предложением. Машинная сводка —
[architecture.json](../../swiftmetal/measurements/architecture.json).
App/ZIP собран без окна, локальная ad-hoc подпись и целостность ZIP проверены,
XCTest/ASan runtime в пакет не входят.

## Завершённые проверки взаимодействия и пользовательского пути 08–09.10

Снимок 9d70662 от 08.10 после исправлений взаимодействия и аудита кода: полные Debug, Release и
Debug+ASan — по 748 passed, 26 skipped, 0 failures. Две прежние QoS-диагностики
WorkPool/WorkSchedulerTests сохранены в каждом наборе; ошибки ASan отсутствуют.

Итоговые xcresult: Debug — `/tmp/structura-interaction-debug/Logs/Test/Test-Structura-2026.10.08_01-02-21-+0300.xcresult`,
Release — `/tmp/structura-interaction-release/Logs/Test/Test-Structura-2026.10.08_01-10-06-+0300.xcresult`,
ASan — `/tmp/structura-interaction-asan/Logs/Test/Test-Structura-2026.10.08_01-14-22-+0300.xcresult`.
App и оба ZIP пересобраны; строгая проверка подписи, CRC архивов и совпадение
UUID бинарника/dSYM пройдены: `182B06F2-C065-3B0D-BCBF-B78F1D02F22A`, arm64.
XCTest и sanitizer runtimes в поставку не входят.

Продолжение M4/M5 08.10: полные Debug и Release — по 748 passed / 27 skipped /
0 failures, две прежние QoS-диагностики. Новый opt-in shared-volume тест отдельно
прошёл вместе с остальными ENOSPC-сценариями на HFS+/APFS в обоих режимах: 16 passed.
ASan выше относится к снимку жестов 9d70662; для этого изменения синхронной файловой
диагностики не повторялся. Новые xcresult — `/tmp/structura-save-package-debug-20261008.xcresult`
и `/tmp/structura-save-package-release-20261008.xcresult`. Упаковка и 11 проверок
вынесенного ZIP сохранены в `save_package_acceptance_2026_10_08` существующего
[замера](../../swiftmetal/measurements/observability-2026-10-07.json); компактные сырые журналы и summaries —
[архив](../../swiftmetal/measurements/save-package-acceptance-2026-10-08-raw.zip). App/ZIP/dSYM пересобраны;
UUID бинарника и символов `7E876D27-4C2A-362F-9AD8-4A2440F5A5F1`, arm64 совпадает,
строгая ad-hoc подпись и CRC обоих ZIP пройдены.

Продолжение M4 с высотами datapacks и ограниченным чтением playerdata 08.10:
полные Debug/Release — по 759 passed / 27 skipped / 0 failures; целевой Debug+ASan
(WorldHeight/PlayerStorage/PlayerLifetime/MigrationCompletion/Opening) — 38 passed,
без ошибок памяти. Две прежние QoS-диагностики остаются в полных наборах.
Десять WorldHeightTests покрывают порядок Enabled, vanilla override, папку/ZIP,
ошибочные/отключённые определения, границы и отказ overlays/filters. Высокая колонка
с 48 секциями и блоком Y=500 проходит Save/reopen/Undo/Redo; level.dat и пакет не меняются.
Oversized local/standalone профили по 64 MiB проверяют ранний отказ 8 MiB и доступность
исправного игрока. Настоящий A прошёл два Release OpeningTests без окна/Save и с отдельным
draft; хеши level.dat и manifest пакета не изменились. Это чтение/terrain upload,
не реальный present или проверка в Minecraft. Итоги и сырые результаты —
`world_format_acceptance_2026_10_08` в существующем
[замере](../../swiftmetal/measurements/observability-2026-10-07.json).

Сырые логи/summaries и собственные batch-fixtures —
[архив](../../swiftmetal/measurements/world-formats-acceptance-2026-10-08-raw.zip).
App/ZIP/dSYM пересобраны; UUID `1D6EAF2B-615A-3904-BDF4-91EA424FD0D1`, arm64,
совпадает у бинарника и символов. Обновлённый вынесенный ZIP повторно прошёл
11 batch-проверок, строгую ad-hoc подпись и CRC обоих архивов.

Продолжение M4 с новой раскладкой хранения 08.10: итоговые Debug/Release —
по 775 passed / 27 skipped / 0 failures; целевой Debug+ASan — 41 passed,
без ошибок памяти. 16 ModernWorldTests проверяют корень/измерения, внешнюю высоту,
точный UUID, новую spawn, ошибки файлов, readonly-версии, batch и копию мира.
EditorSession открывает мир с повреждённым локальным профилем у spawn, показывает
Issue и оставляет здоровых игроков доступными. Полные наборы сохраняют две прежние
QoS-диагностики. Два read-only OpeningTests окончательного Release на A пройдены;
хеши выбранных level.dat/pack.mcmeta не изменились, полный мир не хешировался.
Пакет вне проекта прошёл 15 проверок; arm64 UUID app/dSYM
`45E5709B-B099-330E-B914-013414116854` совпадает, подпись и CRC ZIP пройдены.
Точные codec/ключи и высоты сверены с SHA-1-проверенным официальным JAR 26.1;
fixtures остаются синтетическими. Запись 26.1+, игровой upgrade/reopen и внешние
gates не закрыты. Итоги — `modern_storage_acceptance_2026_10_08` существующего
[замера](../../swiftmetal/measurements/observability-2026-10-07.json); сырые summaries/журналы и
собственные batch-fixtures — [архив](../../swiftmetal/measurements/modern-storage-acceptance-2026-10-08-raw.zip).

Продолжение M3 с фокусом и выходом 08.10: полные Debug/Release —
по 786 passed / 29 skipped / 0 failures; полный Debug+ASan — тот же результат,
без ошибок памяти.
Шесть InteractionLifetimeTests и пять PlayerTransformLifetimeTests проверяют
передачу Esc текстовому полю, остановку очередей transform/gizmo при потере фокуса,
работу нового Apply из панели, отмену поздних Apply/Save player после Cancel/reopen,
Duplicate после Quit → Continue и сохранение GPU-preview/Undo после отказа Save and quit.
Offscreen Metal сравнивает пиксели до/после отказа; Cancel меняет картинку.
Tools не возвращает ввод сцены, retired editor не запускает подготовку preview.
Скаут участвовал только в чтении и повторном аудите, без правок и запуска тестов.
Пропущены 23 сценария отдельных performance-драйверов, 4 disk-full и 2 кейса
save-crash; новые 11 тестов проходят. Две прежние QoS-диагностики сохраняются.
Полные наборы включают предшествующие изменения WorldIO и синхронизации Save;
живой Fields/фокус/нативные листы и input-to-present остаются открытыми.
Пакет заново собран: 14 batch-проверок вынесенного ZIP, строгая ad-hoc подпись,
CRC обоих ZIP и UUID app/dSYM `DEC0CB90-CFA7-3184-920D-BFA49823D0CC` пройдены.
Итоги, команды и fingerprint 565 Swift/Metal-исходников —
`interaction_lifetime_acceptance_2026_10_08` существующего
[замера](../../swiftmetal/measurements/observability-2026-10-07.json); сырые summaries/журналы и
собственные batch-fixtures — [архив](../../swiftmetal/measurements/interaction-lifetime-acceptance-2026-10-08-raw.zip).

Продолжение M3 с поздним выбором и смешанными жестами 08.10: полные Debug/Release —
по 796 passed / 29 skipped / 0 failures; связанные Debug-проверки — 43 passed.
Девять PointerLifetimeTests и один новый MapSessionTests проверяют поздний выбор
через обычный/player-aware луч после focus loss, Look/Tab/Tools, Clear во время
захвата drag, совместные Move/Rotate в обоих порядках, один Undo с сохранением NBT
и независимость новой цели. Смена вида карты отклоняет ответ прежнего выбора точки.
До исправления семь из восьми исходных сценариев падали; дополнительный порядок
Move/Rotate и новая цель доводят новую матрицу до десяти сценариев.
Полный Debug+ASan — 796 passed / 29 skipped / 0 failures, ошибок памяти нет.
Две прежние QoS-диагностики сохраняются;
штатные 29 skips относятся к отдельным performance/disk-full/save-crash драйверам.
Пакет заново собран и прошёл 15 проверок после распаковки вне проекта,
строгую ad-hoc подпись и CRC обоих ZIP. UUID app/dSYM совпадает:
`9B0F08F5-CEE7-3CBC-A6B4-7A88141C1F11`. Живая мышь/тачпад, native sheets и
input-to-present остаются открытыми; эти проверки не измеряют производительность.
Контрольная сумма исходников и точные результаты —
`pointer_lifetime_acceptance_2026_10_08` существующего
[замера](../../swiftmetal/measurements/observability-2026-10-07.json); сырые summaries/журналы и
batch-fixtures — [архив](../../swiftmetal/measurements/pointer-lifetime-acceptance-2026-10-08-raw.zip).

08.10 завершение жеста теперь включает луч самого mouseUp в прежнюю очередь
кисти и block/entity drag: нет потерянного конца мазка, дробная позиция и typed NBT
принимаются одним Undo. Подтверждение Paste читает отдельный target клика,
отменяет прежнее tracking и отклоняет дальнейшее движение до завершения.
Промах, нечитаемая колонка и невалидное назначение сохраняют preview и допускают
новый клик; Cancel отвергает поздний ответ. Общая доступность истории разрешает
Undo/Redo между принятыми Duplicate-копиями и блокирует активный мазок/preview
также в HistoryPanel. 11 новых GestureCompletionTests используют NSEvent без окна,
управляемые задержки и независимую проверку клеток, NBT и истории.
Полные Debug/Release/Debug+ASan — по 807 passed / 29 skipped / 0 failures;
ошибок памяти нет. Две прежние QoS-диагностики сохраняются. Наборы корректности
частично выполнялись одновременно, их времена не служат замером скорости.
Пакет прошёл 15 проверок вне проекта, строгую ad-hoc подпись и CRC обоих ZIP;
UUID app/dSYM — `493FBB46-EE50-3644-B887-E2D1937B9518`.
Итоги, fingerprint исходников и ограничения — `gesture_completion_acceptance_2026_10_08`
существующего [замера](../../swiftmetal/measurements/observability-2026-10-07.json);
сырые сводки, журналы и batch-fixtures —
[архив](../../swiftmetal/measurements/gesture-completion-acceptance-2026-10-08-raw.zip).
Живые мышь/тачпад, native focus и input-to-present этим не закрываются.

09.10 аудит данных и переработка поворота добавили 43 регрессии: плоскость/касательная
жеста, переход через 360°, последний mouseUp и смена цели до кадра, точная сетка/pivot,
один Undo, сохранность NBT/UUID/полей записей, черновики игроков и фоновые операции.
Полные Debug/Release/Debug+ASan — по 850 passed / 29 skipped / 0 failures;
ошибок памяти нет, две прежние QoS-диагностики сохранены. Проверены offscreen-снимки
idle/hover/active/block gizmo; живой ввод и input-to-present остаются открытыми.
Пакет вне проекта прошёл 15 проверок с GLB и ресурсами Minecraft, строгую ad-hoc
подпись и CRC обоих ZIP; UUID app/dSYM — `A8B16CA2-C578-39FE-8F52-E2121CD6349A`.
Контрольная сумма 588 Swift/Metal исходников и тестов, сводки и ограничения —
`bugfix_rotation_acceptance_2026_10_09` существующего
[замера](../../swiftmetal/measurements/observability-2026-10-07.json); сырые результаты и изображения —
[архив](../../swiftmetal/measurements/bugfix-rotation-acceptance-2026-10-09-raw.zip).
Наборы корректности выполнялись частично одновременно; их времена не являются замером скорости.

09.10 исправлены восемь разрывов сценария данных. NBT-черновики переживают смену
цели; Save и close учитывают непринятый текст. Undo следует порядку блоков и
принятых переносов игроков. Обычный Reload сохраняет черновики всех профилей,
явное отбрасывание требует подтверждения и защищает более новую правку.
Inventory выбирает существующий Items/Inventory и владельца. Save player обновляет
показанного игрока. Paint начинает пустую структуру на выбранной плоскости.
Fields выбранной сущности показывает мировые координаты, разрешает перенос между
колонками и перечитывает принятые данные после Apply/Undo; координаты группы
явно относительные. Save copy сохраняет копию, следующий Save остаётся у исходника.
12 UserScenarioRepairTests и один offscreen InterfaceTests проверяют эти переходы,
включая Preview → Apply при открытом offscreen Fields и повторное отображение X=20.25.
Полные Debug/Release/Debug+ASan — по 863 passed / 29 skipped / 0 failures;
ошибок памяти нет, две прежние QoS-диагностики сохранены. Связный ASan-набор —
35 passed / 0 failures. Границы 418 Swift-исходников и 23 self-tests проходят.
Пакет прошёл 15 проверок, строгую ad-hoc подпись и CRC обоих ZIP;
UUID app/dSYM — `617DFBEE-E390-3417-98A7-894C4DF5443F`.
Контрольная сумма 597 Swift/Metal исходников и тестов, итоговые сводки и ограничения —
`user_scenario_acceptance_2026_10_09` существующего
[замера](../../swiftmetal/measurements/observability-2026-10-07.json); журналы, сводки и три снимка панелей —
[архив](../../swiftmetal/measurements/user-scenario-acceptance-2026-10-09-raw.zip).
Панели проверены вне окна; живые мышь/тачпад и native focus остаются открытыми.
Наборы выполнялись частично одновременно; их времена не являются замером скорости.

09.10 добавлены Individual (I) и вход в Structure (U): каталог без выделения,
источник World/Structure/Catalog, сохранённые шаблоны и Edit a copy, cursor placement
с Apply/Cancel/Undo и пустая мастерская без предварительного файлового диалога.
NBT data объединяет Editor/Raw NBT; Inventory и присутствующие контекстные разделы
показывают исходные пути. Block states находятся рядом с моделью отдельно.
11 IndividualWorkflowTests, четыре NBTSectionTests и один offscreen InterfaceTests
проверяют эти сценарии, сохранность типов/компонентов/UUID, DataVersion, player Save,
отмену поздних ответов и размер 1040×480. Полные Debug/Release/Debug+ASan —
по 879 passed / 29 skipped / 0 failures; ошибок памяти нет, две прежние
QoS-диагностики сохранены. После последних правок каталога и привязки редактора
к playerID связный набор окончательных исходников прошёл по 16 тестов в Debug,
Release и Debug+ASan. Границы 429 Swift-исходников и 23 self-tests проходят.
Пакет прошёл 14 проверок, строгую ad-hoc подпись и CRC обоих ZIP;
UUID app/dSYM — `25714BA4-01D7-3019-97BB-D603FB3A27FE`.
Контрольная сумма 610 Swift/Metal исходников и тестов, итоговые сводки и ограничения —
`individual_structure_acceptance_2026_10_09` существующего
[замера](../../swiftmetal/measurements/observability-2026-10-07.json); журналы, сводки и три снимка —
[архив](../../swiftmetal/measurements/individual-structure-acceptance-2026-10-09-raw.zip).
Добавление/удаление полей остаётся в Raw NBT; контекстные разделы используют общий
typed editor, Inventory — сетку слотов. Новые точные модели Display/Mannequin не
добавлены; каталог следует установленным assets. Панели проверены вне окна,
живые мышь/тачпад и native focus остаются открытыми. Наборы выполнялись частично
одновременно; их времена не являются замером скорости.

09.10 улучшено качество Individual: ошибка нового выбора сохраняет прежний объект
и источник; следующий выбор отменяет подготовку предыдущего, Clear очищает поиск.
Preview needs updating обозначает устаревшую модель, поздний результат не заменяет
новый текст и не размещает старую копию. Игрок получает Update preview без записи;
Save player обновляет модель, сохраняя NBT-раздел. Legacy-экипировка подписана в
Inventory, современная открывается по пути equipment; модель читает выбранную
основную руку. Необычные сохранённые слоты остаются доступны, legacy Name/Lore/color
разделены по назначению. Добавлены восемь сценариев, включая задержанный worker.
Полные Debug/Release/Debug+ASan, охватывающие все изменения асинхронной доставки, —
по 886 passed / 29 skipped / 0 failures; ошибок памяти нет. После последних
синхронных правок категории каталога и современной экипировки окончательный снимок
прошёл по 28 focused tests в трёх конфигурациях. Две прежние QoS-диагностики
сохранены в полных сводках, в focused-наборах их нет. Границы 429 Swift-исходников
и 23 self-tests проходят. Пакет прошёл 14 проверок, строгую ad-hoc подпись и CRC
обоих ZIP; UUID app/dSYM — `82BAD803-0CBA-351B-8AFD-0ACDE2E02E9D`.
Два снимка исходников и последовательность проверок —
`individual_quality_acceptance_2026_10_09` существующего
[замера](../../swiftmetal/measurements/observability-2026-10-07.json); журналы, сводки и семь offscreen-снимков —
[архив](../../swiftmetal/measurements/individual-quality-acceptance-2026-10-09-raw.zip).
Живые мышь/тачпад и native focus остаются открытыми. Современная Equipment использует
общий typed editor, Inventory — сетку; добавление/удаление полей доступно в Raw NBT.
Наборы выполнялись частично одновременно; их времена не являются замером скорости.

09.10 убраны разрывы повторного редактирования. Set slot завершает запись
нажатого слота после выбора следующего; новый ID/Count остаётся в форме при
обновлении сетки. Конфликт с новым Raw NBT сообщает, как повторить правку.
Возврат Count к прежнему числу во время записи также сохраняется как новый ввод.
Edit a copy сверяет исходный NBT после чтения и сохраняет более новую правку.
Из мастерской Individual размещается прямо в мир, из мира — в мастерскую;
доступность относится к выбранному документу, каждый имеет отдельный Undo.
New structure доступен рядом с размещением, без предварительного файлового диалога.
InventorySlotSession выделяет ввод и запись из сетки. Item count шаблона также
защищён от позднего чтения во время ввода и удержания фокуса. Двенадцать новых
сценариев — шесть InventorySlotSessionTests, три IndividualCountInputTests,
два IndividualWorkflowTests и один InterfaceTests.
Окончательная раскладка проверяется вне окна в 1040×480; интерактивная приёмка
и остальные внешние gates остаются в PLAN.

Полные Debug/Release/Debug+ASan после асинхронных правок — по 896 passed /
29 skipped / 0 failures. После последних синхронных правок формы все 28 целевых
сценариев повторены в трёх конфигурациях без ошибок и runtime warnings.
Две прежние QoS warnings сохранены в каждом полном наборе. Границы 430 Swift-файлов,
23 проверки правил и независимый typecheck Model/Formats/Document (24/58/199)
проходят. Финальный пакет прошёл 15 проверок, строгую ad-hoc подпись и CRC обоих ZIP;
UUID app/dSYM — `09F70E7A-936F-32A8-909B-23559C6D46FE`.
Два снимка исходников и последовательность проверки —
`individual_usability_acceptance_2026_10_09` в
[существующем замере](../../swiftmetal/measurements/observability-2026-10-07.json);
сводки, журналы и offscreen-снимки —
[архив приёмки](../../swiftmetal/measurements/individual-usability-acceptance-2026-10-09-raw.zip).
Времена параллельных correctness-наборов не являются замером скорости.

09.10 добавлен Edit item copy у занятого слота полного Inventory. Предмет открывается
в Individual со своим Count/count, зачарованиями, components и неизвестными полями;
Slot остаётся в исходном инвентаре. Typed empty lists восстанавливаются из бинарного
baseline по номеру слота, включая переставленный Raw NBT. Источник содержит
документ/профиль, координаты владельца либо начало группы и точный NBT path.
Edit item copy проверяет текущий ID/Count перед копией; более свежий NBT, ввод
и Cancel останавливают поздний переход. Два полных сценария проверяют сундук → копия → размещение → Undo и
EnderItems → копия без записи профиля. Всего добавлены 11 сценариев и offscreen-проверка
кнопки в панели 476×386. Полные Debug/Release/Debug+ASan после асинхронных изменений —
по 910 passed / 29 skipped / 0 failures, две прежние QoS warnings остаются.
Последняя синхронная подпись координат проверена 36 целевыми сценариями в каждой
конфигурации без ошибок и warnings; полный набор относится к предыдущему снимку.
Границы 432 Swift-файлов, 23 self-tests и typecheck Model/Formats/Document проходят.
Финальный ZIP прошёл 15 проверок, строгую ad-hoc подпись, совпадение app/dSYM и CRC.
Два снимка и сводки — `inventory_item_copy_acceptance_2026_10_09` в
[существующем замере](../../swiftmetal/measurements/observability-2026-10-07.json); исходные доказательства —
[архив](../../swiftmetal/measurements/inventory-item-copy-acceptance-2026-10-09-raw.zip).
Живая приёмка и внешние gates остаются в PLAN; времена этих проверок не являются
замером скорости.

09.10 первый блок упрощения пользовательского пути: Enter в Count и смена слота
принимают ID/Count в NBT draft; неверное число сохраняет форму. Individual хранит
Item count в шаблоне, Place учитывает его без обязательного Set count и отклоняет
поздний результат после нового ввода. Первый Save новой пустой Structure выбирает
рабочий файл и сохраняет identity документа, Undo/Redo и историю после reopen;
отмена, чужая история и отказ записи оставляют исходник доступным. Save с pending
NBT открывает список всех целей; Review возвращает исходный текст, Discard проверяет
снимок. Select/Paint/Erase в панели и меню одинаково возвращают сцену и Cursor.
Добавлены 14 сценариев: 9 UserJourneyTests, 4 InventorySlotSessionTests и 1 InterfaceTests.
Review NBT drafts и ActionBar с Drafts помещаются в 560×320 и 304×68; живой фокус
и нативные листы остаются отдельной приёмкой.
Полные Debug/Release/Debug+ASan после асинхронных изменений — по
924 passed / 29 skipped / 0 failures, две прежние QoS warnings остаются;
ошибок AddressSanitizer нет. Последний синхронный возврат Review из virtual inspection
проверен 10 целевыми сценариями в каждой конфигурации без ошибок и warnings;
полный набор относится к предыдущему снимку. Границы 435 Swift-файлов,
23 self-tests и typecheck Model/Formats/Document проходят. Финальный пакет прошёл
15 проверок, строгую ad-hoc подпись, совпадение app/dSYM и CRC обоих ZIP.
Сводки — `user_journey_acceptance_2026_10_09` в
[существующем замере](../../swiftmetal/measurements/observability-2026-10-07.json); снимки исходников,
журналы и пять offscreen-снимков —
[архив](../../swiftmetal/measurements/user-journey-acceptance-2026-10-09-raw.zip).
Времена этих correctness-проверок не являются замером скорости; живые и внешние
gates остаются в PLAN. Последующее доведение Apply immediately, Inventory,
ограничений записи и отказов Open описано в EXPERIENCE и блоке M3 текущего PLAN.

Серии из 50 движений игрока и 100 движений блока проверяют отсутствие команд
до release: профиль остаётся на диске прежним до Save player, перенос блока
создаёт один Undo. Сущности и предметы не рисуют рамку клеток. Offscreen Metal
сравнивает открывшиеся соседние грани preview с принятым и перестроенным миром.
Поворот Paste сохраняет clipboard, клик фиксирует собственную точку, выбор и
координаты следуют принятому блоку. История читает смешанные gzip/JSON записи
и сохраняет baselines, чьё прежнее текстовое представление превышало 32 MiB.
Полный набор также включает семь регрессий чтения профилей/черновиков, смены
документа, принятого Save player и отказа GPU-буфера.

Один тёплый Release-образец подготовленной Isometric-карты: 20 выборов за
1,998 ms суммарно. Это проверка готового CPU-маршрута без живого показа,
не A/B-замер или input-to-present. Условия и итоговая сверка сохранены в
`interaction_fixes_2026_10_08` существующего
[замера](../../swiftmetal/measurements/observability-2026-10-07.json).

Пять WorkspaceNavigationTests проверяют одинаковые действия World/Objects,
доступность меню при смене состояния, отказ старых пунктов после reopen и смены
документа мастерской, переходы Scene/Map/Tools/Data с сохранением выбора,
NBT-черновика и preview, Apply/Undo и отмену позднего открытия игрока.
Обычный набор также проверяет точный picking, drag Cancel/Apply/immediate,
все шесть проекций, открытие/отмену/retirement, Save/recovery и offscreen Metal.
Живые жесты, фокус нативных листов и input-to-present остаются в приёмке M3.

Границы 410 Swift-файлов: 0 обратных ссылок и 0 циклов. Model/Formats/Document
проходят независимый Swift 6 typecheck (24/58/197 файлов с поддержкой),
23 самопроверки правил проходят. Контракты и бюджеты —
[ARCHITECTURE](../../swiftmetal/ARCHITECTURE.md), владельцы и остаток — [PLAN](../../swiftmetal/PLAN.md).
Предыдущие async lifetime сбои, сохранённые проверки и принятые обходы —
[архив проверок](2026-10-04-verification-history.md).
Старые числа тестов не задают текущую готовность.

07.10 проверка до последующего доведения async-сценариев:

Дополнительный полный Release+ASan на 07.10 завершился отказом: 676 passed, 20 crashes,
15 skipped. Первый crash воспроизводится в чистой сборке и временной копии с
сохранёнными исходниками до этой доработки: WRITE 8 сразу за 2096-байтовым
сгенерированным async-контекстом существующего ClipboardVersionTests.
Точная причина compiler/runtime не установлена; этот gate не объявляется пройденным.
Итоги, ограничения и обе трассы — [замер](../../swiftmetal/measurements/observability-2026-10-07.json),
воспроизводимые сырые JSON — [архив](../../swiftmetal/measurements/observability-2026-10-07-raw.zip).

Проверки этого блока: полный Debug и Release — по 714 passed, 26 skipped,
0 failures; связанные Debug+ASan — 21 passed. Две прежние QoS-диагностики
исполнителя/тестовых semaphore fixtures сохранены в итогах каждого полного набора.
После усиления входа двумя противоположными метками повторены все четыре новых
Debug-сценария, проекции под ASan и 40 Release-процессов замера: без failures/skips.
Границы 384 Swift, независимый typecheck Model/Formats/Document, 23 проверки правил
и 10 проверок сравнения проходят. На том снимке прежний Release+ASan и внешние gates оставались открытыми.

## 10.10 — проверка границ перед упрощением Inventory

10.10 после дополнительной проверки границ полные Debug, Release и Debug+ASan приложения: по 982 passed,
29 skipped, 0 failures. ASan не обнаружил ошибок памяти. Пропуски относятся
к отдельным performance-профилям, ENOSPC на малом томе и прерыванию Save.
Результаты — `/tmp/structura-boundary-followup-{debug,release,asan}.xcresult`,
журналы — те же имена с окончанием `.log`. Предыдущие результаты,
снимки исходников и разбор async XCTest —
[архив проверок](../theory/archive/2026-10-04-verification-history.md).
В ASan отмечены два предупреждения о приоритете ожидающего потока;
одно привязано к WorkSchedulerTests.

К ранее добавленным 20 проверкам отказов на границах форматов, NBT, условий,
шрифтов, текстур и растра добавлены восемь регрессий. Они проверяют крайние
координаты Bedrock-import, Size slime/magma cube, переполнение длины луча
и метрик глифа, неверные границы атласа и откат всей загрузки шрифтов после
отказа позднего provider. Для карты проверены отмена перед сохранением
CPU-состояния и повреждённые GPU-патчи: прежние пиксели и renderID сохраняются,
повтор с исправленными данными совпадает с новой загрузкой.
Целевой Debug-набор InputBoundaryTests, ResourceInputTests и MapTextureUpdateTests:
46 passed, 0 skipped, 0 failures. Результат и журнал —
`/tmp/structura-boundary-followup-targeted-authorized.{xcresult,log}`.
Все 16 MapTextureUpdateTests входят в каждый полный прогон выше.

## 10.10 — упрощение Inventory перед разделением выхода и карты

Полные Debug, Release и Debug+ASan: по 988 passed, 29 skipped, 0 failures;
ASan не обнаружил ошибок памяти. Результаты и журналы —
`/tmp/structura-simplify-final-{debug,release,asan}.{xcresult,log}`.
Часть конфигураций выполнялась одновременно в разных каталогах; это проверка
корректности. В каждом наборе два прежних QoS-предупреждения; обычный сеанс
и производительность по ним не оценивались.

Целевой Debug: InventorySlotSessionTests, InventoryItemCopySessionTests,
WorkflowQualityTests и InterfaceTests — 45 passed, 0 skipped, 0 failures.
Результат и журнал — `/tmp/structura-simplify-final-targeted.{xcresult,log}`;
offscreen-снимки — `/tmp/structura-simplify-final-snapshots`.
Шесть регрессий проверяли −128/127 и неверный номер, пустой нестандартный слот,
отказ доставки и повтор, новый Count при Empty/нормализации ID, повтор прежнего
числа перед поздним переходом и компактную форму с видимой ошибкой.
Границы: 445 Swift files, 0 known references/cyclic groups; 23 проверки правил
и независимый typecheck Model/Formats/Document прошли.

## 10.10 — промежуточные проверки выхода и карты

Первый целевой Debug выхода: 76 passed, 0 skipped/failures,
`/tmp/structura-exit-targeted.{xcresult,log}`. Целевой Debug карты и выхода:
70 passed, 0 skipped/failures, `/tmp/structura-exit-map-targeted.{xcresult,log}`.
Это снимки до последней проверки пересечения Save and quit с заменой мастерской.
Предварительные полные Debug/ASan — `/tmp/structura-exit-{debug,asan}.{xcresult,log}` —
прерваны после обнаружения недостающей проверки перед retirement. Они не являются
успешными полными прогонами; актуальный результат хранится в README приложения.

До последней проверки после renderer полные Debug и Release дали по 996 passed,
29 skipped, 0 failures; по два прежних QoS-предупреждения. Результаты —
`/tmp/structura-exit-final-{debug,release}.{xcresult,log}`, снимок —
`/tmp/structura-exit-before-player-sha256.json`. ASan с тем же префиксом был прерван
после обнаружения недостающей проверки ticket/closing после ожидания renderer.
Он не подтверждает весь набор; окончательные проверки используют префикс
`/tmp/structura-exit-verified-` и текущий снимок `structura-exit-source-sha256.json`.
