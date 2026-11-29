# Инструменты разработки

Из корня: `./dev check --quick` проверяет архитектуру и сами инструменты;
`./dev check` добавляет compiler boundaries и полный Debug XCTest.
`./dev build` / `release` собирают без запуска окна; `./dev test` запускает весь Debug,
а `./dev test maps|save|editing|opening` — явную группу существующих сценариев.
Можно указать класс или `StructuraTests/Class/method`, `--configuration Release`, `--asan`.
`./dev full` последовательно выполняет Debug, Release и Debug+ASan.
`./dev perf run …` и `./dev perf compare …` передают параметры существующему `performance.py`.
Сравнение latency до/после использует нулевой допуск замедления; шум даёт inconclusive.
Отдельный `--overhead` сравнивает CPU диагностики Normal и Off по её бюджету 1%.

`./dev status` читает текущий/последний прогон; `./dev health` выводит текстовые метрики
и кандидаты для сверки, `./dev map` строит граф текущих владельцев из Package.swift.
Команды сборки и проверки поддерживают `--dry-run` для просмотра точного запуска.
Отчёты в игнорируемом `build/dev/runs` содержат команды, PID, журналы, `.xcresult`,
число XCTest и SHA-256 фактических исходников; файл `sources.json` задаёт снимок.
Изменение исходников во время прогона исключает успешный итог для нового состояния.
Незавершённый или неубедительный замер не становится успехом; второй `dev`-прогон
отклоняется до завершения первого. Остаются пять последних завершённых отчётов:
успешный лог ограничен 256 КиБ, успешный xcresult удаляется после сводки; ошибки
сохраняются до вытеснения отчёта. Общий рабочий кэш сохраняется в бюджете.
Проверка перед push работает в чистом текущем дереве без клона и без сборки;
явный `./dev verify-head` добавляет сборку с общим кэшем.
`repository_policy.py` ограничивает новые staged-артефакты и запрещает архивы
доказательств. Исполнители и отчёты — `dev_runs.py`, команды — `dev.py`.
Используется только стандартный Python и уже установленный Xcode.
`check-format.py` проверяет изменённые Swift-файлы через `xcrun swift-format`,
Metal/C (.metal, .h, .c) — через `xcrun clang-format`. Конфигурации — .swift-format
и .clang-format (160/4); изменение конфигурации включает все файлы её языка.
В pre-commit берутся исходники и конфигурация из index, без перезаписи дерева.
Форматтеры выполняются последовательно, без сборки, отдельных кэшей и скачиваний.

`./dev audit` запускается явно: штатный swift-format составляет список try!/force
unwrap для ревью, swift build проверяет пакет с Strict Memory Safety в общем
swift-debug кэше, swiftc проверяет Launcher по готовым модулям. Обычные предупреждения
остаются ошибками; только StrictMemorySafety в аудите имеет уровень warning.
`safety_audit.py` сохраняет уникальные диагностики в safety-audit.json до сокращения
успешных логов. Новых runtime-проверок, оптимизационных режимов и зависимостей нет.

`./dev test contracts` собирает тестовые адаптеры, выполняет эталонные
последовательности правок и гонки чтения профиля, затем запускает
`world_contracts.py` против собранного `structura-world-oracle`.
Драйвер создаёт свои временные миры; читает NBT и Anvil средствами Python без Swift-кодеков.
NBT-reader общий с `package-check.py`; float/double сравниваются по битам.
Команды, PID, логи и `world-contracts/result.json` остаются в каталоге прогона.
Существующий output отклоняется без изменения его файлов.
[Контракты](../docs/dev/contracts.md).

`python3 tools/export_evidence.py --output build/public-evidence` создаёт отдельный
экспорт текстовых отчётов и текстовых записей ZIP из measurements. Локальные пути
обезличиваются, оригиналы сохраняются. Изображения и другие непроверенные вложения
перечисляются как пропущенные в export-manifest.json вместе с SHA-256 файлов.
Вывод требует нового каталога вне measurements; публикация выполняется отдельно.

`python3 tools/check-architecture.py` проверяет прямые импорты локальных targets,
направление Engine → UI/Features/Shell и отсутствие тестовых API в продукте.
Дополнительно действуют проверки чистых владельцев и базовая линия прежних связей;
RenderStyle/Rendering имеют свои GPU-обязанности. Скрипт требует стандартный Python;
генераторы ниже имеют собственные зависимости. [Карта владельцев](../docs/architecture.md).

`performance.py` запускает отдельные headless Release-процессы, сохраняет сырые
сценарные замеры и сравнивает совместимую базу/цену Normal парным bootstrap.
Требует только стандартный Python и Xcode; приложение от него не зависит.
Команды, коды выхода и ограничения — [README](../docs/guide/README.md).

`r512-route.py prepare --source /path/to/world --output /path/to/report` проверяет
бюджет build и свободного места с учётом размера мира, создаёт независимую временную
копию и `world-copy.json`. R512-харнесс держит эксклюзивную lease и удаляет свою копию
после успеха или ошибки; сохраняет компактный digest результата и сверку исходника.
После принудительного завершения процесса: `r512-route.py cleanup --manifest
/path/to/report/world-copy.json --outcome cancelled`. Очистка проверяет nonce/владельца,
отказывает занятому или чужому пути и повторяется безопасно. `verify --manifest …`
сверяет исходник и после удаления копии. Изменённый исходник даёт отказ проверки,
но не мешает освобождению принадлежащей прогону копии. Исходник не записывается.

`atlas-measure.py` запускает независимый headless `structura-atlas-prototype`:
весь сохранённый Java/Anvil-мир, отдельные тайлы, PNG и 16 сравнений с полной
ортографической проекцией. Приложение использует AtlasCore через отдельный Atlas worker;
инструмент и локальные карты сохраняют свои независимые обязанности.
Сборка и целевые проверки: `./dev test AtlasCore --configuration Release`.
Драйвер требует новый output вне мира, сохраняет команды/PID/логи, SHA-256
бинарника и транзитивных исходников, сверяет все файлы мира до и после.

```sh
python3 tools/atlas-measure.py --binary build/dev/derived/swift-release/release/structura-atlas-prototype --world /path/to/world --output build/atlas-new --cases cold256 warm256 quality cancel crash
```

Дополнительные случаи: `cold128`, `one-worker`, `four-workers`, ограниченный `smoke`.
`quality` и `warm256` требуют предшествующего полного `cold256` в том же output.
`cancel`/`crash` посылают SIGTERM/SIGKILL только собственному дочернему процессу
после первого тайла; ожидают 130/−9. Исходный мир не пишется, окно не запускается,
зависимости не скачиваются. Код 2 означает failed/inconclusive/cancelled,
а не успешный замер. Проверка целостности прогревает OS cache: cold обозначает
новый кэш тайлов, а не холодный физический диск. [Результаты A и границы](../docs/research/2026-10-27-world-atlas/prototype.md).

`server-check.py` готовит T1/T8 с локальным vanilla server JAR 1.20.1,
1.20.4, 1.20.5 или 1.21.1,
Java 21 и уже принятой пользователем `eula.txt`. Файлы не скачивает, EULA не принимает;
`--server-jar` отклоняет клиентские/installer JAR. Для установленных vanilla 1.20.4,
1.20.5 и 1.21.1 вместо него разрешён `--installed-client /path/versions/VERSION`.
Запускается только
`net.minecraft.server.Main --nogui`, с headless Java и проверенными по локальному
manifest библиотеками. Отсутствующий обычный JAR — отказ; отсутствующие платформенные
classifiers не скачиваются. Запуск headless — [официальная инструкция](https://www.minecraft.net/en-us/download/server).
Собрать нужный продукт в общем кэше:
`swift build --jobs 2 --package-path Modules --scratch-path build/dev/derived/swift-debug --product structura-world-oracle`.
Бинарник `build/dev/derived/swift-debug/debug/structura-world-oracle` использует обычные
Document/WorldFiles; приложение не зависит от этого development target. Release
выбирается по конкретному риску проверки.

```sh
python3 tools/server-check.py create --version 1.21.1 --server-jar /path/server.jar --java /path/java --eula-file /path/eula.txt --oracle build/dev/derived/swift-debug/debug/structura-world-oracle --dry-run
python3 tools/server-check.py check --version 1.21.1 --server-jar /path/server.jar --java /path/java --eula-file /path/eula.txt --oracle build/dev/derived/swift-debug/debug/structura-world-oracle --world /path/generated-corpus --dry-run
```

Без `--dry-run` нужен разрешённый пользователем запуск сервера. Create сохраняет
четыре выбранных чанка, контейнер/табличку, родителя/пассажира и соседа в corpus
внутри нового `build/dev/runs`; `--output` задаёт новый каталог. Предел — 2 MiB вместе
с provenance, исходные payload/timestamps, внешние `.mcc` и локальные datapacks
сохраняются. Ссылки и превышение лимита не допускаются.
Check копирует корпус, меняет один блок и переносит parent tree между entity-регионами,
запускает сервер, делает `save-all flush`/`stop`, проверяет блок, UUID, ownership и typed BE NBT.
Пути отчёта, команды, PID, логи, источник и его SHA сохраняются; исходный мир не пишется.
Ошибки дают код 1; неизвестные WARN любого процесса, включая vanilla-эталон
`--semantics`, — 2, inconclusive; timeout останавливает процесс.
Startup/команды/логи 1.21.1 откалиброваны в ограниченном R3:
[102 тика и независимая проверка](../measurements/r3-game-rewrite-2026-11-08.json).

Для `--plants` сначала выполнить `create` с нужной версией, затем `check --world`
с получившимся корпусом. Сравнение сохраняет исходную версию в `level.dat` и
четырёх колонках и проверяет результат Paint после игровых тиков через
независимый Anvil/NBT. Версии тестового мира и запуска должны совпадать.
На macOS arm64 предупреждение OSHI `hw.cpufrequency` с кодом 2 у Java 1.20.4
и 1.20.5 записывается отдельной строкой в отчёте о журнале.

Первое обновление жидкости проверяет `check --fluid-timing --version 1.21.1
--installed-client /path/versions/1.21.1 --world fixtures/vanilla-server/1.21.1-semantics`
с теми же обязательными `--java`, `--eula-file` и `--oracle`. Шесть правок проходят
Undo/Redo/Save/reopen, независимый NBT-читатель проверяет задержки и пустые клетки
рядом с источниками. Только временная копия получает custom dimension type при
прежнем имени Overworld. `--ultrawarm` выбирает горячий тип: lava 10 вместо 30,
water 5 в обоих случаях. До загрузки дальних колонок время замораживается;
пошаговый `tick step` и контрольные точки 0/4/5/9/10 либо 0/4/5/29/30 требуют точного game time и
первого растекания, затем независимого чтения сохранённого результата. Это один
ограниченный сценарий 1.21.1, без повторения матрицы установившихся жидкостей.

Java 1.20.4 и 1.20.5 поддерживают тот же маршрут на собственном корпусе, созданном
через `create --fluid-interactions` той же версии. Затем `check --fluid-interactions`
сравнивает пять реакций после открытия затворов. `check --fluid-timing` с локальным
клиентом проверяет первые тики в обычном и горячем Overworld. Определение измерения
берётся из локального клиента каждой версии. DataVersion проверяется до записи,
после Save и после игровых тиков.

`probe_plant_soils.py --profile other-growth --paint-world fixtures/vanilla-server/1.21.1-plants`
использует те же обязательные `--server-jar`, `--java`, `--eula-file`, `--oracle` и
новый `--run-directory`. Берётся уже собранный совместимый WorldOracle; изменение
Python-сценария не требует сборки приложения. Профиль проверяет тростник, cactus,
bamboo, kelp, cocoa, плоды melon/pumpkin и twisting/weeping/cave vines; отдельно
сохраняет age=25 и bamboo stage=1. Состояния и свободные клетки проверяются до
игры и после минимум 1000 тиков с одним loopback-клиентом. Настоящее появление
новых клеток и направление attached stem читает независимый Anvil/NBT.
Исходный корпус неизменен; временный мир и серверные промежутки удаляются после
сохранения компактного результата. Рост деревьев и распространение грибов этим
профилем не проверяются. Чистые отрицательные пробы валидатора:
`python3 -B -m unittest discover -s tools -p test_server_growth_cases.py`.

Профиль `ecosystem-growth` использует тот же сохранённый корпус и параметры:
десять вариантов деревьев в разнесённых высотных полосах, mushrooms, grass/mycelium,
vine, bamboo sapling, chorus и шесть сторон budding amethyst. Свет у каждого
саженца подтверждается серверным условием до случайных тиков. Независимый читатель
считает новые стволы/листву и клетки распространения, проверяет свойства, начальные
растения и исходный блок amethyst; результаты полос сохраняются компактными хешами
и счётчиками. Наличие исходного саженца само по себе не считается ростом.
`python3 -B -m unittest discover -s tools -p test_server_ecosystem_growth.py`
проверяет отрицательные результаты и границы управляемого объёма без сервера.
В профиль также входят созревание подвесного propagule и рост сталактита от воды;
возраст и направление новых клеток проверяются явно. Всего 20 игровых случаев.
Forge/NeoForge, остальные версии и вся матрица T1/T8 остаются отдельными.

Профиль `bone-meal` использует те же пути `--paint-world`, `--server-jar`, `--java`,
`--eula-file`, `--oracle` и новый `--run-directory`. В 19 случаях сохранённые культуры,
пары растений, какао, ягоды, деревья, большой гриб и nether fungi получают костную
муку от диспенсеров. Три случая сохраняют неподходящее либо уже зрелое состояние.
Observer clocks и диспенсеры проходят редактор; перед импульсами сервер замораживается,
проверяет исходные растения, свет и полный стек bone meal. Случайные тики выключены.
После 200 тиков независимый читатель проверяет рост, обе половины, новый ствол/крону,
активные запланированные тики clocks и типизированные остатки предмета в диспенсерах.
Это маршрут диспенсера; ручное применение игроком и прочие семейства не принимаются
по этому профилю. Новых программ и сборки приложения нет. Чистые отрицательные пробы:
`python3 -B -m unittest discover -s tools -p test_server_bone_meal.py`.

Дополнительные `--profile bone-meal-plants` и `--profile bone-meal-trees` используют
тот же маршрут и отдельные ограниченные временные миры. Они охватывают 26 случаев
водных растений, колонн, распространения, стеблей, подвесного propagule и высоких
цветов, а также девять остальных деревьев/кустарников/грибов. Колонны ограничены
пятью клетками: требуется непрерывный стебель и конечная вершина, включая рост вниз.
Распространение требует новых блоков; зрелый стебель согласуется с соседним плодом.
Дублирование цветов требует обеих сохранённых половин и новых локальных item entities
с точными NBT-типами предмета и количества. Одного расхода bone meal недостаточно.

Три профиля с диспенсерами принимают `--version 1.20.4` или `--version 1.20.5`
с корпусом, созданным той же версией через `server-check.py create --plants`.
На временной копии включается именованный предикат света. Остатки стека и drops
проверяются как `Count` типа byte в 1.20.4 и `count` типа int в 1.20.5.

Флаг `--player` у этих трёх bone-meal-профилей применяет предмет через существующий
loopback GrowthClient протокола 767, только для 1.21.1. Вместо диспенсеров и clocks
создаются те же растения и опоры. Survival-игрок получает 64 bone meal на случай,
подтверждает teleport и отправляет 33 `use_item_on` тремя ограниченными порциями;
каждая ждёт серверный sequence ack. Случайные тики выключены. Native-копии SelectedItem
до/после сохраняются в command storage и читаются независимым NBT-читателем вместе
с ростом, свойствами и drops; неизвестная либо отсутствующая рука не считается пустой.
Для сохранённого Paint разрешена альтернатива `--installed-client /path/versions/1.21.1`
вместо `--server-jar`, с прежними Java/EULA/oracle. Окон, загрузок и нового игрового
клиента этот режим не создаёт. Три профиля охватывают прежние 54 случая; это отдельная
проверка маршрута игрока, без повторения native-матрицы диспенсеров.

`--profile bone-meal-corals --player` проверяет восемь закрытых водных участков:
дно и четыре стороны стены в warm ocean, обычный plains, текущую воду и сухое место.
Только временная копия получает явные uniform biome sections до правок WorldOracle;
после Undo/Redo/Save/reopen биом и отсутствие растений проверяются независимо.
Участки находятся внутри высотных слоёв: native BiomeManager вычитает два блока
и выбирает соседнюю quart-ячейку, поэтому граница section не задаёт точный игровой биом.
Игрок применяет предмет к трём опорам на расстоянии восемь блоков, по 11 попыток
на опору: соседняя ещё свободна после ограниченного native random walk. Сохраняются
33 попытки и полный исходный стек на случай. Native-условия подтверждают исходную
воду/воздух и biome до применения. Читатель требует все пять семейств кораллов,
plants/fans/wall fans, waterlogged и настоящие опоры, направление каждой начальной
wall fan, обе половины seagrass и расход предмета. Plains даёт seagrass без кораллов;
текущая вода и сухое место сохраняют стек. После 200 тиков текущая вода может стечь,
но не должна породить растения. Окна и прежние native-профили не запускаются.

`--profile bone-meal-giant-spruce|bone-meal-giant-jungle --player` проверяет каждый
из четырёх выбранных углов одной группы саженцев 2×2. Саженцы лежат в четырёх колонках
у границ X/Z 511/512 и 15/16. Два ограниченных мира используют по четыре высотные
полосы и тот же путь Undo/Redo/Save/reopen, 33 применения предмета и минимум 200 тиков.
Объёмы роста очищаются двумя ограниченными запросами Air; площадка и лампы сохраняют
почву и достаточный свет всех четырёх саженцев даже под следующей площадкой.
До игры требуется вся группа stage=0 без прежних стволов/листвы. После игры — общий
вертикальный ствол из четырёх колонн минимум в 12 слоях для ели или 9 для джунглей,
расширенная многоуровневая крона, локальный подзол либо лианы и расход предмета.
Один высокий ствол и четыре нижних бревна не заменяют эту проверку. Случайно выбранная
форма кроны измеряется; полной матрицы всех природных вариаций эти профили не задают.

`--profile bone-meal-giant-dark-oak --player` проверяет те же четыре угла у тёмного дуба.
Считываются все слои ствола 2×2 высотой 6–9 блоков, включая допустимый изгиб,
многоуровневая крона и типизированный расход предмета.

Режим `--material-replace` у Create/Check использует четыре чанка Overworld
Java 1.20.4, 1.20.5 или 1.21.1. В одном Preview/Apply меняются 72 блока.
Две колонки проверяют замену в полной секции, две — заданную маску клеток.
После одного Undo/Redo и Save/reopen независимый читатель сопоставляет все клетки
четырёх секций и полный NBT табличек, шалкеров и флагов. Те же сравнения проходят
после минимум 200 игровых тиков и перезаписи Minecraft.

Режим `--sequence` у Create/Check использует четыре чанка у X 511/512 и родной
корпус Java 1.20.4, 1.20.5 или 1.21.1. Маршрут выполняет 20 принятых правок,
20 Undo, 20 Redo, Save/reopen и минимум 100 тиков. Независимый Python до и после
сервера проверяет версию, воду, дверь, кровать, неизменную табличку, 12 типов NBT
в предмете, UUID и пассажира. У сундука сохраняются `Count` (Byte) и `tag`
в 1.20.4 либо `count` (Int) и `minecraft:custom_data` в двух новых версиях.
Готовый игровой вход —
`fixtures/vanilla-server/1.21.1-r3`, 60 589 байт с provenance; Check работает
только на новой помеченной копии. Ожидание каждого условия повторяется через
100 ms в пределах 5 s; ложное условие остаётся ошибкой. Разность двух запросов
gametime подтверждает тики. Java ограничена heap 1 GiB и двумя CPU, библиотеки
JAR используют общий `build/minecraft-runtime/<version>`.
[Маршрут и границы](../docs/dev/contracts.md#r3-отдельный-серверный-маршрут).

`structura-world-oracle edit-block COPY SCENARIO_JSON REPORT_JSON` проверяет
только один блок → Fill → Save → перечитывание. Помеченная сущность не требуется;
остальные поля сценария сохраняют прежний формат. COPY должна иметь маркер
`.structura-oracle-copy`; отчёт записывается вне мира. Этот режим подходит для T2
на ограниченной копии игрового сохранения; независимый typed NBT/payload diff
выполняется отдельно. [Граница](../docs/decisions/0086-block-only-world-oracle.md).

Прежние `disk-full.py` и `save-crash.py` удалены 11.10 вместе с восстановлением Save
и дисковым Undo. Новый контракт — запись без backup и отката, история только в памяти.
`--headless` компилирует существующих владельцев слоя сохранения и те же XCTest-cases
во временный bundle без новых targets приложения. Debug/Release — по 16 passed;
физический power-loss и полный app XCTest этим не проверяются.
`package-check.py` распаковывает готовый ZIP вне проекта и запускает встроенные batch
команды без окна и утилит в PATH приложения. Драйверы требуют только стандартный
Python и инструменты macOS/Xcode; воспроизводимые команды и границы проверки —
[README: проверки](../docs/guide/README.md).
Пакетный драйвер также создаёт собственную минимальную Anvil-fixture новой раскладки:
корень/Overworld читают одинаковые блоки, неоднозначный корень получает отказ,
исходные файлы не меняются. Это проверка хранения, не мир, сгенерированный Minecraft.

`Tests/Fixtures/HeightPack.zip` — собственная синтетическая fixture: pack.mcmeta
и JSON с min_y=-128/height=768 для проверки ZIP/выбора высоты. Создана стандартным
Python zipfile, фиксированное время entries 08.10.2026; текстур и файлов мира нет.
Это вход читателя двух полей, не полноценный dimension type для загрузки в Minecraft.

## Object model provenance

`Modules/Engine/Assets/Sources/ObjectModels.json` содержит числовые модели Minecraft 1.21.1:
213 слоёв `LayerDefinitions`, 48 дополнительных young layers, 84 сопоставления существ и 134 типа особых блоков.
PNG не включены: приложение читает текстуры из установленного client JAR.

Геометрия существ получена отражением `ModelPart` из 1.21.1. Имена полей сверены
с официальным client mapping SHA-1 `2244b6f072256667bcd9a73df124d6c58de77992`.
Иерархические преобразования запечены, UV сохранены. Особые блоки перенесены из
`../structura-py/structura-render/.../entity_shapes.py`, `shape_geometry.py` и `signs.py`:
геометрические варианты сохранены, общий поворот выполняет Swift.

Перегенерация — инструмент разработки, не часть запуска или сборки `.app`.
`check-architecture.py` проверяет границы владельцев Swift-исходников, в том числе
вложенных каталогов. Владельцы, источники и объявленный граф читаются из Package.swift;
Composition принадлежит Shell, одинаковые имена файлов разрешены между targets.
WorldModel/Concurrency остаются независимыми; Voxel/Meshing/MapsCore не используют
Document даже при добавлении ребра или исключения. Cache не использует Delivery
внутри Streaming. `architecture-baseline.json` хранит точные пути относительно Modules
для прежних расширений чужих типов, WorkPool и ObservableObject; допуски не расширены.
При переносе существующего типа старые ссылки переадресуются его владельцу;
новое исполняемое взаимодействие этим не разрешается.
Новые нарушения запрещены; `--prune-baseline` только сокращает список, `--graph` выдаёт JSON
с объявленными рёбрами, текстовыми ссылками, владельцами и циклами. Анализ текстовый: комментарии и строки исключаются,
интерполяции учитываются; неоднозначные имена пропускаются. Исключения не означают готовую
ациклическую архитектуру. `test_architecture.py` проверяет эти правила на небольших входах.
Нужны локальная установка Minecraft 1.21.1, её официальный `client.txt`, Java 21+
и отдельное Python-окружение соседнего structura-py (библиотеки core и render):

```sh
../structura-py/.venv/bin/python ../structura-py/tools/minecraft/extract-object-models.py --swift-project "$PWD" --mappings /path/to/client.txt
python3 tools/minecraft/extract-young-models.py --mappings /path/to/client.txt
```

Инструмент проверяет SHA-1 JAR и mapping по установленному version metadata,
запускает Java в отдельном временном каталоге; миры не читает и не изменяет.
Генератор зависит только от библиотеки render, которая остаётся для сообщества.
Каталог фиксирует исходную позу, не анимацию и не все runtime-позы/слои игры.
Сохранённые Sitting кошки/попугая, Sitting/Sleeping/Crouching лисы, rest-поза летучей мыши,
блок в руках эндермена, открытие/крепление шалкера и имена Dinnerbone/Grumm проверяются
отдельным headless-инструментом; ему не нужен mapping-файл или Python-пакеты:

```sh
python3 tools/minecraft/extract-saved-poses.py --output /tmp/structura-new-pose-reference
```

Подготовка клиента/classpath, выбор локальных Java-инструментов и учёт процессов
семи pose/renderer-утилит общие — [client_probe.py](minecraft/client_probe.py).
Форматы результатов и проверки полноты остаются в самих утилитах.

Там же находятся проверка SHA-1/DataVersion и classpath для пяти утилит профилей
блоков: defaults, horizontal connections, stairs, circuits и chests. Они сохраняют
исходные JAR, три версии клиентов и собственные форматы результатов/отчётов.

Нужны установленный клиент 1.21.1 и Java 21+ с javac. Новый каталог получает
16 численных поз, матрицу native-слоя блока эндермена и отдельный NativeShulkerPoses.json:
101 положение крышки, три наклона головы и 18 матриц крепления.
NativeNamedPose.json содержит 12 случаев имени, 130 высот реестра и 15 матриц
LivingEntityRenderer для трёх yaw и пяти профилей высоты/scale. Сохраняются команда,
PID, cwd, логи и хэши. Оригинальный клиент не записывается;
подписи снимаются только у временной копии для model test doubles. Миры и окна
не открываются. Эти отсчёты не подтверждают другие позы или версию клиента.
Young generator перехватывает вершины реального `renderToBuffer` с `young=true`
через Java reflection/VertexConsumer без окна/OpenGL. 42 Ageable и две Llama иерархии
сохраняют head/body transforms для Swift poses/equipment; XCTest сравнивает
их вершины с независимо захваченным рендером. Java нужна только генератору.

Этап `scale()` каждого живого renderer снимается отдельно:

```sh
python3 tools/minecraft/extract-renderer-scales.py --output /tmp/structura-new-renderer-scales
```

Инструмент создаёт 82 renderer живых типов и две модели игрока их собственными
provider с контекстом только из моделей клиента и вызывает `scale()` для
перечисленных состояний: детёныш жителя/страйдера, `Invul` визера, `Size`
фантома и слизней. NativeRendererScales.json (84 записи) сравнивается со
Swift-размещением каждого вида в трёх yaw. Миры, окна и скачивания не нужны.
`extract-renderer-roots.py` тем же способом снимает всю цепочку собственных
`setupRotations` для кальмаров и фантома: NativeRendererRoots.json, 36 матриц.
`extract-sleeping-pose.py` снимает сдвиг к изножью, ветку сна `setupRotations` и
`scale()` для восьми профилей с четырьмя кроватями и без кровати, а также высоты
глаз 82 видов и 33 детёнышей: NativeSleepingPose.json, 120 матриц. Эти матрицы
сравниваются с миром Structura без отражения (−x, −z).

Синтетическая галерея (только новый каталог, существующий мир отклоняется):

```sh
python3 tools/minecraft/object-gallery.py --output /tmp/structura-object-gallery-new
./dev run --world /tmp/structura-object-gallery-new --no-cache
```

`minecraft/extract-entity-animations.py --mappings <client.txt> --output <новая-папка>`
снимает 37 игровых AnimationDefinition 1.21.1 и независимые кадры JVM, включая
процедурные Idle/Walk и корень Hurt/Death. Использует установленный проверенный
клиент без копии JAR, окон и симуляции мира; JVM ограничена 256 МиБ и двумя CPU.
`--mappings` указывает заранее разрешённый официальный client.txt; инструмент
ничего не скачивает. В проект входят только компактный каталог и численные fixtures.

`minecraft/extract-spawner-pose.py --output <новая-папка>` снимает трансформ
нулевой фазы самого renderer спавнера: 11 размеров семи видов, включая детёнышей.
Установленный signed-клиент 1.21.1; без мира, окна, mappings, копии JAR и загрузок.
Захват останавливается перед диспетчером модели; вращение и runtime-тики не имитируются.

## Block states и новые ресурсы

`extract-creative-catalog.py` извлекает настоящие вкладки Creative, их порядок,
значки/состав, default item tint и block → item из локального клиента 1.21.1 или
26.3. Java-проба и все её библиотеки берутся из установленного клиента; окно игры,
мир и сеть не используются. SHA клиента/источника, команды/PID/логи сохраняются
рядом с результатом. Результат можно добавить в локальный стек Resources:

```sh
python3 tools/minecraft/extract-creative-catalog.py --client /path/1.21.1.jar --output /tmp/creative-1.21.1.json --pack /tmp/creative-1.21.1.zip
```

В archive лежит `structura/creative_catalog.json` с `version`, `tabs`
(`id/name/icon/entries`), упорядоченным `search`, `itemTints` и `blockItems`.
Произвольные namespace и модовые вкладки проходят тот же вход; их точный состав
должен экспортировать среда соответствующего модлоадера. Vanilla-проба не запускает
моды и не объявляется экспортом произвольного modded-профиля. Без таких данных
редактор сохраняет модовые ресурсы в Other resources/Search с видимым ограничением.

`extract-block-states.py` запускает официальный `net.minecraft.data.Main --reports`
из проверенного по SHA-1 локального client JAR. `BlockStates.json` содержит 1060
блоков Minecraft1.21.1, их допустимые properties и default states. Генератор нужен
только разработчику:

```sh
python3 tools/minecraft/extract-block-states.py
```

Biome JSON/colormaps и bitmap font providers читаются из установленного JAR и
resource packs. Текстуры игры не распространяются. USDC конвертируется
системным `/usr/bin/usdcat`: ModelIO exporter не прошёл usdchecker по типам shader
inputs и metadata. В приложение не добавлен Python или внешний USD runtime.

`extract-legacy-states.py` запускает `ExtractLegacyStates.java` по SHA-1-проверенному
локальному client JAR. `LegacyStates.json` получен из BlockStateData и DataFixer Minecraft1.21.1 (до
DataVersion3955), затем проверен по каталогу свойств. 4048 numeric ID/metadata
записей; неизвестное не подменяется воздухом. LegacyContext и независимый fixture
проверяют 294 native-случая: листву, головы, distance и неполные парные блоки.
displayState использует 128 native-состояний неполных дверей/растений; головы без
NBT получают только нейтральный preview с сохранением исходных numeric-данных.
Внешний `../structura-py/tools/minecraft/extract-bedrock-states.py --swift-project /path/to/structura` воспроизводит `BedrockStates.json.gz` — 14215 состояний Bedrock1.21.0 (version18153475), полученных
из установленного PyMCTranslate367 через прежний bridge. 1504 записей требуют
контекста или меняют состояния: strict их отклоняет, allow-loss перечисляет
причины. Strict reverse использует только записи без потерь; allow-loss допускает
контекстные записи с диагностикой. Waterlogging хранится во втором слое.
Условия исходных переводных данных сохранены в Resources/Licenses/Amulet.txt
(Amulet Team License1.0.0, Required Notice: Copyright Amulet Team).

Внешний `../structura-py/tools/minecraft/extract-bedrock-history.py --swift-project /path/to/structura` строит `BedrockHistorical.json.gz`: 18 отдельных
схем 1.10–1.20.80 как deltas относительно 1.21.0, включая исчезнувшие состояния.
Внешний `../structura-py/tools/minecraft/extract-java-history.py --swift-project /path/to/structura` строит `JavaHistorical.json.gz`: 30 DataVersions
1.13–1.20.5, 14 deduplicated schemas, defaults/valid properties и перевод в3955.
Оба используют установленный PyMCTranslate367 через legacy bridge только при
разработке; runtime Swift читает собственные bounded gzip/JSON таблицы.
`LegacyEntityNames.json` хранит старые Java entity aliases. Объектное NBT
нормализуется кодом `LegacyObjectNBT`/`BedrockObjectNBT`, произвольные schemas
не объявляются переведёнными без потерь.

## Локальная Wiki

`python3 tools/minecraft/wiki-manifest.py --client /path/to/1.21.1.jar` сверяет
весь Bundle-инвентарь с установленным клиентом, сохраняя написанные статьи и ревью.
`--write` отказывается затирать назначенную редакторскую работу.

`python3 tools/minecraft/wiki-facts.py` читает числа и компоненты 1.21.1 через
установленные Java/javac и библиотеки клиента. Проверяет SHA клиента, не создаёт
мир/окно, ничего не скачивает; JVM ограничена 384 MiB и двумя процессорами.
Компиляция, чтение и sanity-проверка идут через общий runner; четыре компактных
результата остаются в `build/dev/wiki-native`, временные classes удаляются.
У блоков `lootTable` содержит фактическую ссылку реестра: настенный веер коралла,
например, использует таблицу обычного веера; отсутствие JSON по имени блока
не доказывает отсутствие дропа.

`python3 tools/minecraft/wiki-review-diff.py /path/to/candidate --base /path/to/base`
сравнивает два уже подготовленных выпуска без записи: ресурсы, рецепты,
изменённый текст/факты/ингредиенты и статьи для редакторского ревью.
При смене профиля повторного фактологического ревью требует весь новый выпуск.
Совпавшие ID не доказывают совпадения поведения; приёмки и runtime-sync нет.

## Native-углы жидкости

`python3 tools/minecraft/extract-fluid-corners.py --output build/dev/native-fluid-corners`
читает установленный 1.21.1 и вызывает настоящие методы gfu на виртуальной сцене:
water/lava, source/flow/falling, glass/ice/stone/slab/snow/chest и жидкость сверху.
SHA клиента проверяется; нужны уже установленные Java 21+ и javac. JAR используется
на месте без копии и удаления подписей; helper имеет собственный Java package.
JVM ограничена 256 МиБ и двумя CPU; временные classes удаляются. Нет мира, окна,
игрового tick и скачиваний. Итоговый JSON переносится в единственный fixture
Meshing/Tests/Fixtures/NativeFluidCorners1211.json; сборка его не перегенерирует.
Запуск должен занимать общий runner и проходить обычный бюджет 30/20 ГиБ.

## Native-свет частичных моделей

`python3 tools/minecraft/extract-model-lighting.py --output build/dev/native-model-lighting`
вызывает настоящие getQuadDimensions и AO 1.21.1 на заданных плоскостях полублока:
bottom/top, SkyLight/BlockLight, Y/Z-градиент и постоянное поле. Результат в шкале
lightmap 0…240 сохраняется один раз в Meshing/Tests/Fixtures/NativeModelLighting1211.json.
Порядок четырёх углов native отличается от ModelGeometry; тест учитывает его явно.
Ограничения установки, SHA, Java, памяти, окна и отсутствия копии JAR те же,
что у native-углов жидкости. Источник native luminance для всех состояний —
`extract-block-support.py --java-bin /usr/bin --output Modules/Engine/Formats/Sources/JavaBlockSupport.json.gz`;
используются только уже установленные клиенты.
