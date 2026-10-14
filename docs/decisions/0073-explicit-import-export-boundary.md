# 0073 Явные входы Import и Export

EditingFileRequest передаёт оболочке только цель выбора файла. WorkspaceFiles
создаёт нативный диалог; Editing получает URL и выполняет прежние операции
Formats/ModelExport вне GUI. Те же методы принимают явный путь без выбора файла.
Общего сервиса диалогов в модели редактирования больше нет.

Выбор принадлежит LatestTask и исходному clipboard/выделению. Cancel, retirement
и смена цели отвергают поздний путь до записи; уже принятый экспорт завершается.
Типы и чужие NBT-поля проходят прежний форматный маршрут, первый Save сохраняет
свой контракт. Проверки — EditingFileWorkflowTests, WindowDialogsTests,
ClipboardLifetimeTests, ExportPublicationTests и соседний контур Open/Save/exit.

Debug/Release/ASan: по 152 passed без пропусков на одном снимке —
[прогоны](../../measurements/import-export-boundary-2026-10-14.json).
