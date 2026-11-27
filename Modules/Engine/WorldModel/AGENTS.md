# WorldModel — общие значения

Immutable-страницы и колонки, block states, координаты/границы, typed NBT/пути,
clipboard, сущности/игроки и версии. Вход — значения, выход — значения.
Общие сведения игры берутся из Minecraft; файловое чтение, планирование и GPU запрещены.
BlockClipboard.validate(check:) проверяет отмену при обходе палитры, всех окон индексов и block entities; omitted не пропускает контрольную клетку. Ограничения и ошибки payload сохраняются.
BlockClipboard.hasSameBlocks(as:) сравнивает размер и блоки через индексы либо соответствие палитр, сохраняя omitted. Версия, NBT объектов/сущностей и валидация входов остаются отдельными проверками.

Доступ package ограничен локальным приложением. Explicit init повторяют прежние
memberwise-конструкторы и их defaults; алгоритмы и Codable-схемы не менялись.
Подробности — Sources/WorldData.swift, WorldObjects.swift, NBT.swift,
CoordinateLimits.swift, SectionIndices.swift. История/Save принадлежат Document/WorldFiles.
EntityPose.snappingPosition центрирует X/Z внутри клетки без изменения высоты и углов; разрешение привязки остаётся у вызывающего владельца жеста.
ChunkColumn.minimumY хранит известную native-нижнюю границу независимо от MOTION_BLOCKING; отсутствие метаданных остаётся nil, старый Codable поддержан.
BlockPosition.containingIfValid возвращает клетку либо nil для проверки геометрии; containing сохраняет явную ошибку пользовательского ввода. Обе формы используют прежние границы мира и floor.
WorldEntity.containerColumn сохраняет владельца пассажира от корня дерева; vehicle — id/yaw непосредственного транспорта. Координаты пассажира не определяют файл хранения; контекст не записывается в NBT.
WorldEntity.version сохраняет схему исходного NBT. ChunkColumn.entityVersion отличает отдельный заголовок от его отсутствия; unknown не наследует terrain-версию. EntityPatch переносит требование схемы, данные не преобразует.
NBTCompound хранит точные имена полей; NBT-строки и NBTPath используют точное UTF-8-равенство, без канонического объединения Unicode. Причина и Codable — [0437](../../../docs/decisions/0437-exact-nbt-text.md).
NBTPath.text и его parser задают общий адрес Fields/batch: обычные ключи через точку, сложные — ["quoted key"] с JSON-escape; индексы и предел 64 общие.
ObjectAnchors.Scope.structureIn сохраняет измерение относительных ссылок; VillagerReferences преобразует только известные GlobalPos жителя того же измерения. javaNumberInt задаёт Number.intValue для native IntStream, отдельно от NumericTag.javaInt.
NBT.javaInt/javaShort/javaByte читают native Java NumberTag без изменения типа: младшие биты long, floor дробей и native-переполнение. Прежний exact integer сохраняет отдельный смысл.
FluidKind.tickIdentifier задаёт известный vanilla тип жидкости для scheduled ticks; source/flowing различаются, waterlogged и водные растения дают water. Неизвестные модовые состояния не классифицируются.
EntityAttachment задаёт общий native-центр крепления; reanchored восстанавливает anchor картины из точного центра и полублочной чётности согласованных Pos/anchor. Неизвестное и неоднозначное дают отказ.
PlayerData.position принимает только native Pos из трёх Double; неизвестный тип не выдаёт координаты и не разрешает Save профиля.

`./dev test WorldModel` — SectionIndicesTests, включая packed-байты для хеша, без Launcher;
распаковка/сохранение и геометрия дополнительно покрываются интеграционными тестами.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map WorldModel`; тесты — `./dev test WorldModel`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
