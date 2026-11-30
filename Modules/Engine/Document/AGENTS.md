# Document

Точные правки, ревизии, selection и история в памяти. Не знает файловые реализации, GPU и оболочку. HistoryDelta.inverse проверяет поздние extent по фактическим клеткам/NBT и возвращаемым roots; отказ не меняет данные и историю.
Ручной Paint/Erase включает углы ступеней, двойные сундуки и коррекции заборов/панелей/решёток/стен/цепей в один PreparedDocumentEdit; источники проверяются перед Apply, история считает каждую изменённую клетку один раз.
DocumentContext задаёт высоту, версию и рост независимо от права Save; отсутствие DocumentBacking не отключает правила источника.
Не зависит от Meshing/MapsCore; результат правок передаётся их потребителям через DocumentView.
Document готовит местный World-свет правки через Voxel.LightPropagation вместе с Preview; DocumentView хранит производные samples отдельно от исходных колонок. Apply, Immediate и история принимают один результат; Save по-прежнему запрашивает пересчёт Minecraft ([0677](../../../docs/decisions/0677-local-light-after-geometry-edits.md)).
Дайджесты страниц, сущностей и карантина обновляются при изменении своей части; общий ключ собирается из них.
DocumentView владеет согласованным отбором колонок для Save и совместным обновлением baselines/дайджестов; разные наборы ключей сохраняют свой смысл.
EntityCreation задаёт новому известному мобу PersistenceRequired=1b при отсутствии явного значения; Copy и прежний NBT не меняет.
ObjectNames использует ограниченный literal-профиль Formats.TextComponent для полного CustomName; пустой или неподдержанный результат сохраняет raw-fallback. Исходный NBT не меняется.
IndividualTemplate получает подготовленный каталог для Create/Validate: известные свойства проверяются, custom ID сохраняется, отказ каталога передаётся с исходной причиной.
InventoryEditing отвергает новый обычный слот вне диапазона; явный custom и прежние записи сохраняет. Подготовка предмета принимает typed root; изменение количества возвращает значение и новый root, clipboard использует тот же результат. ItemStackSchema, baseline-типы, версия и координаты проверяются до размещения; GUI-контроллеров в Document нет.
EditPreparation.Inputs сохраняет блоковую selection и отдельно bounds/колонки корней Paste; версия, доступность, высота, рост и общий лимит проверяют всё переносимое дерево без сдвига origin.
Подготовка clipboard проверяет payload до запросов высоты и колонок расширения; RegionEdit проверяет локальные границы/размер, EditLimits — общий бюджет, без сканирования payload в GUI.
RegionEdit проверяет локальную совместимость автосвязей с источником; Document отдельно требует один штрих. Признак brush устанавливается через проверяемое уточнение до I/O.
SelectionRequest.dependencyBounds включает контейнер пассажира; чтение и поздняя публикация используют одну область зависимостей. EntityTransformPlan сохраняет владельца и связь с транспортом.
readEntities использует общий EntityCapture без массива блоков; группа читает только свои контейнеры и сохраняет UUID/владельца в EntityGroupEdit. NBTProperties.sharedEntityFlags пересекает поддержанные действия и сохраняет типы/чужие поля; список и замена сохраняют shape/cells/thickness. PlacementPlan передаёт выбранный Move тому же EntityTransformPlan. Неизменный смысл счётчика истории готовится один раз в DocumentCommand.
EntityTransformPlan запрашивает рост проверяемым уточнением; DocumentContext разрешает его только обычной структуре, мир сохраняет высоту и доступность. Группа использует те же правки, удаление не расширяет объём; extent и сущности принимаются одной историей.
PlacementPlan передаёт исходные shape/cells/thickness в очистку через RegionEdit.selecting; захват и удаление используют одну область, включая пустое пересечение ([0650](../../../docs/decisions/0650-selection-shape-survives-source-removal.md)).
PlacementPlan.transformed передаёт одну отмену основному clipboard и tail; результат остаётся значением до принятия владельцем сессии ([0652](../../../docs/decisions/0652-cancellable-placement-transforms.md)).
NBTProperty сообщает единицы и числовые ограничения по исходному NBT-типу и своим minimum/maximum; подсказка сохраняет исключённую верхнюю границу. Чтение этой метаинформации не изменяет значение или тип.
NBTEditing различает Blocks / Entities и совместный batch-scope; невыбранные данные сохраняет. Один typed scalar/array применяется общим Replacement; точная группа передаёт корни в EntityNBTEdit без массива блоков. Passengers обходится только при выбранном охвате. BlockNBTEdit проверяет исходное состояние и NBT и готовит обе части одной правкой.

PlayerSupport.move снимает известные SleepingX/Y/Z и сбрасывает существующий SleepTimer в исходном типе вместе с Pos/Dimension; неизвестная запись сна даёт отказ без изменения значения.
Вход: WorldDocument, DocumentView, EditProposal; DocumentBacking/PreparedDocumentSave — порты.
StructureBoundsSnapshot хранит проверенные границы содержимого по ревизии. Resize/Trim меняют extent и страницы/сущности одной командой; обрезка использует общий пересчёт света и не возвращается новым Grow.
Программный growStructure только проверяет расширение и делегирует общему resizeStructure; отдельной реализации роста и EditProposal.growStructure нет ([0714](../../../docs/decisions/0714-one-structure-paste-bounds-selection-and-properties.md)).
Исходники — [Sources](Sources); реализации портов принадлежат WorldFiles.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Document`.
Тесты: `./dev test Document DocumentTests DocumentHistoryTests SaveTests SaveRetryTests`.
`Document` включает пакетные тесты, `DocumentTests` — Xcode-класс; пакет один не закрывает Save/Undo.
Дополнительные gates выбираются по затронутому сценарию, не по импорту.
Подробности и открытые находки: [долг](../../../docs/debt.md).

EditPreparation применяет Erase к самим пассажирам, сохраняя транспорт вне охвата; удаление родителя с сохраняемыми пассажирами отклоняется. ObjectNames даёт общие имена для поиска; NBTProperties различает RGB/красители и Custom name/Item name (SEM34).
