# Тур размещения на мире A, 21.10, снимок c40e1919

Пакет: `<LOCAL>/local-id-9108c5304fdf/scratchpad/structura-placement-tour-2026-10-21/`
(evidence/, harness/, tours/, logs/, tools/).

Как: headless-тур Codex (`EditorTourTests`, настоящий Metal-кадр под SwiftUI) плюс шаги
`click` (тот же путь, что mouseDown/mouseUp в MetalViewport), `expectBlocks`,
`expectBlockEntity`, `logEntities`, `snapshotWorld`, `undoAll`/`redoAll`.
3 прогона, 52 кадра. Работа шла на APFS-копиях A в scratchpad, оригинал A не открывался на запись.
После Save снимки мира сравнивались независимым чтением MCA (`tools/compare.py`),
поворот копии проверялся по клеткам (`tools/rotcheck.py`). Коммит Codex 1252e70c
(после снимка) эти места не трогает.

## Работает (кадр + файл)

- Place, дверь: обе половины, facing по взгляду (south), hinge=left.
- Кровать: обе половины, у обеих typed BE `minecraft:bed`.
- Зомби из палитры: `PersistenceRequired=1b`, сохраняется и после reopen.
- Забор в воду канала фермы даёт `waterlogged=true`. После Erase на месте остаётся `water[level=0]`
  (evidence/OK-fence-waterlogged.jpg).
- Material Replace oak_door → spruce_door: facing, half и hinge сохранены, ghost в превью виден.
- Duplicate + Rotate 90° дома 8×7×7: 392 из 392 клеток совпали с поворотом по часовой,
  включая повёрнутые двери, кровать, ступени, факелы и стёкла. BE кровати и сундука
  (с LootTable) скопированы, житель скопирован с новым UUID (evidence/OK-dup-rotated-ghost.jpg).
- Undo ×13 → Save: блоки, BE и сущности совпали с исходным A.
  Redo ×13 → Save совпадает с первым Save (logs/r1-world-diffs.txt).

## P1. Place рядом с травой ставит блок не туда (новое)

Человек целится в землю среди травы, а это почти любая поляна и деревня. Призрак и блок
оказываются сбоку от кустика или поверх него:
- подсолнух висит на y+1 над short_grass;
- листва встаёт в соседнюю клетку;
- дверь встаёт на клетку ближе;
- кровать встаёт на кустик.

| Прицел (верх блока) | Результат |
|---|---|
| (-844,70,540) | sunflower (-844,72..73,539) над short_grass (-844,71,539) |
| (-842,70,540) | oak_leaves (-843,71,539), сбоку от травы (-842,71,539) |
| (-851,70,540) | oak_door (-851,71..72,539) |
| (-841,70,540) | red_bed (-842,72,539..540) над short_grass |

Кадры: evidence/P1-ghost-beside-grass.jpg (призрак подсолнуха выше и дальше курсора,
листва сбоку), P1-bed-on-grass-tuft.jpg, P1-side-view-raised.jpg.

**Причина.** В режиме Place `BlockRay.swift:49` всегда ставит в `hit.position + hit.normal`.
Трассировка идёт по полным клеткам, поэтому трава ведёт себя как куб.

**Как в игре.**
- `BlockPlaceContext.java:30,52`: если кликнутая клетка `canBeReplaced`, блок ставится в неё.
- Подсолнух над травой игра не даст поставить и снимет при обновлении:
  `VegetationBlock.java:44–46` требует почву через `mayPlaceOn`, см. также `DoublePlantBlock.java:55`.

**Механизм.** Одно правило «заменяемая цель» из данных jar:
`data/minecraft/tags/block/replaceable.json` (24 id: air, water, lava, short_grass, fern,
dead_bush, seagrass, tall_seagrass, fire, soul_fire, snow, vine, glow_lichen, light,
tall_grass, large_fern, structure_void, void_air, cave_air, bubble_column, warped_roots,
nether_sprouts, crimson_roots, hanging_roots).
- Если попадание пришлось в заменяемую клетку, блок ставится в неё, иначе в соседнюю.
- Hover, ghost и мазок используют одну функцию.
- Оговорки ваниллы: snow заменим только при layers=1; блок не заменяет сам себя;
  tall_grass и large_fern двойные, поэтому заменяется пара.

**Приёмка.** tours/r1–r2 на поле (-851…-840, 71, 539…541):
- каждый объект встаёт в клетку под курсором, трава заменяется;
- подсолнух стоит на grass_block;
- одно Undo откатывает всё.

## P2. Отказы невидимы: призрак пропадает, Apply «ничего не делает» (UX новое)

1. Кровать с изголовьем в траве. Apply и Cancel на месте, но в сцене пусто. После Apply ничего не происходит.
2. Replace yellow_bed → red_bed (Material). Превью без изменений, после Apply кровать остаётся жёлтой.
   Для сравнения, у двери ghost замены виден.

Причина видна только по счётчику ⚠ (1→2). Тексты есть только в Issues:
- «The second half needs an empty cell; no blocks were changed»;
- «Cannot preserve block data at -814, 79, 526 during material replacement. Use a compatible sign, shulker box or banner».

Кадры: evidence/P2-bed-refused-silently.jpg, P2-replace-door-ghost-vs-bed-nothing.jpg.

**Причина в UI.**
- `EditingSession.swift:731` `fail()` пишет в `statusModel.message` и в Issues.
- Сообщение видно только в поповере `LoadingStatusBar.swift:42`.
- Нижняя строка продолжает показывать «Preview · Apply to accept».

**Механизм.** У ответа «почему нельзя» должен быть один владелец. Ошибка подготовки текущего
превью показывается строкой в панели рядом с Apply/Cancel. Apply отключён и показывает
причину. В сцене подсвечивается клетка-помеха. Это правило для всех `fail()` текущего
действия, а не частный случай кроватей.

**Сами отказы.**
- Первый: вторая половина требует воздух, `SurfacePlacementPairs.swift:89`.
  В игре достаточно `canBeReplaced`: `DoorBlock.java:144`, `BedBlock.java:184`, `DoublePlantBlock.java:67`.
  Закрывается правилом P1.
- Второй: перекраска кровати. `MaterialBlockEntity.swift:9` пропускает только
  sign, hanging_sign, shulker_box и banner. У всех кроватей один BE id `minecraft:bed`,
  поэтому перенос безопасен. Это частный случай открытого п. 8 плана (общая таблица BE).

**Приёмка.**
- В обоих сценариях причина видна до Apply, а Apply недоступен.
- После P1 кровать изголовьем в траву ставится.

## P3. Новичок: палитра → дверь → клик по траве = дверь в яме, facing=north

- В мире Paint по умолчанию работает как Replace (`EditingBrushModel.swift:20`).
- Выбор блока в палитре режим не меняет (`ScenePalette.swift:109`).
- Ориентация по взгляду применяется только в Place (`EditingBrush.swift:75`).

Итог: дверь заменяет grass_block и уходит нижней половиной в землю на y=70. При взгляде
на юг у неё facing=north, а та же дверь в Place получает south. Кадры:
evidence/P3-novice-door-sunk.jpg, P3-novice-door-facing-north.jpg.

**Предложение.**
- Выбор блока в палитре включает Place, как в Minecraft. Replace становится явным выбором.
- Ориентируемые блоки и в Replace получают facing по взгляду.

**Приёмка.** «Палитра → Oak Door → клик по земле» даёт дверь на земле лицом к камере.

## P4. Erase половины двери оставляет висящую половину

После Erase нижней половины (-850,71,540) верхняя (-850,72,540) висит в воздухе
(evidence/P4-erase-leaves-half-door.jpg). Игра в этом случае убирает пару целиком.
По 0140 это сознательно не моделируется.

**Механизм.** Тот же `companion()` из SurfacePlacementPairs в Erase: двери, кровати
(вместе с BE) и высокие растения удаляются парой, одним Undo.

## P5 (известно, п. 8 плана). Сундук из Paint без block entity

`chest[facing=north]` из Paint остаётся без BE и после Save+reopen. Structura сундук рисует
(evidence/P5-painted-chest-no-be.jpg), а игра его не покажет (разбор 20.10).
Это подтверждение кадром, само решение относится к общей таблице BE.

## P6 (известный механизм). «Отменить всё» + Save всё равно стирает свет

После Undo ×13 и Save блоки, BE и сущности совпадают с исходным A. Но в 4 чанках
(-54,33), (-54,34), (-53,33), (-51,33):
- `isLightOn` стал 0 вместо 1;
- массивы SkyLight и BlockLight удалены;
- Heightmaps пустые `{}`.

Подробности: logs/r1-world-diffs.txt.

**Узкое безопасное правило.** Если колонка и её соседи в радиусе света поблочно равны
состоянию при открытии, вернуть исходные массивы света, Heightmaps и `isLightOn`.
Общий вопрос швов остаётся в п. 8 (oracle).

## P7 (мелко). History в рамке 144 pt при пустой панели

`HistoryPanel.swift:32`. В истории 14 строк, а видны только 0–5, текущей (13) нет. Возможно,
в headless не сработал onAppear-скролл, вживую нужно проверить. Строки не называют материал:
пять одинаковых «Paint stroke · 2 blocks», дверь, кровать и подсолнух не различить.
Кадр: evidence/P6-history-6-rows.jpg.

## Не покрыто

- Живые жесты мыши и нативные окна.
- Поведение сервера и клиента 1.21.1: нет server jar и EULA.

## Для Codex: порядок

1. P1: правило заменяемой цели из `replaceable.json` в `BlockRay.brushHit`.
   Та же функция для второй половины в `SurfacePlacementPairs`, это закрывает и первый отказ из P2.
2. P2: видимая причина отказа превью рядом с Apply/Cancel, Apply отключён.
   Один владелец для `fail()` текущего действия.
3. P3: палитра включает Place; ориентация по взгляду в Replace.
4. P4: Erase пары через тот же `companion()`.
5. P5 и P6 вести в рамках п. 8. Узкое правило P6 — отдельным решением.
6. P7 — по ходу.

Повтор:
- `tours/r1.json`, `r2.json`, `r3.json` через `harness/EditorTourTests.swift`,
  копия `ws/Modules/Shell/Tests` с новыми ops;
- `tools/compare.py <A>|<B>|label` — дифф миров;
- `tools/rotcheck.py` — проверка поворота.
