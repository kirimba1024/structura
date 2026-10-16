# Замеры и доказательства

## Алгоритмы и усиление работы — 16.10

[Данные](algorithm-work-amplification-2026-10-16.json),
[драйверы, команды, PID, логи и снимки](algorithm-work-amplification-2026-10-16-raw.zip),
[разбор](../docs/research/structura-performance-and-code-quality-2026-10-16.md#дополнительное-исследование-алгоритмов).
Исходники приложения не менялись. 17 Release-тестов, 43 числовых варианта;
68 нативных процессов, thermal nominal. Сравнения описательные.

Нормализованные MapTileKey с разными NBT имеют один хеш: вставка/поиск 2048
ключей — 646,3 ms; прототип с содержимым и прежним равенством — 7,1 ms,
включая NBTWriter/SHA-256. Повторный setBaselines 64 неизменных колонок по
24 секции — 209,4 ms внутри актора документа. Cancel мешинга возвращает
ожидание за 0,015 ms, но тот же worker остаётся занят ещё около 35,7 ms.

Гистограмма радиуса 128³ совпадает с исходной: 26,7 → 3,1 ms,
пик RSS процесса 63,9 → 10,4 MiB. Найден пропуск массива weather в RAM-accounting
TerrainCache. На копии A текстуры North/East требуют 236,7/146,1 ms после
подготовки источников, дополнительных reads/decodes — 0; хеши 676 файлов прежние.
Прототипы не внедрены; эти результаты не являются ускорением всего приложения.

## Terrain-кэш и световые зависимости — 16.10

[Данные](terrain-cache-reuse-2026-10-16.json), [журналы и снимки](terrain-cache-reuse-2026-10-16-raw.zip),
[исследование](../docs/research/structura-performance-and-code-quality-2026-10-16.md),
[пачки used](../docs/decisions/0095-batched-terrain-cache-use.md),
[зависимости света](../docs/decisions/0096-saved-light-halo-dependency.md).

3356 готовых записей, 63,39 MB: 20 пар отдельных Release-процессов,
включая завершающий flush. Медиана чтения 1006,46 → 281,81 ms (−72,00%,
95% парный bootstrap −72,54…−71,73%); CPU 810,83 → 236,19 ms.
Данные совпадают во всех 40 процессах, thermal state nominal. Служебные used
объединяются до 128 ключей; это 27 транзакций вместо 3356 для этого потока.
Физические байты записи SSD не измерялись.

Связный ready-cache Open на копии A, R512, 3357 hits/0 misses:
3D 3,049 → 1,983 s, с картами 3,855 → 3,777 s; ресурсы отдельно ~0,665 s.
По три процесса на вариант — описательное сравнение. Первый наблюдаемый terrain
90,87 → 104,38 ms при выборке раз в восемь кадров; ускорение первого ответа
не доказано. Steady completion остаётся ~11,47 ms. Пик RSS 1,344 → 1,284 GB —
также описательный; GPU geometry одинаковые 383,27 MB. Все шесть кадров совпадают,
676 файлов копии мира не изменились. Холодный Open и живой present не измерялись.

Световой halo теперь входит в ключ и affected; первый edit/последний Undo могут
охватить 25 колонок, последующая правка переиспользует дальний неизменившийся свет.
12 новых тестов. Целевые Debug/Release: по 113 пакетных + 53 сценария;
целевой ASan: 24 + 11; quick-check прошёл. Полный full не повторялся.

## Открытие A и итоговые исправления — 15–16.10

[Данные](world-opening-2026-10-15.json), [отчёты, журналы и снимки](world-opening-2026-10-15-raw.zip),
[подготовка источников](../docs/decisions/0091-world-opening-map-preparation.md),
[редактор](../docs/decisions/0092-direct-building-and-stable-inspector.md).
Read-only A, R512, 3357 колонок, отдельные Release-процессы;
1680×1424 offscreen Metal completion, без окна и present. Ресурсы отдельно.

| Состояние кэша, медиана трёх процессов | Полный 3D | С картами | Ресурсы отдельно |
|---|---:|---:|---:|
| Пустой | 4,25 s | 4,40 s | 0,63 s |
| Первое повторное открытие | 2,20 s | 3,54 s | 0,63 s |
| Полностью готовый | 1,95 s | 3,57 s | 0,62 s |

Холодная база до правок: 3D 4,92 s, карты 5,35 s, CPU 32,10 s; итог —
4,25 s, 4,40 s и 26,20 s. Суммарная длительность подготовки mesh: 9,22 → 6,38 s с ожиданием исполнителя;
это не прямой замер CPU мешера.
Тёплая база давала карты за 6,19 s, но оставляла неполные боковые карты;
итоговое покрытие совпадает с правильной холодной базой. Дополнительные числовые
декодирования карт — 0 вместо 4397. CPU готового маршрута вырос с 12,69 до
15,08 s при подготовке полного покрытия. Это нельзя выдавать за экономию CPU.

Первая запись кэша пропустила 28/76/90 необязательных записей при заполненной
ограниченной очереди. Первые повторные открытия включены в отчёт с этими misses;
после них отдельные ready-процессы получили по 3357 disk hits и 0 misses.
Все девять итоговых процессов имеют одинаковый хеш кадра, совпадающий с базой.
Первый terrain наблюдался через 0,08–0,10 s после подготовки ресурсов; это
выборка раз в восемь offscreen-кадров, не время показа пользователю.
Стабильный кадр остаётся около 9,2 ms. Пик RSS — до 1,20 GB.

Для 4096 меток NSHostingView pan p50 — 7,42 ms вместо 10,24 ms,
p95 — 9,12 ms вместо 12,33 ms; контрольный PNG совпадает. По одному процессу
с 24 зависимыми кадрами, без окна. Объединение точек, менявшее их перекрытия, удалено.

Результаты описательные: база — 2 холодных/1 тёплый процесс, итог — по 3 на
состояние. OS cache и температура не контролировались. Ускорение всего приложения
в разы, живой input-to-present и исчезновение всех спайков не доказаны.
Цель полной готовности за 1–2 s с ресурсами пока не достигнута.

Полные Debug, Release и Debug+ASan прошли на одном неизменном снимке:
по 387 пакетных + 961 сценарий приложения, по 56 opt-in skips и независимый
контроль записи в каждой конфигурации. Диагностика обнаруженного и исправленного
переполнения async-контекста измерительного теста — [0093](../docs/decisions/0093-bounded-async-measurement-stages.md).
Его связь с пользовательским SIGABRT в Individual не установлена.
Offscreen-снимки инспектора проверяют раскладку; отдельные GPU-тесты — изображение.

Повтор: `STRUCTURA_PERFORMANCE=1 STRUCTURA_PERFORMANCE_OUTPUT=/tmp/opening-report TEST_RUNNER_STRUCTURA_OPENING_WORLD=/path/to/world TEST_RUNNER_STRUCTURA_OPENING_CACHE=/tmp/new-terrain-cache ./dev test WorldOpeningMeasurementsTests --configuration Release`.
Для cold нужен новый каталог cache; первый повтор и полностью готовый cache
различаются по counters. Полный run.json содержит sources_unchanged; краткий dev status его опускает.

## Диагностика и сценарные замеры

`--diagnostics normal` — обычный режим (по умолчанию): исходы всех фоновых задач,
queue/execution у случайных 1/64 запросов, ограниченные окна кадров и отчёт раз в
30 секунд. `--diagnostics off` отключает дополнительный сбор и журнал; сообщения
Issues, защитные проверки, история и GPU completion работают. `--diagnostics profile`
снимает времена всех задач и интервалы Work в Instruments (subsystem Structura),
выбор подробных задач ограничен первыми 60 секундами / 10 000 принятыми задачами;
после этого для новых задач действует обычная выборка.
Имена прежних WorkPool — категории, не более 64; строк/часов/логов в числовых циклах нет.

SessionReport v2 показывает очередь/исходы, bounded histogram с границами в ms,
Profile samples, отмену ожидания и отмена→освобождение worker, повторы ошибок,
queued/dropped/coalesced, отказ диска и время записи. CPU и elapsed различаются.
Frame p99 отсутствует при менее 1000 интервалах; повтор input не новый образец.
Автоматический отчёт содержит имя источника, явный Copy performance report — полный
путь. Локальные actions.jsonl ограничены 4 MiB + одна предыдущая часть, snapshot
64 KiB, вход writer 256 записей / 256 KiB с резервом терминальным действиям и ошибкам.
Quit дренирует журнал после принятых записей. dev package сохраняет symbols.zip с dSYM и UUID отдельно от app.
SessionReport кодируется компактно, чтобы все 64 категории помещались в ограниченный
snapshot; отказ автоматического сбора становится `diagnostics.snapshot_failed` в Issues/журнале.
Ошибки рабочих операций видны без crash. Замедления оцениваются по временам и
объёму работы; произвольный долгий расчёт не объявляется багом без контекста/сравнения.

Схема `StructuraPerformance` использует существующие targets, Release, без debugger,
coverage и параллельных тестов. Небольшой драйвер в Tests измеряет публичную операцию
внешними часами и CPU rusage; создание входов, oracle и контрольное чтение вынесены
за интервал. Весь durable Save — внутри. Ошибка результата запрещает запись замера.
Исходные время/CPU/RSS/footprint, digest входа, масштаб, режим, кэш и окружение сохраняются
отдельно для каждого сценария. [Fill/Replace целых секций](palette-replacement-2026-10-15.json)
сравнивает 1/16/64 секции и полный Fill → Undo → Redo; границы — [0077](../docs/decisions/0077-whole-section-palette-replacement.md).
[Packed-хеш страниц](packed-page-digest-2026-10-15.json) отдельно сравнивает Apply/Undo,
одну клетку и полный Fill → Undo → Redo; границы — [0078](../docs/decisions/0078-packed-page-digests.md).
[Индекс legacy-экспорта](legacy-export-index-2026-10-15.json) содержит описательные
времена полного round-trip состояний, Debug/Release/ASan и проверку намеренной ошибки;
границы — [0085](../docs/decisions/0085-reused-legacy-export-index.md).
[Одна правка на копии A 1.21.1](world-empty-list-save-2026-10-15.json) независимо
проверяет typed NBT, 24 секции и исходные payload соседей/семи сущностей. Найденная
подмена типа пустого block_entities устранена по [0087](../docs/decisions/0087-empty-chunk-record-list-types.md).
Это один игровой вход с локальным datapack, без серверной перезаписи и полного T1.
Отсутствие Minecraft ресурсов/Metal — XCTest skip
с причиной; относительный gate с недостающим обязательным сценарием — inconclusive.

Для воспроизводимой базы и A/B запускать отдельно от остальных проверок:

```sh
python3 tools/performance.py run --output /tmp/structura-performance-reference --derived /tmp/structura-performance-build --pairs 20
python3 tools/performance.py run --output /tmp/structura-performance-candidate --derived /tmp/structura-performance-build --pairs 20 --baseline /tmp/structura-performance-reference
python3 tools/performance.py run --suite interaction --output /tmp/structura-interaction-reference --derived /tmp/structura-performance-build --pairs 20
python3 tools/performance.py compare /tmp/structura-performance-reference /tmp/structura-performance-candidate
python3 tools/performance.py compare /tmp/structura-performance-candidate /tmp/structura-performance-candidate --overhead
python3 -m unittest discover -s tools -p test_performance.py
```

Первый запуск сохраняет кандидат базы, сам не объявляет относительную скорость
подтверждённой. База не перезаписывается после замедления; output должен быть новым
или пустым. Каждый повтор — отдельный XCTest-процесс, порядок Off/Normal чередуется.
Парный bootstrap с фиксированным seed использует медиану процесса, а не отдельные
кадры как независимые повторы. Минимум 20 процессов на вариант; 5% + 0,2 ms допуска
для latency, отдельный кандидат ≤1% CPU для Normal. Выход 0 — пройдено,
1 — функциональный отказ/подтверждённая регрессия, 2 — недостаточно данных/шум.
Сравниваются одинаковые hardware/OS/compiler, размер, digest, режим и политика кэша;
нагрев делает сравнение неопределённым. OS page cache не сбрасывается. Абсолютные
бюджеты сценариев — инженерные пороги, а не обещание достижения всех целей EXPERIENCE.

`--extended` добавляет 512 000 блоков, 65 команд истории и terrain R512;
`--profile` добавляет отдельные процессы Profile. Для короткой проверки допустимы
`--pairs 1 --repetitions 1`, но её статистический результат — inconclusive.
Настоящие present/input-to-present, installed app, macOS15 и Minecraft проверяются
отдельно; offscreen completion не называется показом. Варианты, которым ещё нужны
отдельные performance gates, перечислены в [OBSERVABILITY](../docs/plan.md).

`--suite interaction` запускает отдельный связный блок из 13 обязательных вариантов;
без этого параметра они входят в общий профиль. Отсутствующий вариант делает
сравнение inconclusive. Picking чередует точную сущность и блок партиями 32/64/128
через ту же геометрию, что viewport. Drag отправляет 65 точек через обычную очередь:
последняя дробная позиция, игнорирование движения после release, Cancel, Apply,
Apply immediately, сохранность второго объекта/блоков/NBT и один Undo проверяются
на том же документе. Undo и независимое контрольное чтение вынесены за интервал;
drag → принятие команды измеряется до завершения durable Apply.
Six sides готовятся для 4096/8192/16384 клеток: каждый пиксель/глубина и положение
цветных меток в двух противоположных углах известны независимо от растеризатора:
ориентация проверяется для каждой из шести сторон. Отдельно измеряются
16 переключений 3D/Six sides с сохранением готовых изображений и текстурные стороны
сущности при двух yaw/pitch. Последние нормализованы, исходный NBT сохраняется.
Создание входов/материалов и прогрев вне интервала, каждый результат проверяется;
digest включает данные и fingerprint материалов. В отчёте этих сценариев viewport
равен `none-cpu-publication`: часы заканчиваются готовым CPU-результатом, без present.

`--suite streaming` проверяет cold/warm чтение 16 колонок, refresh при четырёх ожидающих
чтениях, точную готовность terrain R16/R512, первую публикацию карты и durable Save.
Входы синтетические: один равномерный stone-раздел на колонку; карта/terrain содержат
одну заполненную колонку. R512 задаёт прежний радиус спроса, но не насыщенный игровой
мир и не GPU present. [Локальный Save](streaming-save-2026-10-11.json) содержит сравнение,
ресурсные оценки, проверенный снимок и ссылку на raw-архив. Цена диагностики осталась
inconclusive; это отдельно от прошедшего сравнения времени в Off и Normal.

`--suite editing` отдельно запускает десять вариантов: одну клетку в центре,
на грани и углу секции → Undo → Redo; подготовку точной страницы и её принятие
с хешами; реальный растущий мазок 2000 клеток / 100 последовательных входов с
точным CPU-preview каждого; правки 16384/32768/65536 клеток и durable Save/Recovery.
Весь мазок до принятого Apply находится в интервале; Undo, проверка всех клеток
и сохранности файла источника — после него. Счётчики первых/последних десяти
входов показывают рост цены. Материалы синтетические, GPU-публикация и present
не измеряются. `--extended` добавляет large-history, остальные тяжёлые сценарии
не запускает. Политика и digest фиксируют именно этот маршрут:

```sh
./dev perf run --suite editing --output build/dev/editing-reference --derived build/dev/derived/performance --pairs 20 --repetitions 3
./dev perf run --suite editing --output build/dev/editing-candidate --derived build/dev/derived/performance --pairs 20 --repetitions 3 --baseline build/dev/editing-reference
```

Матрица включает `player-save-local/profile` и `player-conflict-local/profile`
с независимым NBT-чтением, `map-modes` с четырьмя режимами M
и готовыми pan/zoom, `map-filter-edit` с точным hit → правка → Undo, а также
`map-cold-column`: read/decode и первая CPU-публикация Surface + XY/ZY новым Store.
Последний вход — одна синтетическая колонка 16³; page cache не сбрасывается,
полный холодный R32 и живой показ этим замером не закрываются. `map-modes` измеряет
подготовку/жесты Isometric; offscreen GPU-картинка проверяется прежним MapIsometricTests.

Проверка 07.10 после разреза карт/профиля/ENOSPC: полный Debug — 712 passed,
Release — 713 passed; по 19 opt-in skipped, 0 failures. Третий ENOSPC-сценарий
добавлен после полного Debug и отдельно прошёл вместе с двумя остальными через
воспроизводимый драйвер. Последний целевой Debug+ASan — 42 passed, 0 failures,
включая все новые сценарии и связанные Save/player/interaction-маршруты.
Полный Debug+ASan до последних разрезов — 693 passed;
его прежние 17 целевых проверок и TSan — 21 passed сохраняются как исторические
результаты, без data races; две QoS-диагностики semaphore fixtures не скрыты. Границы 384 Swift,
независимый typecheck Model/Formats/Document, 23 проверки правил и 8 проверок
сравнения проходят. App/ZIP и отдельный dSYM пересобраны, подпись/ZIP/UUID проверены.
Упакованный executable отдельно выполнил batch analyze независимого куба 1³:
одна известная занятая клетка, шесть внешних граней, одна компонента, без окна.

40 независимых процессов Off/Normal дали 1280 отчётов по 32 сценариям и 3840
измеренных результатов; все oracle проходят. CPU: 13 сценариев подтверждают
предел ≤1%, 19 — inconclusive из-за шума, подтверждённых регрессий нет. Для тяжёлой
очереди 95% интервал изменения CPU — −0,56…+0,84%. Большие варианты прошли Off,
Normal и Profile: ещё 99 отчётов, включая 512 000 блоков и 65 команд истории.
Это проверка результата, одного повторения недостаточно для оценки скорости Profile.
Старой базы latency нет; цена периодического snapshot/ротации в живом полёте и
предел дополнительной памяти ещё не доказаны. R512 fixture содержит одну известную
колонку и не подтверждает скорость полноценного мира.

Замеры 07.10 сохранены в [замере](observability-2026-10-07.json) и
[архиве](observability-2026-10-07-raw.zip). Прежний отказ полного
Release+ASan и его разбор перенесены в [историю проверок](../docs/archive/evidence-2026-10-04/2026-10-04-verification-history.md).
После распаковки каталог `standard` пригоден как явная база для `performance.py compare`.
Дополнительный разрез — 40 независимых процессов / 20 пар / семь новых сценариев,
280 отчётов и 840 измеренных результатов с правильным oracle. Медианы Normal:
`map-modes` 2,12 ms, `map-filter-edit` 21,61 ms, `map-cold-column` 228,00 ms;
Save player в level.dat/profile — 43,00 / 44,65 ms. Все образцы уложились в
порог 1000 ms. CPU ≤1% подтверждён для `map-modes`, остальные шесть — inconclusive;
регрессий по этому критерию нет. Это база новых вариантов, не A/B ускорения алгоритма.
Итоги добавлены в тот же [замер](observability-2026-10-07.json),
сырые новые результаты — [архив](observability-workflows-2026-10-07-raw.zip).

Продолжение M3 07.10: picking/drag/Six sides — 20 независимых пар Off/Normal,
40 процессов, 520 отчётов и 1560 измеренных результатов с правильным oracle.
Медиана медиан Normal: 128 выборов — 25,55 ms; drag с Apply/immediate —
3,96 / 3,96 ms; Cancel — 0,41 ms; две нормализованные текстурные Six sides сущности —
1,93 ms. CPU-публикация шести сторон 4096/8192/16384 клеток — 0,130 / 0,165 / 0,230 ms;
16 переключений готовых видов — около 0,12 ms. Все образцы уложились в 1000 ms.
CPU ≤1% остаётся inconclusive во всех 13 окончательных вариантах из-за шума;
подтверждённых регрессий нет. Прежней сопоставимой latency-базы нет:
это сохранённая база новых маршрутов, без заявления об ускорении приложения.
Итоги — `interaction_preview_2026_10_07` в прежнем
[замере](observability-2026-10-07.json), JSON и логи —
[архив](observability-interaction-2026-10-07-raw.zip).
После распаковки `interaction` используется как явная база `--suite interaction`.
Живые жесты и input-to-present остаются открытыми.

## Графика и проверка

Текущий блок доведения пути сохраняет выбор Apply immediately между инструментами;
явный Preview оставляет Apply / Cancel. Ввод полной сетки Inventory принадлежит
объекту, списку или профилю и принимается общей операцией. Ошибка или отмена Open
сохраняет активный документ, карту и историю. Ограничение записи показывается при
открытии неподдерживаемой версии; Save при закрытии читает фактическое состояние
документа. Контракты — [EXPERIENCE](../docs/product/README.md) и
[ARCHITECTURE](../docs/architecture.md), очередь и открытая приёмка — [PLAN](../docs/plan.md).

Блок 10.10 связывает геометрию preview, обводку и gizmo одной публикацией.
Принятая модель удерживается на новом месте до установки затронутых колонок;
основа и травяной overlay рисуются отдельными проходами. Перенос одиночной сущности
строит одну модель и её shape, без чтения terrain между исходной и новой позицией.
Карта сохраняет выбранный масштаб при поздней загрузке без потолка отдаления;
3D-панель получила Reset view. Файловый лист получает родительское окно в пределах
visibleFrame, размер SwiftUI-содержимого больше не растягивает окно.
Полные Debug, Release и Debug+ASan снимка `4a2f018` дали по 1003 passed,
29 skipped, 0 failures; ошибок AddressSanitizer нет. Пропуски относятся к отдельным
performance-профилям, ENOSPC и прерыванию Save. Конфигурации частично выполнялись
одновременно в отдельных каталогах; эти результаты относятся к корректности.
Остаются два прежних runtime-предупреждения о QoS ожидающего потока в WorkPool
и WorkSchedulerTests; новая регрессия обычного сеанса ими не подтверждена.
Целевой ремонт принятого статуса/сохранённого zoom: Debug — 39 passed,
Release — 10 passed. Границы: 449 Swift files, 0 known references/cyclic groups;
независимый typecheck Model/Formats/Document и 23 проверки правил прошли.
App/ZIP/dSYM пересобраны на том же снимке; подпись, UUID и 14 пакетных проверок
на временных fixtures прошли без открытия окна.
Команды, журналы, результаты, хэши исходников, замер Release и offscreen-снимки —
[сырой архив проверки](preview-presentation-acceptance-2026-10-10-raw.zip).

Уточнения 11.10: Individual по умолчанию отдаёт свободную область большой модели;
Editor / Raw NBT открывают существующий редактор справа явно. Большой Selection
оставляет zoom / Reset view без вращения; Edit structure открывает изолированную
копию в RAM через общий Select / Paint / Erase / Undo. Esc снимает выбор до выхода,
Edit → Deselect (⇧⌘A) делает это явно; Tab переключает Cursor / Free look и из формы.
Короткие X− / X+, Y− / Y+, Z− / Z+ не обрезаются; подсказки содержат угол 90°.
В каталоге используются группы по назначению вместо технических тегов; воздух
и служебные блоки доступны в Technical и поиске с читаемыми названиями.
Brush size 1 даёт одну клетку для каждой формы при стандартной высоте 1.
Copy / Paste стоят рядом, Duplicate остаётся у выбора; Restore selection возвращает
исходный скопированный участок без вставки. Загрузка использует известную долю,
а неизвестный этап показывает компактную активность и название.

Подготовка полной коробки больше не фильтрует каждую клетку через box и не создаёт
Set всех координат для Move. Immediate Duplicate не ждёт ожидающий cursor preview;
явный Preview → Apply сохраняет прежний порядок. PreviewBlocks сохраняет признак
травяного overlay при распаковке пакета, поэтому он не попадает в проход основы.
Поворот portal с axis X/Z вокруг недопустимой оси теперь отклоняется атомарно,
вместо создания отсутствующего axis Y. CatalogRotationTests проверяет весь каталог,
значения свойств и случайные смешанные массивы с typed NBT; четыре допустимых
поворота восстанавливают исходное содержимое, неподдерживаемый не меняет preview.
GPU-сценарий заменяет buffers scene/model при незавершённых предыдущих кадрах.
Полный Debug с Metal validation также выявил запрос mipmaps у текстуры 1×1:
MapTextureUpload теперь пропускает генерацию для единственного уровня. Прямой
lighting-fixture передаёт обязательные параметры пустой mask, как обычный renderer.
Это защита путей смены preview; исходное падение внутри Metal со скриншота
не воспроизведено, его полный stack пользователь уже закрыл.

Финальный общий снимок 11.10 проверен в Release и Debug с Metal validation:
каждый набор — 959 passed, 23 skipped, 0 failures; целевой ремонт сохранения
игроков, открытия и копирования предметов — 37 passed. Полный Debug с
AddressSanitizer — также 959 passed, 23 skipped, 0 failures; ошибок памяти нет.
Первый ASan выявил переполнение сгенерированного async-контекста теста импорта
старого проекта. Reference scenario и синхронные сравнения сохраняют проверку
всех клеток и NBT; исправленный сценарий прошёл отдельно и в полном наборе.
Санитайзер и assertions не отключались. Проверка игроков принимает
одинаковую папку через `/var` и `/private/var`, но отклоняет ввод уже заменённого
сеанса. Границы — 431 Swift files, 0 known references/cyclic groups; 23 проверки
инструмента и независимые typechecks Model/Formats/Document прошли.
App/ZIP/dSYM пересобраны из того же снимка; 15 пакетных проверок прошли без окон.
После сборки менялся только тест импорта; хэши исходников приложения совпадают.
SHA-256 ZIP: `25928963983dff261f27cefe54ef352efcb88da0d2e248c4f158531082d098f0`.
Команды, журналы, хэши, замер и шесть offscreen-снимков —
[архив проверки 11.10](editor-workflow-acceptance-2026-10-11-raw.zip).

Замер подготовки полного Copy/Move в Release: 262 144 клетки — прежняя проверка
box по клеткам и Set координат 9.287 мс, текущий общий путь 0.066 мс. Для 16 384
и 65 536 клеток — 0.913 → 0.008 и 2.989 → 0.022 мс соответственно. По три повтора
на одну fixture; измеренные алгоритмы и fixture совпадают с финальным снимком.
Это только подготовка в памяти, без I/O, Apply, доставки scene и задержки жеста;
результат не означает такого же ускорения всего Move/Duplicate.

При проверке 10.10 в точках −59, 87, 897 и −56, 87, 898 диск и черновик содержали обычный
`grass_block[snowy=false]`; одинаковых дублированных quads не найдено.
GrassLayerTests проверяет terrain и preview на 16 близких/косых ракурсах;
отдельный overlay preview закрывает воспроизведённое наложение основы.
Исходный EXC_BAD_ACCESS со скриншота при вращении дерева не воспроизведён:
нужны верхние кадры debugger stack, строка app.run() не определяет причину.
Живая видимость native file sheet и оставшееся мелькание мира требуют отдельной
приёмки. Предыдущие результаты и снимки —
[архив проверок](../docs/archive/evidence-2026-10-04/2026-10-04-verification-history.md).

Обычный набор проверяет поздние результаты и Cancel, переходы Scene/Map/Tools/Data,
выбор и манипуляторы, Preview/Apply/Undo, typed NBT, Save и offscreen Metal.
Окно и Computer Use отключены прежним указанием пользователя в DEVELOPMENT;
живые жесты, native focus, настоящий present и input-to-present остаются открытыми.
Inventory использует одну форму для сетки и произвольного номера через Other slot.
Непринятые поля и выбор пустого нестандартного слота сохраняются в живом сеансе,
не после перезапуска процесса. Отказ доставки не помечает ввод принятым;
причина видна рядом с формой. Внешние gates — Minecraft reopen, power-loss,
конкретные модовые схемы, macOS 15 и Developer ID/notarization — перечислены в PLAN.

Сохранённые Release-замеры 04–07.10 на M4 Pro приведены ниже. Это отдельные
численные образцы механизмов; холодное чтение, 3D-сцена и реальный показ ими
не закрываются. Парные данные, условия, RSS/footprint и команды находятся в
[map-reuse.json](map-reuse.json) и
[architecture.json](architecture.json).

| Сценарий | Проверенный результат | Область замера |
|---|---|---|
| Подготовка 40 переносов sheep на 1/8/32/128 блоков | Общий preview + shape: 14,12 → 3,81 мс; ускорение 3,71× | Отдельный Release на M4 Pro, готовые материалы/сущность, совпадение вершин проверено; без чтения мира, очередей и GPU-present. Один короткий образец, не оценка FPS. |
| Компактные секции, 64 колонки A | Оценка колонки 229171 → 57034 байта; прирост RSS 20,40 → 5,72 MB | Синтетические материалы; mesh/raster несколько дороже, цели ≤50 KiB и ускорения mesh вдвое не достигнуты. |
| Повтор готового Surface R32, 3209 колонок | 364,3 → 15,3 мс; builds 0, hits 3209, данные 11,39 MiB | CPU-подготовка прочитанного окна, без GPU-present. |
| Возврат после teleport | 1,323 с → 297 мс; 2242 плитки reused, 0 новых reads/decode/raster builds | Полное известное покрытие и точные данные сверены; нет физического показа. |
| Начальная текстурная подготовка North/East | Полный CPU-путь 1533 → 357 мс; за 10 с движения 54/68 кадров вместо 9/40 | Источники A уже прочитаны; cold I/O и полёт с 3D не измерены. |
| Тёплый zoom/pan готовых карт A | 48 кадров 640² с GPU-readback: p95 1,520 мс; 0 новых reads/decode | Headless Metal; readback не обозначает input-to-present. |
| Частичный GPU-upload одного чанка 16² | Surface/North/East: p95 полного частичного пути 1,563 / 0,744 / 0,776 мс | Готовые синтетические кадры; частичный и полный upload через один backend, pipeline вне таймера. |
| JournalHistory до сжатия payload, 20 appends при 1/100/1000 командах | Медианы 2,177 / 2,173 / 2,376 мс, около 8,85 KiB новых данных | Исторический замер несжатого формата на APFS, SQLite fullfsync/synchronous=EXTRA; проверка ID-префикса зависит от длины истории, строгая O(1) не заявляется. |
| Повторная выдача terrain/cartography, 200 раз | 13,4 → 0,4 / 14,2 → 0,5 мкс; дополнительных decode 200 → 0 | Одна секция и внешняя сущность, CPU-выдача без raster/mesh/GPU. |

Переиспользование подготовки Analyze: 20 пар отдельных оптимизированных Swift 6
процессов, по 5 измерений после 3 прогревов. Для 10 976 / 21 952 / 43 904 ячеек
медианы 22,82 → 21,80 / 52,40 → 50,26 / 113,40 → 109,56 ms; ускорение 4,5 / 4,1 / 3,4%,
95% парные интервалы целиком ниже нуля. Все 600 результатов проверены; полный JSON
совпадает между версиями. Это тёплый CPU-вызов SelectionAnalysis.report, без WorkPool,
I/O и показа; существующий Release-редактор оставался активным, thermal state = 0.
Медианный footprint после старшего сценария 7,58 → 7,51 MB; это выборки на границах,
не пик внутри вызова. Итоги добавлены в [analysis-semantics](analysis-semantics-2026-10-07.json),
исходники обеих версий, команды, SHA256 и сырые JSON —
[архив A/B](analysis-preparation-reuse-2026-10-07-raw.zip).

Доказательства Analyze с независимым NBT-reader/union-find —
[analysis-semantics](analysis-semantics-2026-10-07.json).
Модовые теги, crop stems, lit/level, край/omitted, диагонали, Cancel и batch
проверяются без изменения входа. Карты сохраняют pixels/depths/known/текстуры;
неизвестные колонки и разные NBT не объединяются по похожему изображению.
Сценарные бюджеты диагностики и 1560 результатов picking/drag/Six sides —
[выше](#диагностика-и-сценарные-замеры); единственный остаток приёмки — PLAN.

Полные проверки из корня проекта, без рабочего окна:

```sh
xcodebuild -quiet -destination 'platform=macOS,arch=arm64' -project swiftmetal/Structura.xcodeproj -scheme Structura -configuration Debug -derivedDataPath /tmp/structura-debug CODE_SIGNING_ALLOWED=NO test
xcodebuild -quiet -destination 'platform=macOS,arch=arm64' -project swiftmetal/Structura.xcodeproj -scheme Structura -configuration Release -derivedDataPath /tmp/structura-release CODE_SIGNING_ALLOWED=NO ENABLE_TESTABILITY=YES test
xcodebuild -quiet -destination 'platform=macOS,arch=arm64' -project swiftmetal/Structura.xcodeproj -scheme Structura -configuration Debug -derivedDataPath /tmp/structura-asan CODE_SIGNING_ALLOWED=NO -enableAddressSanitizer YES test
python3 tools/check-architecture.py
python3 tools/test_architecture.py
```

Драйверы прежнего Save recovery/SQLite history удалены вместе с этим механизмом
11.10. Их исторические результаты не подтверждают новую запись без отката.
Актуальные сценарии — SaveTests, DocumentPortTests, DocumentHistoryTests,
UserJourneyTests, PlayerStorageTests и ExportPublicationTests:
правка/Undo/Redo в памяти, Save → новая правка, внешний конфликт, первый Save новой
структуры, отказ записи, пустая история после reopen и отсутствие backup.
Полные наборы Debug/Release/ASan остаются обязательными по DEVELOPMENT.

Остановка 11.10 по просьбе пользователя: Debug собирается, целевой набор Save,
Players, Resources, координат, метаданных и графики проверен. Первый расширенный
набор: 118 passed / 1 failed / 0 skipped; единственный отказ — прежнее ожидание
общего описания у каждой записи справочника. После исправления этого ожидания
и добавления пиксельной проверки альфы: 7 passed / 0 failed / 0 skipped.
Остальные исходники не менялись между этими двумя прогонами.
Загрузка собственных блоковых ресурсов прошла для 1.20.4/1.20.5,
1.21.1/1.21.2/1.21.4/1.21.5/1.21.6/1.21.8/1.21.9/1.21.11 и 26.1/26.2/26.3.
Проверка архитектуры: 435 Swift files, 0 known references, 0 cycles;
самопроверка правил — 23 passed. Приложение и Minecraft с рабочими окнами не запускались.

Снимок: `/private/tmp/structura-modern-review-bzjcftpb`; результаты
`target-2.xcresult`, `target-3.xcresult`, журналы с теми же именами `.log`.
SHA-256 манифеста `sources-3.json`:
`ce8f79b0bbc1fbfcd910f1768de724ffcc7e09861f9304d88d923f942f01518c`.
`clients.json` хранит внутренний ID/DataVersion/размер/SHA-256 каждого из 13 JAR.
Обязательные полные Debug/Release/ASan финального снимка не запускались;
это первая задача продолжения в PLAN. Загрузка новых ресурсов не подтверждает
запись новой схемы мира/игрока или полную геометрию существ.

Блок отложенных операций 11.10 проверен частично: PlayerDraftTests и
InventorySlotSessionTests прошли; ClipboardLifetimeTests, OperationLifecycleTests,
ResourceBrowserWorkflowTests и NBTSectionTests ожидают следующей проверки.
Эти сценарии удерживают подготовку/запись для проверки нового
буфера, Cancel/retire, второго профиля, сохранности ввода, повторного поиска
и идентичности разделов. Полные наборы этого блока ещё не завершены.

Проверка готового ZIP вне проекта, без рабочего окна:

```sh
python3 tools/package-check.py --archive build/package/Structura-macOS-arm64.zip --output /tmp/structura-package-check --assets "$HOME/Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar"
```

Нужен новый либо пустой output. ZIP распаковывается в путь с пробелами, подпись и
системные зависимости проверяются до запуска. Встроенные batch-команды работают из
отдельной папки с PATH, указывающим на отсутствующий каталог: Python/Xcode и утилиты
не участвуют в этих операциях приложения. Драйвер использует стандартный Python и
инструменты macOS/Xcode только для распаковки и проверки. Независимый NBT-reader
проверяет данные сундука, инвентаря и сущности, включая long выше 2⁵³, массивы и дробный
Pos; анализ сравнивается с известными счётчиками fixture. Round-trip Sponge/Litematic
проверяет блоки и typed NBT с явными предупреждениями о нормализации metadata/origin.
Replace меняет только выбранный материал; существующий output, перезапись input и
строгий перевод неподдержанной схемы отклоняются. При --assets дополнительно проверяется
GLB отдельного каменного куба с 12 треугольниками. Без --assets экспорт не запускается.
Новая минимальная Anvil-fixture проверяет analyze/trim с корня и папки Overworld,
точное содержимое/DataVersion4786, отказ смешанной раскладки и сохранность исходников.
Сверка 08.10 с локальным client 1.21.1 и синтетической новой раскладкой: 15 passed.
summary.json и журналы каждой команды
сохраняются в output. GUI, macOS15 и Developer ID/notarization остаются в M5.

Для отдельного map benchmark добавить в окружение
`TEST_RUNNER_STRUCTURA_LOCAL_MAP_WORLD=/path/to/world-A`, в Release-команду —
`-only-testing:StructuraTests/MapLocalTests/testZoomPanAndOpeningMUseAllPreparedLocalMapsWithoutRebuildingOrReading`.
Для сравнения частичного/полного GPU-обновления добавить
`-only-testing:StructuraTests/MapTextureUpdateTests/testR32ChunkUpdatePreparationAndGPUReadbackMeasurement`.
Синтетические Surface 1024² и две боковые плоскости 1024×384; в чанке 16²
одновременно меняются цвет и индекс материала. Отчёт —
`/tmp/structura-map-tile-updates-Release.json`. Он сравнивает частичный upload с
полным upload через тот же текущий путь, без повторного создания pipeline в замере;
не измеряет чтение мира, raster или живую презентацию.
Для отдельного замера source/decode/Surface —
`TEST_RUNNER_STRUCTURA_MAP_STAGE_WORLD=/path/to/world-A` и
`-only-testing:StructuraTests/MapSourceAuditTests/testMeasureSourceDecodeAndSurfaceSeparately`;
отчёт пишется в `/tmp/structura-map-stage-measurement.json`, мир не изменяется.
Для полного рабочего набора Surface и десятисекундного полёта карт —
`TEST_RUNNER_STRUCTURA_MAP_WORKING_SET_WORLD=/path/to/copy-A` и
`-only-testing:StructuraTests/MapWorkingSetMeasurementsTests`. Отчёты —
`/tmp/structura-map-working-set-current-Release.json` и
`/tmp/structura-map-full-flight-Release.json`; выполнить отдельно от полных тестов.
Переменная `TEST_RUNNER_STRUCTURA_MAP_WORKING_SET_LABEL=after` меняет только имя
первого отчёта. Мир читается без записи; GPU-present и 3D-сцена не измеряются.
Для начальной подготовки боковых карт после посещённых source reads —
`TEST_RUNNER_STRUCTURA_LOCAL_MAP_WORLD=/path/to/copy-A` и
`-only-testing:StructuraTests/MapSourceAuditTests/testMeasureInitialSideMapStages`;
отчёт `/tmp/structura-initial-map-stages-Release.json` разделяет восстановление
колонок, raster, текстуры и полный CPU-путь участков. Запускать отдельно от полных
проверок; они используют синтетический fixture и перезаписывают временный отчёт.
`TEST_RUNNER_STRUCTURA_AUDIT_WORLD=/path/to/world` включает полное открытие
EditorSession на чтение с временным draft и отключённым disk cache. Исходный мир
не изменяется. Для TSan используются `-enableThreadSanitizer YES` и отдельный
derivedDataPath; текущий короткий набор ограничен OpeningTests, ExecutionTests,
MapLocalTests, SaveResponsivenessTests и MapCachedTerrainTests. ASan не доказывает отсутствие гонок;
ThreadSanitizer не проверяет GPU, power loss или весь интерактивный маршрут.

Пакет создаёт `package.sh`: локальная ad-hoc подпись, ZIP без XCTest и ASan runtime.
Подпись и архив проверяются отдельно; Developer ID, notarization, macOS 15,
полный cold/warm/flight/teleport и сравнение с Minecraft остаются в PLAN.

12.10: [контракты crash report и Save](save-crash-contracts-2026-10-12.json) содержат
194 Debug/Release/ASan-проверки, 16 отказов установки и 300 шагов независимой модели.
[CPU Open и Undo/Save](open-undo-save-2026-10-12.json): 80 независимых процессов,
20 пар на режим, два варианта; повторный Open Normal 684,82 → 24,59 ms; GPU и пик памяти
остаются отдельными задачами. Полные команды, PID, логи и снимки — в raw-архивах.
[Проверка внешних входов](external-input-safety-2026-10-12.json): четыре текстовых
фрагмента, установленные ресурсы на чтение, новых модов/JAR/зависимостей нет;
скачивания разрешены только после явного согласия пользователя.

13.10: [глубокие NBT и версии записи](nbt-version-contracts-2026-10-13.json) —
249 проверок в Debug/Release/ASan, предельная глубина на реальном WorkPool,
11 повреждённых входов и сохранность соседей. Последний перенос операции Formats
отдельно перепроверен; fast включает 159 проверок за 39,07 s вместе с пересборкой.
Это функциональные проверки, не заявление ускорения кодеков. Игровой корпус,
карантин и статусы 1.13 остаются отдельными пунктами; новых скачиваний нет.

13.10: [отклик команд и main-thread heartbeat](responsiveness-2026-10-13.json) —
по 342 проверки Debug/Release; Normal и Profile прошли CPU overhead <1% на Open
в 20 независимых процессах на режим. R4, живой ввод, GPU и пик памяти остаются открытыми.

13.10: [текущий fast и top-20 длительностей](fast-contracts-2026-10-13.json) —
194 проверки без пропусков за 61,35 s при лимите 180 s. Один тёплый прогон;
масштаб correctness-fixtures сохранён, игровой корпус T1 и полный T6 остаются открытыми.

13.10: [проверка перенесённой .app](package-smoke-2026-10-13.json) — локальная подпись,
путь с пробелами, недоступные утилиты в PATH, batch/NBT/отказы и GLB из установленного
client.jar. Архив и dSYM собраны; Developer ID/notarization, macOS 15 и игра не закрыты.

[Fast после B8](fast-block-registry-2026-10-13.json): 200 проверок за 64,10 s без
пропусков на том же исходном коде, что проверенный архив .app. Ранний отчёт
на 194 проверки сохранён отдельно; оба прогона описательные.

13.10: [T12 ThreadSanitizer](thread-safety-2026-10-13.json) — 134 проверки
Concurrency/Document/Diagnostics, Streaming и hosted lifetime/Save/opening/callbacks
без пропусков и сообщений TSan. Отдельная сборка; сроки не сравниваются с Release.

После Clear history, общего поиска, пауз наведения/карты и Save all —
[TSan текущих контрактов](current-contracts-tsan-2026-10-13.json): 48 проверок
без пропусков и сообщений санитайзера. Снимок `e7614df08561`, отдельная сборка;
сырой архив сохраняет команду, PID, логи и список файлов. Проверен только указанный scope.

13.10: [Fast после Clear history и меню](fast-current-contracts-2026-10-13.json) —
208 проверок за 85,25 s, без пропусков, снимок `e1c3e5481725`. В наборе сохранён
полный сценарий 4096 правок; его 19,96 s входят в лимит 180 s. Top-20 и сырые
логи/xcresult-список приложены. Один тёплый прогон, ускорение не заявляется.

13.10: [Архив нынешних контрактов](package-current-contracts-2026-10-13.json) —
15 headless-проверок после поиска, инвентаря, Clear history, Save all и native menu.
Снимок `e1c3e5481725` совпадает с текущим fast; подпись, зависимости, перенос,
typed NBT/отказы и GLB проверены при PATH без доступных утилит. Старый архив
и символы сохранены в build/dev/investigations/package-before-current-contracts.
Developer ID, notarization, macOS 15, живой GUI и Minecraft остаются приёмкой.

13.10: [Карантин записей мира](world-quarantine-2026-10-13.json) — финальные
WorldFiles/Document и связанные Save/Undo/preview-сценарии: по 165 Debug/Release/ASan,
без пропусков. Ранний полный прогон и два ASan-сбоя async-тестов сохранены отдельно;
последняя правка затронула только WorldSavePlan и три тестовых файла. 20 пар независимых
Release-процессов прошли допуск 5% + 0,2 ms для обычного чтения, карты, R512 и offscreen
GPU. R512 26,50 → 27,59 ms (+4,1%); ускорение не заявляется. Насыщенный мир, физический
cold, present и Minecraft остаются приёмкой. Снимки, команды, PID, логи и сырые профили
приложены в архиве.

13.10: [T3: отказы Save all и перенос UUID](save-failure-2026-10-13.json) —
по 279 проверок Debug/Release/ASan, без пропусков. Перебраны 96 отказов Save all
по шести файлам, 40 переносов родителя/пассажира и 16 циклов публикации entities.
Поздний отказ профиля сохраняет receipt и допускает повтор. 20 пар независимых
Release-процессов прошли допуск для шести обычных Save/conflict-сценариев;
Save четырёх файлов 24,08 → 24,15 ms. Снимок `29c9cf42d206`, ошибки до исправления,
команды, PID, логи и сырые профили приложены; игровой oracle остаётся открытым.

13.10: [Подготовка T1/T8](server-oracle-harness-2026-10-13.json) — WorldOracle
прошёл Debug/Release/ASan на синтетических мирах 3465/3955; 10 Python-сценариев
проверили console-имитатор, timeout, EULA, server entry point, dry-run и извлечение
точных payload/.mcc. Реальный сервер не запускался; vanilla-корпус, модовые загрузчики,
реальные отчёты и игровая перезапись остаются открытыми. Снимок `1c9521159f20`,
команды/PID/логи и dry-run сохранены; это подготовленный инструмент, не пройденный T8.

14.10: [T7 1.21.1: независимый реестр](java-block-report-2026-10-14.json) —
1060 имён/defaults/свойств из DataMain установленного клиента совпали с каталогом.
Намеренно неверный oak_log default пойман; исходная таблица восстановлена побайтно.
Полный Formats: по 24 Debug/Release/ASan, без пропусков, снимок `93a6452f50ae`.
Компактная fixture не строит expected из кода Structura. 1.20.1, experimental flags
и допустимость свойств старых миров остаются открытыми; сервер и окна не запускались.

15.10: [Ошибки карт, SwiftPM и экспорт доказательств](maintenance-2026-10-15.json) —
14 целевых проверок и 88 тестов инструментов; полный Debug/Release/ASan:
по 1268 passed, 54 optional skipped, 0 failures на одном неизменном снимке.
Текстовый экспорт: 93 исходных файла сохранены, 8728 локальных путей заменены,
280 непроверенных вложений пропущены; числовые результаты 9096 JSON сохранены.
Живой ввод, R512, Minecraft и поставка остаются отдельной приёмкой.

16.10: [Внедрение алгоритмических оптимизаций](algorithm-optimizations-2026-10-16.json) —
20 пар независимых Release-процессов: North-карта 512 табличек 129,52 → 37,93 ms;
повторная подготовка baselines 64 колонок 214,37 → 0,018 ms; радиус 128³
27,35 → 1,84 ms. Пиксели/depth/known, typed NBT и маски сохранены.
Полные наборы затронутых владельцев и выбранные потребители: по 429 passed
в Debug/Release/ASan без skips; независимый Save и quick прошли.
Снимок `0a20805f8b53` содержит только этот блок поверх d2355e51; шесть сбоев
параллельного UI-снимка воспроизведены без оптимизаций и сохранены отдельно.
Это не полный зелёный прогон рабочего дерева; Save-stage, RSS драйвера и GPU/present
имеют разные границы. [Исследование](../docs/research/structura-performance-and-code-quality-2026-10-16.md#внедрение-результатов-исследования), команды/PID/логи/снимки — в raw-архиве отчёта.
