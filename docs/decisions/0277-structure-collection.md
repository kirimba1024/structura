# 0277. Каталог личной коллекции структур

Дата: 2026-10-29. CAT28-01.

Structure collection доступна со старта и из Structure. Автор выбирает папку,
ищет по именам/подпапкам, фильтрует формат и review, сортирует; Good / Needs fix
взаимоисключаемы, In pack независим. Отметки принадлежат относительному пути
в выбранной коллекции и хранятся в Application Support отдельно от источников.
Неизвестная версия, повреждение и конфликт notes не затираются. Собственные
writers сериализуют digest-check и atomic publish file lock; произвольный внешний
writer может не соблюдать advisory lock. Режим без preferences явно temporary.

Workshop владеет индексом/отметками и подготовкой bitmap; существующий worker
StructureWorkshop передаётся явно, новых очередей нет. Shell — показом и
связью с существующей StructureWorkshop. Открытие карточки использует прежние
проверки Save/Don't Save/Cancel; Preview, Undo и Save остаются у одного документа.
Поколение коллекции отсекает позднее открытие после смены/отмены папки.
Общий sheet host остаётся в стабильном WorkshopContainer; Issues/Controls/Quit и
reference используют один WorkspaceSheetContent и активный DocumentSession.
Коллекция выключает scene input и document commands, сохраняя Open/New/Help и Back.

Сканирование читает только metadata, до 20000 записей/100000 посещений, с видимым
сообщением об ограничении/ошибках. Страница 60, видимый demand, один worker.
Кэш — 64×128² RGBA (4 MiB); Shell отдельно ограничивает 64 CGImage. Нет disk
thumbnail cache, eager NBT всех файлов или автоматической записи структур.
Preview ограничен 8 MiB входа/32 MiB decoded, 1M cells/1024 sections/65536 occupied, 64 entities
включая passengers/riding, 256 BE и 32768 faces. Превышение видно на карточке;
исходный файл доступен обычному Open. Общий SurfaceMesh получает явный бюджет.

Приёмка: metadata/filters/marks и bounded/cancel/stale, реальные static thumbnails
шести форматов,100/1000 → одна структура → Edit/Undo/Redo/Save → возврат; foreign
typed поля и остальные исходники проверяются. Offscreen layout не запускает окно.
Debug 911323 и Release add9b5: по 318 passed, один необязательный замер skipped,
все 19 новых методов passed. Один неизменный снимок
5085cba39d2b5de766ee4fa5b0119a1ad672b1cc479a92ecd25a5cfbe14eeb0e.
Команды/PID/логи, архив 1261 исходника, source/commit hashes, bitmap proof и
измерения — build/investigations/2026-10-29-structure-collection.
Release, 1000 файлов фикстуры 8×4×8: список 27 ms, первые 12 bitmap 7.9 ms,
warm 0.06 ms, открыть одну 5.3 ms, Save 13 ms; 12 RGBA занимают 768 KiB.
Одиночные описательные замеры; RSS включает редактор и общие ресурсы, не является
пиком операции или замером реальной пользовательской коллекции.

CAT28-02 vanilla Jigsaw-import и игровая приёмка остаются отдельными этапами.
