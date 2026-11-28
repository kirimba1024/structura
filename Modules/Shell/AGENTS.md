# Shell

AppSession/DocumentSession, окно, ввод, меню, связывание возможностей. Тяжёлые операции остаются у владельцев. Переход из crash report к данным ждёт выбор без контура и проверяет выбранную сущность.
WorkspaceWindowToolbar отключает общую подложку custom items через isBordered; отдельные контролы и системный overflow сохраняются.
MetalViewport передаёт кадру generation и наличие подготовленной команды именно разрешённого Preview; History и временный trackpad-поворот не наследуют метки другой правки. CameraEnvironment сохраняет готовую среду до замены; revision принятой колонки наблюдается frameActivity и ключом фонового кадра. Busy блокирует ввод контролов, сохраняя проекцию их мировой цели по текущей камере и bounds. Готовность эффектов кадра обновляет cadence только своего renderer; revision EffectPlayback наблюдаем и входит в ключ фона.
SelectionCornerLabels, кнопка и линия Selection actions читают presentedPreview, как гизма; ожидание не меняет A/B и привязку, Cancel возвращает исходную цель ([0651](../../docs/decisions/0651-corner-labels-follow-the-published-placement.md), [0657](../../docs/decisions/0657-selection-actions-follow-presented-preview.md)).
EditorHistoryContext проверяет готовность ввода без записи UI; нативный мост оставляет Undo текста полю. EditorCommand владеет разрешением и причиной отказа; меню, кнопки и клавиши идут через DocumentSession.
EditorSaveFeedback вычисляет несохранённое, прогресс и предупреждение для текущего saveOwner; Preview не становится dirty документа, а Save player не получает состояние записи мира.
WorkspaceCommandContext различает документ и read-only Jigsaw; общий EditorCommand и WorkspaceCommand отвергают правки просмотра, включая старые меню. Jigsaw не имеет адресата Save.
DocumentRole неизменен и задаёт document/isolate/jigsaw. Общая DocumentWorkspace хранит данные, renderer и доставку; Jigsaw не создаёт EditingSession. Границы, материалы, камера и готовность сцены доступны без редактора; мир и Isolate добавляют операции.
WorkspaceDestination хранит экран; PointerTool принадлежит EditingBrushModel. Shell меняет инструмент через choosePointerTool у EditingSession; навигация помнит возврат. Другой инструмент из Fly отменяет Preview, тот же сохраняет; поколения отклоняют поздний ввод. releaseInput(preservingPreview:) сохраняет готовый показ и закрепление копии; окно выхода использует эту приостановку, незаконченный жест отменяется.
MetalViewport.handleWorkspaceKey допускает только keyDown вне native text, без Command/Control/Option; Shift+grave включает Fly лишь при доступном вводе сцены. Монитор и прямой ввод используют одно правило.
NativeTextUndo связывает клавиатуру и меню с undo manager текущего текстового редактора; недостающее уведомление синхронизирует binding без дубля. Монитор поглощает локальный Undo/Redo даже при пустой текстовой истории; устаревший пункт меню не меняет прежнее поле.
WorkspaceFiles владеет выбором пути Import/Export и возвращает URL; файловые операции остаются в Editing.
Import сохраняет текущий инструмент и Preview до готовности StampPlacement; затем проверяет workspace/scene input и вызывает beginPaintPlacement. Чтение и незавершённый выбор файла блокируют правку сцены, не блокируя принятую запись Save.
Paint-каталог проверяет шаблон по выбранным материалам; смена редактора, навигации или владельца ресурсов отклоняет запоздалый результат и ошибку.
PaintWorkspace владеет всей формой Paint: каталог сверху, содержимое и параметры под ним. Dock размещает готовый контекст без отдельной шапки материала и обратного расчёта его высоты.
Compass использует toggle у FlightCamera.align: повтор по уже выровненной оси меняет сторону по текущему forward; обычный align остаётся идемпотентным.
Open сначала получает DocumentContent, затем готовит сцену; ошибка/Cancel сохраняют прежнюю мастерскую. DocumentOpenRequest владеет этапом, ошибкой, прогрессом и задачами своего Open/Retry; общий generation остаётся у DocumentSession.
Info читает текущий экземпляр отдельно от Wiki; SelectionInspectorTarget отклоняет старое имя. DataEditorContext фиксирует request/редактор/поколение для всех вкладок.
DocumentWorkspace освобождает CPU/GPU при замене и shutdown; после быстрого retirement полный запрос дожидается того же принятого Save и единственного завершения рендера. DataEditorWork управляет NBT-preview и приёмкой; смена контекста отклоняет поздний результат.
DocumentSession.shutdown дожидается принятых сохранений PlayerSession при обеих политиках drainRendering; поздняя запись не публикуется в закрытый сеанс.
CancellationError при подтверждении закрытия оставляет документ открытым; ошибка и второй error sheet для штатной отмены не создаются.
Isolate захватывает read-only снимок в самостоятельную локальную структуру со своими Undo и Save; исходный документ и его камера сохраняются. StructureWorkshop хранит Isolate и read-only сборку Jigsaw с отдельными адресами возврата; замена Isolate проверяет Save/Don’t Save/Cancel. Новая структура создаётся в памяти, существующая открывается через openForEditing; размещение копии выполняет placeInDocument. Пустой Jigsaw не показывает исходный viewport; его команды меняют только просмотр и запрос генератору.
ScenePlayerSession владеет подготовкой, публикацией и отменой модели игрока; DocumentSession передаёт текущий редактор и renderer.
Move/Restore игрока принимается через DataEditorWork сеанса; форма хранит ввод и показывает результат, а смена источника отклоняет позднюю работу.
WikiSession хранит типизированный адрес, историю и прокрутку без вложенного Details; чтение Assets идёт через WorkPool.inventory, смена документа отклоняет поздние ответы. WikiModelSession получает готовый SelectionModel из Analysis.ResourcePreview и передаёт общему canvas через собственный ModelPresentation без WorldDocument; WikiResourceFacts читает тот же источник loot и открывает точный item.
openReferenceResource закрывает только свой reference-sheet после canChangeEditorMode(from:) и передаёт точные ID/kind в прежний WikiSession. Книга и добыча используют одну команду; занятый редактор и поздний вызов другого sheet отклоняются ([0648](../../docs/decisions/0648-reference-book-opens-the-typed-local-resource.md)).
DocumentAtlas связывает Atlas с сохранённым миром, возвратом и проверяемой точкой; Launcher направляет worker до NSApplication.

Перед изменением: [контракт](../../docs/product/README.md), [проверки](../../docs/dev.md).
Для видимого поведения: [общие UI-каноны](../../docs/ui.md), [окно и ввод](../../docs/ui/workspace.md); остальные темы — по задаче.
Из корня: `./dev map Shell`; тесты — `./dev test opening editing save NavigationRegressionTests`. Память Preview с готовым R512/картой — PreviewWorkingSetMeasurementsTests, [0653](../../docs/decisions/0653-preview-working-set-in-a-loaded-r512-world.md).
Подробности и открытые находки: [долг](../../docs/debt.md).

DocumentCatalog готовит владельцев миров и недавние пути вне GUI; устаревший ответ не перезаписывает новые настройки. Locate заменяет старый ярлык после успешного Open, а отмена/отказ сохраняют его.

AppSession владеет одним ClipboardSnapshot и порядком Copy; DocumentSession связывает успешную публикацию и явное принятие копии при Paste. Параметры Paint остаются у документа. WindowDialogs.child наследует presenter/window, сохраняя собственный pending-запрос.
