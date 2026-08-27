# Milestone 1 — узкий план (research, не код)

Дата: 2026-08-26. Цель: доказать связку `.schematic → .schem/inspect → render → vanilla .nbt → jigsaw` на ОДНОЙ структуре, прежде чем строить какой-либо общий инструментарий.

## 1. Формат данных (актуально для 1.21.x)

**Structure NBT** (`data/<ns>/structure/*.nbt`):
- `DataVersion: Int`
- `size: List<Int>[3]` — x,y,z
- `palette: List<Compound>` — каждый элемент `{Name: String, Properties?: Compound}` (блок-стейт)
- `palettes: List<List<Compound>>` — опциональная альтернатива `palette`, несколько взаимозаменяемых палитр (структура при загрузке случайно берёт одну целиком — механизм для «вариантов материала», но по-блочно, не по позиции)
- `blocks: List<Compound>` — `{pos: [x,y,z], state: <index in palette>, nbt?: Compound}` (nbt — для блок-энтити: сундуки, таблички и т.п.)
- `entities: List<Compound>` — `{pos: [x,y,z] as double, blockPos: [x,y,z], nbt: Compound}`

Ротацию/зеркало **не нужно** запекать в файл — vanilla `StructureTemplate#placeInWorld` делает это на лету по `Rotation`/`Mirror` при размещении. Значит одна структура = один файл, без north/south/east/west копий. Это подтверждает пункт из вашего брифа (раздел 3) — он верный.

**Jigsaw / template pool / structure set** (`data/<ns>/worldgen/...`):
- `template_pool`: `{name, fallback, elements: [{weight, element: {element_type: "minecraft:single_pool_element", location: "<ns:path>", processors: "<ns:proc>"|inline, projection: "rigid"|"terrain_matching"}}]}`
- `structure` (type `minecraft:jigsaw`): `start_pool, size (=max_depth), start_height, max_distance_from_center, use_expansion_hack, project_start_to_heightmap, dimension_padding (1.21: {top,bottom} или число), liquid_settings (1.21: apply_waterlogging|ignore_waterlogging — новое поле), biomes, step, terrain_adaptation`
- `structure_set`: `{structures: [{structure, weight}], placement: {type: "minecraft:random_spread", spacing, separation, salt, ...}}`
- Jigsaw-блок внутри структуры несёт `{name, target, pool, final_state, joint: rollable|aligned, selection_priority, placement_priority}` — последние два добавлены в 23w43a и присутствуют в 1.21.
- `processor_list`: набор процессоров, `minecraft:rule` — то самое «cosmetic variation» из вашего пункта 11 (случайная замена блок-стейта с вероятностью).
- Лут — обычный `LootTable` тег на блок-энтити контейнера, как в ванильных лут-сундуках; отдельного jigsaw-специфичного механизма нет.

Вывод: ваша концепция (раздел 1, 3, 5, 11 брифа) технически ложится на актуальный формат без зазоров. Ничего не устарело и не сломано в 1.21.x относительно того, что описано.

## 2. Существующие инструменты (подтверждает выбор Python)

- **`amulet-nbt`** (PyPI, Cython) — чтение/запись бинарного и строкового NBT. Годится и для структурного `.nbt`, и для legacy `.schematic`.
- **`amulet-core`** — полноценная библиотека чтения世界/схематик с готовыми таблицами миграции **numeric block ID + meta (до 1.13) → современный blockstate**. Это критично: весь архив StructPro — доболочные `.schematic` с числовыми ID, вручную такую таблицу поддерживать не нужно — это ровно то, для чего Amulet исторически существует (MCEdit-преемник).
- Готового зрелого **Python**-рендерера воксельных структур с управляемой камерой нет — экосистема рендеринга майнкрафтовских блоков (`deepslate` — библиотека misode, `minecraft-render`/hexdoc-dev на three.js, `prismarine-viewer`) вся на JS/Node.
- Рекомендация (следует вашему же принципу §15 «готовая библиотека > своё колесо»): Python остаётся основным языком инструментов (импорт, инспекция, конвертация, редактирование, оркестрация), а сам рендер-кадр делегируется маленькому Node-скрипту вокруг `deepslate` или `minecraft-render`, вызываемому как подпроцесс с параметрами камеры и получающему PNG обратно. Не пишем свой 3D-движок.

## 3. Milestone 1 — конкретные шаги

Один файл, без общего фреймворка:

1. **Выбрать одну структуру** — небольшой, архитектурно цельный дом (см. кандидатов ниже).
2. `inspect.py legacy.schematic` — через amulet-core: размеры, bounding box, гистограмма ID/meta блоков, entities/tile-entities, оценка «воздуха» по краям.
3. `render.py legacy.schematic --camera-x .. --yaw .. --pitch ..` → PNG через Node/`deepslate`-шим. Цель — доказать, что цикл камера→PNG работает вообще, ещё до конвертации.
4. `convert.py legacy.schematic out.nbt --data-version <актуальный для 1.21.x>` — amulet-core делает id+meta → blockstate, пишем `size/palette/blocks` в стандартный NBT.
5. `validate.py out.nbt` — DataVersion присутствует и соответствует целевому, нет неизвестных блоков, нет «повисших» block-entity без палитры, bounding box плотный (без случайно захваченного террейна).
6. Кладём `out.nbt` в тестовый datapack (`data/structura/structure/test_piece.nbt`), в dev-мире `/place template structura:test_piece`, сверяем с рендером глазами.
7. Добавляем один jigsaw-коннектор (вручную, in-game структурным блоком, либо programmatically добавляем block-entity в NBT), пересохраняем, оборачиваем в минимальный `template_pool` + `structure` + `structure_set`, `/reload`, `/locate structure`, телепорт, спектатор — подтверждаем генерацию и ротацию на паре повторов.

Никакого редактора, batch-конвейера или классификатора комнат на этом этапе — только сквозной путь одного файла.

## 4. Кандидаты на файл для Milestone 1

Из архива, маленькие и архитектурно однозначные (дом), без террейна/арен/мемов:

- `Common/Villa/[Solodante1987]SmallHouse.schematic` (~3.1 KB) — маленький дом, имя говорит само за себя
- `Common/Castle/Normal/[DaveGR]FantasyMedievalHome0001ByDaveGR.schematic` (~3.1 KB) — одиночный дом
- `Common/Temple/Building/[JordanWhite5]QuartzHouse.schematic` (~3.1 KB) — одиночный дом

Требуется ваше решение/эскиз-проверка глазами (реальный размер в блоках ещё не проверен, только байтовый размер файла как грубый прокси).
