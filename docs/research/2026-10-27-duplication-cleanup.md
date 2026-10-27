# План уборки лишних дублей — 27.10.2026

Запрос пользователя: убрать бесполезные повторы, которые путают человека или
усложняют поддержку, включая интерфейс. Ниже только подтверждённые кандидаты;
сомнительные объединения не включены. Статусы реализации и проверок отмечены
ниже. Место в общей очереди — [plan.md](../plan.md), блок maint:M4 / quality:Q3.

Проверено по исходникам, местам вызова и тестам при HEAD
`3ac413349f50e40e53f06650a1f3bab0ff2542b7`. Окна и Computer Use не запускались.
Наличие дублей следует из композиции и одинаковых обработчиков; живой показ и
доставка клика этим аудитом не проверены. Время, FPS и выигрыш памяти не измерялись.
Перед каждым изменением повторно сверить его места вызова: в общей ветке идёт
другая работа.

| Порядок | ID | Конечный результат | Статус |
|---|---|---|---|
| 1 | DUP27-01 | В одном инспекторе по одному входу Frame selection и Inventory. | Готово; по 12/12 Debug/Release, offscreen-кадры проверены; живой ввод открыт. |
| 2 | DUP27-02 | Paint не повторяет Operation, Place/Replace и Size внутри настроек. | Готово; 18/18 Debug и уточнённая проверка формы; кадры проверены. |
| 3 | DUP27-03 | У шаблона нет вычислений для уже удалённого фильтра NBT-разделов. | Готово; 20/20 Debug. |
| 4 | DUP27-04 | У DataWorkspace одна используемая компоновка вместо встроенной и недоступной плавающей. | Готово; 36/36 Debug, кадры проверены. |
| 5 | DUP27-05 | У ActionBar нет неиспользуемой большой полосы со второй реализацией статусов. | Готово; 25/25 Debug. |
| 6 | DUP27-06 | Удалена прежняя LoadingProgressCell, которую показывает только тест. | Готово; 3/3 Debug, кадры проверены. |
| 7 | DUP27-07 | Удалён неиспользуемый ProjectionPacking и единственный тест этого алгоритма. | Реализовано; 20/20 Debug, сборка в итоговой приёмке. |
| 8 | DUP27-08 | Удалены три неиспользуемые UI-обёртки из VC-6, уточнена карточка DataUI. | Следующий блок; вызовы перепроверены. |

## DUP27-01 — одинаковые действия в соседних местах инспектора

**Основание аудита.** В [WorkspaceInspector](../../Modules/Shell/Sources/App/WorkspaceInspector.swift)
`Frame selection` вызывал `session.frameSelection()` и в верхнем ряду
`WorkspaceInspector.body`, и в `SelectionActions.action(.frame)`. При выбранном
объекте в структуре или обычном Isolate обе кнопки входили в одну панель.
Для сундука Inventory была постоянно доступна в `SelectionActions`, а вкладка Info
добавляла такой же `session.openDataEditor(tab: .inventory)` через
[SelectionInformationPanel.actions](../../Modules/Features/Editing/Composition/SelectionInformationPanel.swift).
В одном месте появлялись два способа сделать ровно одно действие.

**Изменение.** Оставить Frame и Inventory в общей сетке действий; убрать повтор
Frame из верхнего ряда и повтор Inventory из Info, когда общий вход уже показан.
Block data, открывающий Properties, сохранять: прямого дубля этого перехода
здесь не доказано. Сетку 6×2 сохранить. Equipment и контейнерный Inventory различаются
по данным; отдельный полезный вход Equipment под это удаление не подпадает.

**Приёмка.** Выбрать сундук в структуре, открыть Info, затем Isolate: в каждом
инспекторе одна доступная Inventory и один Frame. Сохраняются открытие того же
инвентаря, кадрирование, ограничения команд и Undo. Offscreen-проверку строить на
реальном `WorkspaceInspector`, включая ширину 320 pt и обе рабочие компоновки.
Опора — `InterfaceTests/testIconSelectionActionsKeepInventoryVisibleAndAllCommandsReachable`
и `testInspectorIconPagesKeepTheReferenceAndCoordinatesInsideTheSamePanel`.

Согласовать с уже принятыми UI27-08/10/11/18 из
[живого ревью](2026-10-27-structure-review.md): новые позиции общих действий здесь
заново не проектируются.

**Реализация 27.10.** Повтор Inventory удалён из Info. Верхний Frame показывается
только при отсутствии Frame в содержимом инспектора: он остаётся без выделения,
в Paint, Erase и при размещении. При выборе объекта или игрока используется
существующее действие ниже. Сетка 6×2, Equipment, Block data, Zoom и обработчики
основных команд сохранены. Старый тест отдельной Info переведён на настоящий
WorkspaceInspector; проверки считают кнопки в обеих его конфигурациях, в структуре
и Isolate, а также проверяют незавершённый ввод инвентаря, Apply и Undo.

**Проверено.** По 12/12 Debug/Release, без пропусков; кадры сундука и Isolate
просмотрены offscreen. Debug `20261027T165553.779632Z-51ff14`, PID 69476;
Release `20261027T171213.940253Z-cc5d67`, PID 79181;
снимок `6c91024fd7374a29ff0fcdd44f9fe73db5032011fdbe0abf886553bc41f18103`.
[Команда, результат, логи, снимок и кадры](../../build/dev/evidence/dup27-01/result.json).
Прогон выполнен в фиксированной копии `0fb3fbfe29a3c039810af7c4c387acb63c533aac`
с четырьмя файлами DUP27-01. В коммит входит проверенный вариант инспектора;
параллельное добавление оболочки Jigsaw остаётся отдельным изменением.
Первый интеграционный прогон тоже дал 12/12, но получил статус changed из-за
параллельных изменений других исходников и не считается итоговой проверкой.
Незавершённые изменения других задач в фиксированную копию не включались.
Первый Release-прогон не смог записать кадры в отсутствующий каталог;
каталог создан, тот же набор на неизменном снимке прошёл полностью.
Живая доставка кликов остаётся открытой; окна не запускались.

## DUP27-02 — повтор настроек Paint в его же popover

**Что подтверждено.** [WorkspaceInspector.paintPanel](../../Modules/Shell/Sources/App/WorkspaceInspector.swift)
уже показывает Operation, Place/Replace и Size. Кнопка Placement settings
открывает [PointerTools.body](../../Modules/Features/Editing/Composition/PointerTools.swift)
с `includesApplyMode: false, showsToolButtons: false`; эти флаги не убирают
Operation, Place/Replace и Brush size. Оба набора меняют те же свойства
`brushModel`, диапазон размера в обоих случаях 1…17.

**Изменение.** В настройках Paint оставить только дополнительные параметры:
форму, ось, высоту цилиндра, build plane и редактирование материала/его ID и
состояний. Общие Operation, Place/Replace и Size оставить в основной панели.
Проверить существующие места использования PointerTools и переиспользовать
нужную часть формы; не наращивать набор независимых флагов ради скрытия каждого
повторного контрола. У Erase собственное поле размера остаётся доступным.

**Приёмка.** Для блочной Paint открыть настройки и изменить размер 1 → 3 в
основном ряду: один контрол размера, тот же footprint и один Undo за мазок.
Проверить переключение Paint/Raise/Lower/Level/Smooth, настройку состояний блока,
Erase, а также Paste/Stamp, у которых здесь другая форма размещения.
Опора — `InterfaceTests/testCompactInspectorAndDirectPaletteFitOffscreen`,
`testTerrainOperationsAreVisibleAndKeepApplyFixedInTheMinimumInspector`,
`BrushFootprintTests`. Панель и Apply/Cancel сохраняют принятые позиции.

**Выполнено 27.10.** Настройки Paint содержат только материал/ID/состояния,
build plane и геометрию кисти. Operation, Place/Replace и Size остаются в основной
панели; у Erase сохранены размер и фильтры удаления. У PointerTools убраны
неиспользуемые обёртки и флаги; панель выбора инструментов и параметры рельефа
вызываются явно. Формы Paste/Stamp не менялись.

**Проверено.** 18/18 Debug: настоящая панель, Paint/Erase, все операции рельефа,
footprint, Paste/Stamp и Apply → один Undo. После уточнения проверки заголовков
повторён только один метод: 1/1. Кадры Paint/Erase просмотрены offscreen.
[Прогон 18 проверок](../../build/dev/evidence/dup27-02/debug-initial-result.json),
[итоговая проверка формы](../../build/dev/evidence/dup27-02/debug-result.json).
Снимки и команды сохранены; окна и исходные миры не использовались.

**Уточнение пользователя.** Высота build plane перенесена вправо от материала:
настройки цилиндра занимают два ряда. На 320 pt ID и число помещаются вместе;
проверка сравнивает положение нативных полей, кадр просмотрен.
[1/1 Debug](../../build/dev/evidence/dup27-02-compact/debug-result.json).

## DUP27-03 — работа для NBT-фильтра, которого уже нет

**Что подтверждено.** [NBTDataNavigation](../../Modules/Features/DataEditing/Composition/NBTDataNavigation.swift)
принимает `section` и `sections`, но не читает их: навигация показывает только
Properties / Inventory / Fields / Raw NBT. В
[IndividualTemplatePanel](../../Modules/Features/DataEditing/Composition/IndividualTemplatePanel.swift)
`section` начинается с пустой строки и не меняется. При этом каждое изменение
текста запускает `sections.refresh`, то есть SNBT-разбор и поиск разделов.
Результат используется только в поиске по этому пустому ID. У
[NBTSection.id](../../Modules/Engine/Document/Sources/NBTSections.swift) всегда
есть непустое имя вида `equipment:root`, поэтому `paths` остаётся `nil` и Fields
всё равно показывает полное дерево.

**Изменение.** Убрать неиспользуемые аргументы NBTDataNavigation, состояние
`section` у вызывающих форм и подготовку разделов в шаблоне. Передавать в его
дерево явный `paths: nil`, убрать постоянный `.id(section)`. Сохранить разбор
количества предмета и защиту более нового ввода. В
[DataWorkspace](../../Modules/Features/DataEditing/Composition/DataWorkspace.swift)
подготовка разделов игрока действительно определяет доступ к modern Equipment;
её и сам NBTSectionSession целиком не удалять.

**Приёмка.** Fields шаблона по-прежнему показывает все известные и чужие поля;
правки и количества не теряются при смене вкладки. У игрока остаётся переход к
`equipment`. Проверки — `NBTTreeEditingTests`, `IndividualCountInputTests`,
`NBTSectionTests` и
`InterfaceTests/testPlayerInspectorKeepsInventoryOnSelectAndFieldsFitTheFullEditor`.
Критерий уборки — нет подготовки неиспользуемых разделов шаблона, без обещаний
неизмеренного ускорения.

**Выполнено 27.10.** Убраны неиспользуемые параметры навигации, состояние
раздела, подготовка разделов шаблона и постоянный `.id`. Fields получает
`paths: nil`. Разбор количества предмета сохраняет проверку ревизии, фокуса,
актуальности текста и отмены. Подготовка разделов игрока и modern Equipment
сохранены.

**Проверено.** 20/20 Debug: NBTTreeEditingTests, IndividualCountInputTests,
NBTSectionTests, реальные панели шаблона/игрока и позднее изменение шаблона.
[Команда, PID, результат, снимок и кадры](../../build/dev/evidence/dup27-03/debug-result.json).

## DUP27-04 — вторая компоновка DataWorkspace живёт только в тестах

**Что подтверждено.** Все три продуктовых вызова DataWorkspace передают
`embedded: true`: [обычная сцена](../../Modules/Shell/Sources/App/WorkspaceOverlays.swift),
[крупный просмотр](../../Modules/Shell/Sources/App/ModelStudyWorkspace.swift),
[Individual](../../Modules/Features/DataEditing/Composition/IndividualWorkspace.swift).
В форме остаётся отдельный `embedded == false` маршрут: GeometryReader,
плавающая панель 512/640 pt, измерение заголовка, expanded, собственные
закрытие/расширение и ветвление высот. Его создают только тесты, часто через
значение по умолчанию `embedded = false`. Например,
`InterfaceTests/testInventoryChoicesShowEmptyAndPendingItemsInWideAndNarrowLayouts`
проверяет ширину этой отсутствующей в приложении панели.

**Изменение.** Оставить используемую встроенную форму и удалить старую
плавающую компоновку вместе с её состоянием и флагом embedded. Сохранить
настройку общей вкладки Individual и живые формы свойств, инвентаря и NBT.
Тесты сценариев перевести на реальные три места показа; сохранить проверки
владельца ввода, количества, ошибок и копирования предмета. Проверки размеров
удалённой панели убрать. Уточнить только относящиеся к ней утверждения
[продуктового контракта](../product/data-and-individual.md) и [UI-канонов](../ui.md).

**Приёмка.** На панели 320 pt и в крупном просмотре доступны все четыре вкладки,
ошибка не скрывает действия, Apply/Reject и Save относятся к прежнему владельцу.
Опора — `DataEntryBoundaryTests`, `InventoryItemWorkflowTests`,
`IndividualWorkflowTests` и актуальные встроенные случаи `InterfaceTests`.
Число тестов само по себе не цель: сценарии данных сохраняются, неиспользуемая
вторая поверхность больше не считается проверкой приложения.

**Выполнено 27.10.** Осталась одна форма DataWorkspace. Удалены плавающая
компоновка, её измерения, расширение и флаг embedded; три места показа используют
прежнюю общую форму. Сохранены общая вкладка Individual, Equipment игрока,
владельцы Apply/Reject/Save и обновление его preview после Save. Тесты удалённой
поверхности переведены на WorkspaceView, ModelStudyWorkspace и панель 320 pt;
копирование предмета проверяется в трёх действующих контекстах. Продуктовый
контракт и UI-каноны уточнены только в части несуществующей плавающей панели.

**Проверено.** 36/36 Debug: DataEntryBoundaryTests, InventoryItemWorkflowTests,
IndividualWorkflowTests и восемь сценариев InterfaceTests. Сохранены поздний ввод,
ошибки, типы/чужие поля, копирование, Apply/Reject, Save и Undo. Кадры узких вкладок
и общего редактора в крупном просмотре просмотрены offscreen.
[Команда, PID, результат, снимок и кадры](../../build/dev/evidence/dup27-04/debug-result.json).

## DUP27-05 — большая ActionBar больше не показывается

**Что подтверждено.** Оба продуктовых использования `ActionBar.body` передают
`compact: true`: [WorkspaceToolbar](../../Modules/Shell/Sources/App/WorkspaceToolbar.swift)
и [ModelStudyWorkspace](../../Modules/Shell/Sources/App/ModelStudyWorkspace.swift).
Остальные продуктовые вызовы используют только `.placement` или
`.placementTransforms`, а не body. В
[ActionBar](../../Modules/Features/Editing/Composition/ActionBar.swift) всё ещё
есть большая версия с дополнительной строкой статуса и Review, ветвления
ширины/высоты/шрифта, а также выполнение команд без DocumentSession. Большую
версию body создают только тесты. Её статусы поддерживаются параллельно действующим
WorkspaceToolbar и LoadingStatusBar.

**Изменение.** Оставить действующий ряд команд; убрать неиспользуемый большой
body, его status и параметр compact. Формы размещения и преобразования копии
сохранить как явно используемые части. Команды живого ряда продолжают идти
через DocumentSession. Сохранить наблюдение PlayerSession: обёртка
PlayerActionBar обеспечивает обновление команд профиля при изменении PlayerSession.
Review changes остаётся доступным через существующее меню File.

**Приёмка.** В обычной и крупной сцене корректны Undo/Redo, выбор владельца Save,
состояние команд при pending-вводе игрока и объекта; Paste/Stamp сохраняют
координаты и преобразования. Перевести старые проверки ActionBar на живые
компоновки. Опора — `InterfaceTests`, `CommandAvailabilityTests`,
`WorkspaceCommandFeedbackTests`, `PasteWorkflowTests`. Статусы не исчезают из
реальных HUD, формы данных и Issues.

**Выполнено 27.10.** ActionBar содержит только действующие команды 28 pt и
требует DocumentSession. Убраны большой body, второй status/Review, compact,
выполнение команд без сеанса и неиспользуемая actionHeight. Живая форма
размещения вынесена в PlacementSettings с прежними bindings, координатами,
поворотами, Stamp и Paste options; исходная реализация сверена дословно.
PlayerActionBar сохраняет наблюдение PlayerSession, Review changes остаётся в File.

**Проверено.** 25/25 Debug: CommandAvailabilityTests, WorkspaceCommandFeedbackTests,
PasteWorkflowTests и пять сценариев InterfaceTests. Проверены обе рабочие
компоновки, отдельный владелец Save и обновление Save player в уже созданной
форме при смене состояния профиля. Прежние проверки большой полосы переведены
на Toolbar, крупный просмотр и настоящую форму размещения.
[Команда, PID, результат, снимок и кадры](../../build/dev/evidence/dup27-05/debug-result.json).

## DUP27-06 — прежний индикатор загрузки поддерживается ради теста

**Что подтверждено.** В [LoadingStatusBar.swift](../../Modules/Shell/Sources/App/LoadingStatusBar.swift)
LoadingProgressCell не имеет продуктовых вызовов; его дважды создаёт
InterfaceTests. Действующий LoadingStatusBar рисует SceneProgressBar.
PixelProgressBar также нужен OpeningProgressNotice на
[экране открытия](../../Modules/Shell/Sources/App/WelcomeScreen.swift) и остаётся.

**Изменение.** Удалить LoadingProgressCell и два её старых layout-примера.
Оставить LoadingStatusBar, SceneProgressBar, PixelProgressBar и OperationTime.
Проверки прогресса направить на действующий HUD.

**Приёмка.** Сборка и offscreen-проверка настоящего LoadingStatusBar: известный
и неизвестный процент, сохранение, ошибка и Retry. Экран открытия сохраняет
свою полосу прогресса. LoadingProgressCell больше не встречается в продукте и
тестах. Не менять отмену открытия или чтение мира.

**Выполнено 27.10.** LoadingProgressCell и два старых layout-примера удалены.
LoadingStatusBar, SceneProgressBar, PixelProgressBar и OperationTime сохранены.
Существующий UI-сценарий проверяет реальный HUD, а не удалённую ячейку.

**Проверено.** 3/3 Debug: ошибка terrain и Retry без перемещения Save,
известный/неизвестный прогресс сохранения, ошибка Save, экран открытия, размеры
рабочих панелей и остановка времени после отмены. Кадры HUD просмотрены.
[Команда, PID, результат, снимок и кадры](../../build/dev/evidence/dup27-06/debug-result.json).

## DUP27-07 — алгоритм раскладки шести проекций не имеет потребителя

**Что подтверждено.** [ProjectionPacking](../../Modules/Features/Analysis/Sources/ProjectionPacking.swift)
перебирает раскладки шести изображений, но вызывается ровно одним тестом
`BrushFootprintTests/testPackingMaximizesReadableScaleWithoutOverlapOrStretch`.
В [ProjectionPanel](../../Modules/Features/Analysis/Composition/ProjectionPanel.swift)
этой раскладки нет: используется SelectionModelView. Других продуктовых вызовов
ProjectionPacking нет.

**Изменение.** Удалить файл ProjectionPacking и только тест его раскладки.
Проверки кисти в BrushFootprintTests сохранить. Подготовка шести изображений,
их экспорт и остальные данные ProjectionSession — самостоятельные используемые
возможности, под это удаление не подпадают.

**Приёмка.** `./dev build`, `BrushFootprintTests`, `ProjectionTests`,
`ModelInspectionTests`; поиск не находит ProjectionPacking. Просмотр модели и
экспорт изображений сохраняются. Новый универсальный layout взамен не нужен.

**Выполнено 27.10.** ProjectionPacking и только его тест удалены. Остальные
проверки BrushFootprintTests сохранены; производство шести изображений,
просмотр модели и экспорт не менялись.

**Проверено.** 20/20 Debug: BrushFootprintTests, ProjectionTests,
ModelInspectionTests; в Modules не осталось ссылок ProjectionPacking.
[Команда, PID, результат и снимок](../../build/dev/evidence/dup27-07/debug-result.json).
Окончательная сборка входит в общую приёмку после завершающей уборки VC-6.

## DUP27-08 — подтверждённые UI-остатки из дополнения Claude VC-6

Повторная проверка всего Modules на 27.10: SelectionCompositionButton,
ResourceInfoButton и InventoryPanel встречаются только в собственных
объявлениях; InventoryPanel дополнительно назван в карточке DataUI.
Это недоступные старые обёртки, а не действующие варианты интерфейса.

**Изменение.** Удалить три объявления и файл InventoryPanel; в карточке DataUI
назвать действующие InventoryWorkspace/InventoryGridPanel. Сохранить
SelectionCompositionPanel, ResourceReference, общую InventoryWorkspace и все
операции ввода. Функции и точки ожидания из списка VC-6 не удалять по одному
признаку «вызывается тестом».

**Приёмка.** Сборка, реальные Info/материалы/справочник, Inventory и копирование
предмета через существующие InterfaceTests, DataEntryBoundaryTests и
InventoryItemWorkflowTests. Не создавать тесты на отсутствие старых обёрток.

## Связь с уже записанными замечаниями

В [живом ревью 27.10](2026-10-27-structure-review.md) уже есть UI27-06 и UI27-20
про повтор сведений о документе, UI27-07 про повтор ошибки слева и в HUD,
UI27-12 про повтор показателей Analyze, UI27-17 про два входа Isolate.
Это те же задачи; отдельные новые ID и вторую очередь для них не создавать.
При уборке Info/HUD важная причина отказа должна оставаться видимой и доступной
в Issues. Различия между Equipment, контейнером и сохранённым профилем игрока
сохраняют смысл, их механически не объединять.

## Как выполнять и проверять

Один DUP27 за конечный блок, в порядке таблицы. Сначала сверить живые вызовы,
затем минимальное изменение и ревью. Существующие поведенческие проверки
перенаправлять на используемый интерфейс; не заменять их одним отсутствием
символа и не писать тесты, повторяющие удаляемую реализацию.

Наборы выше задают затронутые сценарии, а не требование запускать весь проект
после каждого удаления. Выбрать точные методы через `./dev test Class/method`
и проверить маршрут через `--dry-run`. Debug/Release нужны при изменении
отмены, открытия, карт или lifetime; ASan — по условиям
[цикла проверок](../dev/verification.md). Неизменный снимок проверяется один раз;
во время ожидания следующий рефакторинг не начинать. Живые клики остаются
отдельной приёмкой с разрешением на окно. Миры и пользовательские файлы не писать.

Для изменений только документации достаточно проверки diff и локальных ссылок.
Результат каждого реализованного блока записывается в его карточке выше.
