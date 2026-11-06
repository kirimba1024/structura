# Shell

AppSession/DocumentSession, окно, ввод, меню, связывание возможностей. Тяжёлые операции остаются у владельцев.
EditorCommand владеет разрешением и причиной отказа; меню, кнопки и клавиши идут через DocumentSession.
WorkspaceCommandContext различает команды документа, Jigsaw-проекта и его части; вычисляется из текущей комнаты и принадлежности части, не заменяет адресата Save, экран или инструмент.
WorkspaceDestination хранит экран; текущий PointerTool принадлежит EditingBrushModel, навигация помнит инструмент для возврата. Только явные команды меняют режим, поколения ввода/навигации отклоняют поздние жесты и открытие.
WorkspaceFiles владеет выбором пути Import/Export и возвращает URL; файловые операции остаются в Editing.
Compass использует toggle у FlightCamera.align: повтор по уже выровненной оси меняет сторону по текущему forward; обычный align остаётся идемпотентным.
Open сначала получает DocumentContent, затем готовит сцену; ошибка/Cancel сохраняют прежнюю мастерскую.
DocumentWorkspace освобождает свои CPU/GPU-ресурсы при замене и shutdown; принятый Save завершается у своего источника. Подготовкой NBT-preview владеет DocumentSession, смена контекста отклоняет поздний результат.
Isolate захватывает read-only снимок в самостоятельную локальную структуру со своими Undo и Save; исходный документ и его камера сохраняются. StructureWorkshop хранит обычную структуру, Isolate и одну часть Jigsaw с отдельными адресами возврата; замена проверяет Save/Don’t Save/Cancel. Пустая Jigsaw-комната не показывает исходный viewport и не принимает его команды правки; её граф и меню принадлежат проекту.
ScenePlayerSession владеет подготовкой, публикацией и отменой модели игрока; DocumentSession передаёт текущий редактор и renderer.
WikiSession хранит типизированный адрес, историю и прокрутку; чтение Assets идёт через WorkPool.inventory, смена документа отклоняет поздние ответы.
DocumentAtlas связывает Atlas с сохранённым миром, возвратом и проверяемой точкой; Launcher направляет worker до NSApplication.

Перед изменением: [контракт](../../docs/product/README.md), [проверки](../../docs/dev.md).
Из корня: `./dev map Shell`; тесты — `./dev test opening editing save NavigationRegressionTests`.
Подробности и открытые находки: [долг](../../docs/debt.md).
