# Разработка

Правила — [AGENTS](../AGENTS.md), владельцы — [архитектура](architecture.md), очередь —
[план](plan.md). Перед UI-правкой — [каноны](ui.md).
Xcode 27.0, Metal Toolchain 27A266a, Swift 6.4, SDK 27.0; macOS 27.0.1, Apple M4 Pro.
Работаем в текущей ветке; чужие изменения и submodules сохраняем.

| Задача | Команда из корня |
|---|---|
| Запуск / упаковка | `./dev run` / `./dev package` |
| Debug / Release | `./dev build` / `./dev release` |
| Конкретный сценарий | `./dev test opening` / `./dev test ClassName` |
| Карты / запись / правка | `./dev test maps` / `./dev test save` / `./dev test editing` |
| Профили, черновики и lifetime | `./dev test players` |
| Вкладка Search, объекты и инвентари | `./dev test search` |
| Немедленная реакция команд и диагностика | `./dev test responsiveness` |
| Короткий контур данных и Save | `./dev test fast` |
| Контракты правок, Save и поздних ответов | `./dev test contracts` |
| Архитектура и инструменты | `./dev check --quick` |
| Компилятор + инструменты + весь Debug | `./dev check` |
| Весь Debug, Release, ASan последовательно | `./dev full` |
| План команды без исполнения | `--dry-run` для build/test/check/full |
| Текущий или последний прогон | `./dev status` |
| Карта / один владелец / показатели | `./dev map` / `./dev map Maps` / `./dev health` |
| Решения / поиск по их тексту | `./dev decisions` / `./dev decisions loadUnaligned` |
| Release-измерения | `./dev perf run --output <новая-папка> --derived build/dev/derived/performance` |

Тестовый bundle Xcode линкует тот же пакет самостоятельно; Launcher не запускается.
`./dev test Minecraft WorldModel Concurrency Formats` проверяет чистые модули без приложения;
классы и смешанные группы автоматически направляются в свой набор;
`test all`, `check` и `full` включают и пакетные, и Xcode-тесты.
Пакетные классы находятся по путям test targets в Package.swift, включая Features/Tools и вложенные каталоги.
При одинаковом имени у двух пакетных классов указывать `TargetTests.ClassName/method`.
Имя владельца с test target выбирает пакет, а имя класса — конкретный набор:
`Document` и `DocumentTests` различаются. Для Save/Undo нужны также соседние Xcode-сценарии
из карточки владельца; `--dry-run` показывает оба маршрута. В отчётах build/dev/runs:
команда, PID, HEAD, SHA-256 фактических файлов, лог, длительность, XCTest summary,
.xcresult. Незавершённый или изменившийся во время прогона снимок не считается готовым.
При падении имена тестов и краткие причины выводятся перед концом лога;
полные ошибки остаются в run.json, .xcresult и исходном логе.
Одновременный dev-прогон блокируется. Отмена останавливает дочерний процесс.
`perf` код 2 означает недостаточно данных, не зелёную проверку ускорения.

## Цикл изменений

Конечный блок → ревью и целевые проверки → неизменный снимок → нужные полные
наборы один раз → результат и коммит. Во время ожидания не расширять рефакторинг.
Повтор имеет конкретную причину; после восстановления контекста продолжать
существующий процесс. Окна без разрешения не запускать, мир A не изменять.
Debug/Release обязательны для открытия/карт/отмены, полный перенос — также ASan.
[Подробный цикл](dev/verification.md).

`contracts` проверяет последовательности правок простой моделью, позднее чтение
профиля управляемыми gates и результат Save независимым Python-читателем NBT.
Окно, клиентский JAR и Metal device этим сценариям не нужны. Независимый Save также
входит в `test all`, `check` и каждую конфигурацию `full`.
[Сценарии и границы](dev/contracts.md).

## Запуск, профиль, поставка

`Structura.command` открывает упакованное приложение. `./dev run` сначала собирает текущие исходники и открывает полученное приложение, поэтому требует разрешения на окно. Обычный Run — Release.
[Подробные команды](guide/launch.md), [замеры](../measurements/README.md).
Time Profiler: открытие cold/warm и правка; Metal System Trace: готовый кадр R512.
CPU/GPU, время первого/точного кадра и память измерять на одном сценарии и машине.
Сравнение скорости использует независимые процессы, одинаковые fixtures и состояние
кэша; один процесс с тремя образцами даёт описательные медианы, не доказательство.

`tools/package-check.py` проверяет распакованный выпуск без установленного
Python/Xcode через batch; сверяет BuildInfo.json и права bundle — [0088](decisions/0088-local-package-provenance.md).
Подпись Developer ID, macOS 15 и Minecraft требуют
отдельного окружения. Инструменты извлечения — [Tools](../tools/README.md).

libs/structura-core и libs/structura-render — отдельные Python-репозитории сообщества.
Приложение от них не зависит. requirements-dev.txt нужен для повторного извлечения;
их проверки выполняются отдельно в своих репозиториях, версии — в pyproject.toml.
canonical остаётся набором тестовых структур, архивы — только исторические сведения.

Git pre-commit выполняет только быстрые проверки (~4 s); полный набор запускается
по конечному блоку. Список владельцев строится из Package.swift. После изменения манифеста или решений
выполнить `python3 tools/agent-map.py --write`: команда обновляет и [индекс решений](decisions/README.md).
`./dev map <Владелец>` дополняет карточку живым списком файлов, типов и строк по Package.swift;
инвентарь ограничен 3 КБ, крупнейшие файлы идут первыми. Карточки не длиннее 40 строк; plan.md — до 60 строк, только очередь и условия.
`health` даёт кандидаты, требующие чтения кода, а не приказ удалить или объединить.
Для нового кода настроен swift-format (160/4); массового переоформления нет.

Большие замеры карт запускаются явно в Release: `STRUCTURA_PERFORMANCE=1 ./dev test MapReuseMeasurementsTests MapProjectionPerformanceTests MapInteractionPerformanceTests MapSourceAuditTests/testMeasureInitialSideMapStages MapTextureUpdateTests/testR32ChunkUpdatePreparationAndGPUReadbackMeasurement --configuration Release`. Это отдельные описательные замеры; короткие проверки корректности карт и текстур остаются в обычном наборе.
