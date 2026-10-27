# Structura: чистота кода, запахи, упрощение и устойчивость — 18.10.2026 (для Codex)

Репозиторий `~/Projects/mc/structura`, HEAD `601431e5`. Во время аудита в рабочем дереве шла чужая
работа: около 49 изменённых файлов, среди них MetalRenderer, Terrain.metal, DocumentSession,
EditingSession, MapSession, PointerTools, WorkspaceInspector. Поэтому номера строк ниже
ориентировочные (знак «≈»). Искать по имени символа: `rg -n 'symbol' Modules < /dev/null`.

Как получено: только чтение кода (rg и чтение файлов целиком) и веб-источники. Код не менялся,
сборки, тесты и `./dev` не запускались. Прочитаны целиком: DocumentSession, EditingSession,
MetalRenderer, MetalViewport, MapSession, DocumentState, DocumentSave, WorldGrowth, WorldSavePlan
(init), WorkScheduler, WorkPool, LatestTask, InputQueue, PlacementSession, BrushHover,
DocumentWorkspace, WorkspacePreferences, ViewOptions, RenderStyle.h, CatalogPreview, PlayerSession
(начало), IndividualSession (начало). По всему коду — поиск по шаблонам. Python-инструменты
в `tools/` разобраны только по размеру.

Объём: 46,6 тыс. строк Swift в продукте, 40,3 тыс. в тестах, 592 строки Metal.
Правило «без комментариев» соблюдено: в продуктовом коде одна строка комментария
(`// swift-tools-version` в Package.swift).

Метки находок:
- **подтверждено** — видно в коде;
- **вероятно** — механизм виден в коде, поведение запуском не проверено; начинать с теста;
- **скрытый контракт** — сейчас работает, но сломается от невинной правки в другом месте.

Это предложения; порядок и одобрение за пользователем (AGENTS.md). Файл не повторяет
[ревью 10.10](reviews/structura-code-smells-2026-10-10.md) (его ID даны в скобках, например «(B3)»),
[долг](../debt.md), [план скорости 17.10](structura-speed-plan-2026-10-17.md) и
[план FPS 18.10](structura-fps-plan-2026-10-18.md). Их пункты здесь не дублируются;
где задача касается того же кода, дана ссылка.

## 0. Правила исполнения (из AGENTS.md, docs/dev.md и решения 0019)

- Один конечный блок — один пункт Q (или одна строка таблицы Q13): изменение → целевые тесты →
  коммит в `main`, только свои файлы. Если файл пункта сейчас изменён чужой работой
  (`git status`), сначала дождаться её коммита. Чужие изменения не трогать.
- Комментарии в код не добавлять. Внешних зависимостей нет. Окна и GUI не запускать,
  только offscreen и headless. Мир A не изменять.
- По умолчанию поведение не меняется: тексты UI, форматы на диске и пиксели остаются прежними.
  Исключения названы в пункте явно.
- По 0019 измеренное замедление любой метрики не принимается. Пункты с пометкой «замер» трогают
  горячий путь (меш, кадр, декод). Для них нужны данные до и после из `./dev perf run --output <новая папка> …`
  в независимых Release-процессах.
- Открытие, карты, отмена и lifetime проверяются в Debug и Release. Структурные переносы — ещё
  в ASan (`./dev full` один раз в конце серии).
- Новый контракт (хранение, GPU-раскладка) записывается коротким решением в `docs/decisions`
  под следующим свободным номером.
- Удаляется только код без ссылок. Спорное удаление полезной функции — сначала вопрос пользователю.
- У каждого пункта есть «Не ухудшим?» и «Стоп». Если сработал «Стоп», блок откатывается,
  а отрицательный результат записывается в этот файл.

## 1. Сводка

| ID | Что | Метка | Цена | Риск |
|---|---|---|---|---|
| Q1 | Ghost кисти не совпадает с результатом мазка; правка кисти собрана в трёх копиях | вероятно, баг | M | низкий |
| Q2 | Рендер решает «нет сохранённого света» по префиксу текста сообщения; то же у маркера «Entity: » | скрытый контракт | S, потом M | низкий |
| Q3 | Подписи UI одновременно хранятся в настройках; переименование сбрасывает всю группу настроек | скрытый контракт | S | низкий |
| Q4 | Флаги шейдера упакованы во `float`, у битов 8+ два смысла; GPU-структуры описаны дважды (Swift и MSL) | скрытый контракт (G3) | M | средний |
| Q5 | `InputQueue.send` молча игнорирует новый обработчик | скрытый контракт (B3) | S | низкий |
| Q6 | Списки остановки расходятся; правильность держится на порядке вызовов | скрытый контракт (B7) | M | средний |
| Q7 | Встроенная таблица старых имён сущностей молча становится пустой | подтверждено (I1) | S | низкий |
| Q8 | Тип файла структуры определяется по расширению примерно в 20 местах | дубль (F2) | M | низкий |
| Q9 | Вид ресурса `"block"/"item"/"entity"` передаётся строкой; даже `IndividualKind` отдаёт его строкой | строки (C7) | S | низкий |
| Q10 | Упаковка позиции и флагов квада повторена примерно в 12 местах Swift и MSL | дубль (D2), замер | M | средний |
| Q11 | Создание MTLBuffer продублировано; 34 `baseAddress!` держатся на разных локальных проверках | дубль (G2) | S | низкий |
| Q12 | Проходы кадра — вложенные тернарники и мутация одного дескриптора | сложно (G1) | M | средний |
| Q13 | Мелкие близнецы: одно знание в 2–8 местах (таблица) | дубль | S каждый | низкий |
| Q14 | EditingSession: диагностика вплетена в логику, строковые команды, init в одну строку | сложно (J3, M2, M3, M11, A5) | M | низкий |
| Q15 | DocumentSession.open: 150 строк, 10 одинаковых guard, разбор заголовка окна | сложно (B1, C4) | M | средний |
| Q16 | Функции-монолиты на 116–320 строк | сложно | M–L | разный |
| Q17 | Мёртвый код, мёртвый параметр, пустые каталоги | подтверждено | S | нет |
| Q18 | Папки региона `"region"/"poi"/"entities"` — строки (19 только в WorldSavePlan) | строки | S | низкий |
| Q19 | Теги NBT голыми числами (123 места), обёртка `WorldEntity.read(.list(type: 10,[x]))` | строки (D9) | M | низкий |
| Q20 | «Отсутствующая колонка» закодирована строкой внутри дайджеста | строки (C6) | M | средний |
| Q21 | Две системы наблюдения; ручной `objectWillChange` в PlayerSession | подтверждено (A3) | M | средний |
| Q22 | UI: 8 пар кнопок −/+ без единого компонента и подписей доступности; большие `body` | дубль | S–M | низкий |
| Q23 | 1030 строк длиннее 160 символов, около 1,4 тыс. строк с `;` — форматировать только затронутое | стиль (M12) | S | нет |
| Q24 | Одна ошибка `WorldError.invalid(String)` на 910 мест; 156 проверок в тестах завязаны на текст | строки (I3) | L, по частям | низкий |
| Q25 | Тесты ждут через `Task.sleep` и циклы опроса (K4) | тесты | M | низкий |
| Q26 | Повторяющаяся подготовка в тестах (K5) | тесты | M | нет |
| Q27 | Тесты названы по истории работ (K2) | тесты | S | нет |

Цена: S — до часа, M — полдня, L — больше дня.

---

## 2. Волна 1 — скрытые контракты и расхождения (устойчивость)

### Q1. Ghost кисти показывает не то, что сделает мазок — вероятно, баг; дубль (M8 вырос)

**Где.**
- `Features/Editing/Sources/BrushHover.swift`: `hoverBrush(at:)` и `BrushHoverKey`.
- `Features/Editing/Sources/EditingBrush.swift`: построение `RegionEdit` мазка (≈108–117).
- `Features/Editing/Sources/EditingSession.swift`: `propose(erase:replace:)` (≈273–292).

**Что не так.** Правило «из полей материала и кисти получить `RegionEdit`» записано трижды,
и копии уже разошлись.

1. Hover создаёт `RegionEdit(selection:state:predicate:pattern:cells:expandsStructure:)`
   с умолчаниями `changesBlocks = true`, `removeCreatures = false`, `removeItems = false`.
   Мазок передаёт `changesBlocks: strokeTool != .erase || brushModel.eraseBlocks`,
   `removeCreatures: …eraseCreatures` и `removeItems: …eraseItems`.
   `BlockFill.changes` при `changesBlocks == false` возвращает пустой список.

   Сценарий: Erase, снять «Blocks», включить «Creatures». Ghost под курсором покажет удаление
   блоков. Мазок блоки не тронет и удалит существ. В `BrushHoverKey` нет erase-флагов,
   поэтому переключение галочек ghost не обновляет.
2. Мазок и `propose` обрезают пробелы в `materialModel.blockIdentifier`
   (`trimmingCharacters(in: .whitespacesAndNewlines)`), hover — нет. `BlockState(identifier:)`
   пробелы не обрезает. При вводе «stone » ghost молча исчезает (`try?`), а мазок рисует.
3. Узор `BlockExpression.pattern(mixture, seed: UInt64(bitPattern: Int64(seed)), gradient: BlockAxis(rawValue: gradient))`
   и фильтр `BlockExpression.predicate(filter)` собраны в трёх местах.

**Сделать.**
1. Сначала добавить тест в `SceneEditingRegressionTests` (там уже проверяется hover).
   Для Erase с `eraseBlocks=false, eraseCreatures=true` правка ghost должна совпадать с правкой
   мазка по `changesBlocks`, `removeCreatures` и `removeItems`. Для идентификатора с пробелом
   ghost должен появиться.
2. Свести правило к одному значению: `BrushEditInput: Hashable` хранит инструмент,
   resolved state, filter, mixture, seed, gradient, place и erase-флаги, а метод
   `edit(cells:bounds:) throws -> RegionEdit` строит правку. Мазок и hover вызывают этот метод.
   `BrushHoverKey` = `BrushEditInput` + point + settings + bounds + revision. Тогда ключ
   сам включает все поля, от которых зависит результат.
3. Добавить в `EditingMaterialModel` методы `resolvedState()` (с trim), `fillPattern()`
   и `filter()`. Вызывать их из `propose`, мазка и hover.

**Не ухудшим?** Hover по-прежнему считается в `previewPool` с coalescing, а новая функция чистая.
В обычных Paint/Erase (по умолчанию `eraseBlocks = true`, остальные флаги `false`) ghost
не меняется — тест сравнивает правку до и после. Ключ hover станет шире: лишний пересчёт
будет только при смене галочек.

**Стоп.** Ghost при обычной покраске отличается от прежнего хоть одним блоком, или
`HoverCadenceTests` и `BrushPreviewWorkflowTests` показывают ухудшение.

**Проверки.** `./dev test editing SceneEditingRegressionTests BrushPreviewWorkflowTests HoverCadenceTests DirectEditingExperienceTests`.

### Q2. Логика по тексту сообщений в данных меша — скрытый контракт (новое и C3)

**Где.**
- `Engine/Meshing/Sources/TerrainMesher.swift` ≈309 вставляет в `packet.issues` фразу для человека
  «Saved lighting is unavailable or invalidated in some chunks…».
  `Engine/Rendering/Sources/MetalRenderer.swift` ≈367 (`upload`) получает из неё флаг:
  `missingSavedLight: packet.issues.contains { $0.hasPrefix("Saved lighting is unavailable") }`.
- `Engine/Meshing/Sources/ObjectMesher.swift` ≈79 кладёт `"Entity: "+id` в `approximateStates`.
  Это `Set<String>`, где вперемешку лежат идентификаторы состояний блоков и такие маркеры.
  Потребители проверяют `mesh.limitations.contains("Entity: "+id)` (`EntityShape.swift` ≈24,
  `EntityPreview.swift` ≈29). Тот же список показывается пользователю в `ModelExport.swift` ≈74.

**Что не так.** Если переписать фразу (например, по итогам аудита удобства), индикатор
недостающего света в кадре молча перестанет работать. Обычный прогон тестов этого не заметит.
Единственная проверка флага — `AtmosphereRenderingTests.testOptionalRiverLightingAndWorldFrameCosts`
(≈361), и она включается только при `STRUCTURA_ATMOSPHERE_WORLD` и `STRUCTURA_PERFORMANCE=1`.
Обе строки хранятся в дисковом кэше (`TerrainPacketCodec`: `h.issues`, `h.approximations`),
поэтому старые пакеты в кэше сохраняют старый текст.

**Сделать.**
1. Шаг без смены формата. Один владелец строки:
   - константа `TerrainPacket.missingSavedLightIssue` и вычисляемое
     `TerrainPacket.missingSavedLight: Bool` (точное сравнение вместо `hasPrefix`);
   - функция `MeshApproximation.entity(_ id:) -> String`.

   Производители и потребители используют только их. Добавить обычный тест в Meshing:
   мешер на колонке с недействительным светом даёт `packet.missingSavedLight == true`.
2. Типизированные поля: `TerrainPacket.missingSavedLight: Bool` и
   `approximations: Set<MeshApproximation>` (`enum { case state(String), entity(String) }`).
   Делать только вместе с уже запланированной сменой формата пакета
   (пункт C5 плана 17.10, «STQ7 + recipe bump»), чтобы кэш инвалидировался один раз.
   Текст для показа строится при показе.

**Не ухудшим?** Шаг 1 не меняет байты пакета. Шаг 2 инвалидирует terrain-кэш: один холодный
Open. Поэтому он идёт только в составе C5.

**Стоп.** Любая разница в пикселях `AtmosphereRenderingTests` или `LightingRegressionTests`.

**Проверки.** `./dev test Meshing AtmosphereRenderingTests LightingRegressionTests EntityPreviewTests ModelInspectionTests CacheTests`.

### Q3. Подписи UI — это ключи хранения настроек — скрытый контракт (новое)

**Где.** Перечисления `String, Codable`, у которых `rawValue` равен английской подписи на экране:
- `MapProjection` («Top», «North»…), `MapMode` («Surface», «Slice», «Cutaway», «Isometric»…) —
  `Engine/Meshing/Sources/MapProjection.swift`;
- `MapColoring` («Material», «Height»…);
- `CreatureMarkers` («Auto», «Icons», «Dots», «Off») — `MapSession.swift` ≈14;
- `WeatherPreview` («World», «Clear», «Rain», «Thunder») — `ViewOptions.swift` ≈5;
- `SelectionViewMode` («3D», «Six sides»);
- `ProjectionColoring` («Blocks», «Families»).

Они хранятся в `MapSettings` (ключ `map`), `ViewOptions` (`view`) и `PreviewSettings` (`preview`)
через `WorkspacePreferences.load`: `(try? JSONDecoder().decode(Value.self,from: data)) ?? fallback`
(≈83). Показываются через `rawValue`: `MapSession.status` (`mode.rawValue`), выбор в PixelUI
`Appearance.swift` ≈92 (`label: { $0.rawValue }`) и другие места.

**Что не так.** Переименование одной подписи (например, «Dots» → «Points») меняет сохранённое
значение. JSON всей группы перестаёт декодироваться, и `try?` молча откатывает к умолчаниям
**все** поля группы: радиус и режим карты, цвета, сетку. Свои подписи-как-значения есть и у
несохраняемых `ClipMode` (`off = "All"` — имя случая и подпись противоречат друг другу,
`DocumentSession.swift` ≈28), `IndividualKind` («Blocks», «Entities»…), `ScenePaletteTab`, `PointerTool`, `BrushShape` и других;
это та же привычка, но без потери данных.

**Сделать.**
1. Заморозить хранимые значения: тест в `PreferencesTests`, который декодирует JSON с
   сегодняшними строками (снимок `rawValue` всех хранимых перечислений) и проверяет round-trip.
2. Добавить `title: String` для показа (сначала тот же текст) и перевести экраны с `rawValue`
   на `title`. В PixelUI `Appearance` по умолчанию брать `title` (протокол с `title`) вместо `rawValue`.
3. Необязательно: декодировать группы по полям (`decodeIfPresent` с запасным значением на поле),
   чтобы неизвестное значение сбрасывало одно поле, а не всю группу.

**Не ухудшим?** Хранимые строки не меняются (шаг 1 это гарантирует), текст на экране тот же.

**Стоп.** Сохранённые на этой машине настройки перестали читаться
(тест на снимок JSON падает).

**Проверки.** `./dev test PreferencesTests maps MapSessionTests InterfaceTests`.
Решение в `docs/decisions`: «rawValue хранимых перечислений — контракт хранения, подпись — `title`».

### Q4. Флаги во `float`, два смысла одних битов, GPU-раскладка описана дважды — скрытый контракт (G3)

**Где.**
- `Engine/Rendering/Sources/ViewOptions.swift` `shaderFlags: Float` (≈66–71):
  `Float(base | RenderDaylightPreview | level<<8)`, где `level` от 0 до 255.
- `MetalRenderer.drawModel` (≈450):
  `Float(UInt32(RenderEntityAnimation) | phase<<8)`, где `phase` от 0 до 65535. Пишется
  в `projection.w`.
- `Terrain.metal`: `uint(camera.projection.w)` читается 6 раз. `previewVertex` (≈286–288)
  берёт фазу как `(w >> 8) & 65535`. `RenderDaylightScale` в `RenderStyle.h` берёт яркость
  как `(flags >> 8) & 255` из тех же битов.
- Смысловые данные лежат и в других `.w`: `right.w` — признак ортографии, `up.w`/`forward.w` —
  смещение сетки.
- Структуры описаны и в Swift, и в MSL без общего источника:
  - `CameraFrame` (`MetalRenderer.swift` ≈87 и `Terrain.metal` ≈15);
  - `SelectionUniforms` (`SelectionOverlay.swift` ≈32 и `Terrain.metal` ≈205);
  - `TerrainQuad`/`Quad`, `ObjectQuad`, `PreviewVertex`/`PreviewInput`, `PartMotion`.

**Что не так.**
1. `float` хранит целые точно только до 2^24. Фаза уже занимает биты 8–23:
   65535<<8 | 64 = 16 777 024 при пределе 16 777 215. Любой бит выше 23-го (ещё один флаг
   сверху или более длинная фаза) — и шейдер получит искажённые флаги.
2. Биты 8+ означают яркость дня в сцене и фазу анимации в окне модели. Разделяет их только то,
   какой путь ставит какой флаг. Если включить анимацию существ в preview сцены при включённом
   «дне», фаза прочитает яркость.
3. Переставить поле в одной из копий структуры — и рендер сломается без ошибки компиляции.

**Сделать.** Это совпадает с уже записанным условием аудита 12.10: «quads/CameraFrame у
RenderStyle с Swift/Metal ABI, начать с одного пути».
`Terrain.metal` уже подключает `../../RenderStyle/include/RenderStyle.h`, а Swift делает
`import RenderStyle`.
1. Перенести `CameraFrame` и `SelectionUniforms` в `RenderStyle.h` как C-структуры
   (`#include <simd/simd.h>`, поля `simd_float4`), без изменения раскладки. Swift использует
   импортированный тип, MSL — тот же. Нынешний Swift-`init` со значениями по умолчанию
   остаётся расширением импортированного типа. Пиксели обязаны совпасть.
2. Отдельным коммитом заменить `projection.w`-битовое поле явными полями:
   `simd_uint4 flags` = (флаги, уровень дня, фаза, резерв). Буфер униформ вырастет на 16 байт.
3. Индексы буферов `index: 0…4` в `setVertexBytes`/`setFragmentBuffer` и `[[buffer(n)]]` в MSL
   свести к enum в том же заголовке. Это обычная практика общих заголовков Apple
   (источники в конце).

**Не ухудшим?** Шаг 1 — чистое переименование типа, пиксели обязаны совпасть до бита.
Шаг 2 — +16 байт униформ на кадр, на время кадра не влияет; проверить замером кадра (FPS-харнесс).
Делать после того, как будет закоммичена текущая FPS-работа в `Terrain.metal` и `MetalRenderer.swift`.

**Стоп.** Любая разница в пикселях или измеренное замедление кадра.

**Проверки.** `./dev test LightingRegressionTests AtmosphereRenderingTests FluidRenderingTests RenderingTests EntityPreviewTests PlayerDisplayTests` в Debug и Release.
Решение в `docs/decisions` (GPU-раскладка у RenderStyle).

### Q5. `InputQueue.send` молча игнорирует новый обработчик — скрытый контракт (B3)

**Где.** `Engine/Concurrency/Sources/InputQueue.swift`, `send(_:ordered:process:finished:)`
(≈28–45): `if task == nil { start(process: process,finished: finished) }`.
Потребители: `PlacementSession.track` и `trackStamp` — одна очередь `tracking` на два разных
обработчика (≈24, 44, 56), `sampleStamp`, `EditingBrush` (`strokeInput`),
`BlockTransformSession`, `EntityDragSession`, `EntityTransformSession`.

**Что не так.** Замыкание из первого `send` обслуживает все элементы, пока очередь не опустеет.
При непрерывном движении мыши она не пустеет, и значения, захваченные следующими вызовами
`track(_:anchor:entityOnly:move:failed:)`, не применяются. Сейчас это не ломается только потому,
что каждое изменение якоря вызывает `tracking.cancel()`: `transform` → `freezeStamping`,
переход stamp↔placement → `stopStamping`. Новый код, который меняет якорь без cancel,
получит ghost, смещённый относительно курсора.

**Сделать.** Обработчик задаётся один раз — при создании очереди или однократной настройкой
у владельца. Всё, что меняется между вызовами, становится частью элемента, например
`struct TrackRequest { ray; anchor; entityOnly }`. В `PlacementSession` — две очереди
(`tracking`, `stampTracking`) вместо одной на два обработчика.
У `@Observable`-владельцев хранимую очередь пометить `@ObservationIgnored`. Захваты — `[weak self]`.

**Не ухудшим?** Порядок, коалесинг и отмена те же; их проверяют `InputQueueTests`.

**Стоп.** Изменился результат в `InputQueueTests`, `StampPlacementTests` или
`EntityPlacementWorkflowTests`.

**Проверки.** `./dev test Concurrency StampPlacementTests EntityPlacementWorkflowTests RotationGestureTests editing`.

### Q6. Списки остановки расходятся — скрытый контракт (B7)

**Где и как расходятся.**
- `DocumentSession.retireDocument()` (≈323) и `stop()` (≈852) — два списка примерно из 12
  отмен. `stop()` не отменяет `palettePlacement`. Сейчас это скрывает косвенная проверка:
  `canChoosePalette` → `canNavigateWorkspace` → `!closing` (`ScenePalette.swift` ≈79–94).
- `EditingSession`: `finish`, `pauseBackgroundWork`, `cancelBackgroundWork` и `retire` (≈741–790).
  `finish()` не отменяет `selectionModel.information`, `blockTransform`, `fileSelection`
  и `historyTask`. Это делает `retire()`. Всё работает только потому, что оба пути закрытия
  (`DocumentWorkspace.retire`, `DocumentSession.shutdown` через `stopAcceptingChanges`)
  вызывают `retire()` раньше `finish()`.
- `MapSession.retire()` и `stop()` (≈153–194) повторяют одни и те же шаги: epoch,
  `imageRenderer.reset`, `picking` и `requests`.

**Что не так.** Новую подсистему нужно не забыть добавить в 2–4 списка, а правильность зависит
от порядка вызовов в другом файле.

**Сделать.** У каждого владельца должен быть один исчерпывающий метод, например
`cancelWork(_ depth: StopDepth)` со `switch` по `.pause`, `.cancel` и `.retire`. Остальные методы
вызывают его. `finish()` сам вызывает `retire()`; вызов делается идемпотентным.
В `DocumentSession` общая часть выносится в `cancelDocumentWork()`, которую вызывают
и `retireDocument`, и `stop`.

**Не ухудшим?** Принятые записи по 0007 не трогать: `operations.retire()`,
`settleAcceptedChanges` и порядок «settle → finish» остаются как есть. Отмена станет только
строже (например, `palettePlacement` в `stop`).

**Стоп.** Падение любого lifetime- или exit-теста либо изменение порядка завершения принятой
записи.

**Проверки.** `./dev test ApplicationExitTests InteractionLifetimeTests PlayerLifetimeTests PointerLifetimeTests ClipboardLifetimeTests OperationLifecycleTests SessionOwnershipTests maps`.
Debug, Release и ASan.

### Q7. Таблица старых имён сущностей молча становится пустой — подтверждено (I1, остаток)

**Где.** `Engine/Formats/Sources/LegacyObjectNBT.swift`, `names` (≈5–8). Если ресурс
`LegacyEntityNames.json` отсутствует или не разбирается, получается `[:]`. Тогда `identifier(_:)`
переводит «PigZombie» в `minecraft:pig_zombie`, хотя в таблице это `minecraft:zombified_piglin`.
В таблице 84 записи. Соседние таблицы (`BlockCatalog.shared.get()`,
`BedrockTranslation.shared.get()`) в такой ситуации бросают ошибку.

**Что не так.** Ошибка упаковки приложения превращается в тихую неверную конверсию данных
пользователя. Это нарушает инвариант «неизвестное не равно пустому».

**Сделать.** Загружать таблицу тем же механизмом, что `BlockCatalog`: ошибка возникает при
первом использовании и видна в импорте. Добавить тест, что ресурс загружается и содержит
`pigzombie`.

**Не ухудшим?** Меняется только путь отказа.

**Проверки.** `./dev test Formats`.

---

## 3. Волна 2 — одно знание в одном месте

### Q8. `StructureFileKind` вместо примерно 20 проверок расширения — дубль (F2)

**Где.**
- `Formats/StructureFormat.swift`: `load(… text: ext == "snbt", bedrock: ext == "mcstructure")` ≈11,
  `encodedRoot(_:extension:)` ≈35, `write` ≈101–104, список `extensions` ≈6.
- `WorldFiles/StructureSource.swift` ≈25, 79, 100–117.
- `WorldFiles/DocumentPersistence.swift` ≈99, `WorldFiles/StructureConversion.swift` ≈21–23,
  `WorldFiles/DocumentOpening.swift` ≈21, 27.
- `Features/Batch/NativeBatch.swift` ≈30, `Features/Editing/EditingSaving.swift` ≈89.

**Что не так.** Решение «какой это формат» принимается в девяти файлах через
`pathExtension.lowercased() == "…"`, а отдельно ещё и по корню NBT (`root["Regions"]`,
`format == "schematic"`). Возможности каждого вида, например «куда можно сохранить
legacy-копию» (`["nbt","snbt","schem","litematic","schematic"]`, ≈100), записаны отдельными
списками строк.

**Сделать.** В Formats добавить `enum StructureFileKind: CaseIterable` (nbt, snbt, sponge (.schem),
litematic, schematic, mcstructure). У него `init?(url:)`, `extensions`, `isText`, `isBedrock`,
`canHoldLegacyCopy` и одна функция определения по корню. Все сравнения расширений идут через
него. Название совпадает с условием аудита 12.10 «StructureFileKind у Formats».

**Не ухудшим?** Таблица «расширение → поведение» переносится 1:1. Нужен тест-таблица на все
расширения, включая регистр (`.NBT`). Форматы файлов не меняются.

**Стоп.** Любое расхождение в существующих тестах форматов или экспорта.

**Проверки.** `./dev test Formats WorldFiles EditingFileWorkflowTests FirstSaveWorkflowTests ExportPublicationTests NativeOperationsTests`.

### Q9. Вид ресурса `"block"/"item"/"entity"` передаётся строкой — строки (C7)

**Где.**
- `UI/DataUI/Sources/ResourcePicker.swift`: `kind: String? = "item"` и 5 проверок `kind == "block"`.
- `ResourceBrowserSession.swift` ≈80: `switch` по `"block"/"item"/"entity"`.
- `ResourceBrowser.swift` ≈111, `MaterialChoices.swift` ≈30 (`kind: "block"`),
  `CatalogPreview.load(kind: String?)`.
- `InventoryItemIcon.swift` ≈22: `kind == "entity" ? .entity : kind == "item" ? .item : .block`.
- `Assets/ResourceGuide.swift` ≈84–98: `kinds: Set<String>` и словарь приоритетов
  `[…][kind]!`.
- `CreativeResourceGroup.swift` ≈21, `ResourceGuidePanel.swift` ≈45.
- `Document/IndividualTemplate.swift` ≈6: у `IndividualKind` `rawValue` — подписи («Blocks»,
  «Entities», «Items», «Players»), а вид ресурса отдаётся строкой
  `resourceKind: String` (`"block"`, `"entity"`, `"item"`, `"player"`). Дальше эту строку
  сравнивают как текст.

**Что не так.** Опечатка компилируется. Неизвестная строка в `InventoryItemIcon` молча
становится блоком.

**Сделать.** Добавить в модуль Minecraft
`enum ResourceKind: String, Codable { case block, item, entity, player }`. От Minecraft зависят
и Assets, и Document, и DataUI; Document от Assets не зависит, поэтому Assets для этого типа
не подходит.
- `ResourceGuide.Entry.kinds` сделать `Set<ResourceKind>`.
- `IndividualKind.resourceKind` возвращает `ResourceKind`.
- `ResourcePicker`, `ResourceBrowserSession` и `CatalogPreview` принимают `ResourceKind`.
- На границах (ключи реестра, `entity_type`) строки остаются прежними.

**Не ухудшим?** `rawValue` равны нынешним строкам, поэтому JSON и кэш совместимы.

**Проверки.** `./dev test ResourceBrowserWorkflowTests ResourceSearchTests InventorySearchTests InventoryChoiceWorkflowTests CatalogPreviewTests DataEditing`.

### Q10. Упаковка квада в одном месте — дубль (D2); нужен замер

**Где.** Позиция `x | (y+2048)<<8 | z<<24` и её разбор:
- `TerrainMesher.swift` ≈208, 298;
- `QuadMerge.swift` ≈25, 27, 49, 66, 77;
- `SurfaceMesh.swift` ≈146, `PreviewBlocks.swift` ≈35, `ObjectQuad.swift` ≈35;
- `TerrainPacketCodec.swift` ≈108 (вместе с масками формы `0xc0000000`, `0xe0000000`,
  `0xfffe0000`);
- `Terrain.metal` ≈89, 183.

Грань — `surface >> 16 & 7`; флаг сохранённого света — `0x80000000`.

**Что не так.** Раскладка задана в двух языках без общего источника.
Если изменить её в одном месте, получится «немая» порча кэша или кадра.

**Сделать** после Q4 — это второй «путь» того же условия 12.10.
1. Swift: у `TerrainQuad` вычисляемые `x`, `y`, `z`, `face`, `layer` и `static func position(x:y:z:)`.
2. MSL и C: `static inline`-функции распаковки в `RenderStyle.h`.
3. Сначала перевести холодных потребителей: валидатор кодека, `PreviewBlocks`, `SurfaceMesh`.
   Горячие `TerrainMesher` и `QuadMerge` переводить только при нулевом замедлении.

**Не ухудшим?** Биты те же, формат кэша прежний, recipe не меняется.

**Стоп.** Любое замедление мешинга в замере. Тогда горячие места остаются как есть.

**Проверки.** `./dev test Meshing CacheTests LightingRegressionTests RenderingTests` и `./dev perf run` (мешинг, R512).

### Q11. Одна функция создания GPU-буфера — дубль (G2)

**Где.** `MetalRenderer.swift`:
- три локальных `buffer(...)`: `upload` ≈356, `setModel` ≈403, `preparePreview` ≈495;
- прямые `makeBuffer(bytes: $0.baseAddress!…)`: `init` (индексы и модели), движения в
  `setModel`, маска в `preparePreview`, `setSceneObjects`, `prepareBrush`;
- кортеж `(buffer: any MTLBuffer, count: Int)?` в `Geometry` (5 полей), `model`, `brushGeometry`
  и `sceneObjects`;
- такие же места в `AtmosphereRenderer` (звёзды) и `EffectRenderer`.

**Что не так.** В продукте 34 вызова `baseAddress!`. Каждый безопасен только благодаря своей
локальной проверке на пустоту: `!values.isEmpty`, у `PreviewCellMask` всегда есть хотя бы один
слот, `SceneObjects.validate`, `!lines.isEmpty`. Для пустого массива `baseAddress` равен `nil`.
Новый вызов без такой проверки приведёт к падению.

**Сделать.** Добавить `struct GPUBuffer { let buffer: any MTLBuffer; let count: Int }` и
`extension MTLDevice { func makeShared<T>(_ values: [T], label: String) throws -> GPUBuffer? }`.
Для пустого массива он возвращает `nil`, а при отказе выделения бросает
`"Metal \(label) allocation failed"` — тексты ошибок прежние.
Кольца на кадр (uniforms, animation, aura, guide) создавать через
`makeSharedBuffers(count:length:label:)`.

**Не ухудшим?** Вызовы `makeBuffer` те же, лишних копий нет. В `draw()` новых выделений
не появляется.

**Стоп.** Разница в пикселях.

**Проверки.** `./dev test LightingRegressionTests AtmosphereRenderingTests FluidRenderingTests RenderingTests EntityPreviewTests PlayerDisplayTests`.

### Q12. Проходы кадра как данные — сложно (G1 и новое)

**Где.** `MetalRenderer.swift`.
- `init` ≈236–261: один `selectionDescriptor` последовательно меняется и даёт 7 пайплайнов
  (selection, outline, brushOutline, guide, preview, modelBlend, model). Переставишь строки —
  изменится рендер.
- `draw` ≈663: выбор пайплайна вложенным тернарником на 6 исходов.
  ≈667: выбор геометрии ещё одним тернарником.
- Три почти одинаковых цикла «ореол → тёмная обводка → цвет»: `drawOutline` ≈744,
  кисть ≈788, ауры ≈808.
- Цвета литералами: тёмная обводка `(0.02,0.025,0.02)` — 4 раза, жёлтый выбор `(1,0.85,0.12)` —
  3 раза, белый hover `(1,1,1,0.9)` — 2 раза, синие границы `(0.3,0.62,0.95)`.
- `setDepthBias(overlay ? 4 : 0, slopeScale: 0, clamp: 0.000001)` повторён 3 раза.

**Сделать.**
1. `enum TerrainPass: CaseIterable { case opaque, overlay, objects, translucent }`.
   Свойства прохода: `cullMode`, `depthState`, `depthBias`, `pipeline(compact:)` и выбор
   геометрии колонки. Цикл по проходам читает эти свойства.
2. Функция `overlayPipeline(vertex:fragment:blend:)` и 7 явных вызовов, как уже сделано
   для terrain (`pipeline(blend:objects:compact:)`).
3. `drawLayeredLines(colors:widths:depths:vertexCount:)` для трёх обводок.
4. `enum OverlayPalette` с именованными цветами.

**Не ухудшим?** Последовательность вызовов encoder та же; пиксели обязаны совпасть.
Делать после коммита текущей FPS-работы в этом файле; с пунктом R6 плана 17.10 (CPU кадра)
делать последовательно, не одновременно.

**Стоп.** Разница в пикселях или рост CPU-времени кадра в замере.

**Проверки.** Тесты рендера из Q11 и замер кадра FPS-харнессом.

### Q13. Мелкие близнецы — одно знание в 2–8 местах

Каждая строка таблицы — отдельный коммит или маленькая пачка. Поведение не меняется.

| Знание | Где сейчас | Единый владелец |
|---|---|---|
| Идентификатор → отображаемое имя (C9) | `DataUI/MaterialChoices.swift` ≈23, `Shell/SceneLightingControls.swift` ≈74, `Document/ObjectNames.swift` ≈8 | `ObjectNames.display` (уже есть) |
| Разбиение строки поиска на слова | `Assets/ResourceGuide.swift` ≈73, `Inspection/ObjectSearch.swift` ≈59 — одно выражение | функция в Minecraft, например `String.searchTokens` |
| Разбор числа с типографским минусом (C10) | `Shell/WorkspaceSheets.swift` ≈50, `Document/NBTOutline.swift` ≈168 | одна функция в Document или WorldModel |
| Начало координат структуры по высоте (D8) | `WorldFiles/StructureSource.swift` ≈29, `Meshing/SurfaceMesh.swift` ≈64 (`size.y > 2048 ? -2048 : size.y > 320 ? -64 : 0`) | функция в WorldModel |
| «Нижняя половина двери + facing» (E2) | `Voxel/PlacementAnalysis.swift` ≈37, `Voxel/PlacementCleanup.swift` ≈72, `Meshing/StructureAnalysis.swift` ≈342 | `DoorState(state)` в Voxel |
| Пределы скорости полёта (D6) | `MetalViewport.swift` ≈307 (колесо), ≈417–418 (клавиши): `min(1024,…*2)`, `max(4,…/2)` | `FlightCamera.faster()` и `slower()` |
| Радиус карты ↔ размах в блоках | `MapSession.swift`: `(span/16-1)/2` — 6 раз, `(radius*2+1)*16` — 2 раза; ещё `WorkspacePreferences.map` ≈48 | `MapSettings.radius(forSpan:)` и `span` |
| Дневной цвет неба (G4) | `ViewOptions.swift` ≈89 (`DaylightPreview.sky`), `MetalRenderer.swift` ≈439, ≈619 | `DaylightPreview.daySky` |
| Кадры в полёте (D7) | `MetalRenderer`: `freeSlots = [0,1,2]`, 4 кольца `(0..<3)`, модель `[0,1]` и `(0..<2)`; `MetalViewport.maximumDrawableCount = 3`; кольца в `AtmosphereRenderer`/`EffectRenderer` | `RenderFrames.inFlight = 3`, `modelInFlight = 2` |
| Имя файла региона | `AnvilReader.swift` ≈20, `AnvilWriter.swift` ≈83, `WorldSavePlan.swift` ≈26, `WorldWriteNotice.swift` ≈24 (`r.X.Z.mca`); внешний чанк `c.X.Z.mcc` в `WorldSaveReceipts` | `RegionFile.name(…)` в WorldFiles |
| Лимит NBT 64 MiB | `NBTWriter` (2), `NBTListRecords` (2), `SNBT` (2), значение по умолчанию в `BinaryInput.decode` | `NBTLimits.maximumBytes` (`NBTLimits` уже есть) |
| 12 последних материалов (M7) | `WorkspacePreferences.swift` ≈73, `EditingSession.swift` ≈282 | константа у `EditingMaterialModel` |
| Пути `Library/Application Support/minecraft` и `…/Structura` (M14) | `MinecraftClient.swift` ≈11, `WorldLocations.swift` ≈13, `LaunchOptions.swift` ≈14–15, `FragmentLibrary.swift` ≈36 | один владелец каталогов в Minecraft; база — `FileManager.url(for: .applicationSupportDirectory, …)` |
| Зажим в пределах мира в карте | `MapSession.swift` ≈372, ≈395: `simd_clamp(…, WorldLimits.horizontal…)` (по Y тоже горизонтальный предел) | `WorldLimits.clamp(_:)` |

**Не ухудшим?** Значения переносятся литерально, поведение не меняется. Пункт «Пределы
скорости» и «Кадры в полёте» относятся к файлам, которые сейчас в работе.

**Проверки.** Тесты владельца файла (карточки `Modules/*/AGENTS.md`) и `./dev check --quick`.

---

## 4. Волна 3 — упрощение крупных типов и функций

### Q14. EditingSession: диагностика, строковые команды, init — сложно (J3, M2, M3, M11, A5)

**Где и что.** `Features/Editing/Sources/EditingSession.swift`.
- Диагностика вплетена в логику (J3):
  - `issues?.enabled == true ? ProcessInfo.processInfo.systemUptime : 0` — 2 раза (≈676, ≈694);
  - `operations.diagnosticID ?? ""` — 6 раз;
  - `details: [String: String]` с ключами `"operation_id"`, `"blocks"`, `"selection"`, `"error"`;
  - статусы строками `"Done"`, `"Cancelled"`, `"Failed"`; вызов
    `IssueSink.action(_:status: String, …)` (`Diagnostics/IssueSink.swift` ≈7);
  - `screen: structure == nil ? "World" : "Structure"` — 5 раз (≈401, 422, 677, 700, 814).
- `apply()` (≈294–301) запоминает штамп, вызывает `stopStamping()`, который штамп стирает,
  и возвращает его обратно (M3).
- `copy(_ intent:)` первой строкой раскладывает `CopyIntent` обратно в три Bool:
  `let move = intent == .move, place = …, stamping = …` (≈480, M2).
- `stepX`, `stepY`, `stepZ` — три отдельных `Int` (≈146–148, M11) и далее `SIMD3(stepX,stepY,stepZ)`.
- `navigateHistory` (≈414–421) создаёт `"Undo"/"Redo"/"History"` и тут же сравнивает эти
  строки, чтобы выбрать сообщение.
- `fileAction` (≈682) делает подпись ошибки из текста статуса, удаляя
  `"…"`: `text.replacingOccurrences(of: "…",with: "")`.
- `init` (≈171) — одна строка на 709 символов: 12 параметров, из них 6 замыканий-портов.

**Сделать.**
1. Значение `OperationTrace`: создаётся в начале операции, знает `enabled`, `started`,
   `diagnosticID` и `screen`; `finish(.done(details) | .cancelled | .failed(error))`.
   Статусы — `enum ActionOutcome: String { case done = "Done", cancelled = "Cancelled", failed = "Failed" }`:
   строки в журнале те же. `IssueSink.action` принимает `ActionOutcome`.
2. `private var screen: String`, вычисляемое один раз.
3. В `PlacementSession` добавить `endPreview()` (или `stopStamping(keepingStamp:)`), чтобы в
   `apply()` не было восстановления.
4. `copy` — исчерпывающий `switch intent`.
5. `step: SIMD3<Int>`; поля UI привязать к компонентам.
6. `enum HistoryMove { case undo, redo, jump(Int) }` с `progressMessage` и `label`.
7. У `fileAction` — отдельные параметры `name` (для журнала) и `status` (для экрана).
8. `struct EditingPorts` (chooseFile, cancelFileChoice, chooseFirstSaveFile, showPreview,
   showIsolation, changed) с тестовыми умолчаниями. `init(document:structure:ports:…)` — по
   строке на параметр. Это следует решению 0003: «EditingSession получает узкие зависимости».

**Не ухудшим?** Строки журнала JSONL (ключи, статусы, `operation_id`) должны совпасть. Сравнить
одну записанную строку до и после в `ObservabilityTests`/`DiagnosticsTests`. Тексты статуса
на экране те же.

**Стоп.** Отличие в журнале или в тексте статуса.

**Проверки.** `./dev test editing StampPlacementTests EditingCancellationTests DocumentHistoryTests ObservabilityTests DiagnosticsTests EditorToolsTests ClipboardLifetimeTests`.

### Q15. DocumentSession.open и соседи — сложно (B1, C4)

**Где.** `Shell/Sources/App/DocumentSession.swift`.
- `open(...)` (≈162–311) — 150 строк. Внутри 10 проверок актуальности в нескольких вариантах:
  `ticket == generation,!Task.isCancelled`, плюс `self.editing === current`, плюс `!closing`.
  Во всём файле таких проверок 19 (B1).
- Внутри `open` смешаны:
  - подготовка новой структуры (≈245–260): `"minecraft:stone"`, инструмент Paint,
    `camera.yaw = 135; camera.pitch = 35`, отступ `*0.9+4`;
  - разбор проблем открытия по имени файла (≈273–276):
    `["level.dat","weather.dat","world_clocks.dat"].contains(issue.file.lastPathComponent)`
    выбирает префикс `"World environment: "` или `"Unable to read local player: "`;
  - установка рабочего пространства.
- ≈305: `title.replacingOccurrences(of: " — Structura",with: "")` при уже существующем
  `documentName` — последний остаток C4 по долгу.
- `goToPlayer` (≈754–770): `showPlayer(player); look(at: position+SIMD3(0,0.9,0)); startLooking()` дважды.
- `mapClick` (≈583–590): вызов с побочным эффектом и колбэком прямо в условии `if` (M4).
- `NSEvent.modifierFlags` читается в модели (≈592, M10).

**Сделать.**
1. `private func isCurrent(_ ticket: Int, editing: EditingSession? = nil) -> Bool`.
   Варианты, которые намеренно различаются (с `exit.busy` или без), назвать явно.
2. Вынести `adopt(_ workspace:)`, `prepareNewStructure(_ editing:, structure:)` и
   `reportOpeningIssues(_ source:, materials:)`.
3. Проблема открытия должна нести свой вид с места создания: `FileReadIssue.scope`
   (`.environment`/`.player`) или два списка в `DocumentOpening`.
4. `documentName ?? ""` вместо разбора заголовка.
5. В `mapClick` сначала вызвать `resolvePoint` и сохранить результат, потом ветвиться.
6. Shift передавать параметром из `MetalViewport`, где событие уже есть.

**Не ухудшим?** Порядок шагов открытия не меняется; тексты Issues те же.

**Стоп.** Любое падение в наборе `opening` или в навигации.

**Проверки.** `./dev test opening NavigationRegressionTests SessionOwnershipTests WorkspaceNavigationTests PlayerDisplayTests MapNavigationTests`.
Debug и Release.

### Q16. Функции-монолиты

Длина посчитана скриптом по скобкам на текущем дереве.

| Функция | Строк | Что сделать | Осторожно |
|---|---|---|---|
| `MetalRenderer.draw` | 320 | Этапы: `frameUniforms`, `visibleColumns`, `encodeSky`, `encodeTerrain` (Q12), `encodePreview`, `encodeAtmosphere`, `encodeOverlays`, `submit` | В этом же коде работают R6 и FPS-план — после них; новых выделений на кадр нет; замер CPU кадра |
| `TerrainMesher.build` | 236 | Вынести только холодные части: подготовку, итог, issues | Горячий цикл не трогать; замер мешинга |
| `ObjectMesher.attach` | 174 | Разделить по видам объектов | Пиксели `EntityPreviewTests`, `ModelInspectionTests` |
| `DocumentSession.open` | 150 | Q15 | |
| `ProjectionSession.refresh` | 148 | Этапы запроса, вместе с Q21 | `ProjectionTests` |
| `WorldMapProjection.projected` | 134 | Этапы геометрии, растра и выдачи | `maps`, `MapSlidingProjectionTests` |
| `MetalRenderer.init` | 122 | Помощники из Q11 и Q12 | Пиксели |
| `AtmosphereResources.load` | 118 | Отдельный загрузчик на файл ресурса | `AtmosphereRenderingTests` |
| `WorldSavePlan.init` | 116 | Шаги по колонке, возвращающие значения: `entityChange`, `poiInvalidation`, `regionChange` вместо семи накапливаемых словарей | Путь Save: `save`, `contracts`, независимый Python-читатель, Debug/Release/ASan; делать последним |

Большие `body` во вьюхах — в Q22.

### Q17. Мёртвый код, мёртвый параметр, пустые каталоги — подтверждено

**Сделать.**
- Удалить объявления, на которые нет ни одной ссылки в Modules, App и tools (проверено `rg -w`):
  - `WorkspacePreferences.makeProjectionSession(document:)` (≈32);
  - `WorldDocument.exportState()` (≈97);
  - `BlockEntityType.isContainer(_:)` (≈10);
  - `TerrainCoordinator.approximateTypes` (≈19);
  - `EditingSession.selectedEntityBox` (≈191).
- Мёртвый параметр: второй аргумент `EditingSession.showPreview: (PreviewGeometry?, UInt64)`
  игнорируют все 7 реализаций — `DocumentWorkspace.swift` ≈42 и 6 тестов
  (`{ geometry,_ in … }`). Новая сигнатура: `(PreviewGeometry?) async throws -> RenderPreview?`.
  Свойство `previewTicket` остаётся: его использует `HoverKey`.
- Пустые каталоги, которых нет в git, остались после переноса и сбивают с толку при осмотре:
  `Modules/Shell/Sources/{Cache,Diagnostics,Document,Features/*,Formats,Geometry,Rendering,Resources/Licenses,Streaming,Tools,WorldIO}`
  и `Modules/Engine/Geometry/Sources`. Удалить командой `find Modules -type d -empty -not -path '*/.build/*' -delete`;
  сначала посмотреть список без `-delete`.
- Не обязательно: `DocumentWorkspace.editing` — вычисляемое свойство, которое создаёт
  EditingSession при первом чтении (A5). Можно создавать сессию явно в `connect(clipboard:)`.

**Проверки.** `./dev build`, `./dev check --quick`, `./dev test editing PreparedEditWorkflowTests EditingCancellationTests`.

### Q18. `RegionFolder` вместо строк папок — строки

**Где.** `WorldModel/QuarantinedRecord.swift` ≈5: `folder: String`. Имена папок `"region"`,
`"poi"` и `"entities"` разбросаны по WorldFiles и Document; больше всего — 19 в
`WorldSavePlan.swift` (`paths`, фильтры `$0.folder == "entities"`). Ещё есть
`WorldDirectory`, `AnvilReader`, `DocumentPersistence` и `WorldSaveReceipts`.
Часть совпадений `"entities"` — ключи NBT (Bedrock, `StructureFormat`); их не трогать.

**Сделать.** `enum RegionFolder: String, Codable { case region, entities, poi }`.
`rawValue` прежние, поэтому любое уже закодированное значение `QuarantinedRecord` читается
как раньше. Делать вместе со строкой «Имя файла региона» из Q13.

**Не ухудшим?** Нужен тест декодирования старого JSON `QuarantinedRecord`.

**Проверки.** `./dev test WorldFiles QuarantineWorkflowTests save`.

### Q19. Теги NBT по имени — строки (D9)

**Где.** `NBT.tag: UInt8` (`WorldModel/NBT.swift` ≈107) не имеет именованных значений.
В продукте около 120 сравнений и конструкций вида `.tag == 10`, `type == 9`, `.list(type: 10, …)`;
одних `.list(type: 10` — 81. Около 20 мест читают одну сущность, заворачивая её в список
прямо на месте: `WorldEntity.read(.list(type: 10,[node])).first`
(`DocumentSession.showPlayer`, `EditProposal`, `CatalogPreview`, `InventoryItemIcon`,
`IndividualSession`, `EntityTransform` и другие).

**Сделать.**
- `enum NBTTag: UInt8 { case end, byte, short, int, long, float, double, byteArray, string, list, compound, intArray, longArray }`.
- `NBT.compounds(_:)` вместо `.list(type: 10, …)`.
- `WorldEntity.read(compound:) throws -> WorldEntity?`.

Механическая замена, по одному модулю за коммит.

**Не ухудшим?** Байты NBT те же; это проверяют round-trip-тесты.

**Проверки.** `./dev test Formats WorldModel Document NBTEditingTests EntityPreservationTests`.

### Q20. «Отсутствующая колонка» — строка внутри дайджеста — строки (C6); низкий приоритет

**Где.** `Document/WorldGrowth.swift`: `DocumentSource.vacant` строит дайджест
`Data("Structura absent column v1:\(version)".utf8)`, а `vacantVersion(_:)` разбирает
его обратно. Используется в `DocumentSave`, `DocumentEditing`, `DocumentState.stateDigest`,
`DocumentWrite`, `WorldSavePlan`, `WorldSaveReceipts` и `DocumentPersistence` — около 15 мест.

**Что не так.** Тип не отличает «хеш содержимого» от «колонки нет». Проверено:
`DocumentState` и `WorldSaveReceipts` в памяти, на диск этот дайджест не пишется.

**Сделать** только при следующей правке пути Save: ввести
`enum SourceDigest: Hashable { case content(Data), vacant(version: Int) }` и `var bytes: Data`
(старые байты для хеша состояния).

**Стоп.** Требуется менять более 15 сигнатур без другой пользы — отложить.

**Проверки.** `./dev test save contracts DocumentTests`.

### Q21. Одна система наблюдения: начать с PlayerSession — подтверждено (A3)

**Где.** На `ObservableObject` и `@Published` остались `PlayerSession`, `ProjectionSession`,
`MapPlaneSession`, `CursorPreview`, `ObjectSearchSession` и `IssueLog`; остальное — `@Observable`.
`PlayerSession.inventoryInputChanged()` вручную вызывает `objectWillChange.send()`
(`Features/DataEditing/Sources/PlayerSession.swift` ≈94). При этом `drafts`, `inventoryInputs`,
`propertyInputs`, `revision` и `world` не опубликованы, а вычисляемые `hasUnsavedChanges`
и `dirtyCount` зависят от них. Экран обновится, только если одновременно изменилось
какое-то `@Published`-поле.

**Сделать.** По условию долга — один сценарий за раз. Первым перевести `PlayerSession` на `@Observable`:
- убрать `@Published` и ручной `send`;
- во вьюхах заменить `@ObservedObject` на обычную ссылку или `@Bindable`;
- оставить `didSet` у `text`.

Apple прямо указывает, что Observation обновляет вьюхи только по свойствам, которые читает
`body` (источник ниже).

**Не ухудшим?** Обновлений `body` станет меньше. Риск — экран, который полагался на «любое
изменение объекта». Его ловят `ObservationBoundaryTests` и сценарии игроков.

**Стоп.** Экран игроков перестал обновляться после правки инвентаря или черновика.

**Проверки.** `./dev test players ObservationBoundaryTests InventoryItemWorkflowTests PlayerProfileWorkflowTests InterfaceTests`.

### Q22. UI: общий степпер и меньшие `body`

**Где.**
- 8 пар кнопок «−/+» с разной шириной (24, 28, 32 или без ширины). Подписи доступности есть
  только у одной пары (`WorkspaceInspector.swift` ≈33–34, «Zoom out/in»). Остальные:
  - `MapPanel.swift` ≈59/61 и ≈126/127;
  - `WorkspaceOverlays.swift` ≈152/154;
  - `SelectionBoundsPanel.swift` ≈57/61;
  - `EditingPanel.swift` ≈119/120;
  - `BlockRotationPanel.swift` ≈27/28;
  - `ProjectionDetail.swift` ≈33/34.

  Без подписи доступности VoiceOver озвучивает только сам символ.
- Большие `body`: `WorkspaceInspector.body` (102 строки), `EditingPanel.blockSection` (76),
  `ResourceBrowser.content` (76), `PointerTools.body` (72 строки, 7 тыс. символов),
  `ProjectionPanel.body` (71), `IndividualCatalog.body` (69).

**Сделать.**
- В PixelUI добавить компонент `StepButtons(decrease:increase:label:)` в стиле только что
  добавленного `IconActionButton`, с `accessibilityLabel` и `help`.
- Большие `body` разбить на подвьюхи, получающие только то, что они читают. Это и ускоряет
  проверку типов, и сужает пересчёт (WWDC23 «Demystify SwiftUI performance»).

Делать после того, как будет закоммичена текущая UI-работа в этих файлах. Направление
«мир всегда на экране» не затрагивается.

**Проверки.** `./dev test InterfaceTests CompassLayoutTests ToolCoverageTests` и offscreen-формы.

### Q23. Форматирование — только затронутое (M12)

В продукте 1030 строк длиннее 160 символов (такой лимит задан в `.swift-format`) и 200 строк
длиннее 220 символов. Самые длинные:
- `CreativeResourceGroup.swift` ≈40 — 1206 символов;
- `Package.swift` ≈54 — 1033;
- `EditingSession.init` — 709;
- `StructureAnalysis.swift` ≈116 — 685.

Около 1,4 тыс. строк содержат несколько операторов через `;` (оценка по шаблону без строковых
литералов). Массовое переоформление не нужно (docs/dev.md). В каждом пункте Q форматировать
только изменённые файлы (`swift format -i <файлы>` с конфигом проекта), отдельным первым
коммитом, чтобы ревью логики было чистым.

---

## 5. Волна 4 — ошибки и тесты

### Q24. Типы ошибок по месту потребности — строки (I3); по частям

**Где.** `WorldModel/WorldData.swift`: `WorldError` с вариантами `invalid(String)` и `notGenerated`.
`.invalid("…")` встречается 910 раз. `EditingSession.fail` различает ошибки только как
`error is WorldError ? "operation.rejected" : "operation.failed"`. В тестах 76 проверок
`localizedDescription.contains("…")` и ещё около 80 проверок текста статуса
(`message.contains`, `XCTAssertEqual(…message…)`). Любая правка текста ломает тесты, и код
не может отличить, например, превышение лимита от конфликта.

**Сделать.** Это совпадает с условием 12.10: «коды read/support/limit/conflict и один status formatter».
- Добавить к `WorldError` вариант с кодом, например
  `case rejected(WorldErrorCode, String)` с кодами `limit`, `unsupportedVersion`, `outOfRange`,
  `invalidProperty`, `conflict`, `sourceChanged`. `errorDescription` не меняется.
- Переводить только места, которые проверяют тесты или код: глубина и размер NBT,
  DataVersion, границы координат и выделения, свойства блоков, конфликт назначения
  экспорта, изменённый источник. Соответствующие тесты проверяют код, а не подстроку.
- `fail()` берёт код из ошибки.

**Не ухудшим?** Тексты сообщений те же; тесты сначала проверяют и код, и прежний текст.

**Стоп.** Переход требует менять сотни мест без потребителя — остановиться на местах
с потребителем.

**Проверки.** Тестовые классы, которые сейчас проверяют текст:
`./dev test Formats WorldFiles Voxel CoordinateBoundaryTests NBTDepthTests WorldVersionSafetyTests WorldBlockRegistryTests OBJDestinationTests DirectoryStageTests`.

### Q25. Ожидание по событию, а не по времени (K4)

**Где.** В тестах 33 вызова `Task.sleep` и 23 цикла опроса вида
`for _ in 0..<1000 where условие { sleep }`. Например, `ObservabilityTests.swift` ≈40–108
и фиксированные паузы 400 и 100 мс в `InterfaceTests.swift` ≈579–581. Цикл `for … where`
тихо выходит по счётчику: тест падает дальше с непонятной причиной или проходит случайно.

**Сделать.** В `TestSupport` добавить `waitUntil(_ condition:, timeout:, message:)`, который
бросает ошибку по таймауту (по образцу `waitForQueuedWork`). Фиксированные паузы заменить
ожиданием события или `WorkQueueGate`.

**Стоп.** Время прогона `./dev test responsiveness` выросло.

### Q26. Общая подготовка тестов (K5)

В тестах 60 временных каталогов `temporaryDirectory.appendingPathComponent(UUID().uuidString)`,
334 ручных `removeItem(at:)` и 159 ручных `WorldDocument(world:…)`.
В `TestSupport` добавить `TemporaryDirectory` с автоматической очисткой (`addTeardownBlock`)
и фабрику документа для типовых случаев. Переводить файлы по мере правки, не пакетом.

### Q27. Имена тестов по предмету (K2)

Остались имена по истории работ: `CompletionTests`, `CurrentEraseTests`, `CurrentInteractionTests`,
`CurrentPlacementTests`, `FollowthroughTests`, `GestureCompletionTests`, `InteractionRefinementTests`,
`MigrationCompletionTests`, `MigrationParityTests`, `MigrationTests`, `ReviewRegressionTests`,
`UserScenarioRepairTests`, `WorkbenchParityTests`, `WorkbenchRegressionTests`, `EditingRefinementTests`,
`EditorFeedbackRegressionTests`, `WorkbenchFeedbackTests`, `SceneEditingRegressionTests`.
Переименовывать только вместе с переносом тестов к пакетным владельцам (C12 плана 17.10),
и только с согласия пользователя. Группы в `tools/dev.py` (`GROUPS`) обновить в том же коммите.

---

## 6. Порядок

1. Q17 — разминка без риска.
2. Q1 — пользователь видит неверный ghost.
3. Q3, шаги 1–2.
4. Q2, шаг 1.
5. Q5, Q7.
6. Q13 — по строке.
7. Q8, Q9, Q18, Q19.
8. Q14, Q15, Q6.
9. После коммита FPS-работы: Q11 → Q12 → Q4 → Q10 (с замером).
10. Q21, Q22, монолиты из Q16 (`WorldSavePlan` последним).
11. Q24 по частям, Q25, Q26. Q27 и Q20 — только по согласию или попутно.

Q23 сопровождает каждый пункт: форматировать только затронутые файлы.

## 7. Уже исправлено после ревью 10.10

Сверено с текущим кодом:
- C1: сохранение больше не решает по метке `"Saved"`.
- C2: режим вращения не определяется по `·`.
- C5: разделы NBT — `NBTSection.Kind`.
- C8: SQL с интерполяцией не найден.
- F5: один `transaction` в `TerrainDiskCache`, ROLLBACK только при ошибке.
- G6: `HoverKey` — структура.
- H4: `catalogDrafts` ограничен вытеснением `recent` (64).
- M13: меню не ищется по видимому заголовку.

Закрыты по [снимку долга](../archive/2026-10-14/debt-reviewed-state.md), здесь не перепроверялись:
D1, D3, D5, E1, E7, F7, J1, J2, K1.

## 8. Не делать (уже отклонено или польза не доказана)

- Универсальный `BoundedCache` (H1) — отклонён в снимке долга.
- Замена `WorkScheduler`/`WorkPool` на `TaskGroup` (B2) — сохранены по разведке балласта 14.10.
- Узкие протоколы вместо `in: session` (A2; 127 вызовов) — решение 0004 против «десятков
  интерфейсов, повторяющих сеанс».
- Массовый swift-format.
- Удаление LegacyDraft, Fragments и импорта прежнего редактора (L1).
- `CancellationProbe` через 129 сигнатур `check:` (B5): много правок без пользы; только попутно.
- Убрать `Task.detached` в `DocumentSave` (B4) — только в рамках сценария отмены Save.
- Новая задача на каждый кадр (G5) — только после замера R7.
- Перевод всего JSON ресурсов (`[String: Any]` в Assets) на `Decodable` без найденного дефекта (F6).
- HD-текстуры (E8): все тайлы сейчас 16×16 — это решение о продукте, а не чистка.
  При возвращении к теме размер тайла держать в одной константе: сейчас 16/64/256/1024 и
  5 mip-уровней записаны в `TextureAnimation`, `TextureMipmaps`, `Materials` и `MetalRenderer`.

## 9. Проверено, дефекта нет

- `TerrainPacketCodec`: `baseAddress!` защищён `count > 0`; входные данные кэша проверяются
  полностью.
- `PreviewCellMask` всегда содержит хотя бы один слот, `SceneObjects.validate` запрещает пустую
  геометрию, поэтому текущие `baseAddress!` в рендере безопасны (Q11 о будущих местах).
- `CatalogPreview` сбрасывает кадры в начале запроса, поэтому `catch {}` не оставляет чужой
  preview. Остальные `catch {}` (`InventoryGridPanel`, `ResourcePicker`, `CursorPreview`) —
  ожидаемое «нет иконки».
- `palettePlacement` после `stop()` — защищён проверкой `!closing` (Q6 убирает зависимость от неё).
- Порядок `Task { await coordinator.update(position:) }` из `tick` и `moveCamera`: при одинаковом
  приоритете очередь FIFO, признаков перестановки нет. Не трогать.
- В продуктовом коде не найдено других мест, которые разбирают показываемый текст, кроме Q2,
  Q14 (`navigateHistory`, `fileAction`) и Q15 (проблемы открытия).

## 10. Источники

- Apple: [Migrating from the Observable Object protocol to the Observable macro](https://developer.apple.com/documentation/swiftui/migrating-from-the-observable-object-protocol-to-the-observable-macro) —
  обновление по прочитанным свойствам, отслеживание опционалов и коллекций (Q21).
- Apple Developer Forums: [структура в .h для шейдеров и Swift](https://developer.apple.com/forums/thread/115086);
  пример Apple с общим заголовком шейдера и Swift — [AccessibilityUIExamples](https://developer.apple.com/library/archive/samplecode/AccessibilityUIExamples/Listings/AccessibilityUIExamples_Stepper_Bridging_Header_h.html) (Q4, Q10).
- WWDC23 [Demystify SwiftUI performance](https://developer.apple.com/videos/play/wwdc2023/10160/),
  [конспект](https://wwdcnotes.com/notes/wwdc23/10160) — узкие зависимости и выделение подвьюх (Q22).
- Swift Forums: [SE-0413 Typed throws](https://forums.swift.org/t/se-0413-typed-throws/68507) —
  типизированные ошибки уместны там, где набор ошибок стабилен; в остальных местах — коды (Q24).
- [Primitive Obsession](https://refactoring.guru/smells/primitive-obsession) и приём Фаулера
  «Replace Primitive with Object» (Q3, Q8, Q9, Q18, Q19, Q20).
