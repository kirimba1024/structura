# Ревью Claude 31.10: сверка с текущим кодом

Пользователь попросил проверить пользу отчёта по 75 коммитам `917a7d07..6be43b7f`.
Первичная сверка Codex: 31.10.2026, `a336d48e` и изменения четырёх чатов.
При первичной сверке — только чтение исходников и локального байткода клиента
1.21.1 через `javap`; приложение, сборки, тесты, Minecraft и замеры не запускались.
«Подтверждено» ниже означает установленный путь в коде, а не пройденную проверку записи в игре.

Исходный отчёт Claude: `<LOCAL>/local-id-a164da93f4d1/scratchpad/structura-bugs-2026-10-31.md`.
SHA-256: `13c4c0b71b85bc9806b39e73c1ef1167e8a0248827d8a32f77f25fcb7753203c`.
Полная копия отчёта, исходников и временных миров не создавалась.

## Подтверждённая польза

| ID Claude | Вывод по текущему коду | Конечный результат |
|---|---|---|
| A1 / P1 | [SurfacePlacementWater.swift](../../Modules/Engine/Voxel/Sources/SurfacePlacementWater.swift):24 принимает любой `FluidKind == 1`; `water[level=7]` закреплён как мокрый в WaterPlacementTests. В `diw`/`dnt` клиент 1.21.1 сравнивает тип жидкости с источником `epf.c`. | Обычная покраска в текущую/падающую воду не создаёт источник. Сохранить explicit waterlogged, воду внутри удаляемого блока и отказ на неизвестных данных. |
| A2 / P1 | [JavaChestConnections.swift](../../Modules/Engine/Formats/Sources/JavaChestConnections.swift):26–52: placement соединяет только single, а updated при том же имени не разрывает несовместимую пару. Вместе с ChestConnections это допускает single/right после перекраски left. | Повторная покраска половины тем же видом сохраняет согласованную пару; смена facing разрывает её согласованно. Inventory и typed NBT обеих половин, Undo/Redo и Save/reopen сохраняются. |
| A3 / P2 | [HorizontalConnections.swift](../../Modules/Engine/Voxel/Sources/HorizontalConnections.swift):240–260 проверяет старый **или новый** источник сигнала; [JavaRailConnections.swift](../../Modules/Engine/Formats/Sources/JavaRailConnections.swift):106 сохраняет лишь рельс с двумя связями. `dly.a(dtc,dcw,jd,dfy)` в 1.21.1 требует старый источник сигнала и ровно три потенциальных соединения. | Исправить только область реального пересчёта соседнего рельса; добавить второе кольцо и исправить ожидания CircuitPlacementDocumentTests. |
| A4 / P2 | [HorizontalConnections.swift](../../Modules/Engine/Voxel/Sources/HorizontalConnections.swift):185 посылает изменение вниз только от стены. Изменённый соседний забор/панель не добавляет стену под собой в очередь. | Изменение коллизии забора/панели обновляет крышку стены под ним, с прежним ограничением кандидатов и отказом на неизвестных соседях. |
| B1 / P2 | [WorkspaceEditing.swift](../../Modules/Shell/Sources/App/WorkspaceEditing.swift):34 сохраняет keepPlacing; cancel его не сбрасывает; [PatternExpansion.swift](../../Modules/Features/Editing/Sources/PatternExpansion.swift):36 снимает source; commit сохраняет такую placement при keepPlacing. | Expand и завершённая вставка не оставляют узор для случайной повторной записи следующим кликом. |
| B2 / P2 | [EditingStampStroke.swift](../../Modules/Features/Editing/Sources/EditingStampStroke.swift):18–25 превращает preview в stamp без расчёта spacing; расчёт по габариту есть только в stamping-ветке preparePlacement. | Переход из Cmd+V в рисование использует шаг текущей копии и доступную настройку, а не прежнего штампа. |
| B3 / P2 | [EditingStampStroke.swift](../../Modules/Features/Editing/Sources/EditingStampStroke.swift):11–14 не учитывает followsCursor, а MetalViewport начинает stroke раньше подтверждения фиксированной placement. | Follow cursor off и явные XYZ дают результат в показанном месте; обычный клик не превращается в новый мазок под указателем. |
| C1 / P2 | [ObjectMesher.swift](../../Modules/Engine/Meshing/Sources/ObjectMesher.swift):107 передаёт общий entity.yaw корпусу шалкера. `ckj.a(abv)` обнуляет aY/aZ; ExtractSavedPoses задаёт renderer искусственный body yaw. | Отделить корпус от сохранённого направления головы/взгляда и исправить исходную посылку native-фикстур, сохранив AttachFace/Peek. |
| C2 / P2 | [EntityAppearance.swift](../../Modules/Engine/Meshing/Sources/EntityAppearance.swift) проверяет AngerTime перед Owner. `cgh.gu()` в 1.21.1 выбирает tame раньше angry. | Приручённый злой волк использует tame-текстуру; дикий злой — angry. |
| D1 / P2 | [WorldAtlasCache.swift](../../Modules/Features/Atlas/Sources/WorldAtlasCache.swift): reserve считает все поколения, save добавляет новые ключи; удаляет только явный clear всей папки. | Повторные версии мира не исчерпывают квоту накоплением старых поколений. Сохранить активный читаемый ключ, проверку владельца кэша и ограниченный бюджет. |
| D2 / P2 | [ZipArchive.swift](../../Modules/Engine/Formats/Sources/ZipArchive.swift):read выбирает верхний файл целиком; [ResourceGuide.swift](../../Modules/Engine/Assets/Sources/ResourceGuide.swift):105 строит item/entity/effect из оставшихся переводов. | Частичный en_us верхнего пака перекрывает отдельные ключи и сохраняет остальные ресурсы каталога, поиска и Wiki. Обычное перекрытие PNG/моделей не меняется. |
| F1 / P2, цена не измерена | [BlendOrder.swift](../../Modules/Engine/Rendering/Sources/BlendOrder.swift):65–122 выделяет массивы и сортирует при каждом ordered; MetalRenderer вызывает его для всех видимых прозрачных частей каждого кадра. | Сначала измерить повторную работу над репрезентативной водой. Переиспользование/бюджет вводить по причине и с сохранением порядка при повороте камеры, смене геометрии, фильтров и анимации. |
| F2 / P2 | [r512-route.py](../../tools/r512-route.py):prepare делает полную copyfile; rmtree есть только при ошибке. Успешный prepare/verify и FullRouteMeasurementsTests копию не удаляют; проверки места перед созданием нет. | До следующего большого прогона добавить бюджет и завершение жизненного цикла принадлежащей прогону копии. APFS-клон допустим для мира при независимых inode. Чужие/активные каталоги не удалять. |

## Уточнения, чтобы не делать лишнее

- **B4 / DataVersion:** ошибка подтвердилась в WIP Select/Isolate. A1 восстановил порядок `structure.clipboard.dataVersion → worldDataVersion → target` в StructureWorkshop, commit `1c4881ba`; проверочные исходники добавлены, запуск отложен. Отдельная повторная реализация не нужна.
- **C3 / максимум HP:** актуальный WIP Hover уже вычисляет modifiers в ResourceKnowledge.attributeValue. Проверку и окончательный статус оставляет за собой A4; заново добавлять формулу нельзя.
- **D1 / частичный tile:** A2 независимо нашёл этот случай и меняет проверку полноты/reuse. Не назначать второму исполнителю.
- **D4 / контур покрытия:** показ уже находится в текущем WorldAtlasWorkspace. Отсутствие в старом коммите не является новой задачей.
- Запись partial нужна постепенному показу. Утверждение «около 2 ГБ записи» отдельно здесь не измерено; не убирать progressive-публикацию по одному совету отчёта.
- Числа «десятая сборка», «3,8 ГиБ оставшихся копий» и масштаб падения FPS не перепроверялись. Путь к исчерпанию квоты/сохранению копий установлен и без этих оценок. Временные миры не удалялись.
- Не принимается автоматическая полная замена соседних правил новым общим движком. A1, A2, A3 и A4 исправлять отдельными небольшими блоками у существующих владельцев. Неизмеренное замедление само по себе не повод переписывать все обязанности.
- Порог vanilla «1 блок / 15 секций» не является готовой политикой Structura: текущий порядок зависит также от направления камеры и движущихся деталей. Сначала сценарий, потом механизм и цена.

## Кандидаты, которым ещё нужна проверка

- **E1:** сохранение vanilla salt/spacing/separation подтверждено в JigsawMinecraftExamples и JigsawProjectCopy; Natural placement при копировании выключен. Совпадение кандидатов после его включения правдоподобно, фактическое наложение и нужная продуктовая политика не проверены. Это задача проверки, не доказанная порча уже открытого мира.
- **D3:** смешивание End Portal/Gateway в linear видно в коде; заявление о неверной яркости требует сравнения с реальным vanilla pipeline. Величина «в 3 раза» не подтверждена.
- **A5:** exception для shulker_boxes, in_wall калиток, запасной склон, односторонний redstone, охват старых DataVersion — отдельные узкие сценарии. Ограничение поддержки и явный отказ нельзя молча заменять угаданными данными. Политика обновления соседей у Delete selection/Erase региона требует сверки с принятым сценарием.
- **B5:** отказ коммита штриха/устаревший preview; **C3:** overlay отдельных слоёв, hurt стойки, baby/inverted armadillo, неканонические NBT-флаги и ошейник invisible; **D4:** отрицательные дробные координаты tooltip атласа (`Int`), Wiki wither; **E2/E3:** namespace, list_pool_element, Replace и Undo имён. Утверждения сохранены как кандидаты; не превращать весь список в обязательный рефакторинг.

## Приёмка выбранных исправлений 01.11

| Группа | Состояние после выполнения пунктов 1–6 |
|---|---|
| P1 — вода и двойной сундук | `358a95c5`/`398b8bbd`: source/flow и согласованная пара с typed NBT приняты целевыми Debug/Release и итоговым Release. |
| B1–B3 — вставка | `b5ebe952`/`c20746e1`: завершение, spacing, fixed XYZ и partial Extend приняты общей Debug/Release; тест transforms передаёт допустимые свойства того же BlockCatalog, которым создана fixture. |
| D1/D2 — кэш и язык | Bounded eviction/reuse исправлены для canonical URL/path в `028818dd`, Debug/Release прошли. Частичные language keys и полнота resource index приняты; native cache cold/fresh warm отдельно измерены. |
| A3/A4/A5 — соседние обновления | A3 принят ранее в `045f517b`; A4 `80e026eb` обновляет wall cap под fence/pane. A5 `4a4f9cf3` связывает native shulker_boxes tag, 17 видов перестали ошибочно отказывать; dynamic moving_piston остаётся отказом. Целевые Debug/Release прошли, NBT/Undo/Redo сохранены. |
| C1/C2 — шалкер и волк | `0ebc65ff`: корпус shulker фиксирован, yaw относится к голове, native fixture переснята; tame wolf texture приоритетнее anger. Core и offscreen Debug/Release прошли. |
| F1/F2 | [0376](../decisions/0376-native-water-sort-cost.md): native water 16896 quads, sort CPU p95 0,617/0,473 ms stationary/orbit, без нового кэша. [0372](../decisions/0372-owned-route-copy-finalization.md): бюджет до копии, lease, cleanup после success/error и ручного cancel; Python 16 и hosted Debug/Release прошли. Полный R512 не повторялся. |
| E1/D3 и прочие кандидаты | Гипотезы и границы сохранены выше; не объявлены исправленными. |

Пользователь возобновил план с одним исполнителем, без подключения других чатов.
Прежний общий прогон UI/карт/света остановился до XCTest и затем был заблокирован
автоматической проверкой разрешений; это остаётся его фактическим результатом.
[Команды и результат](../../measurements/consolidated-ui-targeted-2026-10-31.json).
Новый узкий прогон A3 сначала обнаружил зарезервированное имя `vertex` в общем
Metal-заголовке и пропущенный import Meshing у DocumentAtlas; исправления
`ff919979`/`045f517b` позволили выполнить выбранные тесты. Остальные игровые
исправления и визуальные сценарии этим набором не принимались.

Итог выбранного среза: 157 Debug и 251 Release без пропусков на одном SHA-256 фактических исходников. [Команды/PID/результаты и замеры](../../measurements/ui-completion-2026-10-31.json). Описание первоначальных находок выше сохранено как исходная сверка; E1/D3 не превращены в подтверждённые дефекты.
