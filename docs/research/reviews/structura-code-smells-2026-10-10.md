Исследование. Выводы требуют сверки с текущим кодом и замерами; действующее — [продукт](../../product/README.md).

# Ревью кода Structura: переусложнение, костыли, недоделки — 10 октября 2026

## Что проверено и что нет

**Проверено.** Рабочее дерево `~/Projects/mc/structura` на 10.10.2026: HEAD `4a2f018` (на два коммита впереди `origin/main`) плюс незакоммиченная правка `swiftmetal/README.md`.

- Swift: 449 файлов, 36 911 строк в `swiftmetal/Sources`. Целиком прочитаны `EditorSession`, `EditingSession`, `MetalViewport`, `ApplicationExit`, `Launcher`, `WorkspacePreferences`, `DocumentSave`, `DocumentWorkspace`, `WorkScheduler`, `WorkPool`, `LatestTask`, `InputQueue`, `DeferredWork`, `LaunchOptions`, `NBT`, `HistoryDatabase`, `MapFilter`, `MaterialCategories`, `FlightCamera`, `ViewportKey`, `DurableFile`. Частично: первые 460 строк `MetalRenderer`, 120 строк `Terrain.metal` и ещё около 40 файлов. По всем файлам искал по шаблонам: `try?`, строки-маркеры, магические числа, повторы, `sleep`, переменные окружения.
- Тесты: 199 файлов, 25 820 строк, 1 032 теста. Читал имена и шаблоны, несколько файлов целиком.
- `swiftmetal/Tools`, скрипты сборки, git, документация.
- `libs/structura-render` — только поиск по шаблонам. `libs/structura-core` — что осталось из ревью от 03.10.

**Не проверено.** Приложение не собиралось и не запускалось, тесты не гонялись: здесь нет Xcode. Всё ниже получено чтением кода. Где вывод требует запуска, это сказано прямо. Номера строк даны по коммиту `4a2f018`.

Находки из `theory/ux-ui-audit-2026-10-04.md` и устройство карт из `theory/map-module.md` здесь не повторяются, на них только ссылки.

**Попутно.** Папка `~/Projects/dev/mc/structura`, подключённая к сессии сначала, пустая. Проект лежит в `~/Projects/mc/structura`.

## Как читать

У каждой находки есть номер, чтобы на неё можно было сослаться при исправлении. Метки:

- **баг** — вероятно неверное поведение;
- **костыль** — обход вместо решения;
- **дубль** — одно знание записано в нескольких местах;
- **сложно** — переусложнение;
- **недоделка** — брошено на полпути;
- **узко** — работает только в частном случае;
- **строки** — логика опирается на текст, а не на типы.

Пути даны от `swiftmetal/Sources/`, если не указано иное.

## 0. Главное, по убыванию пользы

| № | Что | Почему это первым |
|---|---|---|
| C1 | Сохранение решает, чистить ли бэкапы, по тексту `"Saved"` | смена формулировки молча ломает очистку |
| E1 | Три разных списка контейнеров; ёмкость `hopper_minecart` = 27, `crafter` = 27 | неверные данные в инвентаре |
| B8 | Выход через `_exit(0)` без `shutdown()` | теряются кэш и журнал, в будущем — любые отложенные записи |
| F7 | `DurableFile.write`: rename раньше `F_FULLFSYNC` | при отключении питания можно получить недописанный файл |
| I1 | Ошибки чтения бэкапов и таблиц глотаются `try?` | пользователь видит «бэкапов нет» вместо «бэкап повреждён» |
| D1 | Границы мира записаны около 30 раз, и записи расходятся | координата проходит в одном месте и отвергается в другом |
| F1 | Девять служебных ключей `Structura*` в файлах пользователя, включая абсолютный путь | утечка пути при публикации, мусор в чужом формате |
| J1 | Smoke-сценарии вшиты в `tick` и `open` приложения | тестовая логика в каждом кадре продукта |
| A1 | `EditorSession` — сразу приложение, документ и мастерская | отсюда A2, B1 и B7 |
| B1, B2 | Ручные тикеты после каждого `await`; свой планировщик поверх GCD | основной источник сложности асинхронного кода |
| K1 | Границы слоёв проверяет регулярками скрипт на 282 строки | компилятор сделал бы это сам и точно |
| H1, H5 | Восемь копий LRU-кэша; код карт вырос после аудита, который предлагал его сократить | память и сложность растут без общего бюджета |

## 1. Архитектура приложения

**A1. `EditorSession` — одновременно приложение, документ и мастерская** · сложно
- Где: `App/EditorSession.swift:14–93` (79 хранимых свойств), `:70–77`; `App/StructureWorkshop.swift:97–98`; `App/IndividualWorkspace.swift:72–79`; `App/IndividualSession.swift:302–320`.
- Что: один класс держит окно, заголовок, статусные строки, загрузку, камеру, карты, игроков, инспекцию, smoke-проверки, выход и мастерскую. Мастерская — второй экземпляр того же класса с флагом `isWorkshop` и слабой ссылкой `applicationSession`. Общие вещи достаются через `applicationRoot`, а во вьюхах стоят проверки `session !== session.applicationRoot`.
- Совет: разделить на `AppSession` (выход, мастерская, Individual, Issues, настройки, каталог миров) и `DocumentSession` (документ, камера, карты, сцена). Мастерская станет вторым `DocumentSession` внутри `AppSession`, без флага.

**A2. Дочерним объектам передают их же владельца** · сложно
- Где: 133 вызова вида `x(in: session)` и `(in: editing)`. Например, `entityTransform.cancel(in: self)` (`EditorSession.swift:703`, `:708`, `:711`), `IndividualSession.choose(_:kind:in:)`, `EditorCommand.perform(in:)`.
- Что: подобъект хранится в `EditorSession`, но для работы получает сам `EditorSession`. Это циклическая зависимость, замаскированная под параметр. Каждый метод заново проверяет `session.editing === editing` и `session.toolWorkspace == …`.
- Совет: при создании давать подобъекту узкий протокол того, что ему нужно (документ, выбор, статус). Проверку «я ещё актуален» держать в одном месте (см. B1).

**A3. Две системы наблюдения** · недоделка
- Где: `ObservableObject` и `@Published` остались в `MapPlaneSession`, `ProjectionSession`, `PlayerSession`, `ObjectSearchSession`, `IssueLog`, `CursorPreview`. Ручной `objectWillChange.send()` — в `PlayerSession.swift:55`. Остальное на `@Observable`.
- Что: PLAN называет Observation унифицированным, но шесть классов остались на старом механизме и закреплены в `architecture-baseline.json`.
- Совет: перевести их на `@Observable`, убрать `@ObservedObject` во вьюхах и строку из baseline.

**A4. Диалоги создаются внутри модели** · сложно
- Где: `EditorSession.swift:316–324` (NSAlert с NSPopUpButton для региона Litematic), `:771–775` (Save / Don't Save), `:386–446` (NSOpenPanel), `EditingSession.swift:486–490`.
- Что: модель документа зависит от AppKit, и такие ветки проверяются только через окно.
- Совет: модель возвращает «нужен выбор из регионов [...]» или «есть несохранённое», а диалог показывает слой интерфейса через `WindowDialogs`.

**A5. Восемнадцать параметров открытия и свойство с побочным эффектом** · сложно
- Где: `App/DocumentWorkspace.swift:36–39` — `open(input:draftDirectory:region:paletteIndex:assets:packs:preparedMaterials:device:openedAt:setup:cache:maps:preferences:issues:dialogs:loading:progress:publish:changed:)`. Там же `:21–34`: вычисляемое `var editing` создаёт `EditingSession` при первом чтении. `EditingSession.init` записан одной строкой в 451 символ (`EditingSession.swift:96`).
- Совет: неизменные зависимости собрать в `DocumentEnvironment`, параметры запроса — в `OpenRequest`. `editing` создавать в `init` или объявить `lazy var`.

**A6. Состояние экрана хранится готовым текстом** · строки
- Где: `EditorSession.swift:19–36` (`status`, `details`, `coordinates`, `title`), `show(_:)` на `:457–478`; `statusModel.message` и `fileMessage` — 105 обращений в App, из них 24 в `EditingSession`.
- Что: статус — уже готовая английская фраза, а другой код потом эту фразу разбирает (C1–C4).
- Совет: состояние держать типом (`OpeningState`, `TerrainStatus { loaded, requested, errors }`), текст строить во вьюхе.

## 2. Асинхронность, отмена, тикеты

**B1. Ручные тикеты актуальности повсюду** · сложно
- Где: около 300 упоминаний `ticket` и 136 вызовов `accepts(`. В одном `EditorSession.open` проверка `ticket == generation, !Task.isCancelled` повторена восемь раз (`:165–251`), в `confirmClose` — пять раз (`:761–799`). Свои счётчики есть в `EditorSession` (`generation`, `documentGeneration`), `MapSession` (`epoch`, `mapTicket`, `documentRevision`), `EditingSession` (`clipboardTicket`, `previewTicket`), `IndividualSession`.
- Что: каждая асинхронная операция сама решает, не устарела ли она, и проверяет это после каждого `await`. Одна пропущенная проверка — и поздний результат перепишет новый.
- Совет: один примитив «операция владельца». Новый запуск отменяет предыдущий, результат применяется через `apply { }`, который сам проверяет актуальность. `LatestTask` уже почти такой: довести его и заменить им ручные счётчики. Повторяющиеся `guard` вынести в `isCurrent(ticket)`.

**B2. Собственный планировщик поверх GCD и Swift Concurrency** · сложно
- Где: `Execution/WorkScheduler.swift` (218 строк), `WorkPool.swift`, `DeferredWork.swift`; в `architecture-baseline.json` пулы создаются в 24 файлах.
- Что: приоритеты, «полосы», круговой порядок `[.interactive, .foreground, .interactive, .foreground, .maintenance]` (`:58`), лимиты на клиента, метрики и профилирование — всё под одним замком. Выборка для метрик идёт по первому байту UUID: `id.uuid.0 & 63 == 0` (`:116`). Принудительное разворачивание `clients[…]!` — 14 раз. Работа выполняется на потоках GCD, а не в `Task`, поэтому `Task.isCancelled` её не видит, и пришлось тянуть замыкание `check` (B5).
- Совет: свести пул к тонкой обёртке «не больше N одновременно» — actor-семафор или `TaskGroup` с ограничением. Приоритеты передавать через `TaskPriority`, метрики вынести в отдельный декоратор. Тогда отмена заработает штатно.

**B3. Два одинаковых `Ticket` и API, который игнорирует аргумент** · баг-риск
- Где: `Execution/LatestTask.swift:4–7` и `Execution/InputQueue.swift:4–7` — одна и та же структура. `InputQueue.swift:31–35`: `send(_:process:finished:)` принимает обработчик при каждом вызове, но использует его только при первом запуске очереди (`if task == nil { start(process: …) }`).
- Что: если во второй раз вызвать `send` с другим `process`, молча выполнится старый.
- Совет: передавать `process` в `init` очереди. `Ticket` оставить одним общим типом.

**B4. `Task.detached { try await files.run { … } }`** · костыль
- Где: `Document/DocumentSave.swift:13`, `:46`, `:54`, `:70`, `:73`, `:76`, `:83`, `:93`, `:96`; `Document/WorldDocument.swift:144`.
- Что: `files.run` и так уводит работу в пул. Обёртка `Task.detached` добавляет лишний переход и теряет приоритет и отмену. В той же функции часть вызовов идёт без обёртки (`:33`, `:110`), а часть — через `Task.detached`, но без пула (`:13`, `:93`).
- Совет: везде писать просто `try await files.run { … }`.

**B5. Опрос отмены по маске индекса** · дубль
- Где: 76 мест вида `if i & 4095 == 0 { try check() }` (SpatialAnalysis — 9, StructureAnalysis — 7, StructureEnvelope — 6, PlacementCleanup — 6 и другие). Замыкание `check: () throws -> Void` протянуто через 113 сигнатур.
- Совет: тип `CancellationProbe` с `mutating func tick()`, который сам считает шаги и проверяет раз в N. После B2 можно просто вызывать `try Task.checkCancellation()` в тех же местах.

**B6. Дебаунс через `Task.sleep` с разными паузами** · дубль
- Где: `App/SceneInspection.swift:40` (33 мс), `App/InventoryGridPanel.swift:151` (35 мс), `App/ResourcePicker.swift:71` (60 мс), `App/ResourceBrowserSession.swift:76` (60 мс), `App/IndividualCatalog.swift:122` (60 мс), `Streaming/MapSurfaceHistory.swift:16` (200 мс).
- Совет: один `Debouncer(interval:)` и именованные интервалы.

**B7. У каждой части своя остановка, и списки расходятся** · дубль, баг-риск
- Где: в `EditorSession` метод `stop()` (`:740–758`) и `retireDocument()` (`:284–307`) — два почти одинаковых списка из 10–12 вызовов, плюс `shutdown(drainRendering:)` (`:806–822`). В `EditingSession` — `finish`, `retire`, `pauseBackgroundWork`, `cancelBackgroundWork` (`:616–663`).
- Что: новую подсистему нужно не забыть добавить в три-четыре списка.
- Совет: протокол `Retirable { func retire() async }` и массив владельцев. Один путь остановки с параметром «ждать или нет».

**B8. Выход через `_exit(0)`** · костыль, баг-риск
- Где: `App/ApplicationExit.swift:14`, `:57–64`; `App/Launcher.swift:59` (закрытие окна вызывает `quit(save: false)`).
- Что: `quit(save: false)` вызывает `stop()` и сразу `_exit(0)`. `shutdown()` не выполняется: нет `cache.flush()`, не дописывается асинхронная очередь журнала диагностики (`WorldIO/ActionJournal.swift:95`), не срабатывают обработчики завершения AppKit. Сейчас так теряются кэш местности и диагностика. Любая будущая отложенная запись потеряется так же.
- Совет: в `applicationShouldTerminate` возвращать `.terminateLater`, дождаться `shutdown(drainRendering: false)` с таймаутом и вызвать `reply(toApplicationShouldTerminate: true)`. Требование «выходить мгновенно» выполняет таймаут, а не обход завершения.

## 3. Логика на строках

**C1. Решение по тексту метки `"Saved"`** · баг-риск, строки
- Где: `Document/DocumentSave.swift:19` — `if result.label == "Saved" { persistence.schedulePrune(…) }`. Сама метка задаётся на `:91` (`"Saved"` или `"Saved; recovery journal retained"`); ещё один вариант — `App/EditingSession.swift:241`.
- Что: стоит поменять формулировку, и очистка старых бэкапов перестанет запускаться (или начнёт запускаться не тогда).
- Совет: в `DocumentChange` добавить `outcome: enum { saved, savedJournalRetained, noChanges, … }`, а текст строить из `outcome` во вьюхе.

**C2. Режим вращения определяется по символу «·» в подписи** · костыль
- Где: `App/PlacementGizmoDrawing.swift:26`, `:91` — `ring.label.contains("·")` решает, свободное вращение или шаг 90°.
- Совет: поле `ring.snap: Bool` или `RotationMode`.

**C3. Список ограничений — одновременно сообщение и ключ** · строки
- Где: `Geometry/EntityShape.swift:20`, `Geometry/EntityPreview.swift:25` — `mesh.limitations.contains("Entity: " + id)`. Тот же массив показывается пользователю в `WorldIO/ModelExport.swift:64`.
- Совет: `limitations: Set<MeshLimitation>` с вариантами `entity(String)` и `state(BlockState)`, а текст — при показе.

**C4. Имя документа достают из заголовка окна** · костыль, дубль
- Где: `App/EditorSession.swift:265`, `App/InventoryDataCopy.swift:38`, `App/IndividualSession.swift:100` — `title.replacingOccurrences(of: " — Structura", with: "")`.
- Совет: хранить `documentName`, а `title` вычислять из него.

**C5. Логика по видимым заголовкам разделов** · строки
- Где: `App/DataWorkspace.swift:80` (`$0.title == "Equipment"`), `Document/NBTSections.swift:31–32` (`title == "Display"`, `"Trades"`).
- Совет: идентификатор раздела сделать enum, заголовок — его свойством.

**C6. Отсутствующая колонка закодирована строкой в поле дайджеста** · костыль
- Где: `Document/WorldGrowth.swift:4–11` — `Data("Structura absent column v1:\(version)".utf8)` и обратный разбор по префиксу. Используется в `DocumentSave.swift:42`, `WorldIO/DocumentPersistence.swift:50–54`, `:128`, `WorldIO/WorldSavePlan.swift:85`.
- Совет: `enum SourceDigest: Codable { case hash(Data), absent(version: Int) }`.

**C7. Строковые маркеры вместо enum** · строки
- Где: `App/ResourcePicker.swift:32`, `:79` (`kind == "block"`, `identifier.contains("[")`); `App/IndividualCatalog.swift:84` (`search.contains(":")`); `App/IndividualSession.swift:40`, `:92`, `:145` (`source = "Catalog"`), `:143` (ключ кэша `kind.rawValue + ":" + identifier + ":" + version`); `EditorSession.swift:717` (`inventoryKey: "Inventory"`); `EditingSession.swift:83` (`allowedStates: [String: [String: Set<String>]]`).
- Совет: enum для вида ресурса и для источника; ключ кэша — структура с `Hashable`.

**C8. SQL собирается интерполяцией** · костыль
- Где: `WorldIO/LegacyProjectImport.swift:20`, `:28–29` (ручное экранирование `'` → `''`), `:58`; `WorldIO/JournalHistory.swift:112`, `:114`, `:116`, `:119`.
- Что: сейчас подставляются только числа и проверенный hex, поэтому уязвимости нет. Но первое же строковое поле её создаст.
- Совет: всегда `sqlite3_bind_*`. Заодно см. F5 про три обёртки SQLite.

**C9. Отображаемое имя из идентификатора — пять реализаций** · дубль
- Где: `Document/ObjectNames.swift:7`, `App/ResourceBrowserSession.swift:15`, `App/MaterialChoices.swift:18`, `Resources/ResourceGuide.swift:59`, `Tools/ObjectSearch.swift:38`, `:42`. Везде `replacingOccurrences("_", " ")` и своё `capitalized` или `lowercased`.
- Совет: одна функция в `ObjectNames`.

**C10. Разбор чисел с типографским минусом — дважды** · дубль
- Где: `App/WorkspaceSheets.swift:45`, `Document/NBTOutline.swift:159`.
- Совет: общий `NumberInput.parse`.

## 4. Магические числа и константы-близнецы

**D1. Границы мира записаны около 30 раз, и записи расходятся** · дубль, баг-риск
- Где: `Model/BlockSelection.swift:37–39`, `Model/EntityPose.swift:15–16`, `Model/PlayerData.swift:16`, `WorldIO/WorldStart.swift:23–24`, `:56`, `Geometry/BlockRay.swift:131`, `Diagnostics/CrashReportHints.swift:67`, `App/WorkspaceSheets.swift:46–47`, `App/ActionBar.swift:115`, `App/MapSession.swift:359`, `:381`, `:447`, `App/MapMiniNavigation.swift:26`, `App/EditingCreation.swift:36`, `App/EditingPlacement.swift:5`, `App/PlacementGizmo.swift:189`, `Formats/LitematicFormat.swift:206`, `Formats/EntityTree.swift:55`, `Formats/LegacySection.swift:48`, `:52`, `WorldIO/LegacyHistoryImport.swift:40`, `Tools/BatchRequest.swift:74`, `Document/NBTFieldRule.swift:15–16`, `Tools/LaunchOptions.swift:47`.
- Что: где-то `<= 30_000_000`, где-то `< 30_000_001`. Для Y встречаются `< 2048`, `(-2048...2047)`, `<= 2048` и `y + 1.62 < 2048`. Позиция, допустимая в одном месте, отвергается в другом.
- Совет: `enum WorldLimits { static let horizontal = -30_000_000...30_000_000; static let vertical = -2048..<2048; static func contains(_:) }` и только он.

**D2. Упаковка позиции квада — девять копий в двух языках** · дубль
- Где: `x | (y + 2048) << 8 | z << 24` и обратный разбор: `Geometry/TerrainMesher.swift:135`, `:207`, `Geometry/QuadMerge.swift:18`, `:39`, `Geometry/SurfaceMesh.swift:128`, `Geometry/PreviewBlocks.swift:33`, `Cache/TerrainPacketCodec.swift:98`, `Resources/ObjectQuad.swift:22`, `Rendering/Terrain.metal` (`terrainVertex`).
- Совет: `struct PackedPosition` с `init(x:y:z:)` и свойствами `x`, `y`, `z` в Swift, а для Metal — общий C-заголовок с теми же сдвигами (см. G3).

**D3. Целевая версия 1.21.1 (DataVersion 3955) вписана литералом** · дубль, узко
- Где: `Tools/BatchRequest.swift:60–61`, `Tools/EntityTransformPlan.swift:20`, `App/DataWorkspace.swift:139`, `App/ClipboardPanel.swift:17` (и текст «Upgrade to Java 1.21.1»), `App/StructureWorkshop.swift:27`, `App/IndividualSession.swift:137`, `Model/JavaWriteSupport.swift:4–5`; тексты в `App/EditingAvailability.swift:8`, `:18`; `MinecraftClient.preferredVersion`.
- Совет: `enum MinecraftTarget { static let dataVersion = 3955; static let name = "1.21.1" }`. Переход на следующую версию станет правкой одной строки.

**D4. Чтение DataVersion мира — копипаста с двойным `?? 3955`** · дубль
- Где: `App/StructureWorkshop.swift:27` и `App/IndividualSession.swift:137` — одно и то же выражение `try version ?? world.map { try WorldMetadata.read(…)["Data"]?["DataVersion"]?.integer ?? 3955 } ?? 3955`.
- Совет: `WorldMetadata.dataVersion(of:) -> Int?` и одно значение по умолчанию.

**D5. Лимит «64 MiB» и чтение файла с проверкой размера — семь копий** · дубль
- Где: `64 << 20` встречается 19 раз. Цепочка «проверить размер → прочитать → проверить ещё раз» повторена в `App/EditorSession.swift:311–313`, `WorldIO/StructureSource.swift:18–20`, `WorldIO/StructureConversion.swift:13`, `WorldIO/FragmentLibrary.swift:57`, `:107`, `Formats/StructureFormat.swift:8–9`.
- Совет: `BoundedFile.read(_ url:, limit:)`, а все лимиты собрать в `enum IOLimits`.

**D6. Скорость полёта, чувствительность мыши, пороги жестов** · дубль
- Где: `App/MetalViewport.swift:248`, `:349–350` (`min(1024, …)` и `max(4, …)` три раза), `:276` (порог перетаскивания 4 px); `App/FlightCamera.swift:17` (0.16), `:31` (×4 и 0.05); `App/EditorSession.swift:630`, `:637–638`, `:644`, `:648–649` (1.8, 3, 89, 12, 30, 8).
- Совет: константы в `FlightCamera` (`speedRange`, `sensitivity`) и методы `faster()`, `slower()`.

**D7. Число кадров «в полёте» разбросано по коду** · дубль
- Где: `Rendering/MetalRenderer.swift:101` (`freeSlots = [0,1,2]`), `:80` (`[0,1]`), `:152`, `:163`, `:178`, `:183` (`0..<3`), `:187` (`0..<2`), `:307` (`modelInFlight < 2`); `App/MetalViewport.swift:37` (`maximumDrawableCount = 3`).
- Совет: `static let framesInFlight = 3` и `modelFramesInFlight = 2`.

**D8. Эвристика начала координат структуры — дважды** · дубль
- Где: `WorldIO/StructureSource.swift:26` и `Geometry/SurfaceMesh.swift:57` — `size.y > 2048 ? -2048 : size.y > 320 ? -64 : 0`.
- Совет: одна функция `StructurePlacement.defaultOrigin(size:)`.

**D9. Тип тега NBT — голым числом** · строки
- Где: `.list(type: 10, …)` — 67 раз, а также `type: 8`, `type: 9`, `.tag == 3`, `== 6`, `type == 9` в `Formats/NBTReader.swift:26`, `:44`, `:48`, `Formats/EntityTransform.swift:32`, `Formats/BedrockFormat.swift:30`, `Formats/EntityCopy.swift:41`. Чтобы прочитать сущности, их девять раз заворачивают в список прямо на месте: `WorldEntity.read(.list(type: 10, [x]))` (например, `EditorSession.swift:680`, `Formats/EntityTransform.swift:14`, `Geometry/SurfaceMesh.swift:92`).
- Совет: `enum NBTTag: UInt8 { case byte = 1, … }`, конструктор `.compounds([NBT])` и `WorldEntity(nbt:)`.

**D10. Тип сжатия чанка — тоже число** · строки
- Где: `WorldIO/AnvilReader.swift:44–57` (`1...4`, `windowBits: 31` и `15`); `Formats/BinaryInput.swift:70` (`windowBits: 47`).
- Совет: `enum ChunkCompression: UInt8 { case gzip = 1, zlib, none, lz4 }`, а у `Inflater` — режимы `.gzip`, `.zlib`, `.auto`.

## 5. Знание о Minecraft: зашито в код и разъехалось

**E1. Три списка контейнеров, и они не совпадают** · баг
- Где: `Document/InventoryEditing.swift:6` (есть `chest_minecart` и `hopper_minecart`, нет `crafter`), `Geometry/MapFilter.swift:34–35` (есть `crafter`, нет вагонеток), `Geometry/MaterialCategories.swift:45–47` (поиск по подстрокам).
- Что: `InventoryEditing.capacity` (`:18–26`) вернёт для `hopper_minecart` 27 слотов вместо 5, для `crafter` — 27 вместо 9. Шаблон Individual для `crafter` не получит `Items` (`Tools/IndividualTemplate.swift:27`).
- Совет: одна таблица `ContainerKind { id, slots }`. Лучше генерировать её тем же экстрактором, что и остальные таблицы в `Tools/extract-*.py`.

**E2. Тип блока по суффиксу имени — копии одного знания** · дубль, узко
- Двери: три одинаковых `guard state.name.hasSuffix("_door"), half == "lower" …` в `Geometry/PlacementAnalysis.swift:30`, `Geometry/PlacementCleanup.swift:66`, `Geometry/StructureAnalysis.swift:284`.
- Брёвна: `Geometry/GroundSeparation.swift:50` повторяет `BlockTraits.log` (`Resources/BlockTraits.swift:33`).
- Таблички: `Formats/BlockEntityType.swift:13–14`, `Formats/BedrockObjectNBT.swift:88–89`, `Formats/LegacyObjectNBT.swift:45–46`, `Geometry/BlockObjectDetails.swift:39`, `Geometry/SignText.swift:7`.
- Транспорт: `Tools/IndividualEntityGroup.swift:12`, `Geometry/ObjectMesher.swift:60`, `Geometry/EntityAppearance.swift:13–17`.
- Категории: `Geometry/SelectionProjections.swift:124–130`, `Geometry/StructureAnalysis.swift:139` (`contains("stone")` ловит и `redstone_*`), `Geometry/MaterialCategories.swift:51–57`.
- Совет: всё знание о классификации держать в `BlockTraits` и `EntityTraits` (теги там уже есть), остальные места вызывают их. Где у ванили есть теги (`minecraft:doors`, `minecraft:logs`, `minecraft:signs`), опираться на теги, а не на суффиксы.

**E3. Тип блочной сущности угадывается** · узко
- Где: `Formats/BlockEntityType.swift:8–21` — для неизвестного блока возвращает в качестве id его собственное имя. Таблиц алиасов старых имён три, и они пересекаются (`Music`, `EnchantTable`, `MobSpawner`): `BlockEntityType.swift:4–6`, `BedrockObjectNBT.swift:87`, `LegacyObjectNBT.swift:42`.
- Совет: таблицу «блок → тип блочной сущности» из реестра 1.21.1 выгружать тем же экстрактором; алиасы держать в одной таблице.

**E4. Материалы местности — ручные исключения вместо моделей** · узко, костыль
- Где: `Resources/Materials.swift:133–177`. Ручные ветки для `snow_block`, `grass_block`, `mycelium`, `podzol`, `_log`, `_leaves`. Цвета листвы зашиты (`:143–144`), хотя рядом есть `BiomeColors`. Цвет воды `0xffe46e3f` записан дважды (`:146`, `:161`). Текстура подбирается угадыванием: `stem`, `stem + "s"`, `stem + "_planks"` (`:171–175`). Тонировка травы — по `name.contains("grass")` (`:165`).
- Что: рядом с `BlockModelLoader` живёт второй, эвристический путь выбора граней. Моды и ресурс-паки с другими именами получат не те текстуры.
- Совет: грани брать из блок-моделей (они уже загружаются), тонировку — из `tintindex` модели и `BiomeColors`. Ручной список оставить только для жидкостей.

**E5. Виды существ, варианты и масштабы — в коде** · узко
- Где: `Geometry/MapFilter.swift:59–66` (списки враждебных, нейтральных и мирных мобов), `Geometry/EntityAppearance.swift:25–49` (варианты кошек и лошадей, масштаб гаста и другие).
- Совет: генерировать эти таблицы тем же экстрактором, что `ObjectModels.json`, или хотя бы вынести их в JSON рядом.

**E6. Два ключа на одно поле NBT — 24 места** · дубль, узко
- Где: `(stack["count"] ?? stack["Count"])` в `Tools/InventoryItemCopy.swift:17`, `Tools/IndividualTemplate.swift:65`, `App/InventorySlotSession.swift:106`, `App/IndividualCountInput.swift:41`, `App/IndividualSession.swift:29`, `App/IndividualTemplatePanel.swift:57`, `Document/InventoryEditing.swift:13`. `Item ?? item` — ещё семь мест. Кроме того: `palette`/`Palette`, `data`/`BlockStates`, `sections`/`Sections` (`WorldIO/AnvilReader.swift:87`, `:98–99`), `patterns`/`Patterns`, `IsBaby`/`is_baby`, `Small`/`small` (`Geometry/EntityAppearance.swift:51–53`).
- Что: старая и новая схема (до и после 1.20.5) смешаны без учёта версии. `Item` у выпавшего предмета и `item` у `item_display` — разные сущности, но читаются одним выражением.
- Совет: адаптер схемы по DataVersion — `ItemStack(nbt:dataVersion:)`, `ChunkLayout(dataVersion:)`. Остальной код видит одну модель.

**E7. Статусы чанков, вероятно, не покрывают 1.13** · баг, проверить
- Где: `WorldIO/AnvilReader.swift:78` принимает DataVersion от 1451 (1.13), но `:83` пропускает только статусы `initialize_light`, `light`, `spawn`, `full`.
- Что: в 1.13.x готовые чанки помечены `postprocessed` или `fullchunk`. Такой мир, скорее всего, откроется пустым. Запуском не проверено.
- Совет: либо поднять нижнюю границу до 1.14, либо завести таблицу «версия → статусы готовых чанков».

**E8. Текстуры блоков всегда 16×16** · узко
- Где: `Resources/TextureAnimation.swift:57–61` (любой кадр рисуется в 16×16 без сглаживания), `Resources/TextureMipmaps.swift:5` (`precondition(pixels.count == 1024)`), `Rendering/MetalRenderer.swift:193` (`td.width = 16`, пять mip-уровней), `Resources/Materials.swift:57`.
- Что: ресурс-паки поддерживаются (`--pack`, меню Resources), но паки 32×–512× молча ужимаются до 16 пикселей.
- Совет: размер тайла брать из пака (максимум по текстурам) и строить массив текстур этого размера. Если это дорого — явно сообщать, что HD-паки показываются в 16×.

**E9. `FluidKind.of` возвращает 0, 1 или 2** · строки
- Где: `Model/FluidKind.swift:4–8` и его потребители.
- Совет: `enum FluidKind { case none, water, lava }` и `rawValue` для GPU.

## 6. Форматы, NBT и файлы

**F1. Служебные поля приложения в файлах пользователя** · костыль
- Где:
  - `StructuraOrigin` — `WorldIO/StructureSource.swift:25`, `:66`, `:78`, `:129`;
  - `StructuraImportedHistory` — вся история Undo байтами внутри `.nbt` (`WorldIO/LegacyProjectImport.swift:132`; удаляется в `StructureSource.swift:131`);
  - `StructuraRecoveryNotice` — английский текст для человека (`LegacyProjectImport.swift:133`, `:136`; `WorldIO/LegacyDraftImport.swift:104`);
  - `StructuraLegacyProject` — абсолютный путь на диске пользователя (`LegacyProjectImport.swift:126`);
  - `StructuraBedrockNBT` и `StructuraJavaNBT` — `Formats/BedrockObjectNBT.swift:10`, `:39–42`;
  - `StructuraPreservedPlayers`, `StructuraSourceOrigin`, `StructuraSource` — `LegacyDraftImport.swift:99–105`.
- Что: девять разрозненных ключей без версии схемы в чужом формате. Путь утечёт, если структуру опубликовать. Текст сообщения хранится в данных.
- Совет: один вложенный компаунд `"structura": { schema: 1, origin, … }` или файл-спутник. Путь не записывать вовсе, сообщение формировать при открытии.

**F2. Формат определяется то по расширению, то по содержимому** · дубль
- Где: `Formats/StructureFormat.swift:10`, `:35–41` (по расширению, `pathExtension.lowercased()` пять раз), `:46–57` (по ключам корня); `WorldIO/StructureSource.swift:22`.
- Совет: `enum StructureFileType { case nbt, snbt, sponge, litematic, mcstructure, schematic }` с `init(url:)` и `init(root:)`, и одна точка выбора.

**F3. «Распарсить и выбросить» как проверка** · костыль
- Где: `Formats/StructureFormat.swift:35–37` (`_ = try LegacySchematic.read(root)`, `_ = try BedrockDocument(root)`). В `App/EditingSession.swift:200`, `:375`, `:390`, `:412` и `submit` (`:219`) стоит `_ = try proposal.validatedEdits()`, после чего те же правки считаются ещё раз.
- Совет: отдельный `validate()`, который не строит результат, либо сохранять уже посчитанные правки в предложении.

**F4. Редактор NBT работает с текстом SNBT** · сложно
- Где: `App/EditingObjectModel.swift:6–14` (`objectNBT` и `entitiesNBT` — строки), `App/NBTTreePanel.swift:4` (`@Binding var text`), `:147` (`fields.replacing(source, at:, with:)`). `IndividualDraft.isModified` сравнивает тексты (`App/IndividualSession.swift:19–20`). Значения по умолчанию `nbtPath = "Items[0].Count"` и `nbtValue = "64b"` (`EditingObjectModel.swift:15–16`), причём `Count` — ключ до 1.20.5.
- Что: каждая правка поля — полный разбор текста, правка, печать обратно. Изменение форматирования считается правкой. В App 14 вызовов `SNBT.decode` и 11 — `encode`.
- Совет: моделью держать дерево `NBT` и номер ревизии, а текст использовать только как представление в поле «SNBT».

**F5. Три самописные обёртки SQLite** · дубль
- Где: `Cache/TerrainDiskCache.swift` (свой `execute`), `WorldIO/HistoryDatabase.swift`, `WorldIO/LegacyProjectImport.swift:43–66` (свои `rows` и `object`). После `COMMIT` стоит `defer { try? execute("ROLLBACK") }` (`WorldIO/JournalHistory.swift:40`, `:107`) — расчёт на то, что ошибка ROLLBACK будет проглочена.
- Совет: одна небольшая обёртка `SQLiteConnection` с `prepare`, `bind`, `step` и `transaction { }`. Транзакция — функция с замыканием, без ROLLBACK «на всякий случай».

**F6. Разбор JSON через `[String: Any]`** · сложно
- Где: `WorldIO/LegacyHistoryImport.swift:40–100` (функция `cell` объявлена внутри тройного цикла; `as! String` на `:60` и `:91`; `metadata[key]!` на `:60`), `LegacyProjectImport.swift`, `Resources/TextureAnimation.swift:29–50` (`.mcmeta`), `WorldIO/FragmentLibrary.swift:42–45`, `WorldIO/LegacyDraftImport.swift:17–20`, `App/SmokeReport.swift`.
- Совет: для каждого формата — `Decodable`-структуры.

**F7. Порядок синхронизации в `DurableFile.write`** · баг-риск
- Где: `WorldIO/DurableFile.swift:49–53`: сначала `data.write(.atomic)` (временный файл и rename), потом `F_FULLFSYNC`. В `install` (`:55–68`) порядок правильный. `WorldIO/ExportFile.swift:32` делает только `synchronize()` (fsync без FULLFSYNC).
- Что: если питание пропадёт между rename и синхронизацией, на диске может оказаться файл с правильным именем и недописанными данными.
- Совет: `write` = записать во временный файл, `F_FULLFSYNC`, `rename`, fsync каталога, то есть через `install`. Один способ на весь проект.

**F8. Частный случай Structure NBT внутри общего читателя** · сложно, мелкое
- Где: `Formats/NBTReader.swift:17–59` (`readStructure` разбирает `blocks`, `pos`, `state`). Вызывается для всех бинарных форматов (`Formats/StructureFormat.swift:14–17`).
- Совет: оптимизацию оставить, но в отдельном `StructureNBTReader`, и вызывать только для Structure NBT.

## 7. Рендер

**G1. Один дескриптор изменяется по очереди и даёт шесть пайплайнов** · сложно
- Где: `Rendering/MetalRenderer.swift:139–162`. `selectionDescriptor` последовательно меняет функции и смешивание; из него получаются selection, guide, aura, preview, modelBlend и model.
- Что: какие настройки у какого пайплайна, видно только при чтении строк по порядку. Переставишь строки — изменится рендер.
- Совет: функция `makePipeline(vertex:fragment:blend:)` и шесть явных вызовов — так уже сделано для terrain (`:122–136`).

**G2. Три копии `buffer(...)` и кортежи вместо типа** · дубль
- Где: `MetalRenderer.swift:235`, `:288`, `:370` — три локальные функции создания буфера. Кортеж `(buffer: any MTLBuffer, count: Int)?` повторён семь раз (`:45–50`, `:71`, `:75`).
- Совет: `struct GPUBuffer { buffer; count }` и `device.makeGPUBuffer(_:)`.

**G3. Смысловые данные в компонентах `.w` и битовых полях** · костыль
- Где: `MetalRenderer.swift:435` — в `right.w` лежит признак ортографии, в `up.w` и `forward.w` — смещение сетки, в `projection.w` — флаги освещения. `Terrain.metal` разбирает это как `camera.right.w > 0`, `camera.up.w`, `uint(camera.projection.w)`. Битовые поля `quad.shape` (`0xc0000000 == 0x40000000`, `0x80000000`, `>= 2`, `== 1` → 0.875) и флаг `texture.w & 4` (`MetalRenderer.swift:377–378`).
- Что: раскладка описана дважды — в Swift и в MSL — без общего источника.
- Совет: общий заголовок `ShaderTypes.h` с `struct CameraUniforms { …; bool orthographic; float2 gridOffset; uint flags; }` и `enum QuadShapeKind`, подключённый и в Swift (bridging header), и в `.metal`. PLAN откладывает «общий GPU ABI», но здесь речь не об арене, а только об описании раскладки.

**G4. Мелочи рендера** · мелкое
- Цвет неба записан дважды: `MetalRenderer.swift:318` и `:441` (`0.57, 0.77, 0.86`).
- Лимит `786_432` вершин сопровождается вручную пересчитанным текстом «131,072 faces» (`:368`).
- Если объектов сцены больше 4096, они молча не рисуются (`:407`).
- `setFragmentBuffer(mask?.buffer ?? uniforms[slot], …)` подставляет uniforms как буфер-заглушку (`:456`).
- Совет: константы, лимит выражать через `maxFaces * 6`, о превышении сообщать в Issues.

**G5. Новая задача на каждом кадре** · сложно
- Где: `App/MetalViewport.swift:149` — `Task { await renderer.draw(submission); submitting = false }` из display link; `:146` — ещё одна задача для кисти.
- Совет: рисовать синхронно в `metalDisplayLink(_:needsUpdate:)` из заранее подготовленного состояния. Если renderer остаётся actor — один долгоживущий цикл с `AsyncStream` кадров.

**G6. Ключ «изменился ли hover» — массив `Double` с NaN** · костыль
- Где: `App/MetalViewport.swift:184–186`. Булевы значения записаны как 0 и 1, отсутствие указателя — как NaN.
- Совет: `struct HoverKey: Equatable` с именованными полями и `nil` вместо NaN.

## 8. Кэши и память

**H1. Восемь копий «LRU с бюджетом в байтах»** · дубль
- Где: `Cache/MapVolumeCache.swift`, `Streaming/MapHistoryCache.swift`, `Streaming/MapRasterCache.swift`, `Streaming/MapSurfaceCache.swift`, `Streaming/MapSurfaceRetention.swift`, `Streaming/WorldCartographySources.swift`, `Cache/TerrainCache.swift`, `Streaming/WorldStore.swift`. В каждом — словарь, `RecencyOrder`, счётчик `bytes`, цикл вытеснения и статистика. В `WorldStore` к `RecencyOrder` добавлен ещё и `entry.touched = clock` (`:44–46`).
- Совет: `BoundedCache<Key, Value: SizedValue>` с `get`, `put`, `remove`, `statistics`; конкретные кэши становятся конфигурацией.

**H2. Размеры объектов оцениваются на глаз** · узко
- Где: `byteCount` примерно в 20 типах с добавками +128, +64, `palette.count * 128`, `2048 + …`; `RecencyOrder.entryBytes = stride * 3 + 96` (`Model/RecencyOrder.swift:10`); `NBT.byteCount` с константами 64, 32, 16 (`Model/NBT.swift:61–71`).
- Совет: где возможно, считать реальный размер буферов (`count * MemoryLayout.stride`). Оценочные константы собрать в одном месте и сверить одним замером.

**H3. У бюджетов нет общего предела** · сложно
- Где: значения по умолчанию — WorldStore 256 МиБ, MapSurfaceRetention 256, MapVolumeCache 128, WorldCartographySources 64, MapRasterCache 48, MapHistoryCache 16, MapSurfaceCache 8, MapTileCache 8. Если всё заполнится, это около 780 МиБ на CPU, плюс 768 МиБ на GPU (`Rendering/MetalRenderer.swift:114`). Общего ограничителя нет.
- Совет: один `MemoryBudget` с долями по кэшам и реакцией на `DispatchSource.makeMemoryPressureSource`.

**H4. Кэши без вытеснения или со сбросом целиком** · баг-риск
- Где: иконки в `MapSession` (`App/MapSession.swift:42`, `:122–124`) и `catalogDrafts` в `IndividualSession` (`:48`, `:143–146`) растут без предела. `Materials.materialCache` сбрасывается целиком на 8192 записях (`Resources/Materials.swift:127`), `repetitions` в IssueLog — на 32 (`App/IssueLog.swift:38`).
- Совет: тот же `BoundedCache`.

**H5. Карты: код вырос после аудита, который предлагал его сократить** · сложно
- Где: по моему подсчёту файлов `*Map*` и `*Cartography*` в App, Streaming, Geometry и Rendering сейчас 57 файлов и 5,4 тыс. строк. В `theory/map-module.md` от 04.10 было 40 файлов и 3,5 тыс. строк; наборы файлов в двух подсчётах могут немного отличаться. `MapFeed` и `MapEngine` из того плана не начаты. Картография всё ещё внутри `WorldStore` (`Streaming/WorldStore.swift:24–28`, `Streaming/WorldStoreCartography.swift`).
- Совет: идти по шагам 0–3 из map-module.md и не добавлять в карты новых кэшей и счётчиков, пока не начат шаг 1.

**H6. Текстуры и модели перечитываются при каждом открытии** · мелкое, проверить
- Где: `App/DocumentWorkspace.swift:45–51` — `MaterialLibrary.load` при открытии каждого документа, если не передан `preparedMaterials`.
- Совет: держать `MaterialLibrary` в кэше по паре «jar, паки» на уровне `AppSession` и сбрасывать при смене клиента или паков.

## 9. Ошибки, которые теряются

**I1. Чтение бэкапов и таблиц через `try?`** · баг-риск
- Где:
  - `App/EditorSession.swift:595` — `listBackups` возвращает `[]` при ошибке, и интерфейс показывает «копий нет»;
  - `WorldIO/WorldBackups.swift:125–128`, `:139–140` — бэкап с битым манифестом молча пропадает из списка;
  - `Formats/LegacyObjectNBT.swift:5–6` — если ресурса нет, получается пустой словарь;
  - `Formats/BedrockFormat.swift:49–51`, `:65` — если таблица не загрузилась, предупреждения молча пропадают;
  - `Resources/BlockTraits.swift:48`;
  - `WorldIO/DocumentPersistence.swift:33` — если мир не прочитался, высота берётся как у обычного мира.
- Совет: `try?` оставлять только там, где отсутствие — нормальный исход. Ошибки чтения возвращать в результате (`[WorldBackup]` плюс `[FileReadIssue]`), как уже сделано у игроков.

**I2. Пустые `catch {}`** · костыль
- Где: `App/ResourcePicker.swift:88`, `App/EditingSelectionModel.swift:44`, `App/CursorPreview.swift:54`; `do { try value.finish(…) } catch { return false }` в `Document/DocumentSave.swift:85`.
- Совет: `catch is CancellationError {}`, а всё остальное — в Issues.

**I3. Один тип ошибки на всё приложение** · строки
- Где: `Model/WorldData.swift:82–90` — у `WorldError` только `invalid(String)` и `notGenerated`; `WorldError.invalid("…")` бросается 930 раз. Различать ошибки можно только по тексту; `fail()` делит их грубо: `error is WorldError ? "operation.rejected" : "operation.failed"` (`App/EditingSession.swift:553`).
- Совет: доменные ошибки с данными (`limitExceeded(limit:actual:)`, `sourceChanged`, `unsupportedFormat`, `historyFull`). Текст — из `errorDescription`. PLAN называет «целевые доменные ошибки» невыполненным кандидатом: это он.

**I4. Принудительные `!` на данных из файлов** · мелкое
- Где: `WorldIO/LegacyHistoryImport.swift:60`, `:91` (`as!`), `Formats/LitematicFormat.swift:66` (`!.integer!`), `App/SelectionInformationPanel.swift:43` (`root[key]!` во вьюхе), `Execution/WorkScheduler.swift` (`clients[…]!` 14 раз). `try!` для регулярок в `CrashReportHints.swift:13–14` допустим.
- Совет: для данных из файлов — только `guard … else { throw }`.

## 10. Тестовый и диагностический код в продукте

**J1. Smoke-сценарии вкомпилированы в приложение** · костыль
- Где: `App/EditingSmoke.swift`, `App/StructureEditingSmoke.swift`, `App/SmokeReport.swift`, `App/TerrainBenchmark.swift`. В `EditorSession`: `:162–168`, `:213–214`, `:252–258`; в `tick` (`:481–487`) камера «нажимает» клавишу `[2]` (это D, `ViewportKey.d`) с 4-й по 7-ю секунду и поворачивает с 8-й по 9-ю; `finishSmoke` с `Darwin.exit` (`:824–839`). Флаги `smoke`, `editSmoke`, `stationary`, `benchmark` (`Tools/LaunchOptions.swift:16–19`) — четыре Bool вместо режима. Значения по умолчанию `?? 48` и `?? 40` повторены в `App/SmokeReport.swift:33–34`.
- Совет: вынести сценарии в отдельный target (UI-тест или `StructuraProbe`), который управляет приложением через публичные команды. Если они остаются в продукте — `enum LaunchMode { case interactive, smoke(SmokeOptions), benchmark }` и ни одной проверки `options.smoke` в `tick`.

**J2. Обнаружение XCTest в `main`** · костыль
- Где: `App/Launcher.swift:66` — `ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil`.
- Совет: тесты логики — в отдельном модуле без app host (K1), тесты UI — с явным аргументом запуска.

**J3. Диагностика вплетена в логику операций** · сложно
- Где: `App/EditingSession.swift:556–614`. Дважды `issues?.enabled == true ? systemUptime : 0`, шесть раз `operations.diagnosticID ?? ""`, детали — `[String: String]` с ключами `"operation_id"`, `"blocks"`, `"selection"`, статусы `"Done"`, `"Cancelled"`, `"Failed"` — строками. То же в `App/IssueLog.swift:44–54`.
- Совет: `OperationTrace` с `start` и `finish(outcome:)`, который сам знает, включена ли диагностика. Статусы — enum, запись — Codable-структура.

## 11. Наследие Python-редактора и анализ

**L1. Около 760 строк импорта форматов прежнего редактора** · недоделка
- Где: `WorldIO/LegacyDraftImport.swift` (116 строк), `LegacyHistoryImport.swift` (160), `LegacyProjectImport.swift` (142), `FragmentLibrary.swift` (`legacyDirectory` — `~/.local/share/structura-edit/fragments`, `:21`), `PreservedDrafts.swift`, `BackupPages.swift:52` (`PythonBackupManifest`), `App/BackupSheet.swift:58` («Python editor»), `JournalHistory.swift:136`, `Geometry/MapSurfaceSamples.swift:35`, команда `--batch recover-draft`. Ключи отчётов в snake_case под старый Python — `Geometry/StructureAnalysis.swift:83`.
- Что: Python-редактором пользовались только вы, и 30.09 он удалён. Импорт его черновиков живёт в каждом запуске, расширяет формат файлов (F1) и тесты.
- Совет: назначить срок. Один раз перевести свои черновики командой batch и удалить импорт целиком, либо вынести его в отдельный инструмент в `Tools/`.

**L2. Две реализации одних метрик** · дубль
- Где: «плавающие блоки» в `Geometry/AestheticAnalysis.swift:45` (нет блока прямо снизу) и в `Geometry/StructureAnalysis.swift:122–130` (компонента не касается нижнего слоя) — разные определения под похожими именами. Рядом ещё `SpatialAnalysis` и `PlacementAnalysis`. Пороги предупреждений вписаны в текст (`StructureAnalysis.swift:155–159`: 0.005, 0.02, 0.02, 0.15, 0.001).
- Совет: один `StructureMetrics` с общими проходами (сетка, компоненты); разные отчёты — разные представления. Пороги назвать константами.

**L3. Около 11 самописных обходов вокселей в ширину** · дубль
- Где: `SpatialAnalysis`, `GroundSeparation`, `VoxelMorphology`, `PlacementCleanup`, `PlacementAnalysis`, `ComponentFilter`, `AestheticAnalysis`, `VoxelComponents`, `TerrainCanopy`, `TerrainAttachments`, `SelectionTools` (все в `Geometry/`).
- Совет: `VoxelGraph.flood(from:connectivity:passable:)` и `VoxelComponents.label` везде, где нужны компоненты.

## 12. Мелкие следы спешки

- **M1.** Сломанные отступы в `exportSelection` — `App/EditingSession.swift:512–520`.
- **M2.** `CopyIntent` в первой же строке разбирается обратно в три Bool — `EditingSession.swift:321`; PLAN считает это сделанным.
- **M3.** `apply()` сохраняет штамп, вызывает `stopStamping()`, который его стирает, и возвращает обратно — `EditingSession.swift:210–213`. Совет: отдельный `endPreview()`, который штамп не трогает.
- **M4.** Вызов с побочным эффектом и колбэком прямо в условии `if`: `if !exact, (teleport || maps.shown), maps.resolvePoint(…, completion: {…}) { return }` — `EditorSession.swift:542–549`.
- **M5.** Регион Litematic спрашивается только после неудачного открытия, с повторным чтением файла — `EditorSession.swift:266–268`, `:309–325`. Совет: спрашивать до открытия, если регионов больше одного.
- **M6.** `try (try? BlockCatalog.resolve(id)) ?? BlockState(identifier: id)` и проверка контейнера через фиктивный NBT `containsInventory(.compound(["id": …]))` — `Tools/IndividualTemplate.swift:25`, `:27`. Совет: `InventoryEditing.isContainer(id:)`.
- **M7.** Миграции настроек спрятаны в геттере: `max(-0.375, radius)`, `.auto → .cave`, сброс проекции — `App/WorkspacePreferences.swift:46–52`. Предел «12 последних материалов» записан и в настройках (`:103`), и в `EditingSession.swift:195`. Совет: настройки одной Codable-структурой с версией и явной миграцией.
- **M8.** Правка-заливка из полей материала собирается дважды — `EditingSession.swift:192–199` и `App/EditingBrush.swift:94–97`, включая `BlockExpression.pattern(…, seed: UInt64(bitPattern: Int64(…)), gradient: BlockAxis(rawValue: …))`. Совет: `materialModel.fill(for:)`.
- **M9.** Сырые коды клавиш и кнопок: `camera.keys = [2]` (`EditorSession.swift:483`), `event.buttonNumber == 2` (`App/MetalViewport.swift:296`).
- **M10.** Модель читает глобальное `NSEvent.modifierFlags` (`EditorSession.swift:551`), display link — на каждом кадре (`MetalViewport.swift:134`, `:222–223`).
- **M11.** `BlockAxis.index` через вложенные тернарные операторы (`Model/BlockAxis.swift:5`); `stepX`, `stepY`, `stepZ` — три отдельных Int (`EditingSession.swift:76–78`).
- **M12.** 1 408 строк с несколькими операторами через `;`, 221 строка длиннее 200 символов, запятые без пробелов — при правиле AGENTS «не уплотнять код в однострочники». Совет: `swift-format` или SwiftLint с `line_length` и запретом `;`, один прогон отдельным коммитом. PLAN называет массовое форматирование ненужным; стоит пересмотреть, потому что плотность мешает ревью.
- **M13.** Меню перестраивается при каждом открытии и находится по видимому заголовку — `App/ApplicationMenu.swift:7`, `:44–48`.
- **M14.** Путь к Application Support собирается вручную в трёх местах — `Tools/LaunchOptions.swift:10–11`, `WorldIO/FragmentLibrary.swift:20–21`, `WorldIO/WorldLocations.swift:10`. Совет: `FileManager.url(for: .applicationSupportDirectory, …)`.

## 13. Тесты

**K1. Границы слоёв проверяются регулярными выражениями** · костыль
- Где: `swiftmetal/Tools/check-architecture.py` (282 строки, свой лексер Swift на регулярках), `test_architecture.py`, `architecture-baseline.json` (исключения, число `WorkPool` по файлам, список `ObservableObject`).
- Совет: несколько targets или локальный Swift package: `StructuraCore` (Model, Formats, WorldIO, Document, Geometry, Execution), `StructuraRender`, App. Компилятор сам запретит импорт UI в слое данных, тесты ядра пойдут без app host (заодно уходит J2). Это меняет правило «один app target» — решение за вами; в map-module.md это уже предлагалось.

**K2. Тесты названы по истории работ, а не по предмету**
- Где: CurrentEraseTests, CurrentInteractionTests, CurrentPlacementTests, CurrentTerrainTests, CompletionTests, FollowthroughTests, MigrationCompletionTests, MigrationParityTests, MigrationTests, ReviewRegressionTests, UserScenarioRepairTests, WorkbenchParityTests, WorkbenchRegressionTests, InteractionRefinementTests, GestureCompletionTests, AlgorithmAuditTests, MapSourceAuditTests и другие.
- Что: по имени не найти тесты конкретного механизма, а один механизм проверяется в пяти–десяти файлах.
- Совет: раскладка по владельцу (`Document/…`, `Formats/…`, `Map/…`), имена — по поведению.

**K3. Тесты, которые зелёные, ничего не проверив**
- Где: девять тестов делают `guard let path = environment["…"] else { return }` — `AlgorithmMeasurementsTests.swift:6`, `ColumnMeasurementsTests.swift:6`, `FluidRenderingTests.swift:7`, `JournalHistoryTests.swift:168`, `MapIconCoverageTests.swift:51`, `MapSourceAuditTests.swift:75`, `:105`, `MapWorkingSetMeasurementsTests.swift:6`, `:13`. Всего тесты читают 22 переменные окружения.
- Совет: `throw XCTSkip("…")`. Замеры — в отдельный test plan, не в общий прогон.

**K4. Ожидание через опрос со сном**
- Где: `ObservabilityTests.swift:32–100` (шесть циклов по 1 мс), `InterfaceTests.swift:258–325` (в том числе фиксированные 400 и 100 мс), `ApplicationExitTests.swift:18`, `:191`.
- Совет: ждать событие (`await operation.wait()`, `XCTestExpectation` или `confirmation`), а не время.

**K5. Повторяющаяся подготовка**
- Где: 61 копия «временная папка по UUID»; 136 ручных `WorldDocument(world: …)` в 71 файле. Общий помощник только один — `makeTestWorld` в `TestWorld.swift`.
- Совет: фикстура `TestDocument.make(blocks:entities:)` с автоматической очисткой.

## 14. Инструменты, сборка, репозиторий, документация

- **N1.** Сырые замеры лежат в git: в `swiftmetal/measurements` 27 файлов на 17 МБ, из них 20 zip-архивов `*-raw`. Pack репозитория — 139 МБ. Совет: сырые архивы — в Git LFS или вне репозитория, в git — только сводный JSON.
- **N2.** `theory/i_ask.txt` (254 КБ) — выгрузка ваших реплик из чатов в репозитории. Совет: убрать из git.
- **N3.** Около 1 МБ документации на 37 тыс. строк кода: EXPERIENCE 143 КБ, `swiftmetal/README.md` 105 КБ (925 строк; руководство пользователя вперемешку с результатами проверок), ARCHITECTURE 77 КБ, voxel-engine-design 210 КБ. В PLAN — хроника правок по датам («Сверка переусложнения 10.10…»). При этом AGENTS требует «держать рабочий контекст коротким». Совет: README — только для пользователя, результаты проверок — в measurements, хроника — в git log.
- **N4.** `Structura.command` (`:4–7`) запускает ранее собранный пакет, если он есть, даже устаревший. Совет: сравнивать время сборки с исходниками или всегда вызывать `run.sh`.
- **N5.** Пустая папка `swiftmetal/Resources`; `.claude/` не в `.gitignore`; в `swiftmetal/build/` рядом с DerivedData лежат ручные артефакты (`audit-snapshots`, `review`, `verification`, `Recovered drafts`).
- **N6.** Папка `~/Projects/dev/mc/structura` пустая — похоже, остаток переноса.

## 15. structura-render и остатки structura-core

Render (только поиск по шаблонам):

- **R1.** Одно знание в двух языках. `entity_shapes.py`, `shape_geometry.py` и `signs.py` перенесены в Swift вручную (`swiftmetal/Tools/README.md`, раздел «Object model provenance»); `mob_catalog.py` соответствует `MapFilter` и `EntityAppearance`, `block_colours.py` — `Materials`. Версии будут расходиться. Совет: либо объявить render замороженной библиотекой, либо сделать общий источник — JSON-таблицы, которые генерирует один экстрактор и читают обе стороны.
- **R2.** Неявный глобальный контекст через `ContextVar` для ассетов и диагностики (`assets.py:137`, `:177`; `diagnostics.py:12`): функции получают ассеты «из воздуха». Совет: явный параметр `context`.
- **R3.** Утиная типизация `hasattr(x, "get")` — `entity_objects.py:191`, `:301`; `entities.py:179`; `item_models.py:21`, `:68`; `entity_state.py:20`.
- **R4.** Версия записана дважды — `__init__.py:4` и `pyproject.toml:7`. Совет: `importlib.metadata.version`.
- **R5.** Девять консольных команд в `pyproject.toml`, по одной на формат (`structura-export-usdz`, `-gltf`, `-obj`, `-stl` и другие). Совет: одна команда с подкомандами.

Core — что из ревью 03.10 ещё на месте (коммит `fac403e`):

- `check_volume(0, max_blocks)` — `convert.py:34`, `world.py:43`, `:103`;
- `cls.__new__(cls)` — `bedrock.py:31`, `litematic.py:160`, `schematic.py:118`, `structure.py:44`, `:52`;
- `getattr(src, "_block_records" / "_root", …)` — `structure_writer.py:66`, `:104`, `:113`;
- мёртвая ветка `flip == "z"` — `block_transform.py:34`;
- приватный API Amulet — `world_io.py:47` (`_decompress`, теперь внутри функции), `world_staging.py:53–57` (`AnvilRegionInterface`).

С тех пор исправлены импорт, ронявший CI, и уровень gzip (теперь 6, `nbt_io.py:83`).

## Как проходить исправления

**Порядок.** Каждый шаг не зависит от следующего.

1. Баги и риски потери данных: C1, E1, B8, F7, I1, E7, B3.
2. Единые константы: D1–D5, D9. Механические замены, легко проверяются существующими тестами.
3. Типы вместо строк: C2–C7, F1, F2, E6, E9, I3.
4. Структура: K1 (targets) → A1 → J1 и J2 → B2 → B1.
5. Удаление дублей: H1, L3, E2, F5, G1–G3.
6. Тесты и репозиторий: K2–K5, N1–N3.

**Общие правила, из которых следуют почти все советы выше.**

- **Одно знание — одно место.** Если константа, таблица или проверка встречается второй раз, её выносят.
- **Текст — только для человека.** Строка нужна для того, что видит пользователь; логика никогда не читает показываемый текст.
- **Знание о Minecraft — данными.** Таблицы генерирует экстрактор, код выбирает по тегам и таблицам, а не по суффиксам имён.
- **Компилятор вместо скриптов.** Границы слоёв задают модули, актуальность асинхронного результата — тип владельца операции.
- **Тестовые сценарии — снаружи продукта.**
- **У наследия есть срок.** Каждый путь «legacy» получает дату удаления.
- **`try?` — только для ожидаемого отсутствия**, а не для ошибок.
