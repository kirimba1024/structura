# Workshop

Общая библиотека Structures: файлы выбранной папки и сохранённые копии с одним поиском, Open/Paste и bounded preview.
Sources не знают GUI/Metal и DocumentSession; Composition компилируется Shell.
Обычные файлы сканируются по metadata; FragmentLibrary читает JSON и format/name/tags сохранённых записей без декодирования clipboard/NBT. Полная проверка, NBT и геометрия preview — по видимому demand, Open или Paste.
Один worker, страница 60, кэш 64 статичных 128² изображений. Raster/CGImage имеют разные владельцы.
Поиск следующего превью ограничен текущей страницей. Shell публикует общие предупреждения материалов в Issues. Изменение только предупреждений сохраняет готовые изображения.
Отметки живут отдельно от структур; версия и конфликт проверяются до atomic publish под file lock.
Занятый lock возвращает отказ без ожидания; отметки остаются прежними, повтор доступен. Принятая запись завершается под lock без отмены.
StructureWorkshop владеет запросом Open с момента клика, отказом и Cancel. Retry получает актуальную карточку по адресу отказа. При недоступной папке сохраняются Saved copies и отдельная ошибка выбранной папки.
LibraryCopyInput удерживает показанный снимок clipboard и отдельные имя, теги и Anchor до Save. StructureWorkshop записывает этот ввод через FragmentLibrary.
Composition хранит Isolate и read-only сцену Jigsaw; возврат/resume сохраняют их роль и возобновляют прерванную подготовку Preview только активированного документа.
Jigsaw использует общую подготовленную сцену без EditingSession; камера, материалы и доставка независимы от правок. Редактируемая часть и адресат Save не создаются.
Неизвестная схема/ошибка/лимит видны; отсутствие thumbnail не мешает открыть структуру.

Проверки: ./dev test Workshop StructureCollectionWorkflowTests WorkshopTerrainActivityTests IsolatedStructureTests.
Измерения 100/1000 и границы: docs/decisions/0277-structure-collection.md.

New structure создаётся также с пустого старта без прежнего EditingSession; подготовка остаётся в памяти до первого Save и проверяет прежний контекст перед публикацией.

Isolate выделения проверяет зависимости Document и точный ввод. Защита правок заменяемого документа использует статус Document. Don't Save оставляет прежнюю комнату целой до готовой публикации.

[UNIFY27](../../../docs/decisions/0708-one-copy-shell-and-structure-library.md): прежние форматы, tags/anchor/omitted и отметки файлов сохраняются. Загрузка принадлежит Editing; библиотека проверяет свой контекст до публикации и запуска Paste.
Paste карточки и Paste file используют Editing.pasteStructure и его fileSelection; второго контроллера загрузки/установки нет. Файл получает центр нижней грани, сохранённая запись — свой anchor ([0714](../../../docs/decisions/0714-one-structure-paste-bounds-selection-and-properties.md)).

Сохранение готового общего clipboard принадлежит Structures и не требует EditingSession; принятый librarySave дожидается shutdown/выхода. Place захватывает весь документ через StructureSource.capture, включая внешние сущности (SEM34).
