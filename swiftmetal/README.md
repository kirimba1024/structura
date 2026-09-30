# Structura · Swift + Metal

Один Mac-редактор на SwiftUI/AppKit + Metal: миры и структуры, инструменты,
Save/Undo/recovery, карты, анализ, экспорт и пакетные команды. Python/Qt/VTK для
запуска не нужны. **Полный паритет ещё открыт**; единственная очередь и точный остаток —
[PLAN M0–M5 / PARITY](PLAN.md).

## Запуск

```sh
./swiftmetal/run.sh --world "$HOME/Library/Application Support/minecraft/saves/A"
./swiftmetal/package.sh
```

Двойной щелчок по `Structura.command` в корне запускает готовую версию.
Готовое приложение 0.3.0 — `build/package/Structura.app`, ZIP рядом. Apple Silicon,
macOS 15+; проверено на M4 Pro/macOS 27.0 (26A428). Xcode 27 + Metal Toolchain
нужны разработчику. Подпись ad-hoc; macOS 15 и notarization отдельно не приняты.

- **Open A** на начальном экране; Worlds содержит найденные и недавние миры.
  Open/Browse начинает с Minecraft saves. Меню измерения переключает
  Overworld/Nether/End/custom storage внутри того же мира.
- WASD/стрелки — полёт, E/Space/Q — вверх/вниз, Shift — быстрее, +/− — скорость.
  Tab/правая кнопка — взгляд, Escape — курсор/Cancel. M — карта, F — показать
  выделение/структуру, I или средняя кнопка — взять блок под курсором в поле блока,
  Return в сцене — Apply. Клавиши не зависят от раскладки.
- Два клика выбирают A/B, Shift-клик начинает заново; доступны точные координаты.
  В режиме взгляда курсор скрыт и не уходит к краю экрана, в центре виден прицел,
  клик выбирает блок под ним; колесо мыши меняет скорость (трекпад — нет), Option
  временно возвращает курсор. Блок под
  курсором или прицелом обведён белой рамкой, строка Pointing at в HUD называет
  его и координаты; над панелями и во время переноса подсветка скрыта. Существо перед
  блоком перекрывает его: обводится рамка существа, подпись называет его (с именем
  CustomName), клик выделяет его блок и открывает Creatures and inventories. Пока
  выбран угол A, жёлтая рамка показывает будущее выделение до блока под курсором.
- Apply/Cancel, Undo/Redo и Save закреплены над панелью инструментов. Пока открыт
  preview, мазок или перенос, на месте Undo стоит Cancel, ⌘Z отменяет только его.
- Map +: шесть направлений, Surface/Cave/Auto/Slice X/Y/Z, pan/pinch/follow; охват до
  33×33 чанков вокруг центра, карты всего измерения пока нет.
  Клик отмечает место, двойной переносит. В большой карте клик ставит угол
  выделения (A, затем B; Shift — новое выделение) по видимому блоку, в виде сверху —
  по верхнему блоку колонки; клик по маркеру существа выделяет его и открывает его
  данные. При приближении — tiles из полной геометрии блоков, включая плиты, ступени и
  прозрачные слои. Creatures: Auto (точки издалека, головы мобов при 4+ пикселях на
  блок), Icons, Dots, Off; иконки — голова или профиль моба целыми текселями с тёмным
  контуром, без рамки, размер на экране постоянный. В срезах видны существа у плоскости
  среза (Slice ±1, Cave/Auto ±16). Для среза 3D: All, Cut (сцена до плоскости,
  включая слой среза) или Layer (только этот слой); выбор блоков и существ в сцене
  тоже учитывает срез. Срез делает GPU clip: грани, скрытые соседями, на плоскости не
  появляются, поэтому сплошной грунт на срезе не закрыт.
- View: Fullbright, Face shading, Ambient occlusion и Animate textures; выбор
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
- Detail 256/view 1024 по умолчанию. View → Detail distance (128–512) и View
  distance (256–2048) меняют их без переоткрытия: пересчитываются только колонки
  другого уровня, готовое остаётся до замены. Выбор запоминается; `--radius` и
  `--far-radius` задают значения на один запуск.
- View → Show creatures скрывает существ в сцене без перестройки; блоки с NBT
  (сундуки, таблички) остаются видимыми.

## Редактирование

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
отменяет мазок. Extrude повторяет однослойный профиль до 128 блоков.

Copy/Move/Paste сохраняет block NBT, entities/passengers, sparse masks, UUID links;
players исключены. Place: Blocks и Creatures независимо выбирают, что переносится
(blocks — вместе с сундуками и другим block NBT, creatures — вместе с всадниками);
невыбранное остаётся на месте, хотя бы один флажок включён. Пересекающийся Move — одна команда. XYZ block transforms,
Y-rotation/mirrors существ, скорости/yaw/leash, sleeping/patrol/hive/portal anchors, hanging Facing и ItemRotation.
Неподдержанные tilted/entity-specific transformations явно отклоняются.
Repeat до 64 копий, include air, destination conditions, keep placing, nudges,
anchor и clipboard между документами. Take включает следование preview за курсором;
клик закрепляет, XYZ handles и координаты двигают, Apply принимает перенос.
Fragments сохраняет имя/tags/anchor/данные
и читает старые fragment bundles.

Find objects ищет блоки, существ и блоки с NBT по словам ID (`chest`, `armor stand`,
`north`) в выделении, во всей структуре или в 8 чанках вокруг камеры; сначала существа.
Страницы по 64, до 10000 строк при точном общем числе; Show переносит камеру,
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
Save as создаёт отдельный документ. Реальные power-loss/disk-full/in-game reopen
ещё не прошли приёмку.

Если мир после правок изменился вне Structura (например, в Minecraft), открытие
не падает: draft переносится в Drafts/Preserved, мир открывается как есть, а
notice называет чанк и говорит, были ли там несохранённые правки. Recover →
Reapply N edits kept … возвращает их preview поблочно: каждая правка помнит клетки,
изменённые относительно исходного мира, и только они ложатся поверх текущего мира;
остальные блоки сохраняют изменения из Minecraft. Drafts без этих отметок (старее
30.09) заменяют секции целиком, как раньше. Существа — только в колонках, где их
меняли; Apply — одно действие Undo.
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
Close: Save / Keep Draft / Cancel. **Recover** импортирует старые checkpoints в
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

Selection view справа от сцены: вкладка 3D вращает выделение (до 2 097 152 клеток и
131 072 граней, тот же mesher и текстуры, что сцена), наведение останавливает вращение,
перетаскивание поворачивает; пока строится новая модель, видна прежняя. Вкладка Six
sides показывает выделение сверху, снизу и с четырёх сторон в ориентации карты, цветом
блоков или семейств материалов. Наложения envelope (с контуром), aura, cavern и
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

Store/Products/Document общие для окна и batch; данные не зависят от Metal.
Recipe12/STQ3, source/8-column halo/assets/edits/LOD receipts; camera не входит в ключ.
Store256MiB, packets128MiB, GPU768MiB, disk2GiB; отдельно материалы/history/preview.
I/O pool2, terrain4, карты/правки/preview1. Три кадра в полёте, reversed-Z,
CAMetalDisplayLink, mipmaps/alpha coverage; LOD0–3 сохраняет точный collar.

Модели/статические объекты, .mcmeta animations, biome colormaps/overrides и 5×5
blending, AO полных кубов, сохранённый SkyLight/BlockLight, fullbright и fluid
levels/slopes/waterlogging. Свет не рассчитывается (решение пользователя): берётся
сохранённый в чанке, Fullbright делает всё ярким; после правки свет клеток не
обновляется, в сохранённом мире его пересчитывает игра. Трава болот берёт один из двух цветов по тому же
simplex-шуму biome info, что игра (seed 2345, сверено с клиентом 1.21.1 бит-в-бит);
лоза, сахарный тростник, стебли pink petals и вода в котле окрашиваются биомом. Font providers: bitmap/reference/space/legacy_unicode,
Unihex ZIP и TTF/CoreText; atlas ограничен 128 MiB. Unifont 1.21.1 лежит не в
client JAR, а в asset index; он сознательно не подключается: ~57 тыс. глифов подняли бы
атлас объектов с 34 до 128 МиБ ради редких знаков. Латиница, кириллица и греческий
покрыты bitmap-шрифтами игры.
Articulated armor-stand poses, small/invisible, head pitch, armor/leather dye,
палитры armor trims, collars/saddles и объёмные предметы в обеих руках.
48 слоёв детёнышей извлечены из рендера Minecraft1.21.1; 42 имеют hierarchy для
поз и оборудования. Особые позы (сидя/сон) и display transforms у display entities не
рисуются, как и в прежнем редакторе; игра не симулируется.
[Происхождение данных](Tools/README.md).

```sh
xcodebuild -destination 'platform=macOS,arch=arm64' -project swiftmetal/Structura.xcodeproj -scheme Structura -configuration Debug -derivedDataPath swiftmetal/build CODE_SIGNING_ALLOWED=NO test
./swiftmetal/run.sh --world /path/to/synthetic-world --edit-smoke --radius 32 --far-radius 32 --duration 15 --no-cache --drafts /tmp/fresh-draft --output /tmp/edit.json --screenshot /tmp/edit.png
```

Панели проверяются без окна: `TEST_RUNNER_STRUCTURA_INTERFACE_SNAPSHOTS=/tmp/ui` перед
той же командой `test -only-testing:StructuraTests/InterfaceTests` сохраняет их PNG.

204 XCTest passed без failures/skips; Release/ad-hoc package и независимые format checks.
16 пар Java форматов проходят три цикла возврата; 884736 блоков Apply/Undo/Redo
одной командой; cancellation во время I/O не принимает поздние страницы.
1620 состояний 18 исторических Bedrock схем независимо проверены Python decoder.
World/structure smoke выполнил revision6/Undo/Save as/reopen, без GPU validation
errors. Текущий показ не подтверждён: Mac заблокирован, что подтвердил CUA;
пользователь попросил продолжать код без разблокировки. Нулевой presentedTime
не засчитывается как visual gate. Числа и условия — [editor-pass.json](measurements/editor-pass.json).
Это functional fixtures, не полный performance gate; раскрытые панели,
gestures/узкое окно и ручной маршрут не приняты.
[Прежний M2 профиль](measurements/m2-throughput.json) не выдаётся за новый замер.

Спецификации: [Sponge3](https://github.com/SpongePowered/Schematic-Specification/blob/master/versions/schematic-3.md),
[Java LZ4](https://github.com/lz4/lz4-java/blob/master/src/java/net/jpountz/lz4/LZ4BlockInputStream.java),
[USDZ](https://openusd.org/release/spec_usdz.html).
