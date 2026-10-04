# Structura · Swift + Metal

Один Mac-редактор на SwiftUI/AppKit + Metal: миры и структуры, инструменты,
Save/Undo/recovery, карты, анализ, экспорт и пакетные команды. Python/Qt/VTK для
запуска не нужны. **Полный паритет ещё открыт**; единственная очередь и точный остаток —
[PLAN M0–M5 / PARITY](PLAN.md).

Карта владельцев и интерфейсы замены — [PLAN: OWNERS](PLAN.md#owners-одно-приложение-явные-обязанности).
`DocumentWorkspace` владеет открытым документом и его доставкой; `EditingOperations`
закрывает lifetime команд до ожидания фоновой работы. Общие снимки выделения и состояния
документа используются чтением, анализом и экспортом. Execution не зависит от данных
и UI; наблюдаемость — отдельные снимки Diagnostics. Всё остаётся одним приложением.

## Запуск

```sh
./swiftmetal/run.sh --world "$HOME/Library/Application Support/minecraft/saves/A"
./swiftmetal/package.sh
```

Двойной щелчок по `Structura.command` в корне запускает готовую версию.
Готовое приложение 0.3.0 — `build/package/Structura.app`, ZIP рядом. Apple Silicon,
macOS 15+; проверено на M4 Pro/macOS 27.0.1 (26A434). Xcode 27 + Metal Toolchain
нужны разработчику. Подпись ad-hoc; macOS 15 и notarization отдельно не приняты.

- File/Edit/World/View/Resources находятся в меню macOS, без дублирующей полосы
  внутри окна. Заголовок — документ или Structura. Начальное окно помещается
  в доступную область экрана над Dock.
- **Open A** на начальном экране; World содержит найденные миры, измерения и
  варианты структуры. File → Open… начинает с Minecraft saves. После Open сразу
  в нижней полосе видны название, этап, прогресс, счётчики, время и Cancel;
  чтение, ресурсы и renderer готовятся вне GUI. Центрального окна ожидания нет.
- После открытия включён свободный обзор мышью. WASD/стрелки — полёт,
  E/Space/Q — вверх/вниз, Shift — быстрее, +/− — скорость. Tab переключает
  обзор/курсор; правая кнопка временно включает обзор, Option временно даёт курсор.
  Отпускание правой кнопки не выключает постоянный обзор. Shift+` возвращает фокус
  в сцену. Потеря фокуса освобождает курсор и клавиши, сохраняя выбранный режим.
  В режиме курсора камера не движется; Tab сбрасывает клавиши и дельту захвата мыши.
  Free look оставляет прицел и неподвижную рамку выбора, без подписи и рамки наведения; клики/1/2/I/Return не выбирают
  и не редактируют. Option освобождает указатель без включения выбора.
  Карточка наведения входит в прокручиваемую левую форму рядом с инструментами:
  изображение 96² pt, имя и одна строка XYZ: x y z, без заголовка и инструкций.
  Изометрический raster 128², кэш 16 изображений, один исполнитель вне UI;
  поздний ответ после смены режима/документа отбрасывается.
- В Cursor клик выбирает один блок или сущность, Shift-клик расширяет от опорного угла; A/B в Bounds
  явно выбирают следующий угол, 1/2 ставят углы в позиции камеры. В режиме курсора
  перетаскивание не выбирает блок и не вращает камеру. I/средняя кнопка берёт материал,
  Return применяет preview. Клавиши работают по позиции независимо от раскладки.
- Один Esc возвращает Cursor в Look, сохраняя выбор и preview; второй за 0,6 с
  показывает отдельное окно Quit / Continue, при правках также Save and quit.
  Continue очищает состояние клавиш и возвращает фокус сцены. Красный крестик
  немедленно закрывает редактор без сохранения и вопросов.
- Сведения и ActionBar закреплены внизу: Undo/Cancel, Redo, Apply, Save в
  одинаковых ячейках; ⌘Z отменяет preview прежде Undo, ⌘S сохраняет. Слева одна
  прокручиваемая форма без вкладок; Blocks / Objects / History / Files раскрываются
  в её содержимом. Bounds и размещение находятся рядом с выбранной структурой.
  Координаты собраны одной строкой; компас X/Y/Z расположен в верхнем правом углу 3D. Нижние сведения занимают 64 pt, загрузка — 32 pt с сегментами-кубиками;
  времена этапов раскрываются отдельно. На малой высоте колонка прокручивается.
  Справа Surface и два среза XY при Z камеры и ZY при X камеры постоянно видны;
  высота срезов одинаковая и зависит от окна. Выделение показывает модель и действия слева.
  Оси в верхнем правом углу 3D используют круг с точкой/крестом для направления к/от наблюдателя.
  Raster сохраняет всю высоту мира; видимая область зависит от zoom. Камера за
  краем обозначена фактическим Y.
- M открывает Surface текущей R32 окрестности во всю рабочую область.
  Color: Material/Height, Contours каждые 8 блоков, Grid и Creatures — независимы.
  M/Esc возвращает в сцену; F / Go to camera центрирует карту без смены масштаба,
  Fit local показывает текущие 1024 блока. Движение 3D в M остановлено.
  Колесо масштабирует вокруг курсора; трекпад сдвигает, pinch/Cmd-scroll масштабирует.
  Zoom/pan сразу меняют GPU-показ готовой карты без чтения и пересборки данных.
  Surface и XY/ZY сохраняют готовые данные всего локального радиуса; исходные
  текстуры 16×16 не растягиваются в повторяющиеся полосы. При уменьшении работают
  усреднённые уровни. Обе оси имеют одинаковый размер блока; свободное поле в срезе
  сохраняет пропорции. Далёкая гора не вытесняет близкую землю из окна среза.
  Мировая история не читается и не записывается. Неизвестное не выдаётся за воздух.
  Terrain-only receipt не читает entities соседнего чанка; точный выбор и правки
  могут дочитать нужный источник. Маркеры публикуются вместе с местностью,
  отсечение и группировка привязаны к мировым координатам.
- В M клик выбирает блок, Shift-клик расширяет выделение; двойной клик переносит
  камеру и возвращает в сцену. Для известной пустоты сохраняется высота камеры.
  Миникарта кликом отмечает место. Creatures: Auto/Icons/Dots/Off; маркер выбирает
  существо. Текстуры учитывают геометрию, alpha, NBT и биомы. XY/ZY независимо
  переключают точный Slice и Projection текущего R32 объёма; Projection включён по умолчанию.
- View: Face shading, Ambient occlusion и Animate textures; выбор
  сохраняется и не перестраивает меши. Chunk columns рисует границы чанков вокруг
  камеры на всю высоту измерения, Section grid добавляет границы секций по Y (±3
  секции). Там же Structure bounds (голубой контур структуры), Selection view,
  Go to coordinates… и Controls and keys…. Resources: до восьми ZIP
  resource packs, последний имеет приоритет; текстуры блоков приводятся к 16×16.
  Текстуры берутся из установленного клиента: 1.21.1, иначе новейший 1.21.x, иначе
  новейший релиз; Resources → Choose Minecraft client… выбирает JAR вручную и
  запоминает его, Use installed Minecraft возвращает автоматический выбор. Без
  клиента открытие называет, что установить или выбрать.
  `--assets PATH.jar`, повторяемый `--pack PATH.zip`; ресурсы игры не включены.
- Первая фаза: точные чанки в фиксированном радиусе 512 блоков (32 чанка).
  LOD, отдельного дальнего радиуса и настроек дальности нет. Колонки идут от
  ближайших к краю; готовые меши сохраняются при движении, чтения соседей объединяются.
  Retain оставляет уже готовый запас 32 блока, не добавляя работы вне радиуса.
- View → Show creatures скрывает существ в сцене без перестройки; блоки с NBT
  (сундуки, таблички) остаются видимыми.

## Редактирование

После выбора блока или сущности слева появляются имя, мировые координаты, модель
и действия. Справа постоянно видны Surface и два среза. Левая форма не имеет вкладок:
режим Look / Cursor обозначен короткой подсказкой Tab, инструменты раскрываются ниже. 3D остаётся по центру между равными колонками
320 pt, оси — в верхнем правом углу 3D. Окно заполняет доступную область экрана, сохраняя Dock.
Clear снимает выбор; Esc возвращает полёт, сохраняя выбор; Tab переключает свободный обзор/курсор.
У сущности имя над целью, жёлтая рамка с лёгкой заливкой, её собственная модель в 3D
и шести проекциях; брошенный предмет подписан названием и количеством. Клик учитывает
полную видимую высоту предмета и сущности, выходящие за край соседнего чанка. Copy,
Move и NBT-правка выбранной сущности сохраняют соседние сущности в той же клетке.
Перед изображением — XYZ одиночной цели либо размеры, Center и From/To области.
Bounds содержит A/B, Step и редактирование X/Y/Z.
Два боковых среза заменяются только полным готовым кадром, а до
замены viewport остаётся внутри границ прежнего изображения.
Число меняет координату выбранного угла; −/+ сдвигают его на Step. Рамка меняется
сразу; прежний preview остаётся до готовности нового. В 3D-preview pinch и
двухпальцевая прокрутка приближают, drag поворачивает. Жесты потребляются только
над видимой моделью, снаружи прокручивается панель.

Box/Shell/Hollow/Walls/Interior/Frame/Ellipsoid/Cylinder/Floor/Ceiling; у
Shell/Hollow/Walls/Interior/Floor/Ceiling есть Layers 1…16 (толщина от края выделения;
Interior — всё глубже этой толщины, Erase с Interior очищает внутренность, оставляя
стены). Connected/Plane, Surface (верхний блок колонки), Above (пустая клетка над ним)
и Exposed (блоки, соседние с воздухом), Fill/Erase/Replace, смеси с весами/seed и
XYZ-градиент. Кнопки инструментов показывают пиксельные иконки прежнего редактора. Каталог всех 1060 блоков
Minecraft 1.21.1 содержит точные defaults; есть поиск/recent/пипетка.
Условия: имя/state/@property=value/y=0..64/air/solid/nbt, !, &, |;
`nbt.Items[0].Count=3b` сравнивает typed NBT. Скобки группировки пока отсутствуют.

All и Select whole structure выделяют всю структуру. Export selection… сразу
пишет выделение (форма и маска учитываются) в NBT/SNBT/Sponge/Litematic/Bedrock/
legacy по расширению; Export clipboard… — в разделе Clipboard. Analyze selection
дополнительно называет шесть самых частых блоков.

Paint/Erase: drag → отпускание показывает preview → Apply принимает мазок одним
Undo. Радиус 0…16, круглая/кубическая кисть, интерполяция отсчётов; потеря фокуса
отменяет мазок. Select — жёлтая рамка, Paint — голубой пунктир, Erase — красный пунктир. Extrude повторяет однослойный профиль до 128 блоков.

Copy/Move/Paste сохраняет block NBT, entities/passengers, sparse masks, UUID links;
players исключены. Place: Blocks и Creatures независимо выбирают, что переносится
(blocks — вместе с сундуками и другим block NBT, creatures — вместе с всадниками);
невыбранное остаётся на месте, хотя бы один флажок включён. Пересекающийся Move — одна команда. XYZ block transforms,
Y-rotation/mirrors существ, скорости/yaw/leash, sleeping/patrol/hive/portal anchors, hanging Facing и ItemRotation.
Неподдержанные tilted/entity-specific transformations явно отклоняются.
Repeat до 64 копий, include air, destination conditions, keep placing, nudges,
anchor и clipboard между документами. Move показывает перенос исходника, Duplicate
показывает одну копию. Stamp применяет копию сразу по клику, без ghost/Apply;
drag соблюдает Spacing, каждая копия имеет отдельный Undo. Done, смена pointer tool
или Clear завершают режим; потеря фокуса прекращает ожидающее чтение цели.
Stamp использует общие лимиты клетки/колонки для каждой копии; Repeat — до 64
копий в одной команде. Сохранение мира остаётся через Save.
Клик закрепляет Paste/Move preview, XYZ handles и координаты двигают размещение.
Обычные правки блоков/NBT сохраняют свою область; Keep placing относится к размещению.
Fragments сохраняет имя/tags/anchor/данные
и читает старые fragment bundles.

Find objects ищет блоки, существ, брошенные предметы и блоки с NBT по словам ID
(`chest`, `armor stand`, `north`) в выделении, во всей структуре или в 8 чанках вокруг
камеры; ближайшие идут первыми. World → Find nearby object использует тот же поиск
с подсказками. Страницы по 64, до 10000 ближайших строк при точном общем числе;
Go to и двойной клик переносят камеру,
Select выделяет блок, Inspect открывает NBT блока или существ. После правки
результат помечается устаревшим до нового Find.

History перечисляет действия документа, текущее состояние и сохранённое (Saved).
Выбор строки возвращает к ней одним действием Undo/Redo с записью draft; новая
правка после отката удаляет более поздние строки, как обычная ветка Redo.

Fields показывает NBT блока или существ деревом: ключи по алфавиту, списки по
индексам; Find ищет по именам и значениям, включая свёрнутые ветви. Set меняет
число или строку с сохранением типа (byte/short/int/long/float/double, точный
int64) и обновляет NBT text; списки, compounds и массивы правятся в тексте.

Inspect: typed SNBT → Preview → Apply/Cancel → Undo. Inventory slots меняет
Items/Slot/id/count, сохраняя типы и components; сначала обновляет NBT text.
Change NBT values и batch set-nbt изменяют существующий typed path у выбранных
объектов/существ. Устаревшая инспекция отклоняется.

Preview использует общий текстурный mesher; изменения и красные удаления — до
131072 клеток/граней, включая красный ghost удаления entities; выше остаётся рамка с причиной. Apply дочитывает данные,
недоступные колонки не считаются воздухом. До 4194304 клеток/64 колонок на область,
128 колонок на команду. History JSON ограничен 32 MiB; превышение отменяет действие.

## Документы, Save и восстановление

Open: Java worlds/level.dat, NBT/SNBT, Sponge1–3, Litematic5–7, Bedrock mcstructure,
legacy Alpha schematic. Список `blocks` в .nbt читается потоком в плоские массивы
(до 512 МиБ распакованного NBT, 67 108 864 клеток, 262 144 блоков с NBT), поэтому
открываются и публикуются постройки размером 310×136×365; лимит 4 194 304 блоков
относится к одному действию правки, а не к документу. Block NBT без `id` (так пишут
StructPro и другие инструменты) получает тип по реестру block entity 1.21.1:
табличка — sign, кровать — bed, голова — skull, spawner — mob_spawner. Legacy reader/writer использует 4016 проверенных numeric
ID/metadata mappings из официального Minecraft DataFixer; writer отклоняет
непредставимые состояния, sparse cells и непереводимое object NBT. Bedrock1.21.0:
14215 состояний, 8303 уникальных обратимых Java states, waterlogging во втором слое.
1504 записей требуют соседей или теряют свойства: strict их отклоняет.
Исторические таблицы включают 18 схем Bedrock1.10–1.20.80 и 30 Java DataVersions
1.13–1.20.5 с явным обновлением block states до Java1.21.1/DataVersion3955.
Clipboard → Upgrade to Java 1.21.1 и convert --target-data-version 3955 используют
общую операцию. Старые Alpha signs/hanging entities нормализуются с сохранением
typed custom fields. Bedrock containers/signs переносятся при --allow-loss вместе
с исходным typed payload. Произвольные NBT schemas не переводятся автоматически;
strict отклоняет такой перевод, существа Bedrock при cross-format conversion
пропускаются только с явным предупреждением и --allow-loss.
Sponge1 без DataVersion требует --source-data-version при convert.

Меню Palette/Regions переключает варианты; при пересечении Litematic regions
появляется выбор отдельного региона. Каждый вариант получает собственный draft/cache
key. Save выбранной палитры сохраняет остальные варианты по каждой клетке.
Litematic сохраняет остальные регионы, metadata и правки в промежутках между регионами.

Java/Sponge/Litematic/Bedrock можно расширять selection → Grow → Preview/Apply/Undo,
в том числе в отрицательные координаты. Create empty columns поддерживает современные
Java1.18–1.21.1 измерения, включая custom height из level.dat/datapacks; генерации
ландшафта нет. Предел координат Y −2048…2047, фактическая высота берётся из измерения.
Undo создания после Save → Save удаляет terrain/entity/POI column references;
Redo после повторного открытия восстанавливает колонку.

Anvil: gzip/zlib/raw/Java LZ4/internal/external .mcc и entity-регионы. Writer:
Java1.18–1.21.1. Save: snapshot → staging → SHA/root session lock → journal → install.
Более новые правки остаются dirty; before-images сохраняют Undo после Save/reopen.
Recovery откатывает незавершённую установку, внешние изменения не затираются.
После commit и durable finish Save возвращается, не ожидая удаления staging и старых
backup. Уборка имеет отдельную последовательную очередь до 64 документов, запросы
одного draft объединяются; незавершённую уборку повторяет Open. Сохраняются последние
10 backup и исходная версия каждого файла. Restore и удаление backup сериализованы.
Это не ослабляет проверку файлов, checkpoint или fsync.
Save as создаёт отдельный документ. Реальные power-loss/disk-full/in-game reopen
ещё не прошли приёмку.

Если мир после правок изменился вне Structura (например, в Minecraft), открытие
не падает: draft переносится в Drafts/Preserved, мир открывается как есть, а
notice называет чанк и говорит, были ли там несохранённые правки. Recover →
Reapply N edits kept … готовит preview только несохранённой разницы от последнего
Save, включая Undo сохранённого действия. История с первой правки хранит исходную
страницу и block NBT; они сравниваются с черновиком и текущим миром. Чужие изменения
в соседних клетках сохраняются, совпавший результат пропускается. Подменю Reapply
предлагает Check conflicts / Keep world values / Use draft values. Первый вариант
останавливается с координатами; другие готовят preview с выбранной стороной только
для конфликтующих значений и показывают количество конфликтов. Существа с UUID
сливаются отдельными корневыми деревьями, вместе с пассажирами и перемещением между
затронутыми чанками. Изменения соседнего существа сохраняются. Без уникальных UUID
проверяется целая колонка. Старые drafts с сохранённой исходной базой тоже проверяются;
без исходных значений или известной последней сохранённой ревизии Reapply отказывает
с объяснением, а не заменяет секцию. Несохранённые создание чанков и расширение границ
структуры входят в ту же команду, что блоки/NBT/существа. Перед Apply повторно
проверяются изменяемые значения и свежие файлы на диске. Новый или изменённый чанк
после preview отвергает команду целиком, включая Use draft values.
Apply — одно действие Undo; после Save/reopen Undo может убрать восстановленный
новый чанк, Redo возвращает его. Удаление уже сохранённых чанков и сужение структуры
из старого черновика не применяются поверх внешних изменений; черновик сохраняется.
Обзор карты получает новые границы высоты сразу после расширения структуры,
даже когда существующие чанки не менялись; Undo возвращает предыдущий обзор.
Повреждённый или несовместимый draft тоже откладывается в Preserved с причиной и
не блокирует открытие; ошибки чтения самого мира draft не трогают. Журнал
прерванного Save, который нельзя ни завершить, ни откатить из-за внешних
изменений, переносится в Preserved с notice; резервные копии остаются в Backups.

Backups… показывает копии, которые Save делает перед записью, и копии прежнего
Python-редактора из `<мир>/.structura/backups`. Verify сверяет хеши копий и
называет файлы, изменённые после того сохранения. Restore сначала копирует текущие
файлы (восстановление тоже можно откатить), затем через тот же журнал записи
возвращает файлы и удаляет созданные тем сохранением; документ переоткрывается.
Копия хранит только прежние файлы: подготовленные новые удаляются сразу после
записи. После каждого Save и Restore остаются 10 последних копий документа и каждая
копия с самой ранней версией какого-либо файла, поэтому исходный мир всегда можно
вернуть; промежуточные удаляются. Копии Python-редактора не трогаются.

Drafts: ~/Library/Application Support/Structura/Drafts; --drafts PATH для проверки.
Issues… в строке состояния появляется при первой проблеме и хранит 32 последних
неповторяющихся текста (ошибки действий, открытия, записи, загрузки terrain, notices
восстановления) с временем; Copy details копирует их целиком, Clear reviewed issues
очищает список. Каждое действие (Apply/Undo/Redo/файловые операции: время, итог,
длительность, число блоков, выделение) и каждая проблема пишутся в
`~/Library/Application Support/Structura/Logs/actions.jsonl` (до 4 МиБ, затем
`actions.1.jsonl`); smoke-прогоны и тесты журнал не пишут.
Open/Save оставляют исход и длительности этапов. `Logs/performance.json` содержит
последний образец обычного сеанса, обновляемый примерно раз в 30 с: кадр, CPU/GPU/input,
память, terrain/кэш и ревизию документа. Help → Copy performance report копирует
свежий JSON и сохраняет его в том же журнале. Сортировка измерений и JSON выполняются
вне UI и renderer; без показанных кадров FPS остаётся `null`.
`process_memory` отдельно показывает RSS, пик RSS за жизнь процесса, физический
footprint, сжатую и виртуальную память через Mach task info. Суммы CPU/GPU-кэшей
и общий объём RAM машины не выдаются за RSS; недоступное измерение — `null`.
При смене документа: Save / Don’t Save / Cancel. Recovery хранится автоматически
для сбоев; отдельного выбора Draft при выходе нет. **Recover** импортирует старые checkpoints в
новую структуру, не меняя исходный мир. Пять найденных личных checkpoints сверены
с Python по блокам, block NBT и набору entities; player records сохранены отдельно.
Старые checkpoints не содержали прежнюю Undo history. SQLite projects schema1–3
восстанавливаются read-only: выбранный snapshot + section overlay + typed object NBT,
с проверкой revision/checksums/SCS1. Для structure projects переносится вся
Undo/Redo history с текущим cursor, entities, block NBT и resize; она продолжает
работать после Save/reopen. До 4096 команд/32 MiB native history. История world
projects с несколькими измерениями пока остаётся в исходном SQLite; причина
показывается в recovery notice, текущий snapshot восстанавливается. SQLite
остаётся без изменений. Fragments — рядом с Drafts.

## Анализ, экспорт и batch

Analyze: материалы/faces/components/enclosed air, doors/approaches и замкнутые
omitted pockets, а также сводка прежнего geo analyze (размер, этажи, комнаты,
семейства материалов, поворот footprint, двери, освещённость) с его предупреждениями
о мусоре, висячих частях, захваченном рельефе и bedrock. Анализ учитывает форму
выделения. Expand/Shrink — общая морфология; Distance — signed Manhattan.
Largest part, Remove small parts и Prepare placement готовят проверяемый preview.
Component filters поддерживают 6/26 соседей, minimum size и maximum parts;
Largest part использует 26, общий spatial report считает 6. Copy placement-ready
сохраняет внутренний воздух/оконные проёмы и подходы к дверям, убирает наружный воздух;
Copy trimmed сокращает bounds. Cleanup/trim общие с batch. Aesthetic report включает
roof runs, стены, bbox fill, компоненты, материалы, floating/whiskers/cut faces,
среднюю яркость/p10/p90/warm share по цветам загруженных текстур.
Полное сравнение классификаторов со всеми legacy fixtures ещё не пройдено.

Selection view в левой форме: вкладка 3D вращает выделение (до 2 097 152 клеток и
131 072 граней, тот же mesher и текстуры, что сцена), удержание кнопки останавливает
вращение, перетаскивание поворачивает, отпускание возобновляет; наведение не мешает
вращению. Колёсико приближает/отдаляет, положение сохраняется при переключении вкладок. Пока строится новая модель, видна прежняя. Вкладка Six
sides показывает выделение сверху, снизу и с четырёх сторон в ориентации карты, цветом
блоков или семейств материалов. По умолчанию Six sides / Families / Ground;
Envelope, Aura и Cavern выключены. Объёмная морфология считается только по
включению одного из этих слоёв; Ground её не запускает. Готовые 3D и шесть сторон,
а также снятые данные выделения переиспользуются по зависимостям выбранных страниц.
Правка в другом чанке или на другом этаже не включает повторную загрузку. Начальный
расчёт запускается без прежних 120 мс ожидания; последний запрос отменяет устаревший.
Кэш хранит до четырёх наборов шести сторон/слоёв, до 32 MiB плюс текущий показанный
набор, если он сам больше лимита. Возврат к нему не запускает морфологию заново.
Nearest-копия для текущего размера кэшируется и сохраняется при возврате к тем же
изображениям. Прямое растягивание малого CGImage в SwiftUI отклонено по offscreen-снимку:
оно размывало пиксели. Первый масштаб пока готовится в UI; его отдельный профиль открыт.
Наложения envelope (с контуром), aura, cavern и
пунктир уровня земли — порт исторического `envelope.py` (сохранён в Git:
`git show 99f1132:docs/recovered-geo/envelope.py`): closing 1,5 и
заполнение полостей в 3D и по слоям, aura 1, адаптивный cavern 3…6,5, земля по
ground markers и сглаженному height field. Маски, уровень земли и радиус совпали
бит-в-бит на 215 структурах canonical; исправлена историческая ошибка: height field
не учитывал margin и опускал aura/cavern под землю. Проекции строятся в фоне, до
16,8 млн блоков (241×250×238 с наложениями — 1,9 с). Клик ставит камеру к блоку с той же стороны.

```sh
APP=swiftmetal/build/package/Structura.app/Contents/MacOS/Structura
"$APP" --batch analyze --input structure.nbt --output analysis.json
"$APP" --batch export --input structure.nbt --output house.usdz --allow-loss
"$APP" --batch export --input world --selection 0,60,0:31,90,31 --output house.obj
"$APP" --batch convert --input source.litematic --output house.nbt --region House --allow-loss
"$APP" --batch convert --input old.nbt --output upgraded.nbt --target-data-version 3955
"$APP" --batch components --input structure.nbt --output filtered.nbt --minimum-part 8 --connectivity 26
"$APP" --batch fill --input structure.nbt --output filled.nbt --block stone
"$APP" --batch set-nbt --input house.nbt --output changed.nbt --nbt-path Health --nbt-value 20f
"$APP" --batch recover-draft --input /path/to/checkpoint-bundle --output recovered.nbt
```

Команды: convert/analyze/distance/fill/replace/dilate/erode/export/set-nbt/
recover-draft/prepare/largest/cleanup/trim/components. Вход сохраняется; выход новый.
World требует --selection x,y,z:x,y,z. --palette/--region выбирают рабочий вариант;
--source-data-version применяется только к convert. --pack повторяется также в batch. Strict conversion сообщает о
нормализации; --allow-loss принимает указанные потери, неизвестные схемы не угадываются.
Analyze пишет JSON с двумя отчётами: `spatial` и `structure` (сводка прежнего analyze).

Export structure сохраняет выделение в выбранный в окне формат структуры; неполная
форма выделения предлагает .nbt. Export 3D model и batch export пишут один файл,
формат задаёт расширение: USDZ (корень USDC через системный /usr/bin/usdcat, без него
USDA; цвет биома — постоянный scale текстуры, файл проходит usdchecker и рендер
usdrecord), OBJ с `<имя>.mtl` и папкой `<имя>-textures`, GLB, STL (только форма)
и VOX (цветные кубы, без форм блоков и существ). Пробелы в имени OBJ-спутников
заменяются дефисами; чужие файлы в папке текстур не перезаписываются. Файлы
собираются рядом во временной папке и ставятся на место целиком. OBJ/STL/USDA
пишутся потоком, до 8 млн граней; USDZ и GLB ограничены 512 МиБ. Упрощённые модели
блоков перечисляются после экспорта; batch без --allow-loss отказывает при них и для VOX.
Игровое NBT остаётся в форматах структур. Картинки, пакетные каталоги и прогон
библиотек удалены по решению 29.09; прежний Python-конвейер удалён из рабочей папки 30.09.

## Графика и проверка

Текущая проверка 04.10: Debug/Release/AddressSanitizer — по 464 теста, без
failures/skips/runtime warnings. Архитектурные границы — 284 Swift-файла, 5 проверок.
Прямой Stamp проверен через клик, Spacing, очередь быстрых кликов, стабильную
поверхность протягивания, Undo и отмену позднего чтения. Старые atlas/cache тесты
заменены проверками действующего локального R32; атомарность выбора и общие
ограничения команд имеют отдельные регрессии. App/ZIP пересобраны без запуска окна,
локальная подпись и целостность ZIP проверены; XCTest/ASan runtime в пакет не входят.
FillPreview заменён явными вариантами EditProposal; PlacementPlan хранит параметры
Paste/Move/Repeat, PlacementSession — ввод, режимы и отмену через LatestTask.
Правка с clipboard остаётся в своей области даже при Keep placing и произвольном
названии операции. Рост использует предел документа; восстановление пустого чанка
проверено через Apply, перенос сохранённого файла и один Undo.
Полные результаты: `/tmp/structura-simplify-{debug,release,asan}/Logs/Test/`,
прогоны `20-15-58`, `20-15-55`, `20-15-59` соответственно, 04.10.2026 (+0300).
Ранее выполненный выборочный ThreadSanitizer: Opening, Execution, Local maps, Save responsiveness
и Cached terrain maps — 19 passed, без сообщений о гонках; это не полный TSan gate.
Offscreen проверены оригинальные текстуры, mip-усреднение полосатого рисунка,
равный масштаб осей, локальный zoom без I/O, согласованные маркеры и Save без
ожидания сцены. Region переиспользует секторы, NaN переживает draft/Save/reopen,
SNBT соответствует quoting Brigadier. Python backups v2/v3 читаются приложением;
общие страницы проверяются по хешам до установки, созданные файлы удаляются при
восстановлении. Повреждённая страница не меняет мир.
Данные, компромиссы и ответ на ревью — [теория](../theory/voxel-engine-design.md#review-2026-10-04).
Окно приложения не запускалось; живые FPS и input-to-present отдельно не приняты.

Тёплый zoom/pan на A, R32, Release/M4 Pro: 48 кадров с GPU-readback 640²,
median 1,386 / p95 1,610 мс; пересборок 0, upload 1, чтений/decode 0.
[Результаты текущего прогона](build/verification/local-map-review.json).
Это показ готовой карты. Холодные ресурсы, первоначальная подготовка и полёт
с 3D не входят. [Сырые данные](measurements/map-reuse.json), `local_gpu_2026_10_04`.

Готовый terrain cache теперь также заполняет Surface и маркеры существ:
уже прочитанные источники декодируются отдельной ограниченной очередью карты,
без нового I/O и meshing, без ожидания карты при выдаче terrain. Один существующий
map worker, объединение по колонке, R32 и 64 MiB включая активный источник;
смена входов/правок и Stop отвергают поздний результат. Заблокированный worker,
полный кадр с Surface/существами, правка и переполнение проверены регрессиями.
На 197 колонках A/R8 подготовка Surface отдельно занимает median/p95
0,857/1,245 мс, 56,1% пары decode + Surface. Это последовательный этап с готовыми
материалами, без meshing и сброса OS cache, а не выигрыш полного кадра.
Данные — `surface_source_stages_2026_10_04` в [map-reuse](measurements/map-reuse.json).

WorldStoreEntry хранит terrain отдельно от внешних существ; дочитывание сущностей
сохраняет готовые секции, одновременные full/terrain reads делят числовое задание.
Картография сохраняет результат в общем кэше 256 MiB. WorldCartographySources
владеет источниками R32 и метаданными существ вместе в 64 MiB; замена, вытеснение,
отмена, refresh и смена радиуса не возвращают старые данные. Самостоятельный WorldMap
продолжает использовать колонки, прочитанные до подключения картографии.

Парный Release/M4 Pro замер на одной каменной секции и внешней сущности, по 200
повторов: terrain median 13,4 → 0,4 мкс, cartography 14,2 → 0,5 мкс; оба счётчика
дополнительных декодирований 200 → 0, дополнительных чтений 0. Это CPU-выдача данных,
без raster/mesh/GPU/показа; общий R32 полёт и холодные параллельные запросы не измерены.
При вытеснении из общего кэша декодирование нужно снова. Сырые отсчёты, хеши и
воспроизводимость — `world_store_reuse_2026_10_04` в [map-reuse](measurements/map-reuse.json).

Ранее отдельно измеренные этапы, async lifetime обходы и причины неполной приёмки
сохранены в [архиве проверок](../theory/archive/2026-10-04-verification-history.md).

Store/Products/Document общие для окна и batch; данные не зависят от Metal.
Точные terrain packets имеют source/8-column halo/assets/edits receipts; camera
не входит в ключ. CPU budgets: Store 256 MiB, packets 128 MiB; GPU resident 768 MiB,
производный disk cache 2 GiB. Это отдельные бюджеты, не обещание общего RSS.
I/O pool 2, terrain 4, локальное map I/O 1; карты/правки/preview ограничены.
Три кадра в полёте, reversed-Z, CAMetalDisplayLink, mipmaps/alpha coverage.
AO и постоянное оттенение граней остаются; SkyLight/BlockLight не читаются.
Texture animations, biome tint, fluid slopes/waterlogging и resource packs используют
общие материалы. Нет геометрического LOD или дальней зоны. Отдельный opaque pass,
секционное отсечение и перенос холодной Surface-подготовки из decode ещё требуют
парного профиля полного пути.

Полные проверки из корня проекта, без рабочего окна:

```sh
xcodebuild -quiet -destination 'platform=macOS,arch=arm64' -project swiftmetal/Structura.xcodeproj -scheme Structura -configuration Debug -derivedDataPath /tmp/structura-debug CODE_SIGNING_ALLOWED=NO test
xcodebuild -quiet -destination 'platform=macOS,arch=arm64' -project swiftmetal/Structura.xcodeproj -scheme Structura -configuration Release -derivedDataPath /tmp/structura-release CODE_SIGNING_ALLOWED=NO ENABLE_TESTABILITY=YES test
xcodebuild -quiet -destination 'platform=macOS,arch=arm64' -project swiftmetal/Structura.xcodeproj -scheme Structura -configuration Debug -derivedDataPath /tmp/structura-asan CODE_SIGNING_ALLOWED=NO -enableAddressSanitizer YES test
python3 swiftmetal/Tools/check-architecture.py
python3 swiftmetal/Tools/test_architecture.py
```

Для отдельного map benchmark добавить в окружение
`TEST_RUNNER_STRUCTURA_LOCAL_MAP_WORLD=/path/to/world-A`, в Release-команду —
`-only-testing:StructuraTests/MapLocalTests/testZoomPanAndOpeningMUseAllPreparedLocalMapsWithoutRebuildingOrReading`.
Для отдельного замера source/decode/Surface —
`TEST_RUNNER_STRUCTURA_MAP_STAGE_WORLD=/path/to/world-A` и
`-only-testing:StructuraTests/MapSourceAuditTests/testMeasureSourceDecodeAndSurfaceSeparately`;
отчёт пишется в `/tmp/structura-map-stage-measurement.json`, мир не изменяется.
`TEST_RUNNER_STRUCTURA_AUDIT_WORLD=/path/to/world` включает полное открытие
EditorSession на чтение с временным draft и отключённым disk cache. Исходный мир
не изменяется. Для TSan используются `-enableThreadSanitizer YES` и отдельный
derivedDataPath; текущий короткий набор ограничен OpeningTests, ExecutionTests,
MapLocalTests, SaveResponsivenessTests и MapCachedTerrainTests. ASan не доказывает отсутствие гонок;
ThreadSanitizer не проверяет GPU, power loss или весь интерактивный маршрут.

Пакет создаёт `package.sh`: локальная ad-hoc подпись, ZIP без XCTest и ASan runtime.
Подпись и архив проверяются отдельно; Developer ID, notarization, macOS 15,
полный cold/warm/flight/teleport и сравнение с Minecraft остаются в PLAN.
