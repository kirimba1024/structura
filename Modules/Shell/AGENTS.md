# Shell

AppSession/DocumentSession, окно, ввод, меню, связывание возможностей. Тяжёлые операции остаются у владельцев.
EditorCommand владеет разрешением и причиной отказа; меню, кнопки и клавиши идут через DocumentSession.
WorkspaceDestination хранит экран и единственный активный PointerTool; только явные команды меняют режим, поколения ввода/навигации отклоняют поздние жесты и открытие.
WorkspaceFiles владеет выбором пути Import/Export и возвращает URL; файловые операции остаются в Editing.
Compass использует toggle у FlightCamera.align: повтор по уже выровненной оси меняет сторону по текущему forward; обычный align остаётся идемпотентным.
Open сначала получает DocumentContent, затем готовит сцену; ошибка/Cancel сохраняют прежнюю мастерскую.
Isolate/Expand сохраняют документ и историю; камера возвращается, геометрия освобождается. StructureWorkshop хранит один явно открытый редактор, замена проверяет Save/Don’t Save/Cancel.
ScenePlayerSession владеет подготовкой, публикацией и отменой модели игрока; DocumentSession передаёт текущий редактор и renderer.

Перед изменением: [контракт](../../docs/product/README.md), [проверки](../../docs/dev.md).
Из корня: `./dev map Shell`; тесты — `./dev test opening editing save NavigationRegressionTests`.
Подробности и открытые находки: [долг](../../docs/debt.md).
