# Сценарии редактирования и границы интерфейса

23 октября 2026. Основные разрывы находятся между документом, выбранной целью,
инструментом, черновиком полей и размещаемой копией. Интерфейс должен постоянно
объяснять, где человек работает, что изменит следующее действие и какой файл
запишет Save. Очередь исправлений остаётся в [plan.md](../plan.md).

Разрывы ниже — исходный диагноз по коду; последствия для живого ввода требуют
отдельного повтора. Контекст/возврат S01–S04 исправлены в
[0182](../decisions/0182-document-context-and-nested-return.md), Preview/Save S05/S08/S10 — в
[0183](../decisions/0183-data-preview-and-save-owner.md), ожидающие владельцы/выход S09/S11/S14 — в
[0184](../decisions/0184-pending-owners-and-exit.md), общие входы данных/Place S12/S13 — в
[0186](../decisions/0186-shared-data-entry-and-template-placement.md). Компактные команды
S04 и часть S06 — [0185](../decisions/0185-compact-editor-controls.md).
Итоговые кодовые проверки и кадры приведены в [ручном разборе](structura-workspace-review-2026-10-23/README.md).
Общая иерархия S06, старый isolation S07 и живая приёмка остаются открыты.
Сохранённые [кадры 22 октября](structura-visual-audit-2026-10-22.md)
подтверждают прежний внешний вид, но не заменяют снимки после 0180/0181.
Isolate уже создаёт независимый документ по [0176](../decisions/0176-independent-isolated-structures.md).
Общая правка исходного мира через прежний Isolate не заявляется как текущая ошибка.
Проверки поздних ответов из [0180](../decisions/0180-explicit-editor-modes.md) и
[0181](../decisions/0181-placement-context-isolation.md) сохраняются.

## Границы сценариев

| Сценарий | Владелец данных | Принятие и запись | Возврат |
|---|---|---|---|
| Правка мира | Текущий WorldDocument, мировые координаты | Жест или Apply, Undo мира, Save world | Тот же документ и выбранный инструмент |
| Isolate | Независимая структура с локальными координатами | Свои Apply, Undo и Save structure | Исходный документ, черновик копии остаётся доступен |
| Новая или открытая структура | Отдельный документ структуры | Свои Apply, Undo и Save structure | Размещение в другом документе вызывается явно |
| Properties и Inventory объекта | Выбранный объект указанного документа | Принятие полей в память; запись явно называет документ | Сцена того же документа |
| Шаблон Individual | Отдельный шаблон | Update preview проверяет; Place передаёт копию в документ назначения | Ввод шаблона остаётся различимым от правок документа |
| Сохранённый игрок | Профиль выбранного игрока | Preview и принятие профиля отдельно от Save player | Тот же профиль и документ |
| Paste и Duplicate | Копия в документе назначения | Ghost, принятие, Undo назначения; источник не изменяется | Отмена прекращает незавершённое размещение |
| Search и карты | Показ, навигация и выбранная цель | Не создают правку | Сохраняют понятный контекст документа |

## Контекст и навигация

### S01 Происхождение изолированной копии

Сценарий: выбрать область мира, открыть Isolate, перейти в Paint, данные и Search.
Исходный разрыв: копия называлась Structure · New draft, как пустая структура;
исходная цель не была названа постоянно, а контекст исчезал при открытии форм.
В рабочей правке добавлены StructureProvenance с исходным документом, целью
и позицией, общая строка контекста для левой панели и контекст полной карты.
Возврат перенесён в эту строку; когда панели скрыты, он остаётся поверх сцены.

Код: [WorkspaceDocumentContext.title](../../Modules/Shell/Sources/App/WorkspaceDocumentContext.swift#L30),
[WorkspaceOverlays.leftPanel](../../Modules/Shell/Sources/App/WorkspaceOverlays.swift#L73).

Условие: в Select, Paint, Erase, данных, Search и полной карте различимы текущий
документ, независимость копии и цель Save. Возврат сохраняет исходную камеру,
выделение и черновик копии; происхождение не создаёт живой связи с миром.

### S02 Открытие структуры и размещение её копии

Сценарий: при открытом мире выбрать Structure → Open structure и файл.
Исходный разрыв: openFile вызывал openForPlacement, который после открытия
возвращал в исходный документ с размещаемой копией. В рабочей правке openFile
вызывает отдельный openForEditing без автоматического placeInDocument;
подсказка Open structure явно объясняет редактирование отдельного документа.

Код: [StructureHome](../../Modules/Features/Workshop/Composition/StructureHome.swift#L17),
[StructureWorkshop.openForEditing](../../Modules/Features/Workshop/Composition/StructureWorkshop.swift#L66).

Условие: открыть файл для редактирования и разместить его содержимое можно
отдельными явно названными действиями. До принятия размещения — ноль изменений
назначения; после одного принятия — одна запись его истории.

### S03 Esc и возврат из вложенных экранов

Сценарий: Isolate → Properties или Individual, снять фокус поля, нажать Esc.
Исходный разрыв: Back to scene · Esc обещал закрытие формы, а escapeWorkspace
сначала возвращал исходный документ. То же расхождение было у M и Esc в карте.
В рабочей правке возврат в исходник перенесён в ветку сцены после обработки
preview, инструмента и вложенных экранов. Порядок выхода меняется и требует
сверки с формулировкой 0176 и продуктовым контрактом перед завершением блока.

Код: [escapeWorkspace](../../Modules/Shell/Sources/App/WorkspaceNavigation.swift#L148),
[IndividualWorkspace](../../Modules/Features/DataEditing/Composition/IndividualWorkspace.swift#L18),
[MapWorkspace.modes](../../Modules/Features/Maps/Composition/MapPanel.swift#L121).

Условие: явно разделить закрытие формы, отмену жеста и возврат в исходный документ;
код, подсказки и согласованный контракт Esc описывают один порядок. Проверить
поле, жест, готовый preview, Paint, Search и карту; независимость копии сохраняется.

### S04 Действия объекта и возврат в документ

Сценарий: выбрать сундук в исходном документе и в независимой копии.
Исходный разрыв: в мастерской четвёртое действие заменялось на Return, у сундука
Properties уходило в More actions. В рабочей правке эта подмена убрана,
возврат вынесен в контекст документа. Вложенный Isolate явно недоступен;
вызов isolateSelection внутри мастерской кадрирует текущую цель.

Код: [SelectionActions](../../Modules/Shell/Sources/App/WorkspaceInspector.swift).

Условие: четыре действия одного типа объекта сохраняют смысл и положение
в мире, открытой структуре и копии. Возврат относится к документу.

## Принятие данных и сохранение

### S05 У похожих Apply и Save разный смысл

Сценарий: изменить инвентарь сундука при уже принятых правках в другой части мира.
В форме Save changes принимает поля и записывает документ целиком; рядом есть
галочка принятия в память и Preview, снизу остаются общие Apply и Save world.
У шаблона похожая форма заканчивается Update preview, у профиля — Save player.

Код: [DataWorkspace.actions](../../Modules/Features/DataEditing/Composition/DataWorkspace.swift#L264),
[acceptDataEditorChanges](../../Modules/Features/DataEditing/Composition/DataWorkspace.swift#L69),
[ActionBar](../../Modules/Features/Editing/Composition/ActionBar.swift#L24).

Условие: видимые подписи различают непринятые поля, принятые правки и записанный
документ. Принятие полей даёт одну команду Undo и ноль записей на диск; сохранение
называет свой охват и не принимает ввод другого объекта или профиля.

### S06 Визуальные роли и пространство сцены плохо различаются

Сценарий: Select → Paint → Blocks → Place/Replace → выбор материала.
Режимы, категории и изменяющие команды используют похожий PixelButtonStyle;
основные вкладки набраны Appearance.note, действия выбора — Appearance.body.
При ширине 1040 pt две панели по 320 pt оставляют сцене 400 pt; sidePanelsShown
управляет сразу обеими панелями.

Код: [Appearance](../../Modules/UI/PixelUI/Sources/Appearance.swift#L3),
[PointerTools.buttons](../../Modules/Features/Editing/Composition/PointerTools.swift#L98),
[WorkspaceOverlays](../../Modules/Shell/Sources/App/WorkspaceOverlays.swift#L22).

Условие: отличимы навигация, инструмент, параметр и команда изменения; выбранное,
отключённое и hover состояния читаемы. Проверить 1040×480 и 1440×900, готовый
preview и ошибку без сдвига Apply/Cancel. Вариант отдельного сворачивания карт
сверяется со сценарием; Surface/XY/ZY остаются доступны.

### S07 В коде сохраняются два смысла изоляции

Пользовательская команда идёт через StructureWorkshop и отдельный DocumentSession.
Одновременно EditingSession хранит isolation, baseline, mask, отдельную геометрию
и задания; Shell и Rendering продолжают проверять эту маску. Новые тесты Isolate
ожидают пустую маску, старые IsolationBoundaryTests устанавливают её напрямую.

Код: [EditingSession.isolation](../../Modules/Features/Editing/Sources/EditingSession.swift#L90),
[IsolationGeometry](../../Modules/Features/Editing/Sources/IsolationGeometry.swift#L9),
[IsolatedStructureTests](../../Modules/Shell/Tests/IsolatedStructureTests.swift#L27),
[IsolationBoundaryTests](../../Modules/Shell/Tests/IsolationBoundaryTests.swift#L40).

Условие: установить достижимые производственные входы старого пути и его полезные
обязанности; привести состояние и тесты к действующему сценарию. Тест внутренней
маски не служит приёмкой пользовательского Isolate. Удаление спорной функции
одним этим аудитом не разрешается.

## Дополнительные разрывы сценариев

### S08 Preview данных готовится при остановленном показе сцены

Сценарий: Properties выбранной стойки, изменить видимый размер или позу,
нажать Preview changes и оставить форму открытой.
DataWorkspace.preview готовит предложение, не меняя destination. Основной
MetalViewport отправляет кадры только при showsScene; для данных и инструментов
это false, хотя сцена остаётся видна за левой панелью.

Код: [DataWorkspace.preview](../../Modules/Features/DataEditing/Composition/DataWorkspace.swift#L357),
[WorkspaceDestination](../../Modules/Shell/Sources/App/WorkspaceNavigation.swift#L81),
[MetalViewport.metalDisplayLink](../../Modules/Shell/Sources/App/MetalViewport.swift#L204).

Условие: готовый видимый preview даёт хотя бы один новый кадр нужной ревизии
при открытой форме, без применения и записи. Разрешение кадра отделено от
разрешения ввода; непрерывный рендер без изменений не требуется.

### S09 Изменённые шаблоны не перечисляются при выходе

Сценарий: в чистом документе открыть шаблон Individual, изменить количество
или NBT, не размещать его, вызвать выход. IndividualDraft.isModified учитывает
такой ввод, но ApplicationExit.hasUnsavedChanges проверяет только документы
и профили. ExitSheet при чистых документах предлагает Quit без списка шаблонов.

Код: [IndividualDraft.isModified](../../Modules/Features/DataEditing/Composition/IndividualSession.swift#L18),
[ApplicationExit.hasUnsavedChanges](../../Modules/Shell/Sources/App/ApplicationExit.swift#L29),
[ExitSheet](../../Modules/Shell/Sources/App/ExitSheet.swift#L11).

Условие: изменённые шаблоны видны при выходе, включая два поочерёдно изменённых
шаблона. Cancel сохраняет поля, количество и выбор; выход с потерей ввода
обозначает её явно. Save world не выдаётся за сохранение шаблона; автоматическое
дисковое хранение в этот блок не входит.

### S10 Видимый Save player и ⌘S выбирают разных владельцев

Сценарий: выбрать сохранённого игрока в сцене, оставить Select и закрытые формы.
ActionBar показывает Save player с вызовом entityTransform.savePlayer. Команда
Save из меню и ⌘S выбирает профиль только при activeDataContext.target == player;
в сцене без формы она направляется в EditingSession документа.

Код: [ActionBar.controls](../../Modules/Features/Editing/Composition/ActionBar.swift#L27),
[EditorCommand.title и perform](../../Modules/Shell/Sources/App/EditorCommand.swift#L51),
[ApplicationMenu.file](../../Modules/Shell/Sources/App/ApplicationMenu.swift#L100).

Условие: видимая основная запись, меню и сочетание клавиш называют одного
владельца либо явно показывают разные команды. Сравнить файлы мира и профиля
для игрока в сцене, Properties и Individual, с preview и после его принятия.

### S11 Отмена выхода меняет Cursor на Fly

Сценарий: в Cursor открыть диалог выхода и нажать Cancel. continueEditing
всегда вызывает startLooking у активного документа и возвращает фокус сцене.
startLooking устанавливает prefersLook = true независимо от прежнего режима.

Код: [ApplicationExit.continueEditing](../../Modules/Shell/Sources/App/ApplicationExit.swift#L49),
[DocumentSession.startLooking](../../Modules/Shell/Sources/App/DocumentSession.swift#L498).

Условие: Cancel восстанавливает прежние документ, панель и Cursor/Fly без
накопленного движения. Проверить Cursor, Fly и форму данных внутри копии;
отмена выхода не принимает preview и не очищает ввод.

### S12 У инвентаря существует второй встроенный редактор

Сценарий: у одного сундука открыть Inventory через частое действие, затем
через Info → Open inventory. Первый путь использует DataWorkspace, второй
раскрывает InventoryGridPanel и Raw block data внутри SelectionInformationPanel
с отдельной кнопкой Preview changes и флагом showsInventory.

Код: [SelectionInformationPanel](../../Modules/Features/Editing/Composition/SelectionInformationPanel.swift#L22),
[SelectionActions](../../Modules/Shell/Sources/App/WorkspaceInspector.swift),
[DataWorkspace.inventoryContent](../../Modules/Features/DataEditing/Composition/DataWorkspace.swift#L230).

Условие: входы имеют один понятный маршрут принятия, проверки и обратной связи
для того же владельца данных. Проверить незавершённый слот, переход между входами,
Preview/Cancel/Apply и Undo без повторного принятия или потери typed NBT.

### S13 Place недоступен непосредственно из полей шаблона

Сценарий: Individual → шаблон предмета → Edit → Inventory или NBT.
При editorShown IndividualWorkspace показывает IndividualTemplatePanel, где
нижнее действие — Update preview. Кнопки Place находятся в individualDetail,
который в этом состоянии не показан: для размещения нужно отдельно закрыть поля.

Код: [IndividualWorkspace.body](../../Modules/Features/DataEditing/Composition/IndividualWorkspace.swift#L33),
[IndividualTemplateActions](../../Modules/Features/DataEditing/Composition/IndividualTemplateActions.swift),
[IndividualTemplatePanel](../../Modules/Features/DataEditing/Composition/IndividualTemplatePanel.swift#L69).

Условие: из редактирования Properties, Inventory, Fields и NBT доступно явное
завершение Place с названным назначением. Текущий ввод проходит те же проверки;
неверное количество оставляет человека в форме и не создаёт ghost.

### S14 После возврата скрывается состояние других владельцев

Сценарий: изменить независимую копию, вернуться в чистый мир; отдельно изменить
профиль игрока и закрыть форму. LoadingStatusBar показывает dirty только текущего
EditingSession. WorkshopDraftMenu показывает заголовок копии и её активность цветом,
без признака несохранённых изменений. Обзор числа черновиков
есть в некомпактном ActionBar, но основной WorkspaceDock использует compact.

Код: [LoadingStatusBar](../../Modules/Shell/Sources/App/LoadingStatusBar.swift#L35),
[WorkshopDraftMenu](../../Modules/Features/Workshop/Composition/StructureWorkshop.swift#L253),
[ActionBar.controls](../../Modules/Features/Editing/Composition/ActionBar.swift#L43),
[WorkspaceDock](../../Modules/Shell/Sources/App/WorkspaceOverlays.swift#L100).

Условие: чистота активного документа различима от оставшегося ввода и правок
копии или профиля. В 1040×480 доступен переход к каждому ожидающему владельцу;
его открытие не применяет данные и не меняет источник чужого черновика.

## Проверка конечных блоков

Очередь и порядок — в UX23 пункта 2 [plan.md](../plan.md). Каждый блок заканчивается
одной последовательностью действий с проверкой документа, цели, режима, черновика,
числа команд истории и файлов записи; отдельные переключатели не заменяют цепочку.

- Мир → выбор → Isolate → Properties → Preview → отмена или Apply → Paint → возврат
  → возобновление копии. Изменение копии не меняет ревизию и байты исходника.
- New structure и Open structure → редактирование → Save structure → отдельный
  Place → отказ или принятие → Undo. Проверить пустую структуру и существующий файл.
- Один сундук через оба входа Inventory → непринятый слот → Preview/Cancel → Apply
  → Save; другая принятая правка и другой непринятый объект остаются различимыми.
- Сохранённый игрок в сцене, форме и Individual → видимая запись и ⌘S → проверка
  файлов профиля и мира. Мир и отдельная структура не заменяют профиль игрока.
- Два изменённых шаблона → выход → Cancel; затем явный выход с объяснённой потерей
  ввода. Отдельно Cursor/Fly и форма данных внутри копии.
- Для компоновки — 1040×480 и 1440×900, обычное состояние, подготовка, готовый preview,
  отказ и длинное имя. Проверить роли текста, положение действий и читаемость контекста.

Кодовые проверки выбирать из IsolatedStructureTests, WorkspaceEditorModeTests,
PlacementIsolationTests, IndividualWorkflowTests, ApplicationExitTests,
PlayerCloseTests, PendingInventorySaveTests и InterfaceTests по затронутой цепочке.
Проверка показанного preview должна сверять кадр или его доставку, а не только
размер NSHostingView. Offscreen-проверка не закрывает живые мышь, фокус и Esc;
окна открываются только с разрешения. Запись проверяется на временных мирах.
