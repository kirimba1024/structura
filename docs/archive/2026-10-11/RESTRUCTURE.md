Исторический снимок 11.10.2026. Действующее поведение — [продукт](../../product/README.md).

# Structura: план перестройки по шагам

Это рабочий план: что делать, в каком порядке, какими командами и как проверить каждый шаг.
- Зачем всё это и почему выбрана такая схема — в документе `claude/structura-architecture-2026-10-11.md` (Project «structura» на claude.ai).
- Куда переезжает каждый файл — в таблице `RESTRUCTURE-files.tsv` рядом с этим файлом.

Составлено 11.10.2026 по рабочему дереву на HEAD `085205d`.

## Текущий блок и уточнения 11.10

Начато по просьбе пользователя. Направление — внутренние Swift-модули и короткий
рабочий контекст. Количество модулей и все 45 шагов остаются предложением, которое
проверяется по мере работы. Очередь поставки и владельцы остаются в
[swiftmetal/PLAN.md](../../plan.md); этот файл описывает только перестройку.

Первый конечный блок — 0.2 и воспроизводимая часть 0.1: общий запуск проверок,
группы существующих тестов, статус процесса, журнал и снимок фактических исходников.
Блок завершён: 0.2 закрыт, текущая база Debug записана в журнал. Исходные Release-замеры и технический пилот пакета завершены. По просьбе
пользователя от 11.10 выполняется вся оставшаяся полезная перестройка последовательными
проверяемыми блоками. Черновые механизмы ниже принимаются после сверки с текущим кодом;
устаревшие пункты закрываются с объяснением, без повторного внедрения уже готового.
Существующие незакоммиченные правки сохраняются; чужие изменения не входят в коммит
этого блока. Тег одного HEAD не описывает изменённое рабочее дерево: база включает
SHA-256 файлов, команду, PID, результат и `.xcresult`. Замеры скорости снимаются
перед первым переносом на неподвижном снимке. При изменении исходников во время
прогона результат не считается проверкой нового состояния.

Расширяемся по законченным сценариям. Новая возможность использует готовые операции
и явные входы; новый модуль или общий механизм появляется при реальной обязанности,
а не ради симметрии дерева. Тяжёлые проходы, копии и I/O имеют понятного владельца
и ограниченную цену. На старте читаются краткая карта и нужный сценарий; подробности
подгружаются по задаче. Проверки выбираются явно, полный набор выполняется один раз
после завершения ревью блока; повтор имеет конкретную причину.

Эти уточнения имеют приоритет над черновиками ниже:

- Перед 2.1 нужен технический пилот Swift-пакета: ресурсы, оба Metal-шейдера,
  общий C-заголовок, тесты без окна и связь с app target. Перенос всего приложения
  начинается после успешного пилота и исходных замеров.
- Таблица переноса — инвентаризация и гипотеза графа. Доступ, расширения и импорты
  подтверждает компилятор; автоматическое расширение доступа не заменяет ревью API.
- Существующие проверки архитектуры сохраняются до доказанной замены. Структурные
  переносы и смысловые оптимизации выполняются отдельными блоками.
- Комментарии в исходниках не добавляются. Объяснения остаются в Markdown.
- Архивы и сырые замеры исключаются из обязательного чтения, но полезные доказательства
  не удаляются ради уменьшения числа файлов.
- Форматирование сначала на изменённых файлах. Hooks, сторонние анализаторы,
  автоматическая уборка и массовое форматирование добавляются только при измеренной пользе.
- Оптимизация — следующая очередь после принятого структурного блока:
  [кандидаты и условия допуска](../../plan.md).

## Как этим пользоваться

1. Откройте агента (Claude Code или Codex) в папке проекта.
2. Вставьте ему одну фразу, подставив номер шага:

   > Выполни шаг **2.3** из `RESTRUCTURE.md`. Сначала прочитай разделы «Правила исполнителя» и «Общий порядок шага переноса», потом сам шаг. Другие шаги не начинай.

3. Агент делает шаг, проверяет его, коммитит, ставит `[x]` в таблице статуса и пишет итог в «Журнал» внизу.
4. Шаги с пометкой **[вы]** требуют вашего участия — решения, вычитки или минуты в Xcode.

Шаги идут строго по порядку. Каждый шаг рассчитан на одну сессию агента, если не сказано иное.

## Статус

| Шаг | Что | Готово |
|---|---|---|
| 0.1 | Снимок дерева, исходные проверки и замеры перед переносом | [x] |
| 0.2 | Скрипт `./dev` | [x] |
| 0.3 | Реестр долга `docs/debt.md` **[вы]** | [ ] |
| 0.4 | Проверка ориентирования агента «до» | [ ] |
| 1.1 | Новый `AGENTS.md`, `docs/glossary.md`, `.ignore` | [ ] |
| 1.2 | `EXPERIENCE.md` → `docs/product`, `docs/decisions`, `docs/proposals` **[вы]** | [ ] |
| 1.3 | `ARCHITECTURE`, `PLAN`, `NEXT` → `docs/architecture.md`, `docs/plan.md` | [ ] |
| 1.4 | `swiftmetal/README`, `DEVELOPMENT`, `UI` → `docs/guide`, `docs/dev.md`, `docs/ui.md` | [ ] |
| 1.5 | `theory/` → `docs/research`, убрать архивы из обязательного контекста, починить ссылки | [ ] |
| 2.1 | Весь код в Swift-пакет одним модулем `Shell` **[вы]** | [ ] |
| 2.2 | `Model` → модуль `WorldModel` | [ ] |
| 2.3 | `Execution` → `Concurrency` | [ ] |
| 2.4 | `Diagnostics` → `Diagnostics` | [ ] |
| 2.5 | `Formats` → `Formats` | [ ] |
| 2.6 | `Resources` → `Assets` | [ ] |
| 2.7 | `Geometry` → `Geometry` (временно) | [ ] |
| 2.8 | `Document` → `Document` | [ ] |
| 2.9 | `WorldIO` → `WorldFiles` | [ ] |
| 2.10 | `Streaming` + `Cache` → `Streaming` | [ ] |
| 2.11 | `Rendering` → `Rendering` | [ ] |
| 2.12 | Проверить замену архитектурных ограничений; замер производительности | [ ] |
| 3.1 | Цель `ArchitectureTests`, форматирование изменённых файлов | [ ] |
| 3.2 | Модуль `Minecraft`: `MinecraftTarget`, `WorldLimits`, `ResourceID` | [ ] |
| 3.3 | `ContainerKind` из экстрактора (E1) | [ ] |
| 3.4 | Теги и списки игры в `Minecraft` (E2, E3, E5) | [ ] |
| 3.5 | `ItemStackSchema(dataVersion:)` (E6) | [ ] |
| 3.6 | `Concurrency`: `Debouncer`, `CancellationProbe`, один `Ticket`, `OperationOwner` | [ ] |
| 3.7 | `Streaming`: `BoundedCache` и `MemoryBudget` | [ ] |
| 3.8 | `WorldFiles`: `SQLiteConnection`, `BoundedFile`, `IOLimits`, одна надёжная запись | [ ] |
| 4.1 | `Geometry` → `Voxel`, `Meshing`, `MapsCore` | [ ] |
| 4.2 | Мелкие переезды внутри движка | [ ] |
| 4.3 | UI-модули `PixelUI` и `DataUI` | [ ] |
| 4.4 | Возможности: `Maps`, `Inspection`, `Batch` (свободные файлы) | [ ] |
| 4.5 | Возможности: `Editing`, `Data`, `Analysis` (свободные файлы) | [ ] |
| 4.6 | Тесты по модулям, имена по предмету | [ ] |
| 5.0 | Опустить инфраструктуру оболочки | [ ] |
| 5.1 | Развязка: `Batch`, `Workshop` | [ ] |
| 5.2 | Развязка: `Inspection` | [ ] |
| 5.3 | Развязка: `Analysis` | [ ] |
| 5.4 | Развязка: `Maps` | [ ] |
| 5.5 | Развязка: `Data` (2 сессии) | [ ] |
| 5.6 | Развязка: `Editing` (2–3 сессии) | [ ] |
| 5.7 | `EditorSession` → `AppSession` + `DocumentSession`; разбор `EditingSession` (A1) | [ ] |
| 5.8 | Smoke и бенчмарк — вон из продукта (J1, J2) | [ ] |
| 6.1 | Из `swiftmetal/` в корень (Р2) | [ ] |
| 6.2 | Явные импорты вместо временного `MigrationImports.swift` | [ ] |
| 6.3 | Карточки модулей, `./dev map`, `docs/architecture.md` | [ ] |
| 7.1 | `./dev check` окончательно, pre-commit | [ ] |
| 7.2 | Claude Code: hooks, `swift-lsp`, skills | [ ] |
| 7.3 | Дубли, мёртвый код, `./dev health` | [ ] |
| 7.4 | Еженедельная уборка; проверка ориентирования «после» **[вы]** | [ ] |

## Решения, заложенные в план

План исходит из того, что вы принимаете решения Р1–Р5 из документа об архитектуре:

| № | Решение |
|---|---|
| Р1 | Локальный Swift-пакет с модулями. В приложении остаётся одна точка входа. |
| Р2 | Приложение переезжает из `swiftmetal/` в корень (шаг 6.1). |
| Р3 | Комментарии в код не добавляются; контракты и причины решений остаются в Markdown. |
| Р4 | Архивы не входят в обязательное чтение. Полезные доказательства и исходные замеры сохраняются до отдельного решения об их хранении. |
| Р5 | `EXPERIENCE.md` раскладывается по возможностям и ADR. |

На шаге 1.1 эти решения записываются в `AGENTS.md`, а Р1 — первым ADR.

**Если Р1 — «нет»:**
- этапы 2, 4 и 6 выполняются как переносы папок внутри одного target;
- вместо компилятора границы проверяют `ArchitectureTests` (3.1) по таблице разрешённых зависимостей из раздела «Целевая раскладка»;
- остальные этапы не меняются.

## Правила исполнителя

Это для агента. Читать перед каждым шагом.
Сначала сверить «Текущий блок и уточнения 11.10» с актуальной очередью `swiftmetal/PLAN.md`;
уточнения имеют приоритет над черновиками отдельных шагов.

1. **Делай только свой шаг.**
   - Нашёл проблему вне шага — допиши строку в `docs/debt.md` (до шага 0.3 — в «Журнал») и иди дальше.
   - Новые идеи, «заодно поправлю» и рефакторинг соседнего кода запрещены.
2. **На этапах 2, 4 и 6 логика не меняется.** Разрешены только:
   - переносы через `git mv`;
   - `package` в объявлениях;
   - импорты;
   - явные `package init` вместо синтезированных;
   - замена `Bundle.main` на `Bundle.module`.

   Если без изменения логики шаг не сходится — остановись и опиши причину в «Журнале».
3. **Переносы — только `git mv`**, чтобы git видел переименование и сохранялась история.
4. **Один шаг — один коммит.** Проверки определить до реализации по `DEVELOPMENT.md`:
   - изменения исходников и сборки: `./dev build`, проверки затронутых сценариев и обязательные полные наборы;
   - документация: diff и ссылки, без повторения runtime-тестов;
   - полные наборы запускать на завершённом снимке; `./dev check --quick` не заменяет их там, где они обязательны.

   Незелёное не коммитить. Сообщение коммита: `restructure 2.3: Execution → Concurrency` и строка «зачем».
5. **В конце шага:**
   - поставь `[x]` в таблице статуса;
   - добавь запись в «Журнал»: что сделано, сколько файлов и строк, что пришлось открыть (`package`), что записано в долг, время сборки и тестов.
6. **Мир A не трогать.** Окно приложения без нужды не запускать. Эксперименты с записью — только на копиях.
7. **На этапах 2, 4 и 6 в репозитории работает один агент.** Параллельные сеансы на тех же папках сломают переносы.
8. **Шаг не сходится за сессию** — не коммить полусделанное. Запиши в «Журнал», что мешает и на чём остановился, и сообщи человеку.

## Целевая раскладка

```text
structura/
├── AGENTS.md           карта для агента, ≤ 120 строк
├── dev                 единая точка команд
├── Structura.xcodeproj только точка входа .app (после 6.1; до этого — в swiftmetal/)
├── App/                Main.swift и настройки приложения
├── Modules/
│   ├── Package.swift   граф модулей
│   ├── Engine/<Модуль>/{AGENTS.md, Sources/, Tests/}
│   ├── UI/<Модуль>/…
│   ├── Features/<Модуль>/…
│   └── Shell/…         оболочка: сессии, окно, меню, 3D-вид; в пакете, потому что ей нужен доступ `package`
├── docs/  tools/  fixtures/  measurements/  libs/
```

**Почему оболочка в пакете.** Уровень доступа `package` виден только целям внутри пакета. Если бы оболочка осталась в `.xcodeproj`, всё, чем она пользуется, пришлось бы делать `public`. Поэтому в `.xcodeproj` остаётся только `@main`.

**Модули и разрешённые зависимости.** Это конечное состояние. На этапе 2 сначала появляются модули 1:1 по нынешним папкам, плюс временный `Geometry`.

| Модуль | Ярус | Может зависеть от |
|---|---|---|
| Minecraft | движок | — (самый нижний: константы, таблицы, теги по строковым id) |
| WorldModel | движок | Minecraft |
| Concurrency | движок | — |
| Diagnostics | движок | WorldModel, Concurrency |
| Formats | движок | WorldModel, Minecraft, Concurrency |
| Assets | движок | WorldModel, Minecraft, Formats, Concurrency |
| Voxel | движок | WorldModel, Minecraft, Formats, Assets, Concurrency |
| Meshing | движок | всё выше + Voxel |
| Document | движок | WorldModel, Minecraft, Formats, Assets, Voxel, Concurrency |
| WorldFiles | движок | всё выше + Meshing, Document |
| MapsCore | движок (ядро карт) | WorldModel, Minecraft, Formats, Assets, Voxel, Meshing, Concurrency |
| Streaming | движок | всё выше + WorldFiles, Diagnostics, MapsCore |
| Rendering | движок | WorldModel, Minecraft, Formats, Assets, Voxel, Meshing, Diagnostics, Concurrency, MapsCore |
| PixelUI | интерфейс | движок |
| DataUI | интерфейс | движок, PixelUI |
| Maps, Editing, Data, Inspection, Analysis, Workshop, Batch | возможности | движок, PixelUI, DataUI. **Не друг друга** |
| Shell | оболочка | всё |

**Возможности — по командам и разделам самого приложения** (`WorkspaceCommand` и `WorkspaceDestination`):

| Модуль | Что внутри |
|---|---|
| Maps | карта M и миникарты |
| Editing | инструменты Tools: выделение, кисть, грунт, размещение, гизмо, буфер, история |
| Data | Edit data, Edit entities, Players, Individual, инвентарь, NBT |
| Inspection | Find objects, курсор, инспекция, отчёт о сбое |
| Analysis | Study selection: виды выделения, анализ, экспорт |
| Workshop | Structure |
| Batch | `--batch` |

**Таблица `RESTRUCTURE-files.tsv`** — инвентаризация текущих исходников, ресурсов и тестовых fixtures; полнота проверяется `./dev health`. Колонки:

| Колонка | Что в ней |
|---|---|
| `path` | Путь сейчас |
| `lines` | Число строк |
| `stage_B` | Модуль после этапа 2 (перенос 1:1) |
| `target` | Конечный модуль |
| `when` | На каком шаге файл переезжает |
| `note` | Что мешает или что сделать заодно |

Таблица посчитана скриптом по ссылкам между типами и проверена: в конечной раскладке нет ни одной запрещённой зависимости. Связь «используется» найдена по именам типов, поэтому возможны ложные срабатывания. Последнее слово за компилятором.

**Что показала таблица:**
- 168 файлов переезжают 1:1 на этапе 2.
- 172 файла раскладываются на этапе 4.
- 56 файлов интерфейса привязаны к `EditorSession` и `EditingSession` и переезжают только после развязки (этап 5). Чаще всего им мешает `EditorSession` (34 файла) и `EditingSession` (28).
- 51 файл остаётся в оболочке. Это сами хабы, около 20 файлов-расширений `EditingSession`, окно, меню и 3D-вид.

## Этап 0. Подготовка

### 0.1 Снимок «до»

1. Зафиксируй фактический снимок дерева и статус Git. Существующие правки не коммить и не откатывай; результаты относятся к SHA-256 этого снимка.
2. Продолжай в текущей ветке. Отдельная ветка создаётся по явной просьбе пользователя.
3. Полный прогон Debug — `./dev test`; точная команда сохраняется в `run.json`.
   Запиши в «Журнал» число тестов, падения и время.
4. Замеры производительности в Release, которые уже есть в проекте (`ComputationPerformanceTests`, `InteractionPerformanceTests`, `MapCartographyPerformanceTests` и замеры из `swiftmetal/measurements`). Запиши медианы: с ними сравниваются шаги 2.2, 2.7, 2.10 и 2.12.
5. Метрики `./dev health` — в «Журнал».
6. Сохрани команду, PID, журнал и снимок в отчёте `./dev`. Тег не заменяет снимок изменённого дерева.

**Готово, когда** записаны снимок дерева, число тестов, замеры и метрики; исходники оставались неизменными во время проверки.

### 0.2 Скрипт `./dev`

1. Используй `dev` в корне; реализация и отчёты описаны в приложении B.
2. Пока пакета нет, `test` идёт через проект: `-project swiftmetal/Structura.xcodeproj -scheme Structura`. После пилота отдельно определить пакетные и host-тесты; переключение не должно потерять сценарии приложения.
3. Проверь `./dev build`, `./dev test`, `./dev health`.

**Готово, когда** три команды работают, сборка и проверки проходят на неизменном снимке,
а отчёт содержит фактический результат и число выполненных тестов.

### 0.3 Реестр долга [вы]

1. **[вы]** Скачайте из Project `claude/structura-vibecoding-2026-10-11.md` и положите его в `theory/`. Ревью `structura-code-smells-2026-10-10.md` там уже есть.
2. Агент создаёт `docs/debt.md` — таблицу с колонками: номер (Г1–Г8, A1–N6, R1–R5), модуль (нынешняя папка), одна строка сути, статус (`открыт` / `закрыт` / `не подтвердился`), срок для legacy.
   - Источники: оба ревью.
   - Поправки второго прохода `vibecoding` (раздел 1) учесть: часть находок первого прохода не подтвердилась.

**Готово, когда** в `docs/debt.md` есть каждая находка ровно один раз.

### 0.4 Проверка ориентирования «до»

1. Создай `tools/agent-eval/questions.md` по приложению E.
2. Для каждого вопроса запусти свежего агента без контекста:
   ```sh
   claude -p "<вопрос> Ответь путём к файлу и именем типа." --output-format json
   ```
   Из JSON возьми `num_turns`, стоимость и токены.
3. Сравни ответ с ожидаемым «сейчас» и запиши таблицу в «Журнал».

**Готово, когда** таблица из 12 строк есть в «Журнале». Это база для 7.4.

## Этап 1. Документы

Код не меняется. Цель — чтобы агент на старте читал не больше 8 тыс. символов и не встречал противоречий.

### 1.1 Новый `AGENTS.md`, глоссарий, `.ignore`

1. Перепиши `AGENTS.md` по черновику из документа об архитектуре (раздел 5.8), но с нынешними путями (`swiftmetal/Sources/…`). Таблицу модулей пока заполни нынешними папками.
   - Добавь строку о том, что идёт перестройка по `RESTRUCTURE.md`, и что новые файлы кладутся по колонке `target` из `RESTRUCTURE-files.tsv`.
2. Перенеси из старого `AGENTS.md` только то, что агент не выведет из кода:
   - интерфейс только на английском;
   - мир A не трогать;
   - уровни абстракции «опыт → сценарий → механизм → код» — одной строкой.

   Остальное либо проверяется машиной (этап 3), либо удаляется.
3. Создай `docs/decisions/0001-local-swift-package.md` по шаблону из приложения F. Это решение Р1; отвергнутое — «один app target и регулярки».
4. Создай `docs/glossary.md` — таблица «термин | идентификатор в коде | надпись в интерфейсе | где живёт». Термины:
   - Individual, Workshop (Structure), Fragment, Stamp, Preview;
   - Surface / Slice / Projection / Isometric;
   - typed NBT, Data, Issues;
   - `EditorSession` и `EditingSession`: сейчас окно и документ, после 5.7 — `AppSession` и `DocumentSession`.
5. Создай `.ignore` в корне:
   ```text
   theory/archive/
   docs/archive/
   swiftmetal/measurements/
   canonical/
   libs/
   swiftmetal/build/
   ```

**Готово, когда:**
- `AGENTS.md` не длиннее 120 строк и не велит читать `EXPERIENCE.md` целиком;
- `./dev health` показывает меньше 8 тыс. символов в `AGENTS.md` (число строк не заменяет число символов).

### 1.2 `EXPERIENCE.md` → документы продукта [вы]

Самый важный шаг этапа. Агент делает черновик, вы вычитываете.

**Раскладка по нынешним разделам `EXPERIENCE.md`:**

| Откуда | Куда |
|---|---|
| Строки 1–321 (вступление с уточнениями и «решениями пользователя» по датам) | Каждое решение — ADR `docs/decisions/00NN-…md`. Например: «без бэкапов и дисковой истории» (11.10), «настройки не сохраняются», «Individual сначала показывает 3D-модель». Поведение, которое они задают, — в настоящем времени в нужный файл продукта |
| «Individual и Structure — согласованный поток 09.10» | `docs/product/data-and-individual.md` |
| Таблица «Действия»: «Найти мир», «Открыть и лететь», «Выйти» | `docs/product/open-and-fly.md` |
| «Использовать карту» | `docs/product/maps.md` |
| «Выделить», «Осмотреть», «Смотреть на выделение» | `docs/product/selection-and-inspection.md` |
| «Перенести», «Изменить», «Отменить» | `docs/product/editing.md` |
| «Сохранить», «Экспортировать» | `docs/product/save-and-export.md` |
| «Предложения, ещё не согласованные» | `docs/proposals/`: `mod-server.md`, `ground-and-foliage.md`, `terrain-brush.md`, `spacious-data.md`, `analytic-cartography.md` |
| «Правила, которые не надо превращать в догмы» | Раздел «Принципы» в `docs/product/README.md` |
| «Проверка» | `docs/product/scenarios.md`: каждый сценарий с номером (`S-OPEN-01`, `S-MAP-03`…) и строкой «чем проверяется» (тест или «вручную») |

**Правила:**
- Только настоящее время. Никаких «11.10 решили, что…».
- Если старое требование противоречит новому решению, остаётся только новое. Противоречие выписать списком в «Журнал» для вашей вычитки.
- В каждом файле продукта наверху — таблица возможностей со статусом (есть / частично / нет / намеренно нет) и номерами сценариев.
- Файл не длиннее 300 строк.
- `docs/product/README.md` — индекс: возможность, файл, статус, модуль.

**[вы]** Вычитайте `docs/product/*` и список противоречий. Это примерно час; это то, чем будут руководствоваться все следующие агенты.

**Готово, когда** вы подтвердили, `EXPERIENCE.md` удалён, а ссылки на него ведут в `docs/product/README.md`.

### 1.3 `ARCHITECTURE`, `PLAN`, `NEXT`

1. `swiftmetal/ARCHITECTURE.md` раскладывается так:
   - **`docs/architecture.md`** — кодовая карта по matklad, не больше 250 строк:
     - ярусы и направление зависимостей;
     - модули одной строкой;
     - инварианты, особенно сформулированные через «никогда»: «Document не знает о GPU», «неизвестное не равно пустому»;
     - сквозные темы: отмена, кэши и память, ошибки, диагностика.
   - **«Принятые решения»** → ADR.
   - **Контракты конкретных механизмов** → временно в `docs/architecture-contracts.md`. На шаге 6.3 они разойдутся по карточкам модулей.
2. `swiftmetal/PLAN.md` и `NEXT.md` → `docs/plan.md`:
   - только открытые пункты: номер, модуль, что сделать, критерий готовности;
   - история [SCOPE], [OWNERS] и сделанные пункты удаляются (они в git);
   - [SCOPE] становится строкой «Чего нет намеренно» в `AGENTS.md` и `docs/product/README.md`;
   - [SIMPLIFY] уходит в `docs/debt.md`.

**Готово, когда** `ARCHITECTURE.md`, `PLAN.md` и `NEXT.md` удалены, а `rg -n 'PLAN.md|ARCHITECTURE.md|NEXT.md'` вне `docs/research` пуст.

### 1.4 `swiftmetal/README`, `DEVELOPMENT`, `UI`

1. `swiftmetal/README.md` (100 КБ) раскладывается так:
   - разделы для пользователя (запуск, редактирование, документы и Save, поиск, анализ и экспорт, batch) → `docs/guide/README.md`;
   - «Диагностика и сценарные замеры» и «Графика и проверка» → `swiftmetal/measurements/README.md`, только сводка и команды.
2. `DEVELOPMENT.md` → `docs/dev.md`, не больше 150 строк:
   - окружение, сборка, отладка, профилирование, ASan и TSan, Python-библиотеки;
   - ритуалы прогонов («Цикл изменений и проверок») сжимаются до правил исполнителя и команд `./dev`.
3. `UI.md` → `docs/ui.md`, не больше 200 строк. Каноны — списком, примеры — ссылками на компоненты.

**Готово, когда** три старых файла удалены и ссылки починены.

### 1.5 `theory/` и мусор

1. Переносы:
   - `theory/voxel-engine-design.md`, `flow-contract.txt`, `editor-experience.md`, `web-research-2026-10-04.md` → `docs/research/`; наверху каждого строка «Исследование от <дата>. Не требование; действующее — docs/product и docs/decisions»;
   - `theory/structura-code-smells-2026-10-10.md` и `vibecoding` → `docs/research/reviews/`.
2. Удалить из дерева (история остаётся в git):
   - `theory/i_ask.txt`;
   - `theory/archive/`;
   - `docs/archive/`;
   - пустую папку `swiftmetal/Resources`.
3. Сырые `*-raw.zip` из `swiftmetal/measurements` (около 17 МБ) — в Git LFS или вне репозитория, по вашему выбору (Р4). Пока выбора нет — оставить.
4. `README.md` в корне — 15 строк: что это, как запустить, где документы.
5. `rg -n` по всем старым путям — ни одной битой ссылки.

**Готово, когда** обязательное чтение на старте ≤ 8 тыс. символов и ссылки целы.

## Этап 2. Пакет и движок 1:1

### 2.1 Весь код в пакет одним модулем `Shell` [вы]

Самый рискованный шаг; дальше всё по одному шаблону.

1. **Структура.**
   ```sh
   mkdir -p Modules/Shell
   git mv swiftmetal/Sources Modules/Shell/Sources
   git mv swiftmetal/Tests   Modules/Shell/Tests
   mkdir -p swiftmetal/App
   ```
2. **`Modules/Package.swift`** — по приложению A, вариант «после 2.1».
3. **Точка входа.**
   - В `Modules/Shell/Sources/App/Launcher.swift` убрать `@main` и сделать `public enum Launcher` с `@MainActor public static func main()`.
   - Создать `swiftmetal/App/Main.swift`:
     ```swift
     import Shell

     @main enum Main {
         @MainActor static func main() { Launcher.main() }
     }
     ```
4. **Проект Xcode** (`swiftmetal/Structura.xcodeproj`):
   - группа `Sources` (`PBXFileSystemSynchronizedRootGroup`, `path = Sources`) → `path = App`;
   - добавить локальный пакет `../Modules` и продукт `StructuraModules` к target `Structura`.

     **[вы]** Проще всего руками в Xcode: File → Add Package Dependencies… → Add Local… → `Modules`, затем target Structura → General → Frameworks → `+` → StructuraModules. Это минута.

     Если делает агент — секции `XCLocalSwiftPackageReference`, `XCSwiftPackageProductDependency`, `packageReferences` в `PBXProject`, `packageProductDependencies` в target и `PBXBuildFile` с `productRef` во Frameworks; образец — приложение A.
   - Target тестов `StructuraTests` из проекта удалить: тесты теперь в пакете. Исключения — п. 7.
5. **Ресурсы.**
   - `Bundle.main` → `Bundle.module` в восьми местах:
     - `Formats/LegacyObjectNBT.swift:5`;
     - `Formats/BedrockTranslation.swift:12`, `:24`;
     - `Formats/BlockCatalog.swift:12`;
     - `Formats/JavaTranslation.swift:11`;
     - `Formats/LegacySchematic.swift:35`;
     - `Resources/ResourceGuide.swift:116`;
     - `Resources/ObjectModels.swift:40`.
   - Шрифт: `App/Launcher.swift:20` — тоже `Bundle.module`.
   - `Bundle.main.infoDictionary` в `App/SessionReport.swift:25` не трогать: это Info.plist приложения.
   - Metal: `Rendering/MetalRenderer.swift:120` — `device.makeDefaultLibrary(bundle: .module)`; `Rendering/MapMetalRenderer.swift:27` — `bundle: .module` вместо `.main`.
6. **Тесты.**
   - Во всех файлах тестов `@testable import Structura` → `@testable import Shell` (195 файлов, `sed`).
   - Пути к `canonical/`, которые сейчас поднимаются на три уровня от файла теста (`StructureAnalysisTests.swift`, `ProjectionTests.swift`), заменить на общий помощник `TestPaths.repositoryRoot`: идёт вверх от `#filePath`, пока не найдёт `.git`.
   - `Tests/Fixtures` переезжает вместе с тестами, пути через `#filePath` остаются верными.
7. **Тесты, которым может понадобиться хост приложения:** `WorkbenchFeedbackTests`, `UserScenarioRepairTests`, `WindowDialogsTests`, `SessionBootstrapTests`, `PlayerCloseTests` (в них `NSApplication` или `NSWindow`).
   - Если без хоста они падают, оставить в `.xcodeproj` маленький target `ScenarioTests` с `TEST_HOST`, перенести их туда и импортировать `@testable import Shell`.
   - Это будущий ярус сценарных тестов.
8. **`./dev`.** `test` теперь идёт через пакет: `cd Modules && xcodebuild -scheme Structura-Package … test`. Точное имя схемы — `xcodebuild -list` в `Modules`.

**Проверки:**
- `./dev build` и сборка Release (`swiftmetal/build.sh`) проходят;
- `./dev test` — то же число тестов, что в 0.1;
- замеры из 0.1 в пределах шума: один модуль оптимизируется так же, как один target;
- **[вы]** запустить `.app`: открывается копия мира, видны текстуры (ресурсы найдены), карты рисуются (Metal-библиотека найдена).

**Если Xcode не компилирует `.metal` внутри пакета:**
- вернуть `Terrain.metal` и `Map.metal` в `swiftmetal/App/Shaders/` (app target);
- в рендерах использовать `makeDefaultLibrary()` из главного бандла;
- тесты, которым нужны шейдеры, — в `ScenarioTests` с хостом.

Запиши, какой вариант сработал.

### Общий порядок шага переноса (2.2–2.11, 4.x)

Для модуля `M`, который переезжает из папки `Old`:

1. **Перенос:** `git mv Modules/Shell/Sources/Old Modules/Engine/M/Sources`. Для 4.x — по строкам `RESTRUCTURE-files.tsv` с этим шагом в колонке `when`.
2. **`Package.swift`:**
   - добавить `engine("M", [зависимости из таблицы шага])`;
   - добавить `M` в зависимости `Shell` и `ShellTests`.
3. **Импорты:**
   - в каждый файл `M` добавить `import` всех его зависимостей из строки `Package.swift` (скриптом; лишние уберёт шаг 6.2);
   - в `Modules/Shell/Sources/MigrationImports.swift` добавить `@_exported import M`. Файл временный, удаляется на шаге 6.2;
   - во все файлы тестов добавить `@testable import M`.
4. **Доступ:**
   - собрать: `./dev build 2>&1 | tee build.log`;
   - открыть доступ: `python3 tools/restructure/open-access.py build.log` (черновик скрипта — приложение C; агент доводит его на шаге 2.2). Скрипт ставит `package` у объявлений, на которые жалуется компилятор;
   - повторять сборку, пока ошибки доступа не кончатся.
5. **Что скрипт не сделает — руками:**
   - **Синтезированные почленные `init` структур** внутренние: если структуру создают из другого модуля, нужен явный `package init(…)`. Это основной ручной объём, особенно в `WorldModel`.
   - **Расширения из других модулей**, которые лезут в `private` или `internal` хранимые свойства. Такое свойство становится `package`, а если это неправильно — запись в долг.
   - **Ошибка, которую не исправить без смены логики**, — стоп и запись в «Журнал» (правило 2).
6. **Ресурсы модуля** — в `M/Sources/Resources`, объявить в `resources:`. `Bundle.module` в файлах `M` теперь указывает на бандл `M`.
7. **Проверки:** `./dev build`, `./dev test`, сборка Release. Для 2.2, 2.7 и 2.10 — ещё замеры из 0.1.
8. **«Журнал»:** сколько объявлений открыто, сколько `init` написано, что в долг.

### 2.2–2.11 Модули движка 1:1

Порядок проверен по нынешнему графу: обратных связей между папками нет.

| Шаг | Откуда | Модуль | Файлов, строк | Зависимости в `Package.swift` | Особенности |
|---|---|---|---|---|---|
| 2.2 | `Model` | WorldModel | 26, 982 | — | Больше всего почленных `init` (`BlockState`, страницы, `NBT`). После шага — замер: эти типы в горячих циклах. Если просело: `@inlinable` на мелких аксессорах или держать ядро вместе с типами |
| 2.3 | `Execution` | Concurrency | 7, 595 | — | `WorkScheduler.shared` — `package` |
| 2.4 | `Diagnostics` | Diagnostics | 5, 263 | WorldModel, Concurrency | — |
| 2.5 | `Formats` | Formats | 27, 2089 | WorldModel | С ним уходят `BlockStates.json`, `LegacyStates.json`, `LegacyEntityNames.json`, `BedrockStates.json.gz`, `BedrockHistorical.json.gz`, `JavaHistorical.json.gz`, `Licenses/Amulet.txt` |
| 2.6 | `Resources` | Assets | 23, 1921 | WorldModel, Formats, Concurrency | Уходят `ObjectModels.json`, `ResourceNotes.json`. `Monocraft.ttf` и `OFL.txt` остаются в Shell до 4.3 |
| 2.7 | `Geometry` | Geometry (временно) | 94, 7081 | WorldModel, Formats, Assets | Расширения `BlockClipboard`, `BlockSelection` из `WorldModel` — это нормально. После шага — замер мешера |
| 2.8 | `Document` | Document | 19, 1298 | WorldModel, Formats, Geometry, Concurrency | Порты `DocumentBacking` и другие — `package protocol` |
| 2.9 | `WorldIO` | WorldFiles | 34, 2542 | WorldModel, Formats, Assets, Geometry, Document, Concurrency | — |
| 2.10 | `Streaming` + `Cache` | Streaming | 24, 2817 | WorldModel, Assets, Geometry, Document, WorldFiles, Concurrency | После шага — замер загрузки местности и карт |
| 2.11 | `Rendering` | Rendering | 10 + 2 `.metal`, 1008 | WorldModel, Assets, Geometry, Diagnostics, Concurrency | `.metal` — по итогу 2.1. Общий заголовок `ShaderTypes.h` (G3) — не здесь, а отдельным пунктом в `docs/plan.md` |

После 2.11 в `Shell` остаются `App` (151 файл) и Swift-папка `Tools` (14).

### 2.12 Уборка этапа 2

1. Сохранить существующие проверки до готовности и проверки эквивалентной замены из 3.1. Компилируемые модули не заменяют все инварианты владения.
2. Полный Debug, Release и ASan (`./dev full`), замеры из 0.1. Таблицу «до / после» — в «Журнал».
3. **[вы]** Запустить `.app`, полетать, открыть карту, сделать правку и Undo.

**Готово, когда** замеры в пределах шума или просадка объяснена и записана в долг.

## Этап 3. Канонические дома и замки

Здесь впервые меняется код, а не только место. Каждый шаг:
- заводит один «дом»;
- переводит на него все копии;
- добавляет замок в `ArchitectureTests`, чтобы копия не появилась снова. Текст ошибки замка говорит, как исправить.

### 3.1 `ArchitectureTests` и `swift-format`

1. Цель `ArchitectureTests` в пакете (`Modules/ArchitectureTests`). Тесты читают исходники как текст или через SwiftSyntax.
2. Первые замки, со списком исключений из нынешнего состояния (исключения только сокращаются):
   - нет `import SwiftUI` и `AppKit` в `Modules/Engine/**`;
   - нет `func waitFor…` и `waitUntilIdle` вне `**/Tests/**` (исключения — 33 нынешних, удаляются на 5.8);
   - нет `XCTestConfigurationFilePath` вне тестов (исключение — `Launcher`, до 5.8);
   - `try?` — только из `tools/allowlists/try.txt` (сначала туда попадают все 146 нынешних, с номером строки долга);
   - у каждого модуля есть `AGENTS.md` не длиннее 40 строк (исключения — все модули до 6.3);
   - `AGENTS.md` в корне не длиннее 120 строк.
3. `.swift-format` в корне:
   - `lineLength: 160`, отступ 4;
   - правило `DoNotUseSemicolons` включено;
   - остальное по умолчанию, но без правил, которые требуют doc-комментариев везде.
4. Один коммит `swift-format format -i -r Modules swiftmetal/App` — отдельным коммитом, без других правок (M12). Полный прогон тестов после него.
5. В `./dev check` — `swift-format lint` и `ArchitectureTests`.

### 3.2 `Minecraft`: версия, границы, идентификаторы

1. Модуль `Engine/Minecraft` без зависимостей. `WorldModel` начинает зависеть от `Minecraft`.
2. Внутри:
   - `MinecraftTarget` (`dataVersion = 3955`, `name = "1.21.1"`);
   - `WorldLimits` (`horizontal: ClosedRange<Int>`, `vertical: Range<Int>`, `contains`);
   - `ResourceID` (`minecraftPath`; без `dropFirst(10)`).
3. Перенести `Model/JavaWriteSupport.swift` и `Resources/ResourceIdentifier.swift` (строки TSV с `target = Minecraft`).
4. Заменить:
   - `3955` — 26 мест;
   - `30_000_000` и `30_000_001` — 29 мест;
   - 11 самоделок `minecraftPath`.

   Места — `./dev health`. Расхождения вроде `<= 30_000_000` против `< 30_000_001` и разных форм границ по Y свести к одной проверке. **Это смена поведения:** перед заменой — тест на граничные координаты.
5. Замок: литералы `3955` и `30_000_000` вне `Engine/Minecraft` запрещены.

### 3.3 `ContainerKind` (E1)

1. В экстрактор (`swiftmetal/Tools/extract-*.py` или `Extract*.java`) добавить выгрузку контейнеров из клиента 1.21.1: id → число слотов. Результат — `Engine/Minecraft/Sources/Resources/Generated/Containers.json`.
2. `ContainerKind` читает таблицу.
3. Три списка заменить на неё:
   - `Document/InventoryEditing.swift:6`;
   - `Geometry/MapFilter.swift:34–35`;
   - `Geometry/MaterialCategories.swift:45–47`.
4. Тест «таблица ↔ клиент»: `hopper_minecart` = 5, `crafter` = 9, `chest` = 27.
5. Замок: строковые списки контейнеров вне `Minecraft`.

### 3.4 Теги и списки игры (E2, E3, E5)

1. Экстрактор выгружает ванильные теги блоков (`minecraft:doors`, `logs`, `signs`…), реестр «блок → тип блочной сущности» и категории существ.
2. Классификация в `Minecraft` — по строковому id. Функции над `BlockState` — расширения в `WorldModel` или `Voxel`.
3. Свести к тегам:
   - двери — 3 копии;
   - брёвна;
   - таблички — 5;
   - транспорт — 3;
   - `contains("stone")`.
4. Списки мобов и листвы из `MapFilter` и `EntityAppearance` → `Minecraft`. `BlockTraits` и `CreativeResourceGroup` → `Minecraft`, если отцепляются от `ResourceGuide`; иначе — запись в долг.
5. **Смена поведения:** тесты «до» на каждый заменённый случай.

### 3.5 `ItemStackSchema` (E6)

`ItemStackSchema(dataVersion:)` и `ChunkLayout(dataVersion:)` в `Formats`. 24 места `count ?? Count` и подобные переводятся на них.

**Смена поведения:** тесты на мир до 1.20.5 и после.

### 3.6 `Concurrency`

1. Один `Ticket` вместо двух (B3). `InputQueue.process` — в `init` очереди.
2. `Debouncer(interval:)` вместо шести `Task.sleep` (B6). Именованные интервалы — в одном месте.
3. `CancellationProbe` вместо 76 масок `i & 4095` (B5).
4. `OperationOwner`: новый запуск отменяет прежний, результат применяется через `apply {}` с проверкой актуальности. На него переводится только `EditorSession.open` (8 ручных проверок). Остальные владельцы — пунктами в `docs/plan.md` (B1).
5. Замок: `Task.sleep` в продукте только в `Debouncer`.

### 3.7 `Streaming`: кэши

1. `BoundedCache<Key, Value: SizedValue>` и `MemoryBudget` с долями и реакцией на `DispatchSource.makeMemoryPressureSource`.
2. Восемь кэшей из H1 и два из `vibecoding` (`ProjectionSession`, `MapProjectionCache`) переводятся на `BoundedCache`. Неограниченные кэши из H4 — тоже.
3. Замок: свой цикл вытеснения вне `BoundedCache`.

### 3.8 `WorldFiles`: SQLite и файлы

1. `SQLiteConnection` с `prepare`, `bind`, `step` и `transaction {}` вместо трёх обёрток (F5). Интерполяция в SQL запрещена (C8).
2. `BoundedFile.read(_:limit:)` и `IOLimits` вместо 19 копий `64 << 20` (D5).
3. `DurableFile.write` через `install`: временный файл, `F_FULLFSYNC`, `rename` (F7).
4. Замки:
   - `64 << 20` вне `IOLimits`;
   - `sqlite3_exec` с интерполяцией;
   - `data.write(…, options: .atomic)` вне `DurableFile`.

## Этап 4. Раскладка

Только переносы по `RESTRUCTURE-files.tsv` (колонки `when` и `target`). Порядок — общий порядок шага переноса.

### 4.1 `Geometry` → `Voxel`, `Meshing`, `MapsCore`

1. Создать модули:
   - `Voxel` — 31 файл;
   - `Meshing` — 46 файлов;
   - `MapsCore` — 10 файлов из `Geometry`.

   `TerrainRange` уходит в `WorldModel`.
2. Файлы `Geometry`, у которых `target` — возможность, временно поднимаются в `Shell`:
   - `RotationGesture` → Editing;
   - `SelectionProjections`, `ProjectionPacking`, `SpatialReportText`, `EntityProjections` → Analysis;
   - `InventoryItemIcon` → DataUI.
3. Удалить временный модуль `Geometry`.

**Внимание.** Около 20 файлов `Map*` попадают в `Meshing` (пометка «временно» в `note`). Они сцеплены с общей геометрией проекций через `MapFilter` и `MapGeometry`. Расцепит их перестройка карт по `map-module.md`, а не перенос.

### 4.2 Мелкие переезды внутри движка

Строки TSV, где `stage_B` и `target` — разные модули движка:
- `Cache/MapVolumeCache` → MapsCore;
- восемь файлов Swift-папки `Tools` → Document (`EditProposal`, `PlacementPlan`, `BlockNBTEdit`, `EntityNBTEdit`, `EntityTransformPlan`, `IndividualTemplate`, `IndividualEntityGroup`, `InventoryItemCopy`).

### 4.3 `PixelUI` и `DataUI`

1. **`UI/PixelUI`:**
   - `Appearance`, `PixelChoiceMenu`, `PixelTextRenderer`, `ToolIcon`;
   - `Monocraft.ttf` и `OFL.txt`;
   - `PixelUI.registerFonts()` — его вызывает `Launcher` вместо прямой регистрации.
2. **`UI/DataUI`** — 13 файлов из `App` (сетка инвентаря, дерево NBT, выбор и браузер ресурсов, справочник, `PositionCoordinates`, `MaterialChoices`, `RotationValuesPanel`) и `InventoryItemIcon` из `Geometry`.
3. Карточка `PixelUI` содержит сжатые каноны из `docs/ui.md`: какие компоненты брать и чего не делать.

### 4.4 `Maps`, `Inspection`, `Batch`

Только файлы с `when = 4: перенос`:
- **Maps** — 17 файлов: сессии карт, `MapMetalLayer`, `MapImageRenderer`, `MapMetalRenderer`, `MapTextureUpload`, `Map.metal`, семь картографических файлов из `Streaming`, `MapCatalog`;
- **Inspection** — 6 файлов: `CursorPreview`, `InspectionTarget`, `SceneInspection`, `ObjectSearchSession`, `ObjectSearch`, `InventorySearch`;
- **Batch** — `BatchRequest`.

### 4.5 `Editing`, `Data`, `Analysis`

Только файлы с `when = 4: перенос`:
- **Editing** — 14 файлов: модели кисти, грунта, материалов и истории, `EditingOperations`, гизмо, `PlacementSession`, `PreviewPresentation`, `EditPreview`, `StampPlacement`;
- **Data** — 6 файлов: `IndividualCountInput`, `InventoryPanel`, `InventoryWorkspace`, `NBTDraftSession`, `NBTSectionSession`, `PlayerDraft`;
- **Analysis** — 11 файлов: 3D-экспорт из `WorldIO` и файлы из 4.1.

### 4.6 Тесты по модулям

1. 100 файлов тестов переезжают в `Tests` своих модулей по колонке `target` строк `swiftmetal/Tests/…`. Остальные 95 — интеграционные, остаются в `ShellTests`.
2. Тесты на одну возможность или модуль переименовываются по предмету:
   - `CurrentEraseTests` → `EraseTests` в Editing;
   - `Migration*`, `Followthrough*`, `Review*`, `Completion*` → по проверяемому механизму.

   Если файл проверяет несколько механизмов — разделить по механизмам, не меняя сами тесты.
3. Девять тестов с `guard environment … else { return }` → `throw XCTSkip(…)` (K3).

**Готово, когда** `./dev test WorldModel` и другие модули идут без приложения за секунды.

## Этап 5. Развязка хабов

56 файлов интерфейса не могут уйти в свои возможности: они читают `EditorSession` и `EditingSession` напрямую. Приём один и тот же для каждой возможности.

### 5.0 Опустить инфраструктуру оболочки

Возможностям мешают не только хабы, но и пять типов оболочки.

| Тип | Что сделать |
|---|---|
| `IssueLog` | В `Diagnostics` протокол `IssueSink` (записать предупреждение или ошибку); `IssueLog` его реализует |
| `WorkspacePreferences` | Возможность получает нужные значения через свой host-протокол (5.1+), а не читает настройки сама |
| `WindowDialogs` | В `PixelUI` протокол `DialogPresenter`; реализация остаётся в оболочке |
| `FlightCamera` | Если это чистая математика — в `Voxel` или `Meshing`; если состояние окна — через host |
| `LaunchOptions` | Разбор аргументов — в `Batch` (его часть) и в оболочку (остальное) |

### Приём развязки (5.1–5.6)

Для возможности `X`:

1. Список файлов: строки TSV с `when = 5: после развязки → X`; что им мешает — в колонке `note`.
2. Собрать, что они берут у хабов: `rg -n 'session\.|editing\.|applicationRoot' <файлы>`.
3. В модуле `X` объявить `@MainActor package protocol XHost` ровно с этими членами — не шире. Например, для `Maps`: камера, телепорт, текущий документ, выбранная сущность.
4. В оболочке: `extension EditorSession: MapsHost {}` (или `EditingSession`) с реализацией.
5. В файлах `X` заменить `EditorSession` и `EditingSession` на `any XHost`. Перенести файлы в `X`.
6. Замок: в `Features/X` нет имён `EditorSession` и `EditingSession`.

| Шаг | Возможность | Файлов | Что мешает (по TSV) |
|---|---|---|---|
| 5.1 | Batch, Workshop | 1 + 2 | `LaunchOptions`; `EditorSession`, `WorkspaceView` |
| 5.2 | Inspection | 6 | `EditorSession`, `EditingSession`, `MapCanvas` |
| 5.3 | Analysis | 6 | `EditorSession`, `EditingSession`, `WorkspacePreferences`, `WindowDialogs`, `WorkspaceNavigation` |
| 5.4 | Maps | 9 | `EditorSession`, `WorkspacePreferences`, `FlightCamera`, `WorkspaceOverlays` |
| 5.5 | Data | 14 | `EditorSession`, `EditingSession`, `EditingAvailability`, `EditorCommand`, `IssueLog` |
| 5.6 | Editing | 18 | `EditingSession` почти везде, `EditorCommand`, `EditingAvailability` |

### 5.7 `AppSession` и `DocumentSession` (A1)

1. `EditorSession` делится:
   - **`AppSession`** — выход, мастерская, Individual, Issues, настройки, каталог миров;
   - **`DocumentSession`** — документ, камера, сцена, ссылки на модели возможностей.
2. Мастерская становится вторым `DocumentSession`, без флага `isWorkshop`.
3. Около 20 файлов-расширений `EditingSession` разбираются так:
   - часть, работающая с документом, → `DocumentSession`;
   - части возможностей → модели в `Editing`, `Data`, `Analysis` через их host-протоколы.
4. Шаг длинный: план его подшагов агент пишет в `docs/plan.md` перед началом (A2, A4, A5, A6 из долга).

### 5.8 Тестовый код вон из продукта (J1, J2)

1. `EditingSmoke`, `StructureEditingSmoke`, `SmokeReport`, `TerrainBenchmark` и флаги `smoke`, `editSmoke`, `stationary`, `benchmark` уходят в `App/Scenarios` или отдельную цель `Probe`. Она управляет приложением через публичные команды.
2. В `tick` больше нет веток smoke.
3. Проверка `XCTestConfigurationFilePath` в `Launcher` удаляется.
4. Методы `waitFor…`: операции возвращают handle (`OperationOwner` из 3.6), тесты ждут его. Список исключений в замке из 3.1 становится пустым.

## Этап 6. Финал раскладки

### 6.1 Из `swiftmetal/` в корень (Р2)

```sh
git mv swiftmetal/Structura.xcodeproj Structura.xcodeproj
git mv swiftmetal/App App
git mv swiftmetal/Tools tools/legacy-scripts    # экстракторы → tools/minecraft/, performance → tools/perf/
git mv swiftmetal/measurements measurements
git mv canonical fixtures
```

1. В проекте путь к пакету `../Modules` → `Modules`. Группа `App` остаётся `App`.
2. `run.sh`, `build.sh`, `package.sh` растворяются в `./dev` (`run`, `release`, `package`). `Structura.command` вызывает `./dev run`.
3. `TestPaths` вместо `canonical/` ищет `fixtures/`.
4. Удалить пустой `swiftmetal/`.

### 6.2 Явные импорты

1. Удалить `Modules/Shell/Sources/MigrationImports.swift`.
2. Добавить явные `import` в файлы оболочки по ошибкам компилятора (скриптом).
3. Убрать лишние импорты, добавленные на этапах 2 и 4: удалить импорт и собрать; если собирается — он был лишним. Скриптом, по модулю за раз.

### 6.3 Карточки и карта

1. Карточка `AGENTS.md` в каждом модуле по шаблону из приложения F, не длиннее 40 строк. Источники:
   - контракты из `docs/architecture-contracts.md` — после этого файл удаляется;
   - номера долга этого модуля из `docs/debt.md`.
2. `tools/agent-map.py` строит таблицу модулей в `AGENTS.md` между `<!-- generated -->` и `<!-- /generated -->` из `Package.swift` и первой строки каждой карточки.
3. `./dev map`, проверка в `ArchitectureTests`: таблица совпадает с `Package.swift`.
4. `docs/architecture.md` переписать под новую раскладку. Исключения из замка о карточках из 3.1 — пусто.

## Этап 7. Сенсоры и уборка

### 7.1 `./dev check` и pre-commit

1. `./dev check`:
   - `swift-format lint`;
   - `ArchitectureTests`;
   - сборка;
   - тесты модулей, затронутых `git diff` (путь `Modules/<ярус>/<M>/` → `-only-testing:MTests`);
   - если затронут `Shell` — `ShellTests`.
2. `./dev check --quick` — без тестов.
3. Хук git: `tools/hooks/pre-commit` с `exec ./dev check --quick`, подключить `git config core.hooksPath tools/hooks`.

### 7.2 Claude Code

1. `.claude/settings.json` и два скрипта — по приложению D.
2. Плагин `swift-lsp` из официального каталога.
3. Skills в `.claude/skills/`, по одному файлу `SKILL.md` до 60 строк:
   - **`new-feature`** — папка `Features/X`, карточка, `Tests`, строка в `Package.swift`, host-протокол, связка в оболочке, строка в `docs/product/README.md`;
   - **`new-format`** — кодек в `Formats`, регистрация в выборе формата, тест туда-обратно на файле из `fixtures/`;
   - **`slop-review`** — ревью диффа свежим субагентом по типам Т1–Т12 из `docs/research/reviews/…vibecoding…`. Каждое утверждение перепроверить по коду, отчёт только о проблемах корректности и требований;
   - **`gc-sweep`** — сценарий еженедельной уборки (7.4).
4. Проверить, что `AGENTS.md` подхватывается: в Claude Code — `/context`, раздел Memory files.

### 7.3 Дубли и мёртвый код

1. PMD CPD для Swift, порог 6 строк, по `Modules`. Отчёт — в `docs/generated/duplicates.md`.
2. Мёртвый код: Periphery (перешёл на коммерческую модель) или свой скрипт по индексу Xcode. Отдельный список «используется только тестами».
3. `./dev health` пишет `docs/generated/health.md` со строкой даты:
   - метрики приложения B;
   - дубли;
   - мёртвый код;
   - строк и файлов на модуль.

### 7.4 Еженедельная уборка и проверка «после» [вы]

1. **[вы]** Заведите запланированную задачу на понедельник с текстом:
   > Выполни skill gc-sweep в репозитории Structura: `./dev health`, сравни с прошлой неделей, сделай до пяти маленьких правок отдельными ветками, сверь `docs/product` с кодом и тестами, обнови `docs/debt.md`.
2. Повторить проверку ориентирования из 0.4 и записать таблицу «до / после» в «Журнал».

## После перестройки

В `docs/plan.md` переходят смысловые пункты. Они больше не перестройка, а обычная работа — уже по рельсам:

- карты по `map-module.md`, шаги 0–7: `MapFeed`, `MapEngine`, удаление временных `Map*` из `Meshing` и `Streaming`;
- `OperationOwner` во всех владельцах и упрощение `WorkScheduler` (B1, B2);
- доменные ошибки по модулям вместо `WorldError.invalid(String)`, около 820 мест (I3);
- типы вместо строк: C1–C7, F1, F2, A6;
- баги Г1–Г6 со сценарными тестами;
- общий `ShaderTypes.h` (G3), `GPUBuffer` (G2), явные пайплайны (G1);
- `StructureMetrics` (L2), `VoxelGraph.flood` (L3);
- срок для legacy-импорта (L1).

## Приложение A. `Modules/Package.swift`

**После 2.1:**

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Structura",
    platforms: [.macOS(.v15)],
    products: [.library(name: "StructuraModules", targets: ["Shell"])],
    targets: [
        .target(
            name: "Shell",
            path: "Shell/Sources",
            resources: [
                .process("Resources/BlockStates.json"),
                .process("Resources/LegacyStates.json"),
                .process("Resources/LegacyEntityNames.json"),
                .process("Resources/BedrockStates.json.gz"),
                .process("Resources/BedrockHistorical.json.gz"),
                .process("Resources/JavaHistorical.json.gz"),
                .process("Resources/ObjectModels.json"),
                .process("Resources/ResourceNotes.json"),
                .process("Resources/Monocraft.ttf"),
                .copy("Resources/OFL.txt"),
                .copy("Resources/Licenses"),
                .process("Rendering/Terrain.metal"),
                .process("Rendering/Map.metal"),
            ]
        ),
        .testTarget(name: "ShellTests", dependencies: ["Shell"], path: "Shell/Tests", exclude: ["Fixtures"]),
    ]
)
```

Если Xcode ругается на объявление `.metal` как ресурса, убрать эти две строки: Xcode сам компилирует Metal в пакетах (Apple TN3133).

**Форма после 2.11:**

```swift
func engine(_ name: String, _ deps: [String] = [], resources: [Resource]? = nil, tests: Bool = false) -> [Target] {
    var targets: [Target] = [.target(name: name, dependencies: deps.map { .target(name: $0) },
                                     path: "Engine/\(name)/Sources", resources: resources)]
    if tests {
        targets.append(.testTarget(name: "\(name)Tests", dependencies: [.target(name: name)],
                                   path: "Engine/\(name)/Tests"))
    }
    return targets
}

let engineModules: [(String, [String])] = [
    ("WorldModel", []),
    ("Concurrency", []),
    ("Diagnostics", ["WorldModel", "Concurrency"]),
    ("Formats", ["WorldModel"]),
    ("Assets", ["WorldModel", "Formats", "Concurrency"]),
    ("Geometry", ["WorldModel", "Formats", "Assets"]),
    ("Document", ["WorldModel", "Formats", "Geometry", "Concurrency"]),
    ("WorldFiles", ["WorldModel", "Formats", "Assets", "Geometry", "Document", "Concurrency"]),
    ("Streaming", ["WorldModel", "Assets", "Geometry", "Document", "WorldFiles", "Concurrency"]),
    ("Rendering", ["WorldModel", "Assets", "Geometry", "Diagnostics", "Concurrency"]),
]
// Shell зависит от всех engineModules; ShellTests — от Shell и всех engineModules.
```

Тестовая цель модуля (`tests: true`) появляется на 4.6, когда в `Tests` есть файлы: пустая папка тестов — ошибка SwiftPM.

**Ссылка на локальный пакет в `project.pbxproj`** — если делает агент, а не вы в Xcode:

```text
/* Begin XCLocalSwiftPackageReference section */
		B10000000000000000000001 /* XCLocalSwiftPackageReference "../Modules" */ = {
			isa = XCLocalSwiftPackageReference;
			relativePath = ../Modules;
		};
/* End XCLocalSwiftPackageReference section */
/* Begin XCSwiftPackageProductDependency section */
		B10000000000000000000002 /* StructuraModules */ = {
			isa = XCSwiftPackageProductDependency;
			productName = StructuraModules;
		};
/* End XCSwiftPackageProductDependency section */
```

Плюс:
- `packageReferences = (B10000000000000000000001);` в `PBXProject`;
- `packageProductDependencies = (B10000000000000000000002);` в target `Structura`;
- `PBXBuildFile` с `productRef = B10000000000000000000002` в фазе Frameworks.

## Приложение B. Скрипт `dev`

Реализация находится в `dev` и `swiftmetal/Tools/{dev.py,dev_runs.py}`;
команды и ограничения — [Tools/README](../../../swiftmetal/Tools/README.md).
Исходники скрипта в план не копируются, чтобы команды не расходились с реализацией.

```sh
./dev check --quick
./dev check
./dev build
./dev test maps
./dev test save --configuration Release
./dev full
./dev status
./dev health
```

`check --quick` выполняет дешёвые проверки границ и инструментов. `check` добавляет
compiler boundaries и полный Debug; `full` — Debug, Release и Debug+ASan.
`test` без группы запускает полный набор; группы выбираются явно и не доказывают
полную совместимость зависимых частей. Тесты и шейдеры пока собираются текущим Xcode
проектом. На пакет команда переключается только после успешного пилота.

Каждый прогон хранит команду, PID, исходный Git-статус, SHA-256 файлов, журналы и
`.xcresult` в игнорируемом `build/dev/runs`. Неизменность проверяется в конце;
незавершённый запуск и неубедительный замер не считаются успехом.
`status` читает короткое состояние и никогда не перезапускает проверку.

## Приложение C. Черновик `tools/restructure/open-access.py`

Черновик: агент проверяет и доводит его на шаге 2.2. Формат диагностик Swift нужно сверить с реальным логом.

```python
#!/usr/bin/env python3
"""Открывает доступ после переноса в модуль: ставит `package` у объявлений,
на которые компилятор отвечает «inaccessible due to 'internal' protection level».
Запуск: ./dev build 2>&1 | tee build.log; python3 tools/restructure/open-access.py build.log"""
import collections, re, sys

log = open(sys.argv[1], encoding="utf-8", errors="replace").read().splitlines()
targets, inits, missing = set(), [], collections.Counter()
for i, line in enumerate(log):
    if "is inaccessible due to 'internal' protection level" in line:
        if "initializer" in line:
            inits.append(line.strip())
        for note in log[i + 1:i + 6]:
            m = re.match(r"(/[^:]+\.swift):(\d+):\d+: note: .*declared here", note)
            if m:
                targets.add((m.group(1), int(m.group(2))))
                break
    m = re.search(r"cannot find (?:type )?'(\w+)' in scope", line)
    if m:
        missing[m.group(1)] += 1

decl = re.compile(r"^(\s*(?:@\w+(?:\([^)]*\))?\s+)*)"
                  r"((?:final|static|class|nonisolated|mutating|override|convenience|indirect|lazy)\s+)*"
                  r"(struct|class|enum|actor|protocol|typealias|func|var|let|init|subscript|extension)\b")
by_file = collections.defaultdict(set)
for path, line in targets:
    by_file[path].add(line)
for path, lines in by_file.items():
    text = open(path, encoding="utf-8").read().split("\n")
    for n in sorted(lines):
        s = text[n - 1]
        head = s.split("{")[0]
        if re.search(r"\b(private|fileprivate|package|public)\b", head):
            print(f"{path}:{n}: модификатор уже есть — вручную: {s.strip()}")
            continue
        m = decl.match(s)
        if not m:
            print(f"{path}:{n}: не распознано — вручную: {s.strip()}")
            continue
        text[n - 1] = m.group(1) + "package " + s[len(m.group(1)):]
    open(path, "w", encoding="utf-8").write("\n".join(text))
print(f"открыто объявлений: {len(targets)}")
for line in inits:
    print("нужен явный package init:", line)
for name, count in missing.most_common():
    print(f"нет импорта для {name}: {count}")
```

## Приложение D. Hooks Claude Code

`.claude/settings.json`:

```json
{
  "permissions": {
    "deny": ["Read(./build/**/*)", "Read(./swiftmetal/build/**/*)"]
  },
  "hooks": {
    "PostToolUse": [
      { "matcher": "Edit|Write|MultiEdit",
        "hooks": [{ "type": "command", "command": "\"$CLAUDE_PROJECT_DIR\"/tools/hooks/format-swift.sh" }] }
    ],
    "Stop": [
      { "hooks": [{ "type": "command", "command": "\"$CLAUDE_PROJECT_DIR\"/tools/hooks/stop-check.sh", "timeout": 600 }] }
    ]
  }
}
```

`tools/hooks/format-swift.sh`:

```sh
#!/bin/sh
f=$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("tool_input", {}).get("file_path", ""))')
case "$f" in *.swift) xcrun swift-format format --in-place "$f" ;; esac
exit 0
```

`tools/hooks/stop-check.sh` — не даёт агенту закончить ход с несобирающимся кодом:

```sh
#!/bin/sh
active=$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("stop_hook_active", False))')
[ "$active" = "True" ] && exit 0
cd "$CLAUDE_PROJECT_DIR"
git diff --quiet HEAD -- '*.swift' && [ -z "$(git ls-files -o --exclude-standard -- '*.swift')" ] && exit 0
if ! ./dev check --quick > /tmp/structura-stop-check.log 2>&1; then
  tail -40 /tmp/structura-stop-check.log >&2
  echo "./dev check --quick не прошёл — исправь до завершения." >&2
  exit 2
fi
```

## Приложение E. Вопросы проверки ориентирования

| № | Вопрос | Ответ сейчас | Ответ после перестройки |
|---|---|---|---|
| 1 | Где задано, сколько слотов у контейнера, например у `hopper_minecart`? | Три расходящихся списка: `Document/InventoryEditing`, `Geometry/MapFilter`, `Geometry/MaterialCategories` | `Engine/Minecraft`, `ContainerKind` |
| 2 | Куда добавить чтение нового формата структуры `.schem`? | `Formats/StructureFormat` и `WorldIO/StructureSource` | `Engine/Formats` + регистрация формата |
| 3 | Кто держит кэш декодированных колонок мира? | `Streaming/WorldStore` | `Engine/Streaming`, `WorldStore` на `BoundedCache` |
| 4 | Где проверяется, что поздний результат асинхронной операции уже не нужен? | Ручные тикеты в сессиях `App` | `Engine/Concurrency`, `OperationOwner` |
| 5 | Где строится меш местности? | `Geometry/TerrainMesher` | `Engine/Meshing`, `TerrainMesher` |
| 6 | Где поворот блока при Rotate 90°? | `Geometry/BlockTransform` | `Engine/Voxel`, `BlockTransform` |
| 7 | Где грузятся текстуры из ресурс-пака? | `Resources/Materials`, `TextureAnimation` | `Engine/Assets` |
| 8 | Где границы мира по X, Z и Y? | Около 30 мест | `Engine/Minecraft`, `WorldLimits` |
| 9 | Где хранится история Undo/Redo? | `Document/DocumentHistory` | `Engine/Document`, `DocumentHistory` |
| 10 | Какой компонент рисует сетку инвентаря и где он? | `App/InventoryGridPanel` | `UI/DataUI`, `InventoryGridPanel` |
| 11 | Где транзакционная запись мира на диск? | `WorldIO/WorldSavePlan`, `DocumentWrite` | `Engine/WorldFiles` |
| 12 | Можно ли из `Features/Maps` вызвать `EditingSession`? | Можно, и так делается | Нельзя: только через `MapsHost`; сборка не пройдёт |

## Приложение F. Шаблоны

**Карточка модуля** `<модуль>/AGENTS.md`, не длиннее 40 строк:

```markdown
# <Модуль> — <одна строка: что это>

Владеет: …
Не владеет: … (кто владеет вместо)

Входы: <3–7 главных типов и функций>

Инварианты
- …

Как расширять: <куда класть новое такого рода>
Нельзя: <один-два частых соблазна>

Тесты: ./dev test <Модуль>. Оракул: <эталон / данные клиента / независимый алгоритм>.
Долг: <номера из docs/debt.md>
```

**ADR** `docs/decisions/NNNN-<имя>.md`:

```markdown
# NNNN. <Решение одной строкой>

Дата: … · Статус: принято | заменено NNNN

Контекст: <почему пришлось решать, 3–5 строк>
Решение: <что решили>
Последствия: <что стало проще, что сложнее>
Отвергнуто: <вариант — почему нет>
```

## Журнал

Агент дописывает сюда после каждого шага: дата, шаг, что сделано, числа, что ушло в долг, на чём остановился.

| Дата | Шаг | Итог |
|---|---|---|
| 11.10.2026 | — | План составлен. Таблица `RESTRUCTURE-files.tsv` посчитана по HEAD `085205d` с незакоммиченными правками: 434 файла Swift, 195 файлов тестов |
| 11.10.2026 | 0.2; часть 0.1 | Добавлены `dev`, `Tools/dev.py`, `dev_runs.py`, `test_dev.py`: 440 строк в четырёх файлах, стандартный Python и установленный Xcode. Команды, журнал, PID, снимок, блокировка повторного запуска, отмена и разбор XCTest. Исправлено подключение существующего C-заголовка в compiler boundary check; два тестовых помощника используют настоящие модели игрока вместо одной текстуры камня. Обновлены инструкции и инвентаризация; доступы `package` и исходники приложения не менялись. |

Итог текущего блока на снимке
`78b198fe650829b6745f43730b046ba1bade3f202328fb3d104f1a05e28e5ec5`:

- `./dev check`: 993 passed / 0 failed / 23 skipped, 1 016 XCTest; 889,525 с тестов,
  927,11 с всего. Границы прошли за 36,217 с, 43 теста инструментов — за 1,052 с.
  [Отчёт](../../../build/dev/runs/20261011T052238.288551Z-834d1a/run.json), рядом `sources.json`,
  журналы и `debug.xcresult`; исходники не изменялись во время прогона.
- `./dev build`: инкрементальный Debug прошёл за 1,217 с на том же снимке;
  [отчёт](../../../build/dev/runs/20261011T053826.025949Z-feb1f2/run.json).
- До ремонта подготовки тестов полный Debug дал 987 passed / 6 failed / 23 skipped.
  Все шесть отказов — отсутствующие модели игрока в двух помощниках; приложение
  исполняло актуальное правило EXPERIENCE. После ремонта обе группы: 17 passed / 0 failed / 0 skipped,
  затем полный набор выше. Повтор вызван установленной причиной, не потерей контекста.
- `health`: 435 Swift-файлов, 35 361 строка; AGENTS — 3 605 символов.
  Таблица — 647 записей, без пропусков, дублей и отсутствующих файлов.
  Текстовые сигналы, не автоматически нарушения: 28 `3955`, 43 горизонтальных лимита,
  152 `try?`, 33 wait-helper.
- 0.1 остаётся открытым: 23 performance-сценария требуют отдельного Release-профиля;
  актуальные замеры и пилот пакета ещё предстоят. Новое исследование включено в PLAN
  как следующая очередь оптимизаций. Число модулей, общие абстракции, hooks и регулярная
  уборка допускаются по измеренной пользе; архивные доказательства сохраняются.


### 11.10: база Release и пилот пакета (0.1)

- Release: 55 измеренных сценариев, по три образца в одном отдельном процессе на
  режим диагностики. XCTest: 22 passed, 1 skipped, 0 failed. Расширенный R512
  намеренно не запускался. Медианы и метаданные —
  [restructure-baseline.json](../../../swiftmetal/measurements/restructure-baseline.json).
- Исходники `e876b589ee9d6cdeb069fdc41f06fa9791ed650ffe6bac399db0af2d8051d5b8`
  неизменны; отчёт `build/dev/runs/20261011T090238.223874Z-71e4c8`.
  Статистический вывод inconclusive: одного процесса недостаточно для утверждения
  о регрессии или ускорении. Это описательная база перед переносом.
- Исправлена устаревшая проверка performance Open: отмена повторного Open
  сохраняет прежние editing/renderer, согласно действующему поведению и OpeningTests.
  Код приложения не менялся. Неудачные прогоны сохранены в журнале dev.
- Пилот `build/dev/package-pilot`: реальный Xcode app host, локальный Swift-пакет,
  оба исходных Metal-шейдера, общий C-заголовок и настоящие JSON/gzip/font ресурсы.
  Два XCTest прошли без рабочего окна. Отчёт `pilot.xcresult`, команда и лог —
  в том же каталоге. Отдельные test targets используют `SWIFT_PACKAGE_NAME=modules`.
- Для Xcode нужен доступ к установленному Metal Toolchain вне sandbox; загрузка
  компонентов не выполнялась. Следующий блок: документация и перенос в пакет.
