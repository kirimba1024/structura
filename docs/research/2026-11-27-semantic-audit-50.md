# Смысловой аудит: 50 новых подтверждённых находок

Поручение пользователя 27.11.2026: находить последовательно, каждый случай
разбирать индивидуально и проверять, пока не будет собрано 50 находок.
Процедура — [смысловой аудит](../product/core.md#смысловой-аудит).

Подтверждено: **50 / 50**. Поиск этого блока завершён; реализация ведётся в [SEM34](../decisions/0776-owned-operations-and-explicit-scopes.md).
«Подтверждено» означает проверенный достижимый маршрут и причинную связь в текущем
коде. Живая проверка интерфейса отдельно не подразумевается. Различие намерений,
целей и гарантий проверяется до рекомендации объединения.

Не входят в счёт: исправленные SEM30–33 и NO-DRAFTS27; прежние сообщения об
избыточном Duplicate/пипетке и других уже убранных командах; четыре находки из
предыдущего ответа (дубли и роли предметов поиска, варианты файла в Isolate,
текстуры из Wiki, управление эффектами); ранее названные ограничения Copy item
для экипировки, Position копии и Review сохранённых структур.
Одна причина с несколькими проявлениями считается одним пунктом.

## 01 — Search и Wiki неявно возвращают из Isolate в другой документ

**Разрыв:** намерение найти или прочитать сведения смешано с возвратом к исходнику.

**Сценарий:** в исходном мире и независимой структуре находятся разные маяки.
Из структуры человек нажимает Search. Начинается поиск в исходном документе;
открытие Wiki из структуры также закрывает её текущий контекст показа.

**Путь:** `ToolWorkspace.openSearch` прежде запуска вызывает
`leaveIsolatedWorkspaceForMainMode`; все входы `WikiWorkspace.openWiki` и
`openWikiURL` делают тот же переход. `SceneIsolation.leaveIsolatedWorkspaceForMainMode`
передаёт управление `StructureWorkshop.returnToDocument`, после чего команда
повторяется у исходного документа. `WorkspaceContextTests` явно ожидает снятия
`activeEditor` при `child.openSearch()`: это действующее поведение, а не предположение
по названию метода. Оба симптома посчитаны одним пунктом общего перехода.

**Контрпроверка:** возврат в исходник существует отдельной командой и имеет собственное
имя. Поиск умеет читать структуры; Wiki использует явные материалы и resource ID.
Технической необходимости выходить из структуры для этих задач нет. Предыдущие
решения о режимах и тест фиксировали этот переход; исправление потребует явного
пересмотра поведения вместе с тестом, его нельзя объявлять случайной регрессией.

**Граница:** Search работает с содержимым активного документа; Wiki читает ресурс
без смены документа. Return to source остаётся самостоятельным намерением. Нового
слоя черновиков, сохранённых форм или копий документа для этого не требуется.

**Приёмка:** Search из Isolate находит его маяк; Wiki/Back сохраняет ту же структуру,
её камеру и выбранный объект. Явный Return по-прежнему возвращает к исходнику.

Источники: [openSearch](../../Modules/Features/Editing/Composition/ToolWorkspace.swift#L55),
[Wiki](../../Modules/Shell/Sources/App/WikiWorkspace.swift#L238),
[переход](../../Modules/Shell/Sources/App/SceneIsolation.swift#L70),
[существующий тест](../../Modules/Shell/Tests/WorkspaceContextTests.swift#L104).

## 02 — Предмет пассажира в поиске приписывается транспорту

**Разрыв:** физический владелец предмета и корень дерева его хранения используются
как одна пользовательская цель.

**Сценарий:** зомби сидит в лодке и держит diamond. Inventory items находит предмет,
но подписывает его владельцем Boat. Properties выбирает лодку и открывает поле
`Entities[0].Passengers[0].HandItems[0].count`. После перехода в Inventory инвентарь
зомби недоступен: редактор одного экземпляра намеренно не включает пассажиров.
Select result и отметка строки также адресуют лодку, а не носителя предмета.

**Путь:** `InventorySearch.search` обходит `EntityTree.roots`, берёт первый результат
`WorldEntity.read` и передаёт этот корень как `entity` во все найденные вложенные
стеки. `InventorySearchTests.testPassengerInventoryIsFoundOnceAndPointsToItsRootOwner`
явно подтверждает Boat и путь пассажира. `selectSearchResult` выбирает `match.entity`.
`DataWorkspace` создаёт `InventoryWorkspace(selectedObject: true)`;
тот передаёт `includingPassengers: false` в `InventoryTargets.read`.

**Контрпроверка:** это не запрет редактировать пассажира. `WorldEntity.read` возвращает
его отдельно с `containerColumn` и `vehicle`; `EntityCapture.roots(selected:)`
читает именно выбранную сущность по UUID. Обычный выбор зомби в сцене способен
открыть его собственное оборудование. Хранение у транспорта нужно сохранить,
но оно не обязывает выбирать транспорт в пользовательском результате поиска.

**Граница:** найденный стек знает сущность-носителя, относительный путь предмета
и отдельно владельца физического хранения. Выбор/Properties открывают носителя;
точная запись сохраняет исходное дерево и пассажирскую связь. Не объединять разные
стеки одного носителя в одну строку и не терять неизвестные вложенные хранилища.

**Приёмка:** diamond у пассажира лодки → Search → Properties → Inventory показывает
Hand item зомби. Изменение количества затрагивает только этот стек; лодка и другие
пассажиры сохраняются. Select result выделяет носителя предмета.

Источники: [результат поиска](../../Modules/Features/Inspection/Sources/InventorySearch.swift#L95),
[проверка корня](../../Modules/Shell/Tests/InventorySearchTests.swift#L50),
[выбор результата](../../Modules/Features/Inspection/Composition/ObjectSearchPanel.swift#L390),
[инвентарь экземпляра](../../Modules/UI/DataUI/Sources/InventoryWorkspace.swift#L61),
[точное чтение сущности](../../Modules/Engine/Voxel/Sources/EntityCapture.swift#L29).

## 03 — Открытие меню снимает закрепление подготовленной копии

**Разрыв:** приостановка ввода смешана с изменением жизненного цикла операции.
В Preview человек закрепляет одну копию, открывает любое верхнее меню и закрывает
его без выбора команды. Последующий Apply теперь оставляет повторяемый предпросмотр
и включает следование курсору, хотя до меню эта копия была одноразовой закреплённой.

**Путь:** делегат каждого меню вызывает `releaseInput()` без сохранения Preview.
`freezePointerInput` передаёт `false` в `freezeStamping`, который сбрасывает
`pinnedCopy`. Сам готовый `.placement` при этом остаётся. `commit` использует именно
этот флаг, чтобы решить, удерживать ли proposal после Apply; `perform` удерживает
его и устанавливает `followsCursor = true`. Сценарий достижим для обычной Copy,
Paint, одной копии и `plan.source == nil`.

**Контрпроверка:** завершение одиночного штампа явно устанавливает `pinnedCopy = true`
и сообщает «Copy pinned … Apply to place». В других переходах уже существует
`releaseInput(preservingPreview: true)`; сохранение закрепления не требует черновика.
Это один дефект границы паузы, а не отдельные находки для каждого меню.

**Граница и приёмка:** открыть и закрыть меню без команды — сохранить координаты,
закрепление и способ завершения той же операции. Apply закреплённой копии завершает
её одинаково до и после открытия меню; незаконченный жест можно отдельно остановить.

Источники: [меню](../../Modules/Shell/Sources/App/ApplicationMenu.swift#L48),
[пауза ввода](../../Modules/Shell/Sources/App/DocumentSession.swift#L659),
[сброс флага](../../Modules/Features/Editing/Sources/PlacementSession.swift#L435),
[закрепление](../../Modules/Features/Editing/Sources/EditingStampStroke.swift#L72),
[Apply](../../Modules/Features/Editing/Sources/EditingSession.swift#L753),
[повтор после Apply](../../Modules/Features/Editing/Sources/EditingSession.swift#L1368).

## 04 — Save clipboard доступна без документа, но молча ничего не делает

**Разрыв:** сохранение общей готовой копии ошибочно требует активного редактора мира.
Запустить приложение без мира → открыть структуру в Isolate → Copy → вернуться
к пустому исходному окну → File → Structures → Save clipboard. Кнопка активна,
но форма не появляется и объяснения нет.

**Путь:** общий `AppSession.clipboard` сохраняется независимо от `EditingSession`.
`browseCollection` разрешён при пустом документе. У кнопки disabled проверяет наличие
общего или локального clipboard, тогда как действие дополнительно требует
`(activeEditor ?? session).editing`. После возврата в пустое исходное окно его нет.
Даже запись `saveClipboardToLibrary` привязана к этому редактору.

**Контрпроверка:** `createEmptyIsolation` явно допускает `source.editing == nil`;
`returnToDocument` возвращает этот исходный контекст. Это достижимая пользовательская
последовательность, а не искусственная инъекция clipboard. Данные для сохранения
уже полны; открытый мир их не дополняет.

**Граница и приёмка:** сохранение именованной общей копии принадлежит Structures
и работает без открытого мира. В указанной последовательности имя/теги/Anchor
появляются, Save создаёт одну библиотечную запись. Нужен один явный владелец записи,
а не временный пустой редактор ради доступа к файловой операции.

Источники: [кнопка и guard](../../Modules/Features/Workshop/Composition/StructureCollectionPanel.swift#L120),
[открытие библиотеки](../../Modules/Features/Workshop/Composition/StructureWorkshop.swift#L61),
[пустой старт](../../Modules/Features/Workshop/Composition/StructureWorkshop.swift#L216),
[возврат](../../Modules/Features/Workshop/Composition/StructureWorkshop.swift#L423),
[общая копия](../../Modules/Shell/Sources/App/AppSession.swift#L22).

## 05 — Новый Copy меняет состав прежней кисти Paint до Paste

**Разрыв:** параметры новой копии B записываются в состояние размещения другой
готовой копии A. Подготовить кисть дома A с существом, выключить Entities через
Paste options → Use options; перейти в Select и скопировать сундук B. Вернуться
в Paint без Paste: дом A остаётся кистью, но его Entities уже включены.

**Путь:** обычный `copySelection` вызывает `editing.copy()` без смены содержимого
кисти. `receiveCopy(.copy)` заменяет clipboard и сбрасывает Paste options, но также
пишет `placement.setContents(... creatures: true)`. `placement.stamp` с A остаётся;
`paintClipboard` читает именно его. Переключение Select/Paint вызывает freeze,
а не stopStamping. Следующий `beginStructureStroke` берёт прежний stamp A
с новыми общими флагами. В итоге независимый Copy способен добавить мобов
в очередной отпечаток A.

**Контрпроверка:** сброс состава новой B оправдан действующим контрактом и покрыт
тестом CopyContentOwnership. Ошибка — его применение к ещё не заменённой A.
Нужен отдельный владелец параметров каждой готовой копии, а не сохранение старых
ограничений для новой B и не восстановление прежних форм.

**Приёмка:** Copy B сохраняет кисть A вместе с её составом до явного Paste B.
Paste B получает полный состав новой копии. Обычный блоковый материал Paint,
общий clipboard, история и существующая независимость Move сохраняются.

Источники: [вход Copy](../../Modules/Shell/Sources/App/WorkspaceEditing.swift#L12),
[получение новой копии](../../Modules/Features/Editing/Sources/EditingSession.swift#L1029),
[владелец кисти](../../Modules/Features/Editing/Sources/EditingSession.swift#L58),
[переключение инструмента](../../Modules/Features/Editing/Sources/EditingBrush.swift#L34),
[состав следующего мазка](../../Modules/Features/Editing/Sources/PlacementSession.swift#L327).

## 06 — Игрок Read only становится изменяемым через сцену

**Разрыв:** одна возможность Move player имеет разные гарантии в форме профиля
и у того же игрока в сцене. Загрузить профиль неподдержанной DataVersion, показать
его через Go to player, выбрать модель и изменить XYZ/поворот. Apply принимает
изменение в данные профиля и историю, сообщает «Save player writes the profile»,
хотя Save этого профиля запрещён как Read only.

**Путь:** `PlayerSupportPanel` и форма данных учитывают `canSave`;
`EntityTransformPanel` проверяет только занятость и актуальность выбора.
`EntityTransformSession.activate/update/applyPlayer` не проверяет возможность
редактирования. `applyPlayer` вызывает `PlayerSession.replaceData`, где также нет
ограничения версии, и затем `recordPlayerChange`. Файловый Save отдельно отклоняет
такой профиль. Правило имеется, но применяется лишь в части входов.

**Контрпроверка:** свободный осмотр модели полезен; речь об изменении accepted
данных и создании несохраняемой правки, а не о запрете камеры или показа.
`PlayerSession.applySupport` уже явно отказывает тому же Move для `!canSave`.

**Граница и приёмка:** возможность изменять профиль определяется у его владельца
и одинакова для Properties, координат, drag и Apply. Read-only игрок доступен
для осмотра; изменение через сцену не создаёт dirty/Undo и имеет ясную причину
недоступности. Поддержанный профиль сохраняет обычный Move → Undo → Save.

Источники: [Move в форме](../../Modules/Features/DataEditing/Composition/PlayerSupportPanel.swift#L45),
[координаты сцены](../../Modules/Features/Editing/Composition/EntityTransformPanel.swift#L17),
[принятие Move](../../Modules/Features/Editing/Composition/EntityTransformSession.swift#L343),
[replaceData / applySupport](../../Modules/Features/DataEditing/Sources/PlayerSession.swift#L230),
[ограничение записи](../../Modules/Features/DataEditing/Sources/PlayerSaveRestriction.swift#L4).

## 07 — Move игрока в сцене обходит правила переноса профиля

**Разрыв:** изменение XYZ игрока через универсальную трансформацию сущности
реализует другой Move, чем форма профиля. Для спящего игрока сцена принимает
новую Pos, сохраняя активные SleepingX/Y/Z и SleepTimer прежней кровати. Для
игрока в транспорте сохраняется RootVehicle/Riding. Motion/FallDistance также
остаются прежними. Последующий Save способен записать это сочетание.

**Путь:** `EntityTransformSession.applyPlayer` берёт полный профиль и заменяет
только Pos/Rotation; затем вызывает `replaceData` и историю. Канонический
`PlayerSupport.move` отдельно обнуляет движение/падение, снимает сон и отказывает
при привязке к транспорту или неизвестной схеме. Файловый Save не вызывает Move
заново. Это одна обойдённая операция с несколькими последствиями.

**Контрпроверка:** тест SleepingPlayerMoveBugTests подтверждает именно смысл
переноса профиля, включая отказ транспорта и сохранность посторонних полей,
но запускает `applySupport`, не координаты сцены. Ручной Raw NBT может оставаться
точным низкоуровневым редактором; интерфейсная команда Move не должна вести
себя как неконтролируемая подмена двух тегов.

**Граница и приёмка:** один перенос профиля для формы и сцены; поворот без
перемещения рассматривается отдельно и не будит игрока сам по себе. Проверить
XYZ/drag → Apply → Save/reopen для обычного, спящего и привязанного к транспорту
игрока. Действуют одинаковые правила сна, движения, отказа и Undo.

Источники: [сценический Apply](../../Modules/Features/Editing/Composition/EntityTransformSession.swift#L343),
[правила Move](../../Modules/Engine/Document/Sources/PlayerSupport.swift#L33),
[существующая приёмка](../../Modules/Features/DataEditing/Tests/SleepingPlayerMoveBugTests.swift#L14),
[запись профиля](../../Modules/Engine/WorldFiles/Sources/PlayerStorage.swift#L140).

## 08 — Surface сообщает одно выделение, а правка использует пересечение с прежней формой

**Разрыв:** выбранные клетки и геометрическая форма одновременно управляют одной
целью, но команда сообщает только результат одной из них. Выделить коробку
высотой 3, заполненную камнем; выбрать Affected blocks → Floor, затем Surface →
On surface. Получить сообщение «Selected N surface blocks», но Copy/Erase не
затрагивают эти верхние блоки: Floor исключает их все.

**Путь:** `selectSurface` читает полную коробку через `prepareClipboard` и устанавливает
`selectedCells` без изменения `selectionModel.shape`. Запись клеток и
`selectionChanged` форму не сбрасывают. `SelectionRequest` и `BlockClipboard.filtered`
впоследствии требуют одновременно `shape.contains` и `cells.contains`.
Connected/Exposed используют такой же неподсчитанный второй фильтр; это одна
проблема представления конечного выделения.

**Контрпроверка:** пересечение масок само по себе может быть полезным. Ошибка —
заявленный ненулевой результат и недостижимая для следующего действия цель.
Нет основания молча убрать геометрические формы или объединить разные алгоритмы
Surface/Connected/Exposed. Существующий тест проверяет Surface на стандартной Box.

**Граница и приёмка:** команда публикует одно фактическое итоговое выделение;
при уточнении прежней маски считает его пересечение, при замене явно принимает
новую маску. Счётчик, подсветка, Copy и Erase совпадают на сценарии Floor → Surface;
пустое пересечение объясняется, а не выдаётся за выбранные N клеток.

Источники: [Surface](../../Modules/Features/Editing/Sources/EditingBrush.swift#L310),
[чтение коробки](../../Modules/Features/Editing/Sources/EditingSession.swift#L1500),
[оба фильтра](../../Modules/Engine/Voxel/Sources/SelectionTools.swift#L11),
[источник SelectionRequest](../../Modules/Features/Editing/Sources/EditingSelectionModel.swift#L79).

## 09 — Выбор формата экспорта отрезает часть имени после точки

**Разрыв:** собственное имя результата и расширение файла считаются одним
неделимым вводом. Paste file `Tower.v2.nbt` создаёт виртуальную структуру
`Tower.v2`; Export structure предлагает `Tower.nbt`/`Tower.schem`, теряя `.v2`.
Та же операция над именем выполняется при выборе другого формата.

**Путь:** имя виртуальной структуры поступает в `WorkspaceFiles.choose` без
расширения формата. `FormatSavePanel` устанавливает его в nameFieldStringValue
и сразу вызывает `apply`, который безусловно использует `deletingPathExtension`.
Он не различает известный суффикс `.nbt` и содержательную часть `.v2`.
`selectionFileName` точки не запрещает.

**Контрпроверка:** замена прежнего выбранного расширения при смене формата нужна.
Но исходное `name` уже является именем, а не готовым именем файла с расширением;
обрезать его произвольный последний сегмент для этого не требуется. Нового
формата ввода или дополнительной формы не нужно.

**Приёмка:** `Tower.v2` → NBT → GLB сохраняет основу `Tower.v2`; меняется только
принадлежащий селектору формата суффикс. Составные имена и обычное `Tower`
одинаково проходят экспорт структуры и модели.

Источники: [имя экспортируемого файла](../../Modules/Features/Editing/Sources/SelectionInformation.swift#L101),
[передача имени](../../Modules/Shell/Sources/App/WorkspaceFiles.swift#L21),
[обрезка](../../Modules/UI/DataUI/Sources/FormatSavePanel.swift#L68).

## 10 — Закрытая форма Move player удерживает неприменённое назначение

**Разрыв:** после NO-DRAFTS27 осталась отдельная закрываемая форма с собственным
непринятым состоянием. В Properties игрока открыть Move player, ввести X=100,
закрыть popover без Apply move и открыть снова. X=100 возвращается, хотя профиль
не перемещён и операция не была принята.

**Путь:** `coordinates`, `dimension`, `entered` и `inputOwner` принадлежат постоянному
`PlayerSupportPanel`, а не показанной форме. Кнопка меняет только `expanded`;
закрытие `hintPopover` также меняет лишь этот флаг. Сброс есть при смене scope/ID
в refresh, но нет при закрытии. Панель остаётся в Properties с тем же `.id(id)`.
Поэтому поле продолжает жить вне текущего взаимодействия.

**Контрпроверка:** сохранённая Pos профиля и действующий Preview должны оставаться.
Этот сценарий не создал Preview и не нажимал Apply; удерживается именно отдельная
форма назначения. Это остаточное нарушение нового правила, а не требование
отменять уже принятый Move или стирать сохранённые координаты.

**Приёмка:** закрыть Move player без применения → следующее открытие показывает
актуальную Pos/Dimension профиля. Принятый Move доступен через Undo; общий
Preview/Apply/Cancel и данные профиля не превращаются в отдельный черновик.

Источники: [владение вводом и popover](../../Modules/Features/DataEditing/Composition/PlayerSupportPanel.swift#L14),
[условия сброса](../../Modules/Features/DataEditing/Composition/PlayerSupportPanel.swift#L108),
[постоянная панель](../../Modules/Features/DataEditing/Composition/DataWorkspace.swift#L380),
[действующий запрет](../product/core.md#работа-без-черновиков).

## 11 — Batch Replace понимает STATE в From иначе, чем в Block

**Разрыв:** два значения STATE одной команды имеют несовместимый смысл.
`replace --from oak_log --block stone` над областью с обычными oak_log[axis=y]
не заменяет ни одного бревна. `--block oak_log` при этом получает корректное
состояние по умолчанию. Для From получен синтаксически допустимый, но несуществующий
в нормальном Java-мире oak_log вообще без свойства axis.

**Путь:** `BatchRequest` разрешает `--block` через `BlockCatalog.resolve`, но
`--from` — только через `BlockState(identifier:)`. Второй метод оставляет
properties пустым. `NativeBatch` передаёт matching в RegionEdit, а BlockFill
сравнивает полное равенство BlockState. Дополнения defaults, проверки полноты
или превращения ID в критерий имени на этом пути нет.

**Контрпроверка:** exact-state и matching-by-name — разные полезные запросы;
смешивать их нельзя. Но оба допустимых толкования голого oak_log отличаются
от текущего невозможного состояния. Тест BatchOptionTests проверяет только
блок dirt без обязательных свойств и эту разницу не обнаруживает.

**Приёмка:** один документированный смысл источника Replace, согласованный с
общей операцией. Голый ID не превращается молча в невозможное состояние;
полное явно указанное состояние совпадает точно, неверные свойства объясняются.
Проверить oak_log с axis=x/y/z, одинаковые STATE в From/Block и отсутствие совпадений.

Источники: [разный разбор](../../Modules/Features/Batch/Sources/BatchRequest.swift#L107),
[передача matching](../../Modules/Features/Batch/Sources/NativeBatch.swift#L125),
[точное сравнение](../../Modules/Engine/Voxel/Sources/BlockFill.swift#L149),
[парсер без defaults](../../Modules/Engine/WorldModel/Sources/BlockIdentifier.swift#L9).

## 12 — New structure разрешена в Structures, но запрещена собственным обработчиком

**Разрыв:** создание нового самостоятельного документа смешано с разрешением
редактировать документ, скрытый библиотекой. Открыть мир → Structures →
File → New structure / ⌘N. Команда активна, но ничего не создаёт и не объясняет отказ.

**Путь:** File добавляет New structure с `allowInCollection: true` без дополнительного
disabledReason. `createEmpty` передаёт текущий документ в `createEmptyIsolation`.
Если редактор существует, тот требует `isolateWorkspaceUnavailable == nil`;
условие использует `canChangeEditorMode`, а оно отвергает любую открытую Structures
через `documentCommandRestriction`. Явное разрешение меню проигрывает скрытому guard.

**Контрпроверка:** тот же путь работает из библиотеки при пустом старте, потому что
дополнительная проверка выполняется лишь при `source.editing != nil`. Несохранённая
работа прежней комнаты отдельно разрешается в replace; убирать её защиту не нужно.
Создать новый документ и править скрытый мир — разные намерения.

**Приёмка:** активная New structure из Structures открывает новую комнату с обычным
решением о работе прежней; при реальной недоступности команда заранее объясняет
причину. Результат не зависит от наличия открытого исходного мира.

Источники: [доступная команда](../../Modules/Shell/Sources/App/ApplicationMenu.swift#L144),
[createEmpty](../../Modules/Features/Workshop/Composition/StructureWorkshop.swift#L179),
[скрытый guard](../../Modules/Features/Workshop/Composition/StructureWorkshop.swift#L216),
[ограничение режима](../../Modules/Shell/Sources/App/SceneIsolation.swift#L10),
[canChangeEditorMode](../../Modules/Shell/Sources/App/WorkspaceNavigation.swift#L174).

## 13 — Open world из Isolate загружает настоящий мир внутрь роли Isolate

**Разрыв:** адресат открытия определяется текущей комнатой, а гарантии комнаты
остаются прежними. Находясь в Isolate, выбрать File → Open world → мир B.
Вместо открытия основного мирового контекста заменяется документ комнаты:
его source становится настоящим миром B, а неизменная `role` остаётся `.isolate`.

**Путь:** ApplicationMenu берёт `workshop.documentForPresentation` и передаёт
Open world в `session.chooseWorld`. Тот после confirmClose вызывает `open` у
того же объекта, без маршрута через applicationRoot. `DocumentContent.open`
открывает выбранный источник; `DocumentWorkspace` получает прежнюю role и создаёт
обычный EditingSession с world source. Для `.isolate` он не подключает карты,
а `isLocalWorkspace`/World menu продолжают применять ограничения комнаты.
Save при этом определяется фактическим source и становится Save world.

**Контрпроверка:** это не обычный выбор измерения мира и не просмотр копии B.
Копирование в Isolate осуществляется другим явным путём с подготовленной
StructureSource. Здесь читается исходная папка мира и обычный контекст записи;
отдельного world→independent-copy преобразования нет.

**Граница и приёмка:** Open world открывает основной мировой контекст с его
картами, измерениями и Save. Независимая комната сохраняет свой документ и роль;
решение о её замене явно относится к операциям комнаты. Проверить меню из
Isolate и Structures: настоящий мир не оказывается под оболочкой независимой копии.

Источники: [выбор активного session](../../Modules/Shell/Sources/App/ApplicationMenu.swift#L12),
[Open world](../../Modules/Shell/Sources/App/ApplicationMenu.swift#L140),
[открытие в том же объекте](../../Modules/Shell/Sources/App/DocumentSession.swift#L851),
[передача прежней role](../../Modules/Shell/Sources/App/DocumentSession.swift#L360),
[редактор и карты](../../Modules/Shell/Sources/App/DocumentWorkspace.swift#L39).

## 14 — Чтение локальной Wiki требует открыть редактируемый документ

**Разрыв:** самостоятельная справочная задача зависит от мира и его редактора.
После запуска человек хочет посмотреть рецепт маяка в поставленной локальной
Wiki. Help → Wiki выключена, пока не открыта структура/мир и не подготовлены
его материалы; содержимое читаемого документа для рецепта не нужно.

**Путь:** Help проверяет `session.editing?.exportMaterials?.guide != nil`;
`openWiki` требует `canChangeEditorMode` и `EditingSession`, а WikiWorkspace
имеет обязательный editing. Между тем `WikiSession.prepareIndex(materials: nil)`
предоставляет bundled referenceGuide, а `load(materials: nil)` выбирает
`WikiLibrary.referenceVersion` и читает поставленную библиотеку. Независимый
источник справки существует, но доступ к нему принадлежит редактору документа.

**Контрпроверка:** 3D и сведения установленного resource pack действительно
требуют материалов; их можно честно показывать только при наличии источника.
Статьи и рецепты фиксированной referenceVersion их не требуют. Это установленное
ограничение границы интерфейса, а не заявление о случайной регрессии или требование
добавить сетевой справочник.

**Приёмка:** локальная Wiki читается с пустого старта с явной версией справки.
Открытый документ может предоставить свои материалы/модель, сохраняя свою цель,
Preview и историю; для чтения рецепта не создаётся фиктивный документ или renderer.

Источники: [доступность Help](../../Modules/Shell/Sources/App/ApplicationMenu.swift#L42),
[зависимость входа от editing](../../Modules/Shell/Sources/App/WikiWorkspace.swift#L238),
[независимый индекс](../../Modules/Shell/Sources/App/WikiWorkspace.swift#L57),
[справочная версия без материалов](../../Modules/Shell/Sources/App/WikiWorkspace.swift#L163).

## 15 — Обычные Properties/Inventory/NBT игрока не попадают в общую Undo-историю

**Разрыв:** одни изменения профиля имеют документный Undo, другие сохраняются
мимо него. В Properties игрока изменить Health или предмет, завершить Save player,
закрыть форму и нажать Undo. Записи этого изменения нет; при наличии прежней
мировой операции Undo адресует её. Move player и Restore inventory, напротив,
создают именные записи профиля.

**Путь:** player-binding `DataWorkspace.text` пишет прямо в `players.text`;
`PlayerSession` обновляет документ и revision. `acceptInventoryInput` принимает
Fields/Properties/Inventory через `replaceData`, после чего saveDocument пишет
файл. Ни этот путь, ни `savePlayerData` не записывают EditingHistory.
Весь производственный вызов `recordPlayerChange` ограничен applyPlayerSupport
и сценическим Move. Нативный Undo текста обслуживает только текущий NSTextView.

**Контрпроверка:** `PlayerSession.historyState` и тестовые restoreHistory сами
по себе не подключают пользовательский маршрут к истории; рабочих вызовов захвата
этого состояния нет. Незаконченный текст не должен создавать шаг на каждый символ.
Речь о завершённой правке, в том числе уже записанной в файл, для которой канон
сохраняет Undo после Save.

**Граница и приёмка:** завершённая операция изменения профиля имеет один общий
момент принятия и typed before/after в истории независимо от вкладки. Save только
пишет результат. Health/Inventory/тип пустого списка → принять → Save → закрыть →
Undo/Redo возвращают именно эту правку и dirty профиля, не затрагивая мир.

Источники: [binding игрока](../../Modules/Features/DataEditing/Composition/DataWorkspace.swift#L593),
[изменение текста](../../Modules/Features/DataEditing/Sources/PlayerSession.swift#L25),
[принятие локальных контролов](../../Modules/Features/DataEditing/Sources/PlayerInventoryInput.swift#L46),
[Save без записи истории](../../Modules/Features/DataEditing/Composition/PlayerEditing.swift#L202),
[два входа с историей](../../Modules/Features/DataEditing/Composition/PlayerEditing.swift#L65),
[канон истории](../product/editing.md).

## 16 — Save player имеет разные запреты в списке и Properties

**Разрыв:** запись одного профиля зависит от чужого Preview и места входа.
Изменить профиль Q в памяти, подготовить Preview блока в мире, открыть Players.
Save player для Q доступна и пишет только Q. В том же списке нажать Properties:
Save player в общей оболочке теперь запрещена до Apply/Cancel мирового Preview.
Цель записи, данные Q и состояние мира между этими входами не изменились.

**Путь:** WorkspaceCommand.players разрешает открыть список при Preview;
PlayersPanel/requestPlayerSaveData проверяют профиль, но не `editing.preview`.
`openPlayerDataEditor` переводит в `.data(.player)` без отмены мирового proposal.
`EditorCommand.saveDisabledReason` дополнительно запрещает Save player при любом
документном Preview, хотя операция PlayerStorage пишет самостоятельный файл профиля.

**Контрпроверка:** ожидание активной записи/правки, read-only и проверка конкретного
профиля нужны. Принуждать принять мировую операцию, чтобы сохранить уже принятые
данные Q, не требуется. Нельзя исправлять расхождение автоматическим Apply мира
или добавлением такого же лишнего запрета во все входы.

**Приёмка:** один владелец доступности Save конкретного профиля; оба входа одинаково
пишут Q, сохраняя мировой Preview непринятым. Отказы самого Q одинаково видны в
Players, Properties, меню и клавиатурной команде.

Источники: [список](../../Modules/Features/DataEditing/Composition/PlayersPanel.swift#L55),
[прямой Save](../../Modules/Features/DataEditing/Composition/PlayerEditing.swift#L110),
[переход Properties](../../Modules/Features/DataEditing/Composition/DataWorkspace.swift#L145),
[дополнительный запрет](../../Modules/Shell/Sources/App/EditorCommand.swift#L245).

## 17 — Update player preview скрыто принимает поля в данные профиля

**Разрыв:** действие показа меняет принятие и срок жизни правки. В Inventory
игрока набрать Quantity=16, не подтверждая поле, затем нажать Update player preview
и закрыть Properties. Количество уже находится в несохранённых данных профиля.
Без кнопки показа закрытие отменяет такой локальный ввод. Одно визуальное действие
меняет результат ухода из формы.

**Путь:** подсказка кнопки обещает «Show the current player data in the model».
`refreshPlayerDataPreview` сначала вызывает `players.acceptInventoryInput`, который
принимает дерево, Properties и Inventory через `replaceData`; только после этого
строит сущность. Отдельного player proposal или отмены этой приёмки не создаётся.
Закрытие отменяет оставшиеся локальные контролы, но сохраняет изменённый PlayerDocument.

**Контрпроверка:** модели действительно нужен подготовленный typed root. Для
расчёта изображения достаточно временного согласованного значения; это не требует
записи принятого состояния профиля. Save и Validate могли бы явно принимать ввод,
но команда просмотра не сообщает об этом и нарушает сохранённую границу Preview.
Отсутствие истории обычных полей описано отдельно в 15; здесь причиной изменения
данных служит сама команда показа.

**Приёмка:** Update player preview показывает подготовленные поля без скрытого
принятия. Уход без принятия отменяет тот же ввод до и после просмотра; явное
принятие остаётся одной операцией с Undo и последующим Save.

Источники: [обещание кнопки](../../Modules/Features/DataEditing/Composition/DataWorkspace.swift#L534),
[скрытая приёмка](../../Modules/Features/DataEditing/Composition/PlayerEditing.swift#L12),
[изменение PlayerDocument](../../Modules/Features/DataEditing/Sources/PlayerInventoryInput.swift#L46),
[закрытие и отмена контролов](../../Modules/Features/DataEditing/Sources/PlayerInventoryInput.swift#L4).

## 18 — В одной вкладке Fields у сущности используются два необъяснённых корня пути

**Разрыв:** адрес поля осмотра нельзя непосредственно использовать в соседней
команде изменения пути. Выбрать одного зомби → Properties → Fields → Health.
Дерево показывает `Entities[0].Health`. Ввести этот показанный адрес в расположенную
выше Change NBT values in selection: команда отказывает «No selected object has
this NBT path», хотя то же поле присутствует ниже. Для неё нужен просто `Health`.

**Путь:** `inspectEntities` заворачивает данные в compound с массивом Entities.
`NBTTreePanel` показывает пути от этого корня без преобразования. Та же вкладка
добавляет SelectedNBTChangesPanel, но `NBTEditing.replacing` применяет путь
отдельно к корню каждой сущности. Поле Path не объясняет эту другую базу и не
связывается с выбранным полем дерева. Тесты общего парсера подтверждают синтаксис,
а не совпадение пользовательских адресатов.

**Контрпроверка:** корень набора и корень каждого объекта действительно различны;
пакетная замена и точная правка одного поля могут иметь разные задачи. Их нельзя
«починить» слепым удалением префикса Entities — это может быть настоящее имя поля.
Предыдущий аудит 29 обсуждал состав вкладок области, а этот пункт — конкретную
несовместимость адресов в доступном редакторе одного экземпляра.

**Приёмка:** база адреса явно принадлежит операции; выбранное поле можно передать
в изменение без ручного угадывания корня. Health, поле пассажира и буквальный
ключ Entities адресуются однозначно, в том числе при переходе к нескольким целям.

Источники: [оба редактора рядом](../../Modules/Features/DataEditing/Composition/DataWorkspace.swift#L403),
[создание оболочки Entities](../../Modules/Features/Editing/Sources/EditingEntities.swift#L103),
[показ полного пути](../../Modules/UI/DataUI/Sources/NBTTreePanel.swift#L92),
[другая база замены](../../Modules/Engine/Document/Sources/NBTEditing.swift#L60).

## 19 — Профиль имеет разные личности в каталоге, документе и Save

**Разрыв:** UUID внутри NBT и адрес файла профиля используются как один ключ,
но не согласованы. Для файла `A.dat` с UUID B внутри каталог создаёт строку A,
чтение возвращает PlayerData.id=B. При первом чтении возникает также строка B
того же файла. При выборе A и правке Save может говорить «All changes are saved»,
потому что изменённый документ лежит по ключу A, а проверяется B.

**Путь:** `PlayerStorage.index` берёт ID из имени файла; read предпочитает UUID
NBT, проверяя совпадение только у localID. `PlayerCatalog` индексирует documents
по прочитанному ID, не заменяя ссылку с другим ключом. install дописывает такую
ссылку. Ленивый `choose(id)` далее кладёт PlayerDocument в `documents[id]`, хотя
его source.id иной. `saveRestriction`/acceptSave адресуют `player.id`.

**Контрпроверка:** совпадение нельзя выдумывать или исправлять переписыванием UUID.
Несоответствующий профиль может быть неподдержанным/неправильным; тогда нужен
видимый отказ до редактирования. Сейчас он принимается без такого объяснения.
Текущий тест NoSeparateDraftWorkflowTests сам создаёт копию .dat под другим
именем, но проверяет навигацию, а не согласованность владельца записи.

**Приёмка:** один явный адрес документа для каталога, dirty, Save, истории и поиска;
UUID данных хранится отдельно либо несовпадение отклоняется с конкретной причиной.
Один файл не даёт две редактируемые личности; A и B не скрывают dirty друг друга.
Пользовательский UUID и имя файла автоматически не меняются.

Источники: [ID имени и NBT](../../Modules/Engine/WorldFiles/Sources/PlayerStorage.swift#L92),
[каталог документов](../../Modules/Features/DataEditing/Sources/PlayerDocument.swift#L27),
[добавление ссылки](../../Modules/Features/DataEditing/Sources/PlayerSession.swift#L379),
[ленивый choose](../../Modules/Features/DataEditing/Sources/PlayerSession.swift#L471),
[доступность Save](../../Modules/Features/DataEditing/Sources/PlayerSession.swift#L166).

## 20 — Разные миры с одинаковым именем папки неразличимы в World

**Разрыв:** краткое имя используется как полная пользовательская личность разных
источников. В списке есть `minecraft/saves/MyWorld` и ранее открытый
`backups/MyWorld`. World показывает две одинаковые команды MyWorld; подсказки
тоже одинаковые. До открытия невозможно установить, какую папку заменит команда.

**Путь:** WorldLocations сохраняет обе записи по различным путям. `WorldShortcut.name`
возвращает только lastPathComponent. ApplicationMenu.world передаёт это имя в add
без собственного hint, а add по умолчанию делает подсказку равной названию.
Действия при этом открывают разные URL. Это не дубли одного мира: данные двух
папок могут различаться, обе записи полезны.

**Контрпроверка:** объединять записи по имени или выбирать более свежую папку
нельзя. Полный путь уже известен и не требует чтения мира/нового каталога.
Одного LevelName тоже недостаточно — резервная и рабочая копии часто совпадают
и по этому полю.

**Приёмка:** при совпадении коротких имён источник различим до выбора по родительской
папке/пути, в том числе в hint. Открывается именно выбранный URL; один мир и
его измерения по-прежнему не размножаются в списке.

Источники: [имя и каталог](../../Modules/Engine/WorldFiles/Sources/WorldLocations.swift#L3),
[пункты меню](../../Modules/Shell/Sources/App/ApplicationMenu.swift#L249),
[подсказка по умолчанию](../../Modules/Shell/Sources/App/ApplicationMenu.swift#L85).

## 21 — Search сравнивает расстояния между разными измерениями

**Разрыв:** пространственный поиск мира и каталог профилей имеют одну числовую
сортировку, хотя их координаты могут принадлежать разным пространствам.
В Overworld искать All objects с Players: профиль из Nether с близкими численно
XYZ сортируется как ближайший объект к камере Overworld. При лимите 10 000 строк
такие профили способны вытеснять результаты текущего измерения; сводка обещает
«showing the nearest».

**Путь:** `searchPlayer` отбирает измерение лишь при In selection, в других режимах
читает профили всех измерений. ObjectMatch хранит dimension, но `append` и
`ObjectSearch.nearer` используют единственный center без его измерения и сортируют
по разности XYZ. Строки игроков и мировые блоки участвуют в том же ограниченном
слиянии. Размерность координат не учитывается.

**Контрпроверка:** поиск игрока в другом измерении полезен, Go to player умеет
туда переходить. Удалять такие результаты или пересчитывать координаты по
портальному коэффициенту нельзя: это не расстояние до камеры. Уточнение сводки
«and saved player profiles» не делает числовое сравнение пространственно верным.

**Приёмка:** ближайшие определяются только внутри одного пространства;
межпространственные профили имеют явный контекст и отдельное правило порядка/
ограничения. Nether/End профиль не считается ближе блока Overworld из-за похожих
цифр; поиск профиля и переход в его измерение сохраняются.

Источники: [охват профилей](../../Modules/Features/Inspection/Sources/ObjectSearchSession.swift#L328),
[общее ограниченное слияние](../../Modules/Features/Inspection/Sources/ObjectSearch.swift#L86),
[сортировка](../../Modules/Features/Inspection/Sources/ObjectSearch.swift#L149),
[формулировка nearest](../../Modules/Features/Inspection/Sources/ObjectSearchSession.swift#L409).

## 22 — Изменение профиля не делает его результаты Search устаревшими

**Разрыв:** свежесть всех результатов проверяется по миру, хотя часть принадлежит
самостоятельным файлам игроков. Найти diamond в Inventory игрока Q. Изменить этот
слот на stone, сохранить Q, вернуться в Search без нового Find. Строка Diamond
остаётся действующей; её Properties открывает count уже другого предмета по
старому пути. Аналогично Go to player может вести к новой Pos, не совпадающей
со строкой результата.

**Путь:** findProfiles читает PlayerStorage, но ObjectSearchSession сохраняет
только `document.revision`. validate и documentChanged также сравнивают лишь
ревизию WorldDocument. Принятые правки и Save профиля меняют PlayerSession.revision,
не ревизию мира. Properties после проверки вызывает `players.choose`, который
может взять актуальный кэш, и передаёт старый `match.item.path` без проверки данных
исходного стека. openSearch сохраняет прежний result.

**Контрпроверка:** результат мира уже защищён собственной ревизией; проблема не
в отсутствии общей системы поколений, а в неполном наборе источников этой проверки.
Нельзя сделать текущий профиль устаревшим ради совпадения со старой строкой или
молча открыть новый предмет под прежней подписью.

**Приёмка:** изменение/Save Q делает зависящие от него результаты устаревшими
или проверяет точный исходник перед действием. Старый Diamond не открывает Stone;
нужда в Find явно видна. Правка другого независимого профиля не обязана обесценивать
результаты блоков мира.

Источники: [чтение профилей](../../Modules/Features/Inspection/Sources/ObjectSearchSession.swift#L294),
[проверка только мира](../../Modules/Features/Inspection/Sources/ObjectSearchSession.swift#L377),
[открытие по старому пути](../../Modules/Features/Inspection/Composition/ObjectSearchPanel.swift#L352),
[ревизия принятого Save](../../Modules/Features/DataEditing/Sources/PlayerSession.swift#L388),
[сохранение результатов при открытии](../../Modules/Features/Editing/Composition/ToolWorkspace.swift#L55).

## 23 — Name в Search означает пользовательское имя только для части объектов

**Разрыв:** один запрос по имени имеет разный смысл в соседних категориях.
Существо с CustomName=Bob находится по Bob. Меч с именем Excalibur, установленным
через Properties, не находится по Excalibur ни в Inventory items, ни как Dropped
item; именованный сундук также не находится по своему CustomName в Block data.
Форма поиска предлагает общий «Name, ID or UUID» без этого различия.

**Путь:** поиск сущностей включает `ObjectNames.label(entity)`, а label читает
CustomName корня. InventorySearch.visit сопоставляет запрос только с ID стека.
У выпавшего предмета label читает ID/количество Item и CustomName сущности,
но не имя самого Item. Ветвь blockData сопоставляет только состояние блока и id
block entity. Редактор Name тем временем поддерживает native custom_name и
legacy tag.display.Name как имя предмета.

**Контрпроверка:** пользовательское имя предмета и имя сущности-носителя — разные
данные, объединять их в одну записываемую сущность нельзя. Для поиска можно
прочитать известные поля имён соответствующей цели; не нужен поиск по всем
строкам NBT или возвращение торговых предложений в фактический инвентарь.

**Приёмка:** Name имеет объяснимое одинаковое значение для именованных существ,
контейнеров и стеков. Bob/Excalibur/имя сундука находятся в соответствующих
категориях; ID остаётся точным отдельным критерием. Поддержанные текстовые компоненты
читаются как текст, неизвестные значения не выдумываются.

Источники: [обещание запроса](../../Modules/Features/Inspection/Composition/ObjectSearchPanel.swift#L70),
[сущности и blockData](../../Modules/Features/Inspection/Sources/ObjectSearch.swift#L196),
[предметы только по ID](../../Modules/Features/Inspection/Sources/InventorySearch.swift#L37),
[разные имена носителя и Item](../../Modules/Engine/Document/Sources/ObjectNames.swift#L12),
[доступный редактор имени](../../Modules/Engine/Document/Sources/NBTProperties.swift#L128).

## 24 — Категория Search меняется, а тип выбранной картинки остаётся прежним

**Разрыв:** один поиск имеет два расходящихся источника типа цели. Выбрать Stone
картинкой в Blocks, затем включить Dropped items / Inventory items и выключить
Blocks. Несмотря на существующие предметы minecraft:stone, Find возвращает ноль:
сохранился Exact block ID, несовместимый с выбранной предметной категорией.

**Путь:** chooseTarget одновременно задаёт text, kinds и типизированный target.
Кнопки категорий позднее напрямую меняют только kinds. target сбрасывается лишь
при изменении текста, поэтому тот же ID продолжает иметь старый тип. Для dropped
item `ObjectSearchTarget.matches` отвергает block; ветвь Inventory вообще не
запускается при `target.kind != .item`. Find разрешён и не объясняет противоречие.

**Контрпроверка:** block/item/entity с одним ID различаются; автоматически
приравнивать все типы нельзя. Но интерфейс не должен разрешать несовместимое
сочетание как нормальный пустой поиск. Пользователю сейчас приходится менять
и возвращать текст либо заново выбирать ту же картинку в другом каталоге.
Первоначальный adapter World effects работает; он не исправляет последующее
ручное изменение категорий.

**Приёмка:** категория и точная цель согласуются одним правилом. При смене охвата
сохраняется понятный запрос/ID, несовместимый тип явно снимается, меняется
поддержанным способом либо объясняется до Find. Stone из блока можно искать
как предмет без скрытого приёма с повторным вводом строки.

Источники: [установка цели](../../Modules/Features/Inspection/Sources/ObjectSearchSession.swift#L69),
[независимое изменение kinds](../../Modules/Features/Inspection/Composition/ObjectSearchPanel.swift#L97),
[типизированное совпадение](../../Modules/Features/Inspection/Sources/ObjectSearch.swift#L31),
[пропущенная ветвь inventory](../../Modules/Features/Inspection/Sources/ObjectSearch.swift#L260).

## 25 — Erase наводится на пассажира, а удаление проверяет только транспорт

**Разрыв:** цель курсора — отдельная сущность, единица удаления — корень её хранения.
Лошадь стоит в клетке Y=64, её пассажир — в Y=65. Erase, размер 1, только Entities:
попадание по пассажиру даёт клетку 65, но принятие не удаляет его. Если охват
достигнет точки транспорта, удаляется сразу всё дерево.

**Путь:** `BrushEditInput.point(.entity)` возвращает EntityTree.block именно
попавшей сущности. Созданный RegionEdit несёт removeCreatures и клетки кисти.
`EditPreparation` восстанавливает `EntityTree.roots`, затем фильтрует каждый
корневой node по его собственному Pos; к Passengers маска не применяется.
Поэтому точное попадание пассажира не совпадает с адресатом операции.

**Контрпроверка:** пассажир уже является доступной самостоятельной целью Select
и точного Delete/Properties; это не общий запрет редактировать связанный объект.
Дерево хранения необходимо сохранить, но оно не требует делать геометрию кисти
геометрией только транспорта. Правило удаления родителя с пассажирами должно
оставаться явным, а не зависеть от скрытой точки корня.

**Приёмка:** Erase по пассажиру использует заявленный охват сущностей и согласован
с подсветкой. Пассажир вне кисти и транспорт вне кисти не исчезают неявно;
пассажир внутри не игнорируется. Undo/Save сохраняют оставшееся дерево и UUID.

Источники: [точка попавшей сущности](../../Modules/Features/Editing/Sources/BrushHover.swift#L20),
[команда eraser](../../Modules/Features/Editing/Sources/BrushHover.swift#L36),
[фильтрация только корней](../../Modules/Engine/Document/Sources/EditPreparation.swift#L133),
[самостоятельный выбор сущности](../../Modules/Features/Editing/Sources/EditingSelection.swift#L78).

## 26 — Незаконченная массовая NBT-правка переносится между целями

**Разрыв:** одноразовая форма точного изменения хранится как общие параметры
всего редактора. Открыть Fields сундука A, в Change NBT values набрать путь и
незаконченный typed literal, закрыть без Preview/Change values. Выбрать другое
существо B и открыть Fields: тот же незавершённый ввод появляется у нового адресата.

**Путь:** SelectedNBTChangesPanel напрямую привязан к
`EditingObjectModel.nbtPath/nbtValue`, которые живут весь EditingSession и не
принадлежат DataEditorContext. Закрытие/смена цели освобождает NBTEditInput через
resetBlockInspection, но эти два поля не сбрасывает. Новая форма читает их же;
proposeNBTBatch позднее захватывает уже нового адресата с прежним literal.

**Контрпроверка:** принятые параметры повторяемой команды могут быть полезны;
они отличаются от незаконченного текста, который ни разу не был подтверждён.
Здесь нет такого разделения или связи ввода с целью. Это не перенос обычных
данных файла и не сохранённый Preview; новый запрет черновиков распространяется
и на такой незавершённый ввод Fields.

**Приёмка:** уход без принятия освобождает незаконченные path/value текущей формы.
Другой экземпляр или Blocks → Entities не наследуют скрытую непринятую правку.
Принятые изменения остаются в Undo/Save, общий Preview не удаляется под видом
борьбы со словом «черновик».

Источники: [привязки формы](../../Modules/Features/DataEditing/Composition/SelectedNBTChangesPanel.swift#L16),
[срок жизни полей](../../Modules/Features/Editing/Sources/EditingObjectModel.swift#L18),
[неполный сброс](../../Modules/Features/Editing/Sources/EditingSession.swift#L515),
[захват новой цели](../../Modules/Features/Editing/Sources/EditingEntities.swift#L12),
[граница незаконченного текста](../product/core.md#работа-без-черновиков).

## 27 — Place in world переносит блоковую коробку вместо всего документа Isolate

**Разрыв:** самостоятельная структура при передаче трактуется как обычное выделение.
Открыть NBT-структуру размером 3×3×3 с сохранённой сущностью в локальном X=5
и нажать Place in world. Сущность за блоковой рамкой пропадает из передаваемой
копии, хотя она входит в файл и обычный Save её сохраняет.

**Путь:** `StructureWorkshop.placeInDocument` берёт document.bounds и вызывает
`readSelection(SelectionRequest(selection: bounds))`. WorldDocument.capture
читает только колонки коробки; EntityCapture дополнительно отбирает корни по
попаданию их Pos внутрь неё. Полный захват StructureSource.capture уже существует:
он учитывает все исходные/изменённые колонки и `includingExternalEntities: true`.
Открытие обычного файла в Isolate его native bounds не расширяет автоматически.

**Контрпроверка:** для Copy выделенной области такой отбор может быть правильным.
Здесь команда передаёт всю самостоятельную комнату, а не текущее выделение;
она сама игнорирует его маску и использует document.bounds. Канон Paste явно
сохраняет корни за блоковым размером. Расширять размеры блоков ради сущности
или требовать сначала вручную выделить её не нужно.

**Приёмка:** Place in world использует полный текущий документ, включая деревья
сущностей за рамкой, их пассажиров и неизвестные поля. Блоковый origin остаётся
прежним; общие проверки назначения Paste действуют на весь полученный payload.
Обычный Copy области сохраняет свой отдельный смысл.

Источники: [передача комнаты](../../Modules/Features/Workshop/Composition/StructureWorkshop.swift#L447),
[захват только выделения](../../Modules/Engine/Document/Sources/WorldDocument.swift#L139),
[отбор корней](../../Modules/Engine/Voxel/Sources/EntityCapture.swift#L46),
[готовый полный захват](../../Modules/Engine/WorldFiles/Sources/StructureSource.swift#L123),
[действующий контракт](../decisions/0728-paste-keeps-outside-entity-roots.md).

## 28 — Поиск только Players теряет описание фактически выбранной области

**Разрыв:** место хранения профилей подменяет пространственный охват результата.
Выбрать Players → In selection для коробки A и запустить Find. Профили реально
отбираются по A и текущему измерению, но результат подписан просто Saved player
profiles. После смены/снятия выделения принадлежность результатов к прежней A
в интерфейсе восстановить нельзя.

**Путь:** find сначала правильно сохраняет `resultArea = Selection + region`.
В performFind ветвь profilesOnly безусловно заменяет его на Saved player profiles
и назначает такой же текст summary scope. searchPlayer ниже продолжает применять
request.region/dimension. currentArea панели тоже прежде всего проверяет Players
и скрывает даже текущий In selection. Для других категорий захваченная область
сохраняется отдельно от новых настроек.

**Контрпроверка:** «профили» отвечает на вопрос об источнике данных, «A в Overworld» —
о предикате отбора. Оба сведения нужны, одно не заменяет другое. При поиске всех
профилей без пространственного ограничения короткая подпись остаётся правильной.
Это не требование искать игроков только в текущем измерении во всех режимах.

**Приёмка:** Players + In selection сохраняет у результата точные область и
измерение запуска даже после новой навигации. Нулевой результат не выглядит
проверкой всех профилей; смена области не переподписывает старые строки.

Источники: [захват области](../../Modules/Features/Inspection/Sources/ObjectSearchSession.swift#L142),
[перезапись profilesOnly](../../Modules/Features/Inspection/Sources/ObjectSearchSession.swift#L202),
[реальный пространственный отбор](../../Modules/Features/Inspection/Sources/ObjectSearchSession.swift#L336),
[подпись панели](../../Modules/Features/Inspection/Composition/ObjectSearchPanel.swift#L135).

## 29 — Поиск профиля требует координаты даже для открытия Properties

**Разрыв:** найти читаемый профиль и перейти камерой к нему считаются одной
возможностью. У Bob повреждён/отсутствует Pos, но UUID, имя и остальной NBT
читаются. Players позволяет открыть Properties и исправить Pos, отключая только
Go to player. Search по Bob/UUID вместо этого пропускает весь профиль как
unreadable и не даёт открыть его данные.

**Путь:** PlayerStorage.read принимает compound профиля, PlayerData.position
отдельно возвращает nil для неверной Pos. searchPlayer после совпадения имени
безусловно требует position и выбрасывает ошибку; findProfiles засчитывает её
как unavailableProfiles. InventorySearch требует ту же позицию перед обходом
предметов. ObjectMatch не представляет найденный профиль без координат.

**Контрпроверка:** In selection действительно невозможно проверить без позиции,
а Go to нельзя разрешать с выдуманным нулём. Но глобальный каталог профилей
имеет известный файл и точную личность; его Properties не требует пространственной
навигации. Список Players уже демонстрирует такое разделение возможностей.

**Приёмка:** читаемый Bob находится по имени/UUID с явной неизвестной Pos;
Properties открывается, Go to объясняет недоступность. Пространственный поиск
отмечает непроверенный охват отдельно. Настоящая ошибка чтения файла по-прежнему
видна и не заменяется фиктивными данными.

Источники: [запрет результата без Pos](../../Modules/Features/Inspection/Sources/ObjectSearchSession.swift#L340),
[инвентарь требует Pos](../../Modules/Features/Inspection/Sources/InventorySearch.swift#L103),
[необязательная позиция профиля](../../Modules/Engine/WorldModel/Sources/PlayerData.swift#L15),
[независимые Properties / Go to](../../Modules/Features/DataEditing/Composition/PlayersPanel.swift#L39).

## 30 — Properties и Fields одной операции конфликтуют друг с другом при приёмке

**Разрыв:** вкладки обещают один результат, но каждый редактор защищает свой полный
исходный текст как независимую операцию. Последовательная приёмка превращает
согласованные правки разных полей в конфликт.

**Сценарий:** у игрока в Properties изменить Health с 20 на 18; перейти в Fields
и набрать новое foodLevel, не нажимая Set. Нажать Save player. Сначала принимается
foodLevel, после чего Health отклоняется с сообщением «The data changed while these
fields were being edited». Оба значения вводились в одной форме одного профиля;
Raw NBT и другой пользователь их не меняли.

**Путь:** `updateDataContext` меняет вкладку без завершения текущей операции — это
правильно и соответствует канону. `PlayerSession.acceptInventoryInput` затем
принимает `tree`, `properties`, `inventory` по очереди, передавая каждому изменённый
общий текст. `NBTTreeInput.acceptAll` записывает первый результат. В
`NBTPropertiesInputSession.acceptAll` сохранённый baseline сравнивается со всем
текущим текстом; изменение другого поля неизбежно нарушает это равенство.
Обычный редактор блока/сущности использует тот же порядок в `EditingInventoryInput`.

**Контрпроверка:** защита от отдельно изменённого Raw NBT нужна и покрыта тестами;
её нельзя удалить ради успешного Save. Но это не сторонний Raw: изменения создали
два контролируемых редактора той же операции. Проверки Properties отдельно и
сохранения её ввода при переключении раздела не проверяют совместную приёмку
Properties + непринятого Fields. Это не повтор пункта 15 об истории или 17 о
побочном эффекте команды просмотра.

**Граница:** подготовить согласованный типизированный результат одной операции,
проверив исходные значения затронутых полей до публикации. Реальное пересечение
правок и отдельно изменённый Raw по-прежнему требуют явного разрешения конфликта.
Отказ второй части не должен оставлять неожиданно принятую первую часть.

**Приёмка:** Health в Properties + foodLevel в Fields → один Save принимает оба;
неверный foodLevel не принимает ни одно. Отдельно изменённый Raw не затирается.

Источники: [переключение вкладки](../../Modules/Shell/Sources/App/DocumentSession.swift#L1725),
[приёмка профиля](../../Modules/Features/DataEditing/Sources/PlayerInventoryInput.swift#L46),
[приёмка Fields](../../Modules/Features/DataEditing/Sources/NBTFieldSession.swift#L151),
[полный baseline Properties](../../Modules/Features/DataEditing/Sources/NBTPropertiesInputSession.swift#L105),
[тот же порядок для объекта](../../Modules/Features/Editing/Sources/EditingInventoryInput.swift#L24).

## 31 — Изменение времени самостоятельно включает ранее выключенный Saved light

**Разрыв:** время неба и источник освещения блоков имеют отдельные контролы,
но команда первого меняет также второй.

**Сценарий:** World lighting → выключить Saved light для удобного осмотра тёмной
постройки → выбрать Dusk или передвинуть Time of day. Saved light снова включается;
вместе с небом меняется выбранный способ освещения содержимого.

**Путь:** переключатель Saved light непосредственно меняет `viewOptions.savedLighting`.
Слайдер и все четыре времени суток вызывают `SceneLightingControls.setTime`, который
после записи времени безусловно устанавливает `savedLighting = true`.
Это не обязательное включение режима World: `ViewOptions.isWorldLighting` зависит
от `dayTime`/`useWorldTime`, а не от Saved light. В режиме Editor эти контролы и так
недоступны. Renderer передаёт время и Saved lighting отдельными флагами.

**Контрпроверка:** явный выбор World lighting вправе установить начальный комплект
параметров режима. Однако последующее изменение одного параметра не является
повторным выбором всего комплекта. Вариант World sky + рабочий свет допустим в
самой модели и используется проверками освещения; технической зависимости нет.
Прежний пункт про глобальный playback эффектов сюда не относится.

**Граница:** выбор времени сохраняет явное решение Saved light и Brightness.
Переключение Editor/World остаётся отдельной понятной командой; запись мира не нужна.

**Приёмка:** Saved light off → Noon/Dusk/slider → переключатель остаётся off;
меняется время неба. При on те же действия сохраняют on.

Источники: [отдельный переключатель](../../Modules/Shell/Sources/App/SceneLightingControls.swift#L77),
[побочная запись](../../Modules/Shell/Sources/App/SceneLightingControls.swift#L183),
[независимые режим и флаги](../../Modules/Engine/Rendering/Sources/ViewOptions.swift#L63),
[вариант без saved light](../../Modules/Shell/Tests/WorldLightingStabilityTests.swift#L497).

## 32 — Inspect crash report теряет класс цели и ищет профиль игрока как сущность чанка

**Разрыв:** координатная подсказка сохраняет ID ресурса, но не различает блок,
сущность и самостоятельный профиль. Обработчик пытается сам выбрать область данных.

**Сценарий:** штатный фрагмент `neoforge-1.21.1-player.txt` сообщает
`minecraft:player` в 10,72,10, Overworld. Соответствующий сохранённый профиль доступен
в Players. Inspect current object ищет его в `column.entities`, затем среди блоков,
после чего сообщает, что объекта в текущем мире нет. Профили в этом приложении
намеренно не являются сущностями чанка.

**Путь:** `CrashReportHints.parse` объединяет поля Entity Type / Block entity type /
Block type / Name в одну необязательную `identity`; `CrashReportHint` не несёт
класс источника. `CrashReportReview.inspect` сначала фильтрует сущности колонки,
затем проверяет блок. Ветка PlayerStorage/PlayerSession отсутствует. Тест парсера
на реальном фрагменте подтверждает именно такой доступный вход, а не выдуманную
форму отчёта. Кнопка доступна по совпадению измерения, включая этот player hint.

**Контрпроверка:** отсутствие игрока в списке сущностей правильно. Нельзя ради ремонта
вставлять профиль в `Entities` или выдавать произвольного игрока с теми же XYZ за
точного владельца. Если UUID отсутствует и профилей несколько, требуется выбор.
Тот же потерянный класс проявляется у неполной подсказки о блоке: находящаяся в
клетке единственная сущность получает приоритет, хотя поле было Block location.
Оба случая относятся к одной утраченной принадлежности адреса и считаются вместе.

**Граница:** сохранить известный класс подсказки и направлять осмотр к его владельцу.
Неизвестная цель остаётся неизвестной; профиль открывается через Players, с его
обычными Properties/Save и точной проверкой UUID/места. Это не объявляет его причиной сбоя.

**Приёмка:** player hint с UUID открывает соответствующий профиль; неоднозначный
предлагает выбор. Block location без ID не выбирает стоящую рядом сущность молча.
ID/UUID несовпавшей цели по-прежнему не подменяется похожим объектом.

Источники: [утраченный класс](../../Modules/Engine/Diagnostics/Sources/CrashReportHints.swift#L5),
[сбор identity](../../Modules/Engine/Diagnostics/Sources/CrashReportHints.swift#L29),
[маршрут осмотра](../../Modules/Shell/Sources/App/CrashReportPanel.swift#L85),
[реальный вход](../../Modules/Engine/Diagnostics/Tests/Fixtures/neoforge-1.21.1-player.txt#L1),
[проверка разбора](../../Modules/Engine/Diagnostics/Tests/CrashReportHintsTests.swift#L15).

## 33 — Erase разрешает изменить состав и размер при уже готовом Preview

**Разрыв:** показанные параметры Erase и подготовленная операция расходятся;
приёмка не объясняет, что новые флажки относятся только к следующему мазку.

**Сценарий:** Erase, Blocks on / Entities off → закончить мазок в режиме Preview →
выключить Blocks, включить Entities → Apply. Применяется прежнее удаление блоков,
хотя открытая форма теперь показывает другое содержимое операции. Brush size в
том же верхнем блоке тоже остаётся изменяемым; Shape/Axis ниже уже запрещены.

**Путь:** видимая ветка Erase в `WorkspaceToolDock.panelContents` напрямую показывает
`PointerTools`. Его блок размера и трёх флажков запрещён только при `strokeActive`.
`settingsUnavailable`, учитывающий Preview и busy, прикреплён лишь к геометрии ниже.
Мазок заранее создаёт `RegionEdit` из `BrushEditInput`; прямые присваивания
`brushModel.erase*` не заменяют это значение. `canApplyPreview` не сравнивает его
с новыми настройками Erase. Общего запрета на родительской панели нет.

**Контрпроверка:** законченный мазок действительно обязан сохранять собственные
захваченные параметры; нельзя незаметно пересчитать уже показанное удаление.
Но интерфейс остальных параметров и всего Terrain требует сначала Apply/Cancel,
а у этих флажков нет подписи «для следующего мазка». Проблема — доступность и
принадлежность показанных настроек, а не неправильная фиксация самой операции.
Все четыре верхних параметра относятся к одному отсутствующему запрету.

**Граница:** согласовать весь Erase с текущей операцией: до Apply/Cancel запретить
изменение её параметров либо явно отделить настройки следующего жеста. Существующий
Preview и Undo сохраняют точный первоначальный мазок.

**Приёмка:** после Erase Preview нельзя получить видимые Blocks off и применить
неподписанное удаление Blocks on. Размер, состав и геометрия ведут себя одинаково;
после Apply/Cancel параметры снова доступны.

Источники: [достижимая панель](../../Modules/Shell/Sources/App/WorkspaceToolDock.swift#L262),
[флажки и частичный запрет](../../Modules/Features/Editing/Composition/PointerTools.swift#L41),
[захваченный состав](../../Modules/Features/Editing/Sources/BrushHover.swift#L64),
[приёмка готового Preview](../../Modules/Features/Editing/Sources/EditingSession.swift#L791),
[цельный запрет Terrain](../../Modules/Features/Editing/Composition/TerrainBrushPanel.swift#L72).

## 34 — Пространственный просмотр истории профиля помещает его в чужое измерение

**Разрыв:** история профиля относится ко всему миру, а её пространственный Preview
показывается в сцене одного измерения без проверки принадлежности координат.

**Сценарий:** в редакторе Overworld открыть через Players профиль из Nether;
Move player меняет его XYZ, оставляя Nether. Не переходя к игроку, открыть History
→ Inspect this action. Камера и призрак операции используют эти XYZ в Overworld.

**Путь:** `applyPlayerSupport` допускает независимую правку выбранного профиля и
записывает её в `editing.editHistory`. Переданный `inspection` превращает снимок
профиля в `WorldEntity`, сохраняя Dimension. `EditingHistoryInspection` проверяет
только равенство Dimension до и после действия. Если оба — Nether, проверка проходит;
затем строится `EntityPreview` и вызывается обычный `frame(bounds)` текущей сцены.
Сопоставления с `DocumentSession.dimensionID` и перехода в нужное измерение нет.

**Контрпроверка:** изменение измерения самим действием уже отдельно отклоняется
сообщением «This action changes dimensions». Это полезная защита, но два одинаковых
измерения профиля ещё не означают текущую сцену. Обычный `updatePlayerDisplay`
такую границу проверяет и скрывает модель из другого измерения. Undo данных профиля
в этой сцене допустим; неправильным является именно пространственный адрес просмотра.

**Граница:** история сохраняет данные и их Undo независимо от текущей камеры.
Пространственный осмотр либо явно переходит к измерению профиля, либо объясняет,
что здесь доступен только осмотр данных. Чужие XYZ не становятся локальной точкой.

**Приёмка:** операция Nether → Nether из открытого Overworld не рисует игрока
и не кадрирует координаты в Overworld. Операция текущего измерения сохраняет
прежний просмотр; Undo/Redo и Save player не меняют владельца.

Источники: [запись операции профиля](../../Modules/Features/DataEditing/Composition/PlayerEditing.swift#L50),
[снимок для осмотра](../../Modules/Features/DataEditing/Composition/PlayerEditing.swift#L177),
[недостаточная проверка Dimension](../../Modules/Features/Editing/Sources/EditingHistoryInspection.swift#L56),
[обычный показ проверяет измерение](../../Modules/Features/DataEditing/Composition/PlayerEditing.swift#L194),
[локальное кадрирование](../../Modules/Shell/Sources/App/DocumentSession.swift#L1157).

## 35 — Open Jigsaw принимает новый пак раньше сцены, поэтому Stop не сохраняет прежний показ

**Разрыв:** успешно прочитанный вход и успешно заменённый просмотр считаются одним
моментом приёмки, хотя между ними ещё идёт отменяемая подготовка сцены.

**Сценарий:** смотреть готовую сборку A → Open Jigsaw с готовой сборкой B → после
чтения пака, во время подготовки показа, нажать Stop. Прежний viewer A остаётся
в памяти, но больше не признаётся активной сборкой. Вместо обещанного сохранения A
появляется пустая поверхность с предложением Show assembly для B. Ошибка подготовки
нового renderer проходит через ту же границу.

**Путь:** `JigsawWorkspace.open` вызывает `install`, который сразу меняет project,
identifier, fingerprint и выбор. Лишь затем `finishJigsawReplacement` вызывает
`showJigsawAssemblyNow`: создаётся новый DocumentSession и ожидается его открытие.
Старый `jigsawAssemblyDocument` заменяется только после этого ожидания. Однако
`isJigsawAssembly` уже сравнивает ID старой сцены с новым `workspace.identifier`.
`JigsawRoomView` скрывает не прошедшую сравнение сцену. Stop отменяет общую задачу;
catch уничтожает новый child, но install B не откатывается.

**Контрпроверка:** отказ самого чтения пака действительно сохраняет A: `run` не
вызывает receive до успешного результата. Смена варианта того же пака сохраняет
identifier и имеет другую ситуацию. Здесь проверен второй этап открытия другого
готового пака: он явно асинхронен, отменяем, а общая кнопка Stop обещает оставить
предыдущую сборку. Подготовленный CPU `JigsawScene` ещё не означает готовый viewer.

**Граница:** публиковать принадлежащие друг другу пак, сведения и готовую сцену
одним завершённым переходом. До него показ и действия относятся к A; отказ/Stop
оставляет A пригодной для выбора, Fit и Return. Хранить второй постоянный редактор
или историю Jigsaw для этого не нужно.

**Приёмка:** остановить открытие B между чтением и готовностью сцены → остаются
сцена, название, seed и выбор A. Успешное открытие заменяет всё на B согласованно.

Источники: [ранняя публикация](../../Modules/Features/Jigsaw/Sources/JigsawWorkspace.swift#L288),
[следующий этап](../../Modules/Features/Jigsaw/Composition/JigsawActions.swift#L109),
[ожидание и замена viewer](../../Modules/Features/Jigsaw/Composition/JigsawSceneActions.swift#L21),
[сравнение принадлежности](../../Modules/Features/Jigsaw/Composition/JigsawSceneActions.swift#L8),
[скрытие и Stop](../../Modules/Features/Jigsaw/Composition/JigsawRoomView.swift#L22).

## 36 — Surface/Exposed направляют к удалённому Fill и к Erase с другой областью действия

**Разрыв:** после объединения операций обратная связь продолжает описывать прежние
команды; одно из предложенных названий теперь ведёт к другому механизму выбора цели.

**Сценарий:** Selection options → Surface или Exposed blocks. Приложение предлагает
«Choose Fill or Erase» / «Choose Fill, Erase or Replace». Отдельной команды Fill
в текущем меню нет. Видимый Erase — кисть: следующий жест удаляет клетки мазка,
а не только найденные Surface/Exposed клетки выбранной области.

**Путь:** три сообщения `selectSurface`/`selectExposed` по-прежнему называют Fill
и Erase как следующие действия над выбранными клетками. В доступном меню
`SelectionActions.command(.fill)` уже показывает единый Replace blocks с From/To.
`BrushEditInput.edit` получает `cells` из BrushStroke, не из `editing.selectedCells`;
это правильно для кисти и подтверждает различие адресатов. Имя Erase не является
скрытым синонимом замены выбранных блоков воздухом.

**Контрпроверка:** сама маска Surface остаётся полезной и может передаваться в
Replace blocks. Кисть Erase тоже полезна как самостоятельный жест. Не нужно
возвращать старый Fill или заставлять кисть неожиданно наследовать выделение.
В отличие от пункта 08, здесь даже Box без пересечения масок даёт неверную
инструкцию по следующему действию.

**Граница:** обратная связь называет существующий путь и его область: Replace
blocks, From All, нужный To; очистка выбранных блоков — To Air. Если предлагается
Erase, должно быть ясно, что это новый мазок, а не выполнение по найденной маске.

**Приёмка:** после Surface/Exposed человек по подсказке находит одну существующую
команду и меняет ровно выбранные клетки. В сообщениях нет несуществующего Fill
и обещания применить кисть к маске без жеста.

Источники: [старые инструкции](../../Modules/Features/Editing/Sources/EditingBrush.swift#L324),
[Exposed](../../Modules/Features/Editing/Sources/EditingBrush.swift#L342),
[действующая команда](../../Modules/Shell/Sources/App/WorkspaceInspector.swift#L357),
[область кисти](../../Modules/Features/Editing/Sources/BrushHover.swift#L31),
[сбор клеток мазка](../../Modules/Features/Editing/Sources/EditingBrush.swift#L160).

## 37 — Remove property condition в Exact state выбирает значение по умолчанию вместо снятия условия

**Разрыв:** общий редактор отдельных условий встроен в режим полного состояния;
одна кнопка обещает ослабить критерий, а механизм заново создаёт скрытое ограничение.

**Сценарий:** Sample source at A у `oak_log[axis=x]`, режим Exact state. В From
удалить условие axis кнопкой «Remove property condition». Ожидаемое по её hint
«Stop restricting … by axis» не происходит: следующая замена совпадает с каталоговым
`axis=y`, а не со всеми осями. Исходное ограничение заменяется другим.

**Путь:** `replacementSourceExpression` переносит свойства полного исходного state
в `BlockConditionSet.properties`, поэтому они доступны тем же кнопкам удаления,
что независимые предикаты. Кнопка убирает `properties[key]`; setter
`setReplacementSourceExpression` в Exact state сохраняет уже неполный identifier.
В `propose` он проходит `BlockCatalog.resolve`, дополняющий все отсутствующие
свойства defaults, и передаётся в `filtered(matching:)` как полное равенство.
Режим Exact state при снятии условия не меняется и полученный default не показывается
как заново добавленное условие.

**Контрпроверка:** дополнение целого состояния defaults корректно для Exact state;
запрещать его повсеместно нельзя. Ошибка именно в обещании команды удаления
отдельного условия в этой форме. В All states/Material простые свойства действительно
работают предикатами. Это не пункт 11 про другой разбор batch From: здесь действие
самого UI меняет смысл ограничения вопреки своему названию и пояснению.

**Граница:** различать выбор полного состояния и частичные условия. Снятие условия
либо переводит к совместимому режиму частичного совпадения, либо для Exact явно
предлагается другое действие с показом полного результата. Не держать скрытый
второй набор условий за видимой формой.

**Приёмка:** удалить axis у образца x → не получить незаметную замену только y.
Форма показывает все реальные ограничения; удаление не переключает цель на другое
значение по умолчанию. Настоящий Exact state по-прежнему сравнивает полный state.

Источники: [представление exact в общей форме](../../Modules/Features/Editing/Sources/ReplacementSource.swift#L12),
[удаление условия](../../Modules/UI/DataUI/Sources/BlockConditionsPanel.swift#L126),
[сохранение неполного state](../../Modules/Features/Editing/Sources/ReplacementSource.swift#L41),
[полное сравнение](../../Modules/Features/Editing/Sources/EditingSession.swift#L637),
[дополнение defaults](../../Modules/Engine/Formats/Sources/BlockCatalog.swift#L30).

## 38 — Выбор существующих материалов для условия ошибочно требует разрешения создавать vanilla-блок

**Разрыв:** идентификация содержимого для Include/Exclude/Keep смешана с проверкой
конструирования нового блока по встроенному реестру.

**Сценарий:** в From → Exclude materials либо Cleanup → Always keep ввести
существующий в структуре `mod:carved_stone` и нажать Add. Кнопка доступна, но
ничего не добавляет и не сообщает причину. Это мешает выразить условие о реальных
данных, даже когда само действие не создаёт данный модовый блок.

**Путь:** все эти формы используют `MaterialChoices`. Add вызывает
`try? BlockCatalog.resolve(choice)` на статическом встроенном каталоге и при отказе
молча возвращается; переданный `materials` для этого решения не используется.
При успехе из полного результата всё равно берётся только `state.name`.
Вычислители условий используют другой, подходящий механизм: `BlockExpression`
разбирает ID через BlockState и создаёт `.name`; `GroundSeparation` применяет его
к исходной палитре, не запрашивая разрешение создать этот блок.

**Контрпроверка:** разрешить условие по неизвестному ID не означает разрешить
генерацию неизвестного state, конверсию или запись неподдержанной схемы. Эти
ограничения операции остаются у своих владельцев. Синтаксически неверный ID тоже
не должен приниматься. Здесь проверяется только точное имя уже существующего
содержимого; текущий реестр отсекает целые namespace без отношения к этому намерению.
Все Include/Exclude/Keep/Remove считают одним случаем общей формы.

**Граница:** для условия проверять адрес ресурса и смысл условия; при необходимости
объяснять отсутствие такого материала в выбранных данных. Проверять конструируемый
блок при выборе To/fill. Отказ Add должен быть видимым, а не немым нажатием.

**Приёмка:** добавить модовый ID в исключения или Keep → он появляется в условии
и точно сопоставляется с исходной палитрой. Это не открывает обход проверки нового
To-блока и не подменяет неизвестные свойства defaults.

Источники: [неподходящая проверка Add](../../Modules/UI/DataUI/Sources/MaterialChoices.swift#L42),
[использование в From](../../Modules/UI/DataUI/Sources/BlockConditionsPanel.swift#L88),
[использование в Keep/Remove](../../Modules/Features/Editing/Composition/GroundSeparationPanel.swift#L46),
[предикат по ID](../../Modules/Engine/Voxel/Sources/BlockExpression.swift#L49),
[сопоставление исходных данных](../../Modules/Engine/Voxel/Sources/GroundSeparation.swift#L22).

## 39 — Transform игрока узнаёт прежнюю цель по ID и сохраняет устаревшую позу после другого Move

**Разрыв:** сохранение выбора того же игрока принимается за неизменность его текущих
данных. Геометрический редактор удерживает собственную прежнюю позу независимо от
принятого переноса профиля.

**Сценарий:** у игрока с обычными Pos/Rotation начать перемещение и вернуть его
точно в исходную точку без изменения. Затем Properties → Move player переносит
его с 10,64,10 в 100,70,100. Закрыть Properties и снова открыть координаты объекта.
Transform всё ещё использует прежнюю позу 10,64,10. Ввод только нового X способен
вернуть Y/Z к прежним значениям при следующем Apply.

**Путь:** `EntityTransformSession.activate` сохраняет original/candidate/player и
enabled. Для нейтрального завершения `finishGesture` выходит при
`candidate == original`, не сбрасывая эту привязку. `freezePointerInput` при
переходе к форме вызывает `freeze`, который отменяет задачи, но не очищает позу.
Принятый `applyPlayerSupport` обновляет профиль и `ScenePlayerSession`, однако не
согласует Transform. `matchesSelection` для игрока проверяет только id и world;
`pose` при таком совпадении возвращает старый candidate. Координатное поле меняет
одну ось этой позы, а `applyPlayer` записывает в профиль весь Pos из candidate.

**Контрпроверка:** Apply использует актуальный полный NBT профиля, поэтому обычные
Health/Inventory не затираются старым корнем — это подозрение снято. Ошибка ограничена
самой позой и её долгоживущей привязкой. Отмена настоящего player Preview сбрасывает
Transform; воспроизводимый маршрут использует нейтральный жест без Preview, поэтому
Move из Properties разрешён. Обычная сущность сравнивается с полным original, а
у профиля эта проверка ослаблена до личности.

**Граница:** принятая внешняя для Transform правка позы переустанавливает его источник.
Принадлежность игроку и свежесть позы — разные проверки. Собственное непринятое
перемещение остаётся одним Preview и не сбрасывается из-за публикации своей модели.

**Приёмка:** нейтральный жест → Move player → координаты показывают 100,70,100;
изменение X оставляет новые Y/Z. Настоящий конфликт более новой позы не принимается
молча; Undo двух завершённых переносов остаётся раздельным.

Источники: [захват и pose](../../Modules/Features/Editing/Composition/EntityTransformSession.swift#L51),
[проверка только личности](../../Modules/Features/Editing/Composition/EntityTransformSession.swift#L145),
[нейтральное завершение](../../Modules/Features/Editing/Composition/EntityTransformSession.swift#L208),
[freeze без сброса](../../Modules/Features/Editing/Composition/EntityTransformSession.swift#L408),
[публикация другого Move](../../Modules/Features/DataEditing/Composition/PlayerEditing.swift#L50),
[запись всего Pos](../../Modules/Features/Editing/Composition/EntityTransformSession.swift#L363).

## 40 — In selection в Search получает коробку и теряет форму выделения

**Разрыв:** выделение как точная маска и его ограничивающий объём передаются между
инструментами как одно и то же значение.

**Сценарий:** выделить заполненный куб 5³, выбрать Affected blocks → Shell толщиной 1.
Search → In selection → найти блоки. Вместо 98 клеток оболочки поиск включает
внутренние 27 клеток. Floor/Ceiling/Interior и округлые формы имеют тот же разрыв;
для существ и инвентарей также проверяется только коробка.

**Путь:** `ObjectSearchPanel.find` передаёт `editing.selection` и `selectedCells`,
не `selectionRequest` с shape/thickness. В `ObjectSearchSession.Request` этих
параметров вообще нет. `ObjectSearch.search.included` проверяет только
`region.contains` и необязательные явные cells. Для обычного Shell cells == nil:
его маска определяется `SelectionShape.contains`, до которой поиск не доходит.
InventorySearch получает ту же обеднённую область.

**Контрпроверка:** явные клетки Surface/Connected действительно передаются — поэтому
нельзя утверждать, что Search всегда теряет любое выделение. Ошибка относится к
форме и толщине, которые другие операции сохраняют в SelectionRequest. Это не
пункт 08: там клетки ещё раз пересекаются с прежней формой; здесь форма полностью
отсутствует у потребителя, даже без Surface. Числа 125/98/27 следуют обычной маске
Shell в кубе 5³ и не требуют чтения пользовательского мира.

**Граница:** Search применяет ту же точную маску, которую человек выбрал в Select.
Если продукту отдельно нужен поиск внутри A/B независимо от формы, он называется
поиском в коробке, а не выдаётся за текущее выделение.

**Приёмка:** Shell 5³ → In selection → 98 однородных блоков; Floor → 25.
Сочетание формы с явными cells сохраняет их пересечение. Внутренние сущности и
контейнеры не попадают в результат оболочки по одному лишь нахождению внутри A/B.

Источники: [передача области](../../Modules/Features/Inspection/Composition/ObjectSearchPanel.swift#L340),
[состав запроса](../../Modules/Features/Inspection/Sources/ObjectSearchSession.swift#L166),
[фактическая проверка включения](../../Modules/Features/Inspection/Sources/ObjectSearch.swift#L186),
[полное выделение](../../Modules/Features/Editing/Sources/EditingSelectionModel.swift#L81),
[область инвентарей](../../Modules/Features/Inspection/Sources/InventorySearch.swift#L28).

## 41 — Каталог Search предлагает Air как точную цель, которую поиск всегда исключает

**Разрыв:** доступная цель выбора и реально поддерживаемое множество поиска
расходятся; неподдержанная задача сообщается как доказанное отсутствие результата.

**Сценарий:** в структуре выбрать область с известными воздушными клетками.
Choose search target → Blocks → Air → Find. Появляется «No matches», хотя выбранный
ресурс присутствует в выбранных данных. Cave Air / Void Air имеют тот же случай.

**Путь:** Search использует общий `ResourceCatalogIndex` без исключения Air;
`ResourceCatalogIndexTests` прямо проверяет присутствие air/cave_air/void_air в
блочном каталоге. `chooseSearchTarget` принимает любой выбор kind block и задаёт
точный ID. Затем `ObjectSearch.search` безусловно отбрасывает все `state.isAir`
до сопоставления с выбранным target. Проверки доступности Find об этом не знают;
нулевой результат форматируется обычным «No matches».

**Контрпроверка:** для общего пустого запроса исключение воздуха разумно: иначе
он заполнит все ближайшие результаты. Поиск бесконечного незагруженного воздуха
также не требуется и неизвестное нельзя считать пустотой. Но это не оправдывает
предложение точной цели, для которой механизм заранее гарантирует ноль, даже в
маленькой известной структуре. Одна общая политика Air считается одним пунктом.

**Граница:** либо поддержать явный поиск известного Air в ограниченной области,
либо заранее объяснить недоступность такой цели. Не менять обычный поиск всех
объектов и не показывать неизвестные клетки как найденный воздух.

**Приёмка:** Air в известном объёме даёт фактические совпадения либо понятное
объяснение до запуска; «No matches» больше не маскирует неподдержанный вид запроса.

Источники: [доступные ресурсы](../../Modules/Engine/Assets/Sources/ResourceCatalogIndex.swift#L15),
[проверка наличия Air](../../Modules/Engine/Assets/Tests/ResourceCatalogIndexTests.swift#L23),
[принятие точной цели](../../Modules/Features/Inspection/Composition/ObjectSearchPanel.swift#L372),
[безусловное исключение](../../Modules/Features/Inspection/Sources/ObjectSearch.swift#L242),
[обычный нулевой итог](../../Modules/Features/Inspection/Sources/ObjectSearchSession.swift#L405).

## 42 — Properties считает любой Color сущности номером красителя, включая RGB эффекта

**Разрыв:** совпавшее имя NBT-поля принято за одинаковый пользовательский смысл
у разных типов сущностей.

**Сценарий:** выбрать area effect cloud с `Color:1122867` (RGB 0x112233), открыть
Properties. Вместо цвета RGB показан список White…Black с «Other (1122867)».
Выбор Red записывает число 14 в поле цвета, а не красный RGB. Просмотр эффекта
после этого использует 0x00000E.

**Путь:** `NBTProperties.read` для любого node с vanilla ID и полем Color/CollarColor
создаёт `.choice` из индексов 0…15 общей таблицы dyes. Тип сущности и смысл Color
не проверяются. В то же время `EntityEffect.read` читает Color area effect cloud
как упакованный RGB и разделяет его на каналы сдвигами битов. Приёмка Properties
сохраняет исходный NBT-тип, но записывает выбранное число: тип Int сам по себе
не защищает смысл значения.

**Контрпроверка:** та же таблица правильна для окраски sheep/shulker и CollarColor
поддержанных животных. Нельзя заменить все Color на RGB. Неизвестное значение
«Other» сохраняется до явного выбора, поэтому простое открытие данные не меняет;
ошибка проявляется в предложенном редактировании. Совпадение числового поля и
namespace Minecraft недостаточно для выбора формы.

**Граница:** типизированное свойство задаёт владелец конкретного поля сущности.
Для RGB нужен свой корректный ввод либо Fields/Raw с ясным назначением; для dye
остаётся палитра красителей. Не создавать две команды с разными трактовками Color.

**Приёмка:** cloud RGB не получает список dye; выбор красного сохраняет корректное
RGB-значение. Sheep/Collar сохраняют индексы 0…15 и прежний NBT-тип; чужие поля
не получают guessed-схему по одному имени.

Источники: [общая ошибочная форма](../../Modules/Engine/Document/Sources/NBTProperties.swift#L165),
[таблица индексов](../../Modules/Engine/Document/Sources/NBTProperties.swift#L88),
[реальный смысл RGB](../../Modules/Engine/Meshing/Sources/EntityEffect.swift#L31),
[приёмка свойства](../../Modules/Engine/Document/Sources/NBTProperties.swift#L253).

## 43 — Разные компоненты имени предмета превращены в два одинаковых поля Name

**Разрыв:** одинаковое оформление скрывает самостоятельные поля данных; интерфейс
выглядит как случайное дублирование и требует изучить NBT-пути для различения.

**Сценарий:** предмет содержит оба компонента `minecraft:custom_name` и
`minecraft:item_name`, например со значениями Gift и Basalt. В Item data или
Properties копии появляются два поля Name в одной группе. Непонятно, какое имя
человек меняет и почему рядом существуют два одинаковых управления.

**Путь:** `NBTProperties.read` одним циклом назначает заголовок Name ключам
CustomName, Name, minecraft:custom_name и minecraft:item_name. При обходе components
оба последних попадают в одну и ту же группу. `NBTPropertiesPanel.title` различает
лишь строку с заголовком Item name и внешнее имя владельца; два уже существующих
компонента с заголовком Name остаются одинаковыми. Hint показывает технический
путь, но не даёт обычного объяснения двух ролей.

**Контрпроверка:** это не два представления одного адреса: property.id/path различны,
и каждое поле записывает свой компонент. Удалить один либо синхронизировать их
значения означало бы потерять самостоятельные данные. Существующая проверка
Item name касается создания custom_name при его отсутствии и не различает два
одновременно сохранённых компонента.

**Граница:** назвать поля по их собственной роли — как минимум Custom name и
Item name — и объяснить их отличие в контексте предмета. Имя контейнера/сущности
остаётся отдельным. Разделение сохраняет данные, а не создаёт новые сущности.

**Приёмка:** предмет с обоими компонентами показывает два различимых назначения;
изменение Custom name сохраняет Item name и наоборот. Обычный предмет с одним
именем не получает лишнее второе поле или принудительную синхронизацию.

Источники: [одинаковый заголовок](../../Modules/Engine/Document/Sources/NBTProperties.swift#L128),
[обход компонентов](../../Modules/Engine/Document/Sources/NBTProperties.swift#L205),
[ограниченное различение имён в форме](../../Modules/UI/DataUI/Sources/NBTPropertiesPanel.swift#L132),
[существующая проверка одного имени](../../Modules/Features/DataEditing/Tests/NBTPropertiesInputTests.swift#L62).

## 44 — Preview removal в Issues не работает при режиме Immediate

**Разрыв:** явный запрос предпросмотра записи подчинён режиму обычных правок,
хотя удаление карантина принимает только заранее показанную подготовку.

**Сценарий:** включить Immediate, открыть Issues с нечитаемой записью и нажать
Preview removal. Кнопка доступна, но вместо предложения удаления выполняется
отказ «This record preview is no longer current». Предпросмотра, который можно
принять или отменить, человек не получает.

**Путь:** `QuarantineRecordsPanel` всегда вызывает
`editing.acceptProposal(.quarantineRemoval(entry))`. `acceptProposal` передаёт
`brushModel.applyImmediately` в общий `submit`. В Immediate тот сразу вызывает
`commit` без поколения подготовки. Ветка quarantineRemoval справедливо требует
`preparedEdit(generation:)` и отказывает, когда показанной подготовки нет.
Её создание находится исключительно в `EditingPreview.updatePreviewGeometry`,
куда путь Immediate не попадает.

**Контрпроверка:** это не немедленное удаление: защитная проверка не позволяет
изменить запись без подготовки. В обычном Preview путь работает; существующие
QuarantineWorkflowTests проверяют его без включения Immediate. Контракт 0051
отдельно требует Preview removal и приёмки только показанной подготовки.
Доступность кнопки проверяет занятость и текущий Preview, но не запрещает Immediate.

**Граница:** явная команда Preview removal создаёт Preview независимо от режима
обычных правок. Apply сохраняет нынешнюю проверку digest и точной подготовки;
не обходить её ради поддержки Immediate и не вводить второй механизм удаления.

**Приёмка:** в обоих режимах Preview removal оставляет запись и историю прежними
до Apply; Cancel ничего не удаляет. Apply принимает именно показанную запись,
Undo восстанавливает исходные байты. Обычные инструменты сохраняют свой режим.

Источники: [кнопка Issues](../../Modules/Shell/Sources/App/QuarantineRecordsPanel.swift#L113),
[подстановка режима](../../Modules/Features/Editing/Sources/EditingSession.swift#L1492),
[ветвление submit](../../Modules/Features/Editing/Sources/EditingSession.swift#L706),
[защищённая приёмка](../../Modules/Features/Editing/Sources/EditingSession.swift#L738),
[подготовка Preview](../../Modules/Features/Editing/Sources/EditingPreview.swift#L82),
[контракт](../decisions/0051-world-record-quarantine.md).

## 45 — Frame selection вписывает клетку сущности вместо самой сущности

**Разрыв:** адрес хранения/выбора объекта подменяет его видимый объём в команде
кадровки. Другой вход к той же цели уже использует настоящий размер.

**Сценарий:** выбрать ghast на открытом месте и нажать Frame selection / F.
Камера рассчитывается для одной клетки у сохранённой позиции. Из Search команда
Go to result для того же ghast рассчитывает кадр по его EntityBounds — 4×4 блока.
У большой сущности эти команды дают принципиально разный масштаб и центр.

**Путь:** `EditingSession.select(entity)` намеренно задаёт A=B клетке Pos:
это адрес выбранного экземпляра, а не его размеры. `DocumentSession.frameSelection`
отдельно обрабатывает игрока, затем берёт preview/virtual/group/selection и для
обычной сущности получает именно эту клетку. `frame` и `SelectionFraming.candidates`
используют переданный box для центра и дистанции; selectedShape/EntityBounds там
не подставляются. Напротив, `goToObject(entity:)` явно строит box из EntityBounds.

**Контрпроверка:** для региона A/B и блока такой box корректен; группа уже имеет
свои bounds, игрок направлен в отдельную ветку. Ошибка относится к обычному
индивидуальному выбору сущности, а не ко всем командам камеры. Размер ghast 4×4
задан самим текущим EntityBounds; предположение о внешней игровой версии не нужно.
Наведение и рамка могут знать selectedShape, но это не меняет вход расчёта камеры.

**Граница:** Frame получает объём выбранной цели у её владельца и использует общий
расчёт видимости/кадра. Адрес выбора остаётся адресом; не раздувать A/B ради камеры
и не менять тем самым область Copy/Erase или данные экземпляра.

**Приёмка:** F и переход к одному ghast учитывают его полный объём и оставляют
данные прежними. Проверить также высокую сущность, прикреплённый объект, группу,
обычный блок и регион; их самостоятельные области выбора сохраняются.

Источники: [адрес выбора](../../Modules/Features/Editing/Sources/EditingSelection.swift#L183),
[Frame selection](../../Modules/Shell/Sources/App/DocumentSession.swift#L1159),
[расчёт кандидатов](../../Modules/Engine/Meshing/Sources/SelectionFraming.swift#L69),
[другой вход с размерами](../../Modules/Shell/Sources/App/DocumentSession.swift#L1382),
[известные размеры](../../Modules/Engine/Voxel/Sources/EntityBounds.swift#L15),
[доступная команда](../../Modules/Shell/Sources/App/WorkspaceInspector.swift#L366).

## 46 — Справка учит отменять Preview через Undo принятых данных

**Разрыв:** отмена текущего предложения и откат уже принятого изменения описаны
как одна команда, хотя нынешняя история намеренно разделяет их.

**Сценарий:** принять правку A, подготовить Preview B, открыть Help → Controls and
keys и следовать строке «Undo / Redo; Cancel while a preview is open». Человек
нажимает ⌘Z, чтобы только отказаться от B. Команда также откатывает принятую A.
Если принятой истории нет, она вообще не служит Cancel для B.

**Путь:** `ControlsSheet.groups` содержит это прямое указание. Действующие hints
`EditorCommand` отдельно называют Undo возвратом принятой правки и Cancel отказом
от Preview. `EditingSession.canNavigateHistory` допускает обычный готовый Preview;
`navigateHistory` сначала выполняет настоящий переход по данным и снимает Preview
после успеха. Отсутствие шага возвращает управление без снятия предложения.
`WorkbenchRegressionTests` прямо проверяет откат блоков и движение курсора истории
при открытом Preview, а не только Cancel.

**Контрпроверка:** новое поведение истории соответствует действующему канону;
менять его на старую подсказку нельзя. Нативное текстовое Undo также имеет своего
владельца и сохраняет Preview сцены. Ошибка находится в доступной общей справке,
а не в необходимости добавить ещё одну кнопку отмены или второй Undo.

**Граница:** справка объясняет раздельно Cancel предложения и Undo/Redo принятых
данных, с оговоркой о фокусе текстового поля. Её описание должно соответствовать
общей команде. Это самостоятельное опасное смешение Undo/Cancel; пункт 36 касается
инструкций о выборе операции и области после Surface/Exposed.

**Приёмка:** по справке человек отказывается от B через Cancel и сохраняет A;
Undo A продолжает менять данные и курсор истории. Справка не обещает отмену
Preview через пустую историю и не приписывает текстовому Undo историю документа.

Источники: [ошибочная инструкция](../../Modules/Shell/Sources/App/WorkspaceSheets.swift#L106),
[разделение команд](../../Modules/Shell/Sources/App/EditorCommand.swift#L96),
[реальный переход](../../Modules/Features/Editing/Sources/EditingSession.swift#L851),
[проверка принятой правки](../../Modules/Shell/Tests/WorkbenchRegressionTests.swift#L100),
[действующий контракт](../product/editing.md).

## 47 — Поиск игрока в backup смешан со способом хранения текущего профиля

**Разрыв:** место записи назначения — level.dat или отдельный UUID-файл —
используется как правило поиска того же игрока в независимом источнике.

**Сценарий:** текущий профиль с подтверждённым UUID U находится в Data.Player
файла level.dat. Выбрать Restore inventory и папку backup другого сохранения,
где тот же U и та же версия лежат в playerdata/U.dat, а level.dat содержит только
метаданные мира. Выбор конкретного U.dat допустим; выбор всей папки отказывает
«The backup has no readable player profile», хотя подходящий профиль в ней есть.
В ZIP с тем же содержимым возникает тот же разрыв.

**Путь:** `PlayerBackup.profilePaths(player)` выбирает только level.dat/_old при
`player.nested`, иначе только два каталога UUID-файлов. Этот признак относится
к текущему PlayerData, не к backup. Папка берёт первый существующий путь из этого
списка; ZIP перебирает тот же список под корнем мира. `decode` при прямом выборе
файла уже независимо распознаёт его раскладку, проверяет совпадение DataVersion
и подтверждённого UUID и не требует одинакового nested у источника и назначения.
Обратное сочетание — отдельный текущий профиль и backup в Data.Player — также
не обнаруживается через папку.

**Контрпроверка:** это не запрос разрешить перенос между неизвестными схемами или
игроками: UUID и версия в сценарии совпадают, а тот же файл поддержан прямым входом.
Контракт явно предлагает папку мира и ZIP, с проверками версии/UUID. Нынешний тест
перебирает nested=true/false, но источник и назначение в каждой итерации имеют
одинаковую раскладку; перекрёстного сценария нет. Профиль без подтверждённой
идентичности не должен получать догадку о том, кто его владелец.

**Граница:** искать подтверждённого игрока по его идентичности в поддержанных
раскладках выбранного backup. Формат записи назначения остаётся своим. При
нескольких различающихся подходящих записях нужен явный выбор, а не молчаливая
подмена источника; ошибки и проверки UUID/версии не ослабляются.

**Приёмка:** оба перекрёстных сочетания дают одинаковую подтверждённую Inventory
при выборе файла и папки/ZIP. Другой UUID, другая версия, повреждённая или
неоднозначная запись не изменяют текущий профиль и его незавершённый ввод.

Источники: [предложенные источники](../../Modules/Features/DataEditing/Composition/PlayerEditing.swift#L78),
[папка, ZIP и выбор пути](../../Modules/Engine/WorldFiles/Sources/PlayerBackup.swift#L7),
[раскладка назначения как фильтр](../../Modules/Engine/WorldFiles/Sources/PlayerBackup.swift#L34),
[независимая проверка файла](../../Modules/Engine/WorldFiles/Sources/PlayerBackup.swift#L38),
[покрытие одной раскладки](../../Modules/Engine/WorldFiles/Tests/PlayerBackupTests.swift#L56),
[контракт источников](../product/data-and-individual.md).

## 48 — Reset fields внутри Item data сбрасывает невидимые свойства владельца

**Разрыв:** локальная форма одного предмета использует общую область сброса всех
свойств активного объекта. Визуальная область и адресат команды не совпадают.

**Сценарий:** у выбранного игрока изменить Health в Properties, не принимать ввод.
Перейти в Inventory и кнопкой Item data открыть данные уже выбранного непустого
слота. Внутри свойств предмета появляется Reset fields даже без изменений его
полей. Нажатие удаляет и невидимый в этой форме ввод Health.

**Путь:** Properties игрока и его InventoryGridPanel получают один
`players.propertyInput(for: id)`. Кнопка Item data непосредственно переключает
`detailsShown`; она не принимает Health. Внутренний `NBTPropertiesPanel` передаёт
focusPath предмета, и `NBTProperties.read` строит только поля этого узла. Но
показ Reset fields проверяет глобальный `input.hasChanges`, а нажатие вызывает
`input.discard()`, который очищает весь edits без фильтра пути. `refresh` меняет
показанные fields, сохраняя edits, поэтому скрытая правка действительно существует.

**Контрпроверка:** общий ввод для одной операции и сохранность между вкладками
нужны по канону. В полной форме объекта общий сброс может быть уместен. Ошибка
возникает в ограниченном Item data, где команда не сообщает о правках за пределами
показанного предмета. Это не конфликт при Apply из пункта 30: здесь приёмка вообще
не запускается, а явный сброс уничтожает невидимый ввод другого подузла.

**Граница:** сброс в форме предмета ограничен её путём, либо глобальный сброс
показан и назван у общего владельца с явной областью. Не создавать независимые
черновики предметов/игрока и не разрывать общую приёмку ради локальной кнопки.

**Приёмка:** при несохранённом вводе Health и имени предмета локальный Reset
предмета сохраняет Health; глобальный сброс при его наличии явно охватывает оба.
При отсутствии изменений в показанном подузле форма не выдаёт чужие изменения
за собственные. Принятые данные и Undo остаются прежними.

Источники: [один ввод свойств игрока](../../Modules/Features/DataEditing/Sources/PlayerInventoryInput.swift#L26),
[передача в Inventory](../../Modules/Features/DataEditing/Composition/DataWorkspace.swift#L499),
[локальный вход Item data](../../Modules/UI/DataUI/Sources/InventoryGridPanel.swift#L187),
[показ только предмета](../../Modules/Engine/Document/Sources/NBTProperties.swift#L212),
[общий сброс в локальной форме](../../Modules/UI/DataUI/Sources/NBTPropertiesPanel.swift#L71),
[очистка всех edits](../../Modules/Features/DataEditing/Sources/NBTPropertiesInputSession.swift#L137).

## 49 — Connected blocks скрывает обязательное совпадение полного block state

**Разрыв:** геометрическая связность названа полным смыслом команды, хотя её
результат также ограничен точным состоянием исходного блока. Человек не видит
второй критерий ни в параметрах, ни в объяснении команды.

**Сценарий:** внутри A/B лежат два соседних oak_log с axis=x и axis=y. A стоит
на первом. Connected blocks / Volume выбирает только первый, хотя блоки
соприкасаются гранью и имеют один material ID. Для массива состояний, различающихся
менее заметными свойствами, причина остановки тем более неочевидна.

**Путь:** `SelectionToolsPanel` обещает «Select connected blocks from corner A
inside the current region»; в форме есть Volume/Plane и ось. `selectConnected`
передаёт только начальную точку, box и плоскость. `BlockClipboard.connected`
снимает target через `state(local)` и допускает в очередь только соседей, у которых
полный BlockState равен target. Это не сравнение одного ID и не связный объём
любых занятых блоков. Статус сообщает только число «connected blocks inside the box».

**Контрпроверка:** точное flood fill — полезная самостоятельная семантика; само
равенство состояний не объявляется ошибкой. Старое предложение ground-and-foliage
верно описывает этот существующий предел, но такое объяснение не находится
в действующем управлении. Нельзя молча расширить выбор на всю постройку или
создать рядом ещё одну почти одинаковую главную команду. Пункт 08 касается
последующего пересечения масок; здесь разрыв возникает уже при определении связности.

**Граница:** одна команда явно показывает критерий совпадения и исходное состояние
в A. Как минимум название/hint объясняют текущий exact-state результат. Если
потребуется выбор material/occupied, это понятный параметр той же задачи с явными
гарантиями; аудит не принимает такое расширение автоматически.

**Приёмка:** до запуска понятно, почему axis=y не входит в exact-state группу
axis=x. Volume и Plane используют и объясняют один критерий; ось ограничивает
геометрию, а не неявно переключает материал. Команда по-прежнему меняет только выбор.

Источники: [доступная форма и hint](../../Modules/Features/Editing/Composition/SelectionEditor.swift#L49),
[запуск команды](../../Modules/Features/Editing/Sources/EditingSession.swift#L1185),
[точное равенство состояний](../../Modules/Engine/Voxel/Sources/SelectionTools.swift#L41),
[ранее описанный предел](../proposals/ground-and-foliage.md),
[действующие режимы](../product/selection-and-inspection.md#режимы-выбора-unify28).

## 50 — Save player проверяет прежнюю DataVersion вместо записываемого заголовка

**Разрыв:** неизменный контекст прочитанного файла используется как доказательство
версии нового содержимого, хотя Raw NBT позволяет менять сам заголовок схемы.

**Сценарий:** открыть отдельный playerdata/U.dat с DataVersion=3955, в Raw NBT
изменить только верхний DataVersion на 4786, оставить корректный Pos и нажать
Save player. Проверка поддержанной версии проходит по 3955, но файл записывается
с 4786. После повторного чтения это уже неподдержанный профиль.

**Путь:** Raw NBT связан с `players.text`; его setter проверяет canSave исходного
PlayerData и не ограничивает заголовок. `PlayerData.replacing` сохраняет прежний
dataVersion независимо от переданного NBT. Стандартный writer PlayerSession
декодирует изменённый текст и вызывает `PlayerStorage.save(player, updated)`.
Тот проверяет только `value.dataVersion`, compound и Pos, затем для отдельного
профиля записывает `saved = updated`. DataVersion фактического записываемого root
с прежним контекстом не сверяется. Возвращаемый savedPlayer также получает старое
значение dataVersion до последующего чтения.

**Контрпроверка:** сценарий касается отдельного .dat, где DataVersion входит
в редактируемый root. У Data.Player внутри level.dat внешний заголовок не находится
в тексте профиля; одинакового обхода в этом входе не заявляем. Произвольные чужие
поля Raw должны сохраняться, но заголовок схемы определяет допуск записи и не
является просто пользовательским custom-полем. Контракт Save world/player
разрешает только проверенную схему JavaWriteSupport. Отсутствие общей валидации
всех игровых полей здесь не обсуждается: доказан конкретный обход проверки версии.
Это отличается от пункта 06, где Move принимает изначально read-only профиль.

**Граница:** перед записью проверять эффективную версию именно сохраняемого
контейнера и её согласованность с контекстом/схемой данных. Обычное редактирование
заголовка не становится преобразованием версии. При отказе сохранить текущий
ввод, исходные байты и baseline; не молча возвращать старый заголовок и не расширять
поддержку новых версий без отдельного подтверждённого пути.

**Приёмка:** замена, удаление или неверный тип действующего заголовка не обходят
проверку Save и не меняют файл до явного корректного решения. Неизменный 3955
сохраняется обычным путём; неподдержанный исходник остаётся read-only; чужие поля
и вариант Data.Player в level.dat сохраняются без ложного применения этой проверки.

Источники: [Raw и binding](../../Modules/Features/DataEditing/Composition/DataWorkspace.swift#L421),
[неизменный контекст версии](../../Modules/Engine/WorldModel/Sources/PlayerData.swift#L23),
[writer текущего текста](../../Modules/Features/DataEditing/Sources/PlayerSession.swift#L90),
[проверка прежнего значения и запись updated](../../Modules/Engine/WorldFiles/Sources/PlayerStorage.swift#L140),
[разрешённые версии](../../Modules/Engine/Minecraft/Sources/JavaWriteSupport.swift#L5),
[гарантия записи](../product/save-and-export/contracts-1.md).

## Не включённые кандидаты и границы

- Несколько вкладок одних данных и короткие входы в одну команду сами по себе
  не являются дублями. Для включения нужен конкретный разрыв смысла или поведения.
- Условия прежних черновиков не восстанавливаются как рекомендации после
  [NO-DRAFTS27](../decisions/0768-no-separate-drafts.md).
- Кандидат «World effects нельзя выбрать в Search» отвергнут:
  `ObjectSearchPanel.openCatalog` явно переводит этот каталог в `kind: entity`
  и фильтрует эффекты. Проверка только `chooseSearchTarget` без этого перехода
  дала бы ложную находку.
- Два представления статуса существа пока не считаются дублем: компактный осмотр
  и полные сведения могут иметь разные роли. Нужна отдельная конкретная ошибка,
  а не совпадение показанного Health или одинакового исходного NBT.
- Add block data у блочного шаблона не включён: текущий доступный вход отдельной
  копии идёт из инвентаря для item. Вызовы выбора block-template найдены в тестах,
  но достижимого пользовательского входа для этого кандидата не подтверждено.
- Ввод Size при Trim contents не удаляет содержимое немедленно: accepting=true
  вызывает Apply только при removesContents=false. Разрушительный результат ждёт
  явного Apply; кандидат противоположного поведения отвергнут.
- Разные 6/26 соседей в анализе и фильтре частей имеют явное объяснение в
  действующем руководстве. Их не следует автоматически делать одним алгоритмом.
- Seed купола действительно участвует в шуме clearance. Проверка одного общего
  поля формы без чтения GeneratedDome дала бы ложное обвинение в пустом параметре.
- Проверка версии backup существует в PlayerBackup.decode. Пункт 47 относится
  к обнаружению источника, а не к отсутствию проверки версии восстановления.
- Имя документа после первого Save обновляет savedStructure callback. Кандидат
  о вечном заголовке New structure отвергнут после проверки полного пути сохранения.
- NBTCompound уже использует точную Unicode-идентичность ключей и имеет целевые
  round-trip проверки; обычное поведение словаря Swift нельзя приписывать ему без
  чтения собственного владельца.

## Проверка отчёта

50 последовательных пунктов без повторяющихся номеров; 239 локальных ссылок
проверены на существование файлов и диапазоны строк, Markdown-якоря сверены.
Исправления приложения, сборки, тестовые прогоны, запись миров и живая проверка
окон в этом блоке не выполнялись. Отчёт не объявляет весь продукт проверенным.

Срез 27.11.2026: HEAD рабочего дерева
`74cbb1ce89c77413363a98ca8d5ca8c721934a0e`; дерево содержит параллельные изменения.
Агрегат SHA-256 102 файлов Modules, на которые ссылается отчёт:
`a0cc0f036725eb9f3ff94f0eb3cf82e039f556161c4cd22f870e82416bca87e4`.
Вычисление: отсортировать уникальные относительные пути, для каждого соединить
UTF-8 пути, NUL, hex SHA-256 фактических байтов и LF; SHA-256 полученного потока.
Это снимок ссылочных файлов, а не всего дерева и не результат запуска сценариев.

## Исправления SEM34

28.11.2026: исправления 01–50 завершены и проверены в Debug и ASan; quick пройден.
Исторический снимок аудита выше сохраняется; итоговый снимок и результаты
относятся к решению 0776.
Уточнения 11/18/19/25 и границы полезных функций перечислены в нём. Проверки
покрывают атомарную приёмку, чистый Preview, адресата/область поиска, защиту Save,
транзакцию Jigsaw, пассажирский Erase, переходы Wiki/Isolate и независимый clipboard.
