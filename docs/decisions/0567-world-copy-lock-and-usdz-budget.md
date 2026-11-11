# 0567. Блокировка копии мира и ранний бюджет USDZ

Статус: реализовано; AUD11-49–51 закрыты. [Проверка](../../measurements/world-copy-usdz-budget-2026-11-11.json), 11.11.2026.

Terrain-copy открывал session.lock отдельно от inventory. Закрытие handle после
хеширования снимало POSIX-lock всего процесса, хотя первый descriptor ещё был открыт.
Теперь один SessionLock держит descriptor и идентичность файла до проверки готовой
копии. Inventory читает его без повторного открытия/закрытия. Записи другого имени
с тем же inode отклоняются до копирования: FileManager.copyItem тоже мог бы снять
блокировку закрытием такого источника. Обычные hardlinks между другими файлами
допустимы. Общий менеджер блокировок и дополнительный обход мира не введены.

FileInput получил явный followingSymlinks с прежним true по умолчанию. Terrain-copy
выбирает false; O_NONBLOCK, O_CLOEXEC и проверка regular-file принадлежат общему
примитиву. FIFO не задерживает check, отменённый вход проверяется до открытия.
Отсутствующий lock допускается; оборванная ссылка не считается отсутствием.
Снимки обнаруживают появление, исчезновение или смену inode lock.

USDZ прежде проверял размер после записи всего USDA; заголовки и каталог ZIP
вообще не входили в проверку итогового лимита. ExportFile теперь проверяет остаток
перед добавлением UTF-8/бинарных байтов в буфер. SceneExport.usda передаёт предел
512 МиБ, ModelExport читает результат конвертации через BoundedFile. USDZArchive
сначала считает полный размер и позиции записей, затем делает CRC и собирает архив.
Порядок файлов, 64-байтное выравнивание и атомарная публикация сохраняются. Новый
потоковый ZIP и общий сервис бюджетов не нужны; OBJ/STL используют прежний writer
без отдельного прикладного предела.

Контракты уточнены в [Jigsaw](../product/jigsaw-structure-packs.md) и
[экспорте](../guide/batch.md). Это продолжает общий файловый вход 0555/0560,
не меняя SaveLease или отмену принятой записи. Семантика закрытия —
[Apple fcntl(2)](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/fcntl.2.html);
выравнивание — [OpenUSD](https://openusd.org/release/spec_usdz.html).

В общем Debug/ASan-прогоне 95c386 на неизменном снимке прошли 54 целевые проверки:
JigsawWorldCopyTests, JigsawRuntimeTests, BoundedFileTests, SaveLeaseInputTests,
ExportFileTests, USDZBudgetTests, CutoutExportTests, USDZPixelTextureTests,
OBJDestinationTests и ExportDirectoryPublicationTests. Один performance-тест
штатно пропущен; 13 добавленных проверок прошли. Отдельный повтор этого блока
не выполнялся; итоговый quick общий с соседними блоками и отражается в отчёте.
Блокировка проверена другим процессом; мир и архивы маленькие и временные.
Minecraft и окна этим блоком не запускались. Ранний отказ подтверждён границей
записанных байтов; время/FPS/RSS приложения не объявляются улучшенными.
