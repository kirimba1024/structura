# Formats

NBT/SNBT, ZIP/LZ4 и самостоятельные форматы. Собственные таблицы версий/блоков и лицензия. Чтение мира и Save остаются в WorldFiles. ZIP получает bounded mapping обычного файла через FileIO до проверки своего формата; прежний предел <1 GiB и codec остаются у Formats.
StructureFileFormat задаёт шесть файловых вариантов и выбор кодека; контейнер внутри SNBT определяется по данным. load/decode/encodedRoot получают один формат вместо пары флагов. LitematicLayout сохраняет исходные typed pending ticks для Resize/Trim и Undo после Save; отдельный/именованный регион меняет рамку без потери знака и metadata. Составной документ сохраняет прежний путь расширения.

Исходники — [Modules/Engine/Formats/Sources](Sources).
Доступ package; зависимости — Package.swift, внешний вход — Launcher. Ресурсы — Bundle.module своего target; hosted-тесты используют bundle владельца.
Контракты — [архитектура](../../../docs/architecture.md), проверки — [разработка](../../../docs/dev.md).

ItemStackSchema выбирает новый count по версии, сохраняет NBT-тип и строгую очередность count/Count.
ObjectNames сохраняет прежний fallback числа для подписи и не служит валидацией. TextComponent.literalOnly возвращает raw при неподдержанном компоненте вместо частичного текста; прежний профиль plainText сохраняется. Общий ограниченный обход получает разрешённые content/children от потребителя; политика native-имён остаётся у Meshing.
JavaItemRegistry проверяет новые vanilla ID по полному native-реестру игры назначения отдельно от Count/count. Неизвестный реестр отклоняет каталог; существующие ID и явный mod/custom ввод сохраняются.
`./dev test Formats` — чистые проверки типов, чужих полей и переполнения без Launcher.
BinaryInputTests проверяют числовые byte orders, произвольные смещения и отказ без продвижения на усечённом буфере.
Пустые списки в Items/Inventory/EnderItems восстанавливаются по уникальному Slot,
чтобы сортировка/удаление не переносили типы чужих полей к другому предмету.
NBT/SNBT допускают 512 уровней; кодеки и восстановление типов обходят данные явным стеком. Размеры и число узлов ограничены отдельно; проверять настоящий worker.
SNBT выводит typed arrays ограниченными порциями с проверкой 64 MiB до добавления. NBTWriter.validate проверяет дерево и двоичные лимиты общим обходом без полного выходного Data; байты строк ограничены отдельно.
BlockCatalog вычисляет стабильный fingerprint данных при создании/декодировании для ключей производных ресурсов; порядок ключей JSON его не меняет.
JavaBlockReportTests сравнивает каталог 1.21.1 с независимым DataMain report из
Tests/Fixtures; expected не перегенерируется при сборке. Oracle 1.20.1/flags открыт.
JavaBlockRegistry.Schema валидирует новые свойства для подтверждённых 3700/3837/3955;
те же определения используются в JavaTranslation.upgrade, включая waterlogged.
Неизменные чужие свойства сохраняются, неполные старые схемы не считаются строгими.
JavaBlockEntityDefaults владеет точными versioned NBT defaults из локальных клиентов; BlockFill создаёт их до Preview/Apply, Paste сохраняет явные данные.
JavaBlockSupport хранит native luminance и motion-blocking в той же versioned маске, что solid и опоры; renderProperties возвращает три свойства одним lookup. Неподтверждённое состояние не становится нулевым источником или непроходимым блоком.
JavaBlockLight хранит versioned opacity, emission и точные маски native light-occlusion faces; извлечение проверяет их объединения самим клиентом. Неизвестные свойства и контекст не становятся прозрачным блоком.
JavaHorizontalConnections хранит native-маски заборов/панелей/решёток/стен по версии и форме опоры; стены учитывают верхний блок и стойку. Неизвестный или зависимый от контекста результат даёт явный отказ.
JavaStairConnections задаёт native inner/outer углы по facing/half и нужным соседям, сохраняя остальные свойства; неизвестный тип опоры даёт отказ.
JavaCircuitConnections/JavaRailConnections задают native side/up/none, концы/кривые/подъёмы и развилки по сохранённому сигналу для 3700/3837/3955; power/powered сохраняются, неизвестный контекст даёт отказ.
JavaChestConnections задаёт native placement/update обычного и trapped сундука для тех же трёх версий, сохраняя чужие свойства и воду.
Material Replace использует эти же схемы; MaterialBlockEntity проверяет перенос sign/hanging_sign/shulker_box/banner без изменения исходного NBT.
StructureContainer задаёт общий заголовок для Read/Save/конверсии и отвергает неоднозначность. StructureConversionLoss владеет путями потерь Java-контейнеров; StructureFormat.validateSelection — явными регионом/палитрой; StructureReferenceScope сохраняет исходное измерение ссылок до чтения рамки Litematic;
Strict проверяется до записи, нативная копия сохраняет чужой typed NBT — [0250](../../../docs/decisions/0250-exact-geometry-and-conversion-contracts.md).
StructureBlocks сохраняет тег пустого blocks для fullRoot; непустые записи всегда compound. Общий и быстрый reader принимают одинаковые теги 0…12. Сравнение блоков legacy-потребителей принадлежит WorldModel.BlockClipboard.hasSameBlocks, прежнего отдельного sameBlocks нет.
NBTWriter может писать компактные StructureBlocks по одной записи через прежний payload и один рабочий стек операции; порядок полей, общий лимит узлов, байтов и глубины сохраняются. Прямой путь StructureFormat.writeRoot относится только к Java NBT.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Formats`; тесты — `./dev test Formats`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
