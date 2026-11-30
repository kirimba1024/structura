# WorldFiles

Anvil/Bedrock и файловые источники, реализации портов Document, Save и профили. Не решает спрос, LOD и показ. Байтовые кодеки принадлежат Formats.
Не зависит от Meshing/MapsCore; файловая запись работает с точными данными документа.
AnvilReader.documentDigest(terrain:entities:) задаёт одну версию исходника для Streaming, чтения документа и проверки конфликтов Save.
DocumentPersistence.checkSources проверяет весь stored-файл структуры bounded-чтением и SHA-256, затем версии колонок открытого immutable StructureSource; повторный разбор старого NBT не нужен. Новое, world и обе проверки FileWrite сохраняют свои пути. После независимого разбора нового файла prepare использует BlockClipboard.hasSameBlocks; проверки размера/DataVersion и точного NBT сохраняются.
AnvilReader читает готовность света по родному LightPopulated/isLightOn через native byte boolean; отсутствие не доверяет массивам и не создаёт известные тёмные секции.
WorldSavePlan удерживает исходный digest или отсутствие POI затронутой колонки; проверяет после подготовки файлов и до установки, даже без POI FileWrite. Повтор Save читает актуальные POI.
AnvilWriter сохраняет применимый scheduled tick по нынешнему Block/Fluid ID; свойства не сбрасывают ожидание. WorldSaveUpdates добавляет отсутствующие fluid ticks с тем же FluidKind.tickIdentifier.
WorldSavePlan проверяет digest прочитанного POI, включая отсутствие, после подготовки и перед установкой файлов; повтор Save заново рассчитывает изменения по актуальным POI.
AnvilReader и подготовка AnvilWriter отличают отсутствие региона от ошибки открытия;
оборванная ссылка и отказ доступа не создают пустой исходник. AnvilRegion читает
общий заголовок 8 KiB для columns и mapCatalog; ненулевой усечённый файл даёт ошибку,
нулевой остаётся пустым. Версия локального каталога использует размер/mtime того же
открытого файла; check прерывает обход регионов и записей без чтения chunk payload.
SaveLease принимает отсутствие session.lock, но отклоняет недоступный или не обычный
файл и оборванную ссылку. Игровой handle закрывается до локального замка документа;
отказ получения, release и deinit освобождают принадлежащие lease handles один раз.

Исходники — [Modules/Engine/WorldFiles/Sources](Sources).
Доступ package, зависимости заданы в Package.swift; внешний вход только Launcher.
StructureSource сохраняет исходный тип пустого blocks при нативной записи/экспорте; появившиеся записи используют compound. Strict SNBT проверяет фактическую потерю типа до публикации.
StructureSource.capture собирает весь принятый документ для Save и native batch, включая внешние деревья сущностей; выделение не заменяет этот путь. storageFile удерживает физическую цель Open для чтения, digest, lease и публикации; file сохраняет логическое имя и формат.
Ключи сохранённых baselines входят в capture: Undo после Trim/Save возвращает колонки, отсутствующие в уменьшенном файле, и повторный Save сохраняет их.
StructureSource и StructureConversion используют общий StructureContainer; чужое имя поля не меняет контейнер или обёртку записи.
Расширение разбирается в StructureFileFormat на входе операции; нативное сохранение и конверсия проверяют прочитанный контейнер, регион, палитру и версию отдельно от кодека.
Native-конверсия Java NBT передаёт компактные blocks в общий writer без восстановления полного дерева. SNBT проверяет потери типов до публикации; остальные форматы используют прежний fullRoot.
Native-копия Litematic проверяет содержимое каждого именованного региона полным reader до публикации исходного typed NBT, не собирая общий объём и сохраняя перекрытия.
Контракты — [архитектура](../../../docs/architecture.md), проверки — [разработка](../../../docs/dev.md).

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map WorldFiles`; тесты — `./dev test WorldFiles`. NativeWorldCorpusTests входит в fast через WorldFiles: настоящий 1.21.1-r3, точный NBT и Save/Undo/Reopen на одной маленькой временной копии, без Java.
Подробности и открытые находки: [долг](../../../docs/debt.md).

WorldLocations разрешает ярлыки через WorldDirectory/profileRoot и возвращает нормализованный порядок недавних миров; DIM и split-папки не создают дубли владельца. Поиск владельца заканчивается у корня пути, без ограничения глубины custom dimensions.

FragmentLibrary хранит точные clipboard/anchor/tags и legacy без миграции при чтении. FileCatalog перечисляет прямые входы лениво с отменой; общий бюджет native/legacy — 20 000, включая посторонние имена. Каталог проверяет только JSON и format/name/tags через bounded map без декодирования clipboard/NBT; запись ≤64 МиБ. Полная проверка payload/anchor остаётся у load/readStructure и востребованного preview.
readStructure сохраняет anchor записи; обычному файлу задаёт центр нижней грани, entity-only — ноль. Размещение и его свежесть принадлежат Editing/Shell.

PlayerStorage использует адрес каталога как ID документа, сохраняя UUID в NBT отдельно; Save проверяет неизменный фактический DataVersion. PlayerBackup ищет подтверждённый UUID в обеих раскладках, отличающиеся подходящие записи требуют выбора точного файла (SEM34).
