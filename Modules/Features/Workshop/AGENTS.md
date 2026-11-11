# Workshop

Коллекция самостоятельных структур: список файлов, фильтры, отметки и bounded preview.
Sources не знают GUI/Metal и DocumentSession; Composition компилируется Shell.
Сканирование читает только файловую metadata; NBT и геометрия — по видимому demand.
Один worker, страница 60, кэш 64 статичных 128² изображений. Raster/CGImage имеют разные владельцы.
Поиск следующего превью ограничен текущей страницей. Принятые материалы передают до 128 предупреждений в Issues без повторов; изменение только предупреждений сохраняет готовые изображения.
Отметки живут отдельно от структур; версия и конфликт проверяются до atomic publish под file lock.
Занятый lock возвращает отказ без ожидания; отметки остаются прежними, повтор доступен. Принятая запись завершается под lock без отмены.
Открытие и Save используют прежнюю StructureWorkshop/Document цепочку, без записи при просмотре.
Composition хранит Isolate и read-only сцену Jigsaw; возврат/resume сохраняют их роль.
Jigsaw не создаёт редактируемую часть и не становится адресатом Save.
Неизвестная схема/ошибка/лимит видны; отсутствие thumbnail не мешает открыть структуру.

Проверки: ./dev test Workshop StructureCollectionWorkflowTests WorkshopTerrainActivityTests IsolatedStructureTests.
Измерения 100/1000 и границы: docs/decisions/0277-structure-collection.md.
