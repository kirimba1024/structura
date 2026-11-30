# Границы возможностей

Чтение, показ, правка и запись проверяются отдельно. Таблица описывает существующий
маршрут; fixture подтверждает указанную схему, а проверка в Minecraft остаётся
отдельной приёмкой по [сценариям](scenarios.md).

| Данные | Прочитать / скопировать | Изменить в документе | Записать исходник / экспорт | Основание |
|---|---|---|---|---|
| Java world, DataVersion 2860–3955 (1.18–1.21.1) | Готовые поддерживаемые чанки | Preview/Apply/Undo; схема каждой колонки проверяется | Save той же схемы; selection в структуру | [JavaWriteSupport](../../Modules/Engine/Minecraft/Sources/JavaWriteSupport.swift), [WorldSavePreservationTests](../../Modules/Engine/WorldFiles/Tests/WorldSavePreservationTests.swift) |
| Java world, более старые или новые колонки | Чтение распознанной раскладки и Copy | В исходном world-документе отказ; отдельная структура имеет свою схему | World Save отказ; экспорт прочитанного selection | [WorldVersionSafetyTests](../../Modules/Engine/WorldFiles/Tests/WorldVersionSafetyTests.swift), [ModernWorldTests](../../Modules/Shell/Tests/ModernWorldTests.swift) |
| Java player, DataVersion 1–3955 | Каталог, профиль и typed NBT | Поддерживаемые поля и Inventory/EnderItems | Save профиля с проверкой digest и версии | [PlayerStorage](../../Modules/Engine/WorldFiles/Sources/PlayerStorage.swift), [PlayerStorageTests](../../Modules/Engine/WorldFiles/Tests/PlayerStorageTests.swift) |
| Java player, неизвестная версия или >3955; раскладка 26.1 | Исправные профили читаются, ошибка отдельного профиля видна | Доступность формы не разрешает запись новой схемы | Save отказывает до установки файла | [ModernWorldTests](../../Modules/Shell/Tests/ModernWorldTests.swift) |
| Java structure .nbt/.snbt, Sponge 1–3, Litematic 5–7 | Указанный DataVersion; вариант палитры/регион явно | Общий редактор структуры | Native Save сохраняет чужие поля и варианты; конверсия проверяет потери | [ClipboardVersionTests](../../Modules/Engine/Document/Tests/ClipboardVersionTests.swift), [StructurePreservationTests](../../Modules/Engine/WorldFiles/Tests/StructurePreservationTests.swift), [EditorToolsTests](../../Modules/Shell/Tests/EditorToolsTests.swift) |
| Legacy Alpha .schematic | Native-перевод, контекст пар/листвы/голов, registry mapping и два порядка AddBlocks | Общий редактор; неполные ванильные блоки используют обычные модели для preview, неизвестные модовые остаются явными | Legacy writer отклоняет непредставимое; preview не разрешает игровой экспорт numeric-маркеров и World Save | [0466](../decisions/0466-legacy-opening-with-preserved-unknowns.md), [0469](../decisions/0469-legacy-model-preview-and-id-order.md), [LegacyOpeningTests](../../Modules/Engine/WorldFiles/Tests/LegacyOpeningTests.swift) |
| Bedrock .mcstructure | Обратимые состояния; неизвестное и неподдерживаемый NBT получают отказ | Только содержимое, прошедшее строгий reader | Native Save .mcstructure; batch --allow-loss явно разрешает перечисленные потери | [StructureFormat](../../Modules/Engine/Formats/Sources/StructureFormat.swift), [CompletionTests](../../Modules/Shell/Tests/CompletionTests.swift), [MigrationCompletionTests](../../Modules/Shell/Tests/MigrationCompletionTests.swift) |

Rotate/Mirror преобразует известный `minecraft:piston.blockState` тем же правилом
и набором допустимых свойств, что палитру. Progress/source и чужой NBT сохраняются;
непредставимое движение отклоняется до принятия. Похожее поле чужого block entity
не считается состоянием поршня. [Правило](../decisions/0722-moving-piston-state-transform.md).

Явный batch `--region` применим только к Litematic, `--palette` — только к Java
NBT/SNBT; мир и другой контейнер отклоняют такой селектор до операции и записи.
Без селектора нативный convert сохраняет весь контейнер. Явные палитры 0 и 1
выбирают соответствующий вариант с одинаковыми правилами Strict/allow-loss.
Нативная копия Litematic проверяет полное содержимое каждого региона отдельно,
сохраняя typed NBT, перекрытия и разнесённые рамки без сборки общего объёма.
[Правило и проверки](../decisions/0716-explicit-structure-selectors-and-litematic-validation.md).

[Вся записанная legacy-коллекция](../../measurements/legacy-opening-2026-11-07.json):
2884/2884 открываются через источник редактора и проходят typed Sponge round-trip.
[Последующий разбор 141 файла](../../measurements/legacy-display-2026-11-07.json)
убрал видимые numeric-заглушки в 67 из них. В 74 исходных и 25 дополнительно
найденных файлах недостаёт ресурсов или registry модов. Неполные ванильные блоки
сохраняют исходные numeric-данные и Issues даже при обычном виде в preview;
игровая запись требует восстановления их смысла.

Уточнение пользователя 08.11.2026: доработки legacy, требующие реестров или
ресурсов модов, исключены из плана. Моды не скачиваются. Существующее чтение,
явные неизвестные ID и сохранение исходных данных продолжают работать;
отсутствующие ресурсы не подменяются ванильными.

Показ в приложении требует Metal и локальные ресурсы Java 1.20.4–1.21.11 или
26.1–26.3; полный каталог creature models использует 1.21.1. Версия клиента задаёт
доступный внешний вид, а не разрешение Save. Неизвестный namespace сохраняется;
наличие блока в данных не гарантирует точную модель в выбранном клиенте.
[MinecraftClient](../../Modules/Engine/Assets/Sources/MinecraftClient.swift).

Shape и Material layers выбирают новый материал из общего каталога
редактирования. Поле и команда проверяют по нему состояние блока до захвата
выделения.

Стандартные JSON blockstates/модели и блоковые PNG из ресурсных паков сохраняют
свой namespace, вложенные пути, наследование и анимационные metadata.
Совпадение чужого имени с vanilla не подменяет текстуру; все namespace делят
общий предел массива текстур. [Проверенный маршрут](../decisions/0319-namespaced-block-resources.md).

Конверсия в Java 1.21.1/3955 общая для GUI и batch. Старое object/creature NBT
не имеет полной автоматической миграции; частичная нормализация при открытии
не подтверждает игровую совместимость. Strict отклоняет неподтверждённый перевод.
Sponge 1 без DataVersion требует явной исходной версии при convert.
[ClipboardVersionTests](../../Modules/Engine/Document/Tests/ClipboardVersionTests.swift),
[StructureConversion](../../Modules/Engine/WorldFiles/Sources/StructureConversion.swift).

Подробные пределы файлов, высоты, схем и частичного Save — [руководство](../guide/save.md).
Новая версия принимается отдельным маршрутом с typed round-trip, отказами записи
и проверкой исходной игрой; расширение списка ресурсов этого не заменяет.
