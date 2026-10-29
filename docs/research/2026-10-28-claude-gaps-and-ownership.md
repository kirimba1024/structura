# Пробелы, винегрет и перепутанные обязанности — Claude, 28.10.2026

Автор — Claude (Opus 5.5). Запрос пользователя: найти, где мы оставили пробелы,
что не доделали, забыли или пропустили, где вайбкодинг и моветон чувствуются
сильнее всего, где код перемешан и где перепутались зоны ответственности.

Это ревью и советы; исполнение — по выбору пользователя, одним конечным блоком
из [очереди](../plan.md). Прежние находки не повторяются: здесь только новое и
короткий статус старого. Предыдущие отчёты: [качество кода, Claude-1…9](2026-10-27-claude-code-quality.md),
[слабости вайбкода, VC-1…7](2026-10-27-claude-vibe-coding-weaknesses.md),
[читаемость, K1–K11](2026-10-26-code-readability.md), [дубли, DUP27](2026-10-27-duplication-cleanup.md),
[живое ревью 28.10](2026-10-28-workspace-review.md).

Снимок: `main` на `e18107db` и незакоммиченная работа Codex (Wiki, Fill, Terrain,
порталы, USDZ — 43 изменённых и 18 новых файлов). Номера строк верны на момент
записи; если строка сдвинулась, искать по символу. Кроме этого файла ничего не
менялось. Сборки, тесты и окна не запускались; `./dev health` — только чтение.

## Коротко

1. **Модовые блоки не показываются никогда.** Путь блоков жёстко привязан к
   namespace `minecraft` в четырёх местах. Модовый блок становится кубом
   missing-texture, даже если подложить jar мода как пак. Для модового сервера и
   пака структур для модпака это прямая дыра. Ни решения, ни теста на это нет. (G1)
2. **У режимов главного ряда нет владельца.** Девять кнопок ряда выглядят
   равноправными, а в коде это пять разных механизмов. `editorMode` вычисляется из
   пяти источников. Девять функций входа выполняют шесть разных наборов шагов.
   Сам ряд и маршрутизатор разделов лежат в папке Editing. simp:S2 писался до
   Jigsaw, Wiki, Fill и Terrain, и долг растёт быстрее очереди. (G2)
3. **Isolate — две реализации, а рядом третья основа.** Изоляция области работает
   в обычной сцене с инструментами. Изоляция виртуальной структуры — отдельный
   Metal-холст модуля Analysis с орбитой и анимацией. Дочерний документ мастерской
   (`StructureWorkshop`) уже умеет «свой документ, история, Save». UI28-13 и
   UI28-14 стоит строить на одной из этих основ, иначе появится четвёртая. (G3)
4. **Новая возможность расползается по владельцам.** Незакоммиченная Wiki уже
   занимает 12 файлов у шести владельцев. HTTP-клиент и дисковый кэш лежат в
   Assets, рядом с текстурами, и у кэша свой LRU. Навык `$new-feature` знает
   правильное место, но включается только по запросу. (G4)
5. **У Save четыре владельца, а `EditorSaveOwner` знает два.** Условие «это Save
   jigsaw» повторено в `EditorCommand.swift` четыре раза, условие «сейчас открыта
   форма данных» — семь раз. (G5)
6. **Находки теряются механически.** `.ignore` прячет `docs/research` от `rg`.
   Все карточки отсылают за открытыми находками в `docs/debt.md`, а там четыре
   строки. В плане около 40 пространств ID. В 28 решениях живая приёмка открыта,
   закрытой нет ни одной. (G10)
7. **`build/` занимает 138 ГБ и растёт примерно на 6–8 ГБ в день.** Правила
   очистки нет, свободно 109 ГБ. На 746 путей в `build/` ссылаются документы, хотя
   каталог не хранится в git. (G11)
8. **Прошлые находки не закрываются, а копии растут.** Геометрия колонки (VC-2)
   собрана вручную уже в шести местах: шестым стал атлас. Остальные пункты VC
   не тронуты, и ни одна предложенная проверка не добавлена. (статус в конце)

## Что сделано хорошо

- Границы Engine держатся: `check-architecture.py` запрещает UI/GPU-импорты и
  чужие зависимости, а храповики (`workPools`, `ObservableObject`, литерал `3955`)
  действительно работают.
- Классификация блоков в основном собрана в одном `BlockTraits`; `RecencyOrder`
  общий для кэшей Streaming и MapsCore.
- Целостность Save, typed NBT и чужие поля защищены тестами обрыва и независимым
  чтением.
- Свежесть поздних ответов везде проверяется явно (ticket, generation).

## Находки

### G1. Ресурсы модов: путь блоков знает только `minecraft`

| Место | Что делает |
|---|---|
| `Materials.swift:109` (`MaterialLibrary.load`) | Текстуры блоков берутся только из `assets/minecraft/textures/block/`; ключ слоя — путь без namespace |
| `Materials.swift:153` | Модели блоков — только из `assets/minecraft/blockstates/` |
| `Materials.swift:207–209` (`resolvedMaterial`) | Не-`minecraft` блок ищет слой по полному ID, а таких ключей нет → слой 0, missing-texture |
| `BlockModelLoader.swift:140–141` (`texture`) | Текстура модели с namespace мода → слой 0 |

Номера строк — по рабочему дереву 28.10 13:40: Codex параллельно правит эти файлы
(порталы, [0258](../decisions/0258-portal-models-and-texture-sources.md)), поэтому
искать по символу. Решение 0258 и проверка 26 684 состояний 1060 ванильных блоков
покрывают vanilla; модовый namespace ими не затронут.
| `ResourceGuide.swift:90`, `:115` | Имена — только из `assets/minecraft/lang/en_us.json`, теги — только из `data/minecraft/tags/` |

`ZipArchive(url:packs:)` уже умеет накладывать несколько архивов. Текстуры
предметов (`ResourceTexture.swift:28`) и шрифты учитывают namespace. Значит,
дело не в архитектуре: путь блоков просто не доделан. В Minecraft namespace —
это каталог прямо под `assets/`, у мода он обычно совпадает с modid, и каждый мод
с блоками несёт свой мини-ресурс-пак ([Forge: модели](https://docs.minecraftforge.net/en/1.17.x/models/introduction/),
[Minecraft Wiki: модели](https://minecraft.wiki/w/Tutorial%3AModels)).

**Почему это важно.** Основной пример продукта — модовый сервер, конечная цель —
пак структур для модпака ([JIG27](../product/jigsaw-structure-packs.md)). Части
пака из модовых блоков в редакторе будут розово-чёрными кубами.
[compatibility.md](../product/compatibility.md) честно говорит, что «наличие блока
в данных не гарантирует точную модель», но путь «подложить jar мода» не описан и
не проверен.

**Как сделал бы человек.** Перечислял бы `assets/*/blockstates` и
`assets/*/textures/block` по всем namespace, а ключ слоя хранил бы как
`namespace:path`. Тест — маленький синтетический пак `example:` с блоком,
моделью и текстурой.

**Что сделать — сначала вопрос пользователю.** Нужен ли показ модовых блоков из
jar модов? Если да — это небольшой блок в Assets. Цена: время загрузки растёт на
число модовых текстур, а лимит texture array (`textureLayerLimit`) нужно проверить
на реальном модпаке. Кадр не меняется. Проверки: новый тест на пак `example:`,
`ModelInspectionTests`, `MetalResourceRegressionTests`, загрузка клиента без паков
даёт прежний fingerprint.

### G2. Режимы главного ряда: пять механизмов вместо одного состояния

Девять кнопок ряда — `PointerTools.buttons` в
`Features/Editing/Composition/PointerTools.swift:70–96`. Каждая кнопка устроена
по-своему:

| Режим | Чем он является в коде |
|---|---|
| Select, Paint, Erase | `destination = .scene(PointerTool)` |
| Terrain | Paint плюс флаг `editing.usesTerrainBrush` |
| Fill | `.tools(.blocks)` — раздел инструментов «Blocks» |
| Search, Wiki | разделы `.tools(.search)`, `.tools(.wiki)` |
| Isolate | `editing.isolation != nil` **или** `modelStudyShown` при `destination = .scene` |
| Jigsaw | флаг `application.jigsaw.shown` в `AppSession` |

`editorMode` (`WorkspaceNavigation.swift:92`) склеивает их по приоритету. В коде
представимы состояния без смысла: например, Jigsaw shown при открытом Individual.
При возврате в сцену Jigsaw снова становится режимом.

Функции входа выполняют разные наборы шагов:

| Вход | Проверка | `endEditorMode` | Что ещё |
|---|---|---|---|
| `openFill` (WIP) | `canChangeEditorMode` | да | select, `showWorkspace`, панели, `startSelecting` |
| `openWiki` (WIP) | `canChangeEditorMode` | да | select, `openTools` |
| `openSearch` | `findObjects.enabled` | да | дважды меняет destination: сначала сцена, потом tools |
| `showJigsaw` | `canChangeEditorMode` | через `choosePointerTool`, который может выйти раньше | `jigsaw.shown = true` |
| `openIndividual`, `openStructure` | своя команда | **нет** | изоляция и Jigsaw остаются |
| `openModelStudy` | `canNavigateWorkspace` — без проверки busy | нет | `releaseInput` |

Общую уборку делят три места: `showWorkspace` (`DocumentSession.swift:768`),
`endEditorMode` (`WorkspaceNavigation.swift:131`) и каждая функция входа.
`Jigsaw.shown` и `isolation` не снимает ни одно из них. Весь ряд блокируется
причиной команды Find objects (`PointerTools.swift:64–68`, применяется в `:96`),
а не причиной смены режима. Совпадение случайное.

Маршрутизатор всех разделов — `ToolSection` и `ToolWorkspace` в
`Features/Editing/Composition/ToolWorkspace.swift:6–40`. Он выбирает Individual
(DataEditing), Wiki (Shell), Structure (Workshop), диагностику (Shell), Search
(Inspection) и Selection (Analysis). Имена путают: `.structure` значит
«Selection», `.structures` — «Structure», а `.diagnostics` показывается как
«World diagnostics» и в меню — как «Inspect crash report…». Ветка
`section == .blocks` в `compactTools` (строка 53) после WIP недостижима.

**Почему это след вайбкода.** Каждый новый режим добавлялся ближайшим доступным
способом: флагом, разделом, полем сеанса. Решение 0257 требует «равноправные
режимы», а код делает их неравноправными. Отсюда часть живых жалоб UI26–UI28 на
переходы: остаётся кисть, режим возвращается, Isolate не выходит.

**Как сделал бы человек.** Одно перечисление режима мастерской — единственный
источник. Один переход `enter(_:)`: снять текущий режим по таблице, включить
новый. Ряд режимов и маршрутизатор — в композиции мастерской Shell, не в
Editing. Это стандартный приём: вместо нескольких флагов одно `enum`. С пятью
независимыми опциональными источниками недопустимых сочетаний 26
([Point-Free, TCA](https://www.mintlify.com/pointfreeco/swift-composable-architecture/navigation/tree-based),
[Point-Free, навигация](https://www.pointfree.co/blog/posts/84-better-swiftui-navigation-apis)).
Это не «один огромный enum всего приложения», который запрещает S2: только
режим главного ряда.

**Что сделать.** Обновить формулировку simp:S2: новые режимы
(Jigsaw/Wiki/Fill/Terrain/Isolate) и одна функция перехода. До S2 не добавлять
режимы новым механизмом — следующий режим подключать через тот же переход.
UI28-13 и UI28-14 добавляют ещё две самостоятельные рабочие области; это
удобный момент ввести единый переход, а не седьмой набор шагов.
Скорость: путь не горячий. Проверки: `WorkspaceEditorModeTests`,
`IsolateWorkspaceTests`, `TerrainWorkspaceTests` — матрица 9×9 переходов, Esc из
каждого режима, поздняя изоляция.

### G3. Isolate: две реализации с разными возможностями

`isolateSelection` (`SceneIsolation.swift:31`) для области включает изоляцию в
обычной сцене: инструменты, правка, орбита через `canOrbitScene`. Для виртуальной
структуры строка 34 уходит в `openModelStudy`. Это отдельный холст
`SelectionModelCanvas` (`Features/Analysis/Composition/SelectionModelView.swift:13`)
со своим `CAMetalLayer`, `CAMetalDisplayLink`, орбитой `ModelOrbit` и
`ModelPlayback`. Кнопка одна, `editorMode` в обоих случаях `.isolate`, а
возможности разные.

UI28-10 просит в Isolate сразу орбиту, анимацию без изменения NBT и правку
блоков рядом. Это объединение двух половин, поэтому точечная правка одной ветки
задачу не закроет. Рядом и мелкий хак: номер ревизии проигрывания и время
упакованы в одно целое для сравнения кадров (`SelectionModelView.swift:118`,
`(revision & 1023)*1_000_000+…`), хотя кортеж сравнивался бы честно.

**Обновление того же дня.** Пользователь выбрал
[UI28-13](2026-10-28-workspace-review.md#ui28-13--жёсткая-граница-isolate):
Isolate — самостоятельная виртуальная структура от локального 0, со своим
документом, историей и Save, без связи с миром; это заменяет контракт 0215.
UI28-14 так же выносит Jigsaw в отдельную комнату. В коде уже есть дочерний
документ мастерской: `StructureWorkshop` (`createEmpty`, `openForEditing`,
`returnToDocument`), отдельный `DocumentSession` со своей историей и Save.
Орбита для него уже включена (`canOrbitScene` для `editing.structure`).

**Что сделать.** Строить UI28-13 на одной основе — вероятно, на дочернем
документе в обычном viewport. Изоляцию области в сцене и model study убрать из
маршрута Isolate, model study оставить превью инспектора. Иначе к трём близким
путям добавится четвёртый. UI28-14 — на той же основе. Скорость: проверить, что
анимация в сцене не перестраивает геометрию каждый кадр.

### G4. Новые возможности оседают не у своего владельца

- **Wiki (WIP)** — 12 файлов у шести владельцев. В Assets лежат `WikiRepository`
  (HTTP через `URLSession.shared`, строка 106; дисковый кэш; синглтон `shared`,
  строка 11; собственный LRU, строка 98, хотя в WorldModel есть `RecencyOrder`) и
  разбор HTML `WikiArticle`. `WikiSession` и вход в режим — в
  `Shell/Sources/App/WikiWorkspace.swift:9`; панель — в DataUI; маршрут — в
  Editing/Composition; режим — в `WorkspaceNavigation`. Каждый документ создаёт
  свой `WikiSession` (`DocumentSession.swift:126`), хотя справочник общий.
  Навык `.agents/skills/new-feature` прямо говорит: модель — в
  `Features/X/Sources`, связывание — в Composition. Но в `.claude/settings.json`
  навык помечен `user-invocable-only`, поэтому агент его не видит.
- **Shell как склад возможностей.** В `Shell/Sources/App` лежат Wiki,
  `CrashReportPanel`, `QuarantineRecordsPanel`, `ModelStudyWorkspace`,
  `ScenePalette`, `SceneLightingControls`, `ResourceTextureExport`. По
  [архитектуре](../architecture.md) Shell — это окно, ввод, меню и связывание.
- **Workshop — возможность-призрак.** `Features/Workshop/Composition`
  (StructureHome, StructureWorkshop) без карточки и без строки в AGENTS.md и
  architecture.md. Дочерний документ мастерской хранится в родительском
  `DocumentSession.workshopDocument` (`DocumentSession.swift:167`), а логика — в
  `StructureWorkshop.editor` (`StructureWorkshop.swift:15`).
- **EditingSession как контейнер.** Внутри лежат поиск `search:
  ObjectSearchSession` и анализ `projections: ProjectionSession`
  (`EditingSession.swift:205–206`). Из-за этого Editing зависит от Inspection и
  Analysis.
- **Иконки без владельца.** Картинку блока, предмета или сущности делают
  пять модулей: `ObjectIcons` (Assets), `EntityIcons` и `EffectThumbnail`
  (Meshing), `InventoryItemIcon`, `ResourceIcon` и `CatalogPreview` (DataUI),
  иконки карты (Streaming). У них три кэша и свои пулы. Модуль форм DataUI сам
  строит меши и растрирует (`InventoryItemIcon.swift:17`, `:28`, `:45–46`);
  Meshing импортируют 14 из 20 его файлов.

**Что сделать.** До коммита Wiki переложить её в `Features/Wiki`: модель и
загрузчик в Sources, вход и панель в Composition, кэш — на `RecencyOrder`.
Остальное — при касании, без отдельной перестройки. Механически (см. «Проверки
вместо прозы»): Engine без `URLSession`; новый `@Observable final class` в
`Shell/Sources/App` сверх baseline требует объяснения.

### G5. Save: четыре владельца, перечисление знает два

`EditorSaveOwner` (`EditorCommand.swift:5`) содержит `.document` и `.player`.
Сохранение проекта jigsaw и Apply формы данных добавлены позже проверками на
месте. Условие `editsJigsawPart || jigsaw.shown && jigsaw.project != nil`
повторено в строках 71, 99, 177 и 208: заголовок, подсказка, причина отказа и
действие. Условие «открыта форма данных не игрока»
(`activeDataContext, context.target != .player`) повторено шесть раз в
`EditorCommand.swift` (Apply и Cancel) и ещё раз в `WorkspaceNavigation.swift:160`.
Ошибись в одной копии — и кнопка скажет «Save jigsaw project», а сохранит документ.

**Как сделал бы человек.** Добавил бы `.jigsaw` и `.data(context)` в
`EditorSaveOwner` и вычислял бы владельца один раз. Тогда title, hint, reason и
perform — это `switch` по владельцу. Маленький блок, скорость не меняется.
Проверки: `JigsawWorkflowTests`, `WorkspaceEditorModeTests`, тесты Save player.

### G6. Знание о блоках: две «семьи» и теги из энциклопедии

- Две функции `family` с разными наборами и подстроками:
  `MaterialCategories.family` (`Voxel/MaterialCategories.swift:53`:
  nature/wood/glass/stone/metal/functional) и `SelectionProjections.family`
  (`Analysis/SelectionProjections.swift:145`: grass/plant/dirt/sand/log/…).
  Кирпич в одной — «stone», в другой — «brick». Прежние аудиты их не называли.
- Теги блоков для вычислений Voxel и Meshing берутся из `ResourceGuide` —
  энциклопедии с описаниями, рецептами и поиском (`BlockTraits.swift:23`).
  Чтобы узнать «это земля», вычислениям нужен объект справочника.
- Подписи интерфейса живут в движке: `PointerTool` в Voxel (`BrushStroke.swift:4`),
  `BrushOperation` и `TerrainLevelMode` с подписями вроде «Cut and fill»,
  `TerrainBrushResult.summary` в Meshing (`TerrainBrush.swift:6–7`, `:39`).
  Кисть рельефа — операция над клетками, но лежит в Meshing.

**Что сделать.** Одну таблицу `family` у владельца классификации, отдельный
`BlockTags` (чистые данные тегов) рядом со справочником. Это вместе с Claude-7,
отдельный блок не нужен. Скорость: расчёт на элемент палитры не меняется.

### G7. Настройки: подписи служат ключами хранения

- `MapMode` хранится в UserDefaults своей подписью (`"Surface"`, `"Cave"`… —
  `MapProjection.swift:43`). Если переименовать кнопку, `try? decode … ??
  fallback` (`WorkspacePreferences.swift:81`) молча сбросит все настройки карты.
  Об этом писал Q3 аудита 18.10 — пункт открыт.
- `ViewOptions` растёт опциональными полями ради совместимости старых настроек:
  погода хранится двумя полями (`weather: Bool?` и `weatherMode`, строки 59–60),
  туман — тремя (`fluidFog`, `waterFog?`, `lavaFog?` и синхронизирующие сеттеры).
  Смысл `nil` размазан по читателям (`!= false`, `== true`).
  `WeatherPreview.title` (строки 8–15) повторяет `rawValue` слово в слово.

**Как сделал бы человек.** Стабильные ключи хранения отдельно от подписей и один
`init(from:)` с `decodeIfPresent ?? default`. Тогда поля не опциональны. Скорость
не меняется. Проверка: старый JSON настроек читается, новые поля получают
значения по умолчанию, переименование подписи не сбрасывает настройки.

### G8. Команды Jigsaw: «запусти, дождись, прочитай строку»

`JigsawActions` вызывает `jigsaw.open(file)` без ожидания, затем
`await waitUntilIdle()`, затем читает строку `error` и превращает её обратно в
ошибку (`JigsawActions.swift:61–63`, `:203–204`). Так в файле семь раз.
Результат операции не возвращается, а восстанавливается по состоянию. Если
ошибку выставит другая операция, её припишут этой. Тот же приём K9 описывал для
`PlayerSession.saveAll`.

**Как сделал бы человек.** `func open(_:) async throws` у `JigsawWorkspace`;
`error` — только показ последней ошибки. Маленький блок внутри Claude-6:
Jigsaw уже назван местом, где нужны типы причин.

### G9. Мелкий моветон, который видно сразу

- `PointerTools` имеет два пути на каждую кнопку: с `session` и без
  (`if let session { … } else { editing… }`).
- Не-бросающие `NBTOutline.rows`/`matches` (`NBTOutline.swift:34`, `:60`)
  превращают ошибку в пустое дерево. Их вызывают только тесты: продукт уже
  использует бросающие варианты.
- `catch {}` в иконках и превью (`InventoryGridPanel.swift:315`,
  `CatalogPreview.swift:54`, `ResourcePicker.swift:154`) и в проверке осей
  поворота (`BlockTransform.swift:60`): отказ не виден ни в Issues, ни в подсказке.
- Карточки модулей превращаются в журнал исправлений: в Editing семь строк
  про отдельные починки. Строка «Временные Map* в Meshing» скопирована в
  карточку Voxel, где Map* нет.
- [Глоссарий](../glossary.md) не знает ни одного из девяти режимов главного ряда;
  в продуктовых документах нет слова Terrain.

### G10. Память проекта: почему находки теряются

- `.ignore` с 11.10 исключает `docs/research` и `docs/archive` из `rg`. Обычный
  `rg -l "VC-1|Q13|read:K1" docs` находит только `plan.md` и `codex-plan`, сами
  аудиты — только с `--no-ignore`. AGENTS.md велит искать через `rg`.
- 25 из 30 карточек модулей отсылают за «подробностями и открытыми находками» в
  `docs/debt.md`. Там четыре строки: A3, B4, G5, I5.
- В плане и аудитах около 40 пространств ID: `UI26-xx`, `UI27-xx`, `UI28-xx`,
  `maint:M`, `M`, `simp:S`, `S`, `obs:O`, `O`, `sanity:R`, `R`, `admin:R/T/F/B/V`,
  `contracts:C`, `C`, `read:K`, `K`, `quality:Q`, `Q`, `integrity:D`, `D`, `I`,
  `simp:I`, `quality:I`, `DUP27`, `VC`, `Claude-N`, `JIG27`, `EXP28`,
  `RENDER28`, `MAP28`, `PERF27`, `CQ`, `H`, `A`, `F`… Одна и та же короткая
  метка значит разное: `M1` — это maint:M1 и приёмка M1–M5; `S1` — simp:S1 и
  tools:S1. Строку плана «M8 уже относится к D2, K6 — к I5» человек не прочтёт.
- Живая приёмка: в 28 решениях она записана открытой, закрытой — ни в одном.
  Живые ревью пользователя порождают новые ID, но старые «живой повтор открыт»
  ничем не закрываются.
- Номера решений 0246 и 0249 пропущены: ни файла, ни ссылки. Похоже, параллельные
  агенты заняли номера и бросили их.
- Вчерашний отчёт VC-1…7 до сих пор не закоммичен. `plan.md` упоминает «VC-1–7
  разобраны» без ссылки на файл, поэтому найти его можно только по памяти.

**Как сделал бы человек.** Один видимый индекс открытых находок, одна схема ID и
короткая сессия живой приёмки. Не нужно новых процессов — нужно закрывать петлю.

**Что сделать — решение пользователя.**
1. `debt.md` сделать индексом открытых находок: одна строка — ID, файл-источник,
   статус. Его `.ignore` не скрывает, и карточки уже туда ведут.
2. Новые находки нумеровать одной сквозной схемой; старые ID не переписывать.
3. Раз в несколько дней — 15 минут живой приёмки по списку из решений с
   открытым живым повтором; отметки «прошло / не прошло» в том же индексе.

### G11. 138 ГБ в `build/` без очистки

`build/dev`: reviews 35 ГБ, runs 33 ГБ (3036 прогонов, 50–430 в день), derived
24 ГБ, evidence 19 ГБ, snapshots 18 ГБ. В `tools/dev.py` и `dev_runs.py` очистки
нет. На диске свободно 109 ГБ: при нынешнем темпе — около двух недель. Когда
место кончится, первыми начнут странно падать тесты Save и сам Save.

Документы ссылаются на 746 путей в `build/` (171 файл, из них 114 —
Markdown-ссылки), а каталог в `.gitignore`. Доказательства существуют только
на этом Mac.

**Что сделать (с разрешения пользователя, удаление необратимо).** Политика
хранения: прогоны и снимки, на которые ссылаются `docs`, оставить; остальные
старше N дней удалять; `./dev status` показывает размер `build/`. Поставить
предел на снимки (самые большие — 7,5 и 6,4 ГБ).

## Статус прошлых находок

| Находка | Сейчас |
|---|---|
| VC-1: литералы у владельцев | `320` — 6 (было 9); `64 << 20` в Formats — 12, как было; догадка начала структуры — две копии (`SurfaceMesh.swift:64`, `StructureSource.swift:34`); храповиков нет |
| VC-2: геометрия колонки | Копий уже **шесть**: добавился `AtlasQuality.swift:115` |
| VC-3: ожидание по таймеру | `ApplicationExit.swift:128` (20 ms), `ResourceIcon.swift:47–55` (static var и 16 ms) на месте |
| VC-5: массивы соседей | 8 мест, как было |
| VC-6: код только для тестов | Три UI-обёртки удалены в DUP27-08; все 13 функций на месте |
| VC-7 и H7/H10: находки в проверки | Ни одной новой проверки; `check-architecture.py` знает только `3955` и `30_000_00x` |
| Q3 (18.10): подписи как ключи | Открыт, см. G7 |
| A3 (debt): Observation и Combine | 6 `ObservableObject`, 40 `@Published` против 37 `@Observable` |

## Проверки вместо прозы

Всё ниже — расширение уже работающего храповика в `tools/check-architecture.py`:
старое терпится по baseline, новое не проходит, сообщение называет владельца.
Цена — миллисекунды, только стандартная библиотека Python.

| Правило | Ловит |
|---|---|
| В Engine нет `URLSession`/`Network` | G4: сеть в Assets |
| Новый `@Observable final class` в `Shell/Sources/App` сверх baseline | G4: возможности в Shell |
| Composition одной возможности не встраивает View других возможностей и Shell сверх baseline | G2/G4: маршрутизатор в Editing (сейчас `ToolWorkspace` встраивает WikiWorkspace, CrashReportPanel, StructureHome, IndividualWorkspace, ObjectSearchPanel, ProjectionPanel) |
| Литерал `"assets/minecraft/` в Assets не растёт | G1: новые места жёсткой привязки |
| Строка-литерал как `rawValue` у `Codable`-перечисления, которое хранится в настройках | G7 |
| Литералы VC-1 (`320`, `64 << 20`, `> 2048 ? -2048`) не растут | VC-1, давно предложено |

## Чего не делать

- Переносить файлы ради порядка в папках. Перенос имеет смысл вместе с правкой
  поведения: G2 — с UI28, G3 — с UI28-10, G4 — до коммита Wiki.
- Строить общий фреймворк режимов, команд или кэшей. G2 — одно перечисление
  режима и одна функция перехода, G5 — одно перечисление владельца Save.
- Удалять что-либо в `build/` без решения пользователя.
- Менять раскладку квада, пайплайны или порядок рисования ради G3: только
  объединение маршрута.
- Начинать новый широкий аудит до того, как G10 закроет петлю находок.

## Как проверено

- Код: `rg` по исходникам и чтение мест; каждое число проверено выборкой.
  Отброшены ложные совпадения: вложенные типы `ID`, `Drag`, `Image` в связях
  Composition; колбэки AppKit в поиске «функций только для тестов».
- Связи Composition — скрипт по объявлениям типов в `Shell/Sources/App` и каждой
  папке `Features/*/Composition` (в scratchpad, не в репозитории).
- `build/` — `du`, `df`, имена каталогов `build/dev/runs` по дням.
- Документы — `rg --no-ignore`; ID — по регулярному выражению в `plan.md`,
  `codex-plan` и аудитах 26–28.10.
- Не проверено: поведение в работе (окна не запускались), время загрузки модовых
  паков, то, как Codex доделает WIP.

## Источники

- Ресурсы модов и namespace: [Forge, введение в модели](https://docs.minecraftforge.net/en/1.17.x/models/introduction/),
  [Minecraft Wiki, модели](https://minecraft.wiki/w/Tutorial%3AModels),
  [Minecraft Wiki, создание ресурс-пака](https://minecraft.fandom.com/wiki/Tutorials/Creating_a_resource_pack).
- Одно состояние вместо нескольких флагов: [Point-Free, SwiftUI Navigation](https://www.pointfree.co/blog/posts/84-better-swiftui-navigation-apis),
  [TCA, навигация деревом](https://www.mintlify.com/pointfreeco/swift-composable-architecture/navigation/tree-based),
  [нормализация состояния SwiftUI](https://dev.to/sebastienlato/swiftui-state-explosion-state-normalization-correctness-at-scale-5760).
