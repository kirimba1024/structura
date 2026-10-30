# 0351. Общие инструменты и самостоятельный вход в Isolate

UI30-14/23/24: вход в комнату и копирование выделения — разные действия.
Isolate открывает сохранённую комнату либо пустую локальную структуру 16³ без
файловой записи. Copy to Isolate явно захватывает выбранный экземпляр/регион;
замена прежней комнаты проходит существующий Save/Don't Save/Cancel.

Isolate и Jigsaw стоят рядом с выбором измерения. Общие Select/Paint/Erase/Terrain
работают в текущем документе комнаты, сохраняя выделение. Пустой Jigsaw сначала
требует открыть часть. Отдельные Build in isolation и копия ряда инструментов
убраны; Still/Idle/Hurt остаются в группе выбранной модели.

Esc сначала отменяет незавершённую правку, затем возвращает в предыдущий документ.
Принятая работа, камера и выделение комнаты сохраняются. Пустая комната принимает
буфер источника; Paste и Import используют обычную подготовку размещения/Undo.
Мир-источник и его история не меняются.

Проверки: EmptyIsolateTests, IsolateResumeTests, IsolatedStructureTests,
IsolateWorkspaceTests, IsolatedWorkspaceChromeTests, JigsawRoomTests,
WorkspaceEditorModeTests, PlacementIsolationTests и затронутые InterfaceTests.
Debug/Release: по 27 пакетных + 74 hosted, без пропусков, один неизменный снимок.
Команды, PID, SHA-256 и границы — [компактный итог](../../measurements/ui30-2026-10-30.json).
