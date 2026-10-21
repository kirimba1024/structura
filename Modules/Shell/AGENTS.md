# Shell

AppSession/DocumentSession, окно, ввод, меню, связывание возможностей. Тяжёлые операции остаются у владельцев.
EditorCommand владеет разрешением и причиной отказа; меню, кнопки и клавиши идут через DocumentSession.
WorkspaceDestination хранит выбранный экран; showWorkspace передаёт детализацию карте и сохраняет владельцев черновиков.
WorkspaceFiles владеет выбором пути Import/Export и возвращает URL; файловые операции остаются в Editing.
Compass использует toggle у FlightCamera.align: повтор по уже выровненной оси меняет сторону по текущему forward; обычный align остаётся идемпотентным.
Open сначала получает DocumentContent, затем готовит сцену; ошибка/Cancel сохраняют прежнюю мастерскую.

Перед изменением: [контракт](../../docs/product/README.md), [проверки](../../docs/dev.md).
Из корня: `./dev map Shell`; тесты — `./dev test opening editing save NavigationRegressionTests`.
Подробности и открытые находки: [долг](../../docs/debt.md).
