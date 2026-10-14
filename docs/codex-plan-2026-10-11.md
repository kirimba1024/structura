# Условия открытых работ Structura

Единственная очередь и приоритеты — [plan.md](plan.md). Этот файл задаёт условия
пунктов `admin:`, а не второй порядок работ. Результаты к 14.10.2026 —
[архив](archive/2026-10-14/admin-completed.md); текущие владельцы —
[архитектура](architecture.md), правила — [AGENTS](../AGENTS.md) и
[проверки](dev/verification.md). `admin:B4` и `debt:B4` из [долга](debt.md) различаются.

Гипотезу сначала воспроизвести; если она не подтверждается, закрыть с причиной.
Изменение принятого продуктового обещания требует решения. Условия ниже не
разрешают попутную перестройку или удаление полезных возможностей.

## Данные и удобство: оставшиеся условия

- **B8/T7. Версия блока:** сверить реестр 1.20.1, допустимые свойства и experimental
  flags. Имена — [0039](decisions/0039-world-block-name-registry.md), новые свойства
  1.21.1 — [0055](decisions/0055-world-block-property-validation.md), точные 1.20.4/1.20.5
  и waterlogged-conversion — [0057](decisions/0057-verified-historical-block-schemas.md);
  отказ несовместимой world-backed правки нужен до Apply. Чужие states сохраняются.
- **B16 [ПРОВЕРИТЬ]. Сжатие:** сравнить уровни 1 и 6 на настоящих чанках; измерить
  CPU, размер регионов и частоту внешних `.mcc`. Менять только при заметной пользе.
- **B6/U6. Масштаб и история:** измерить память 100/1000 жестов, больших clipboard
  и 4096 крупных Fill. Сейчас выделение ≤64 колонок, команда ≤128 колонок и
  ≤4 194 304 клеток; автодробления нет. Части операции должны иметь понятную историю.
  Автоматическое вытеснение Undo, дисковая история и recovery меняют
  [0002](decisions/0002-session-storage.md); предупреждение/Clear —
  [0043](decisions/0043-explicit-history-clear.md).
- **B9/U3. Исходники:** legacy temp без PID остаются для ручной диагностики;
  автоматическое удаление без доказанного владельца запрещено по
  [0008](decisions/0008-save-file-cleanup.md). Copy replaced files — отдельное
  изменение 0002. Changed files и предупреждение не доказывают остановку удалённого сервера.
- **U5/U7. Охват:** Find ограничен выделением/структурой/8 чанками от камеры,
  карта — R32. Issues: 32 последние уникальные строки; группировать причины со
  счётчиком, находки мира отделять от ошибок приложения. Мировой поиск — F1–F3.
- **U9/U10/F5. Моды:** Use mods folder читает из JAR только данные
  `assets/*/(blockstates|models|textures)`, лениво; Java-код не исполнять.
  Сейчас ≤8 ZIP-паков, каталог ванильный 1.21.1. Загруженные модовые blockstates
  должны попадать в каталог; отдельно проверить вид неизвестной модели offscreen.
- **U11. Совместимость:** один Read/Render/Write для мира и выделения; чтение,
  ресурсы, каталог и разрешённая запись имеют разные версии. Не обещать запись
  новой схемы по факту её чтения.
- **U12. Условия Replace:** показать `oak_stairs & @facing=north`; запись
  `oak_stairs[facing=north]` также фиксирует default остальных свойств.
- **U13:** начальный Cursor или понятная подсказка Tab вместо неожиданного Free look.
- **U14:** согласовать Copy/Duplicate/Place/Fragments; судьбу Fragments решить
  после проверки сценария, не скрывать полезную функцию по совету аудита.
- **U15:** отделить генераторский отчёт от анализа выделения; прояснить смысл
  room_count и различие 6/26-связности. Изменение отчётных полей требует проверки потребителей.
- **U16:** пять коротких рецептов: crash→объект, потерянные вещи, лаг,
  перенос игрока, откат участка из бэкапа; Guide без хроники кэшей/замеров.
- **U17:** ошибки Save/Apply объясняют следующий шаг, например Export selection.

## Отклик и прогрузка: R1, R4–R7

- **R1. Числа для согласования:** видимое подтверждение ввода ≤100 ms;
  flight/pan/zoom ≤16,7 ms p95, ни одного кадра >50 ms при фоновой загрузке;
  готовый малый результат ≤300 ms. Длинные Open/Save/Fill/Find/Scan с первого
  кадра дают прогресс и Cancel, интерфейс остаётся доступным. Проверить на M4 Pro.
- **R4/T10. Явный Release-профиль:** Open большого мира, длинный мазок, крупный Undo,
  Inventory search, Save 50 колонок, Inspect большого NBT под диагностикой R2:
  цель — 0 ступоров >250 ms и p99 <50 ms. Обычные correctness-тесты без ms-лимитов.
- **R5. Остальные busy-гейты:** таблица «какое действие что блокирует»; независимые
  действия доступны, отказ объяснён. Очередь Save после Apply — отдельный сценарий,
  с сохранением принятых записей и частичного отказа.
- **R6. Оставшийся отклик:** первая доставка новых плиток, показанный кадр,
  первое масштабирование Six sides и живой простой. Проверенные границы пауз —
  [0044](decisions/0044-hover-and-map-notice-boundaries.md); не повторять устранённые задержки.
- **R7. Камера/доставка:** latest-only позиция, input-to-present и CPU encode;
  поздний старый центр не публикуется. Общий source/decode сохраняется, независимая
  доставка карты отклонена по [0010](decisions/0010-independent-map-delivery.md).
  Save одной колонки не отменяет три соседних чтения; зависшая карта не задерживает 3D.
  Полная смена документа инвалидирует всё. Прототип сравнить по cold/warm R512 и памяти.
- **R7/T12. Отмена:** WorkScheduler удерживает running/outstanding до физического
  конца синхронной работы; это квота задач, не фиксированные потоки. Быстрая отмена
  ожидающего и завершение принятого Save — разные сценарии. При изменении пула
  нужны blocked-write/cancel/quit gates по [0007](decisions/0007-accepted-writes-on-exit.md).
  Таймаут не разрешает убить запись; force quit — отдельное решение.
  SE-0417 не обеспечивает принудительную отмену или bounded pool; синхронные циклы
  проверяют отмену, unstructured Task не наследует executor preference.

## Настоящие входы и независимая проверка: T1/T2/T6/T7/T8/T9

T3 закрыт; его результаты и контракты отказов — в [архиве](archive/2026-10-14/admin-completed.md#сохранение-и-сохранность).
Подготовленный локальный харнесс — [0054](decisions/0054-local-server-oracle-harness.md),
команды — [tools](../tools/README.md). Он ещё не подтверждает запуск настоящего Minecraft.

- **T1. Корпус:** `fixtures/worlds/` всего ≤10 MiB, каждый мир ≤1–2 MiB,
  1–4 чанка: сундук с предметами, сущность с пассажиром, животные, табличка.
  Нужны vanilla 1.20.1/1.21.1 и Forge 1.20.1/NeoForge 1.21.1 без контентных модов.
  В README: чем создан, версия, команда. Настоящие поля загрузчика; добавленные
  `ForgeCaps`, `neoforge:attachments`, модовые BE/палитры — только по документации
  со ссылкой. Не класть чужие моды/ассеты, большие миры или полные registry reports.
- **T2 на T1:** изменить один блок → Save → независимо сравнить typed NBT.
  Разрешены только явные изменения `block_states` нужной секции, SkyLight/BlockLight,
  Heightmaps, isLightOn, тиков изменённых клеток, POI Valid и правленых сущностей.
  Чужие ключи и NBT-типы неизменны; соседние чанки имеют прежний payload.
- **T6. Реальные отчёты/логи:** обезличенные vanilla entity/BE и Forge/NeoForge,
  несколько секций и строки F4; координаты, неоднозначность и измерение берутся
  из входа. Четыре проверенных фрагмента B3 не закрывают полный корпус.
- **T7. Оставшаяся версия:** независимый `--reports` 1.20.1 и B8;
  полный JSON в build, компактная fixture в тестах. Проверка 1.21.1 уже выполнена.
- **T8. Сервер, только по запросу:** копия T1 → правка WorldOracle через
  Document/WorldFiles → `--nogui`, `forceload add`, `save-all flush`, `stop` →
  анализ реального latest.log → Structura перечитывает серверную перезапись.
  Правки, UUID родителя/пассажира и модовые поля остаются; нет ошибок чанков/BE
  и дублей UUID. Шаблоны ошибок откалибровать по реальным логам.
- **T9. Игровая приёмка:** dedicated server, 5000 профилей, Paper/Spigot;
  смена измерения игрока и reopen после Save. Синтетические раскладки не заменяют игру.

Пути к server.jar/установщику и версии даёт пользователь. Скачивания требуют явного
разрешения по AGENTS; принятие EULA — решение пользователя. Исходники неизменны,
запись только в новые временные копии; команды/PID/логи/снимок/результат в build/dev/runs.
Minecraft не включать в обычный набор тестов.

## Быстрый контур и конкурентность: T11/T12

- **T11:** `./dev test fast` ≤3 min; добавить T1 и разобрать остаток медленных
  сценариев по top-20 `.xcresult`. Сначала причина и цена setup, затем меньший
  correctness-вход или явный perf-профиль. Чистую логику переносить в test target
  владельца при реальном выигрыше, без массового движения тестов.
- **T12:** Metal lifetime/GPU callbacks и macOS 15 остаются отдельной проверкой.
  TSan — явный отдельный build и неизменный снимок, timing не сравнивать с Release.
  Swift 6/TSan не доказывают отсутствие логических гонок: нужны gates, identity/revision
  и независимые offscreen-пиксели. Пройденные scopes — в архиве.
- Новый важный expected — файл игры или буквальная таблица малого примера;
  один раз подтвердить подходящей намеренной ошибкой. GUI/batch сравнивать с одним
  независимым результатом. Общие инварианты T2/T3/T5 сохраняются.
- Не вводить coverage-квоты, mutation-framework, массовую миграцию Swift Testing
  или параллельные GPU/файловые тесты без изоляции. Layout/getters без сценария не тестировать.

## Диагностика администратора: F1–F7

Это условия кандидатов; приоритет задаёт только очередь. Новый принятый F-блок
начинается с batch/headless, затем UI; решение фиксируется коротко.

| ID | Сценарий и результат |
|---|---|
| F1 | Read-only World Doctor: `--batch scan --input <world> [--dimension id] --output report.json`, World → Scan world. Нечитаемые чанки с причиной, неверное место, внешние `.mcc`, DataVersion/InhabitedTime, density entities/items/BE/hoppers, top-N и карантин. Поток, охват, прогресс, Cancel, Go to; «не прочитано» ≠ «нет». |
| F2 | Обзор наличия/свежести из заголовков регионов без decode; слой плотности — готовый результат F1. |
| F3 | Явный мировой InventorySearch/ObjectSearch по измерению/регионам, UUID/namespace; поток результатов. Не добавлять в Open/полёт. |
| F4 | latest.log/debug.log: ошибки chunk location/load, пропущенные BE, ticking/Neruina. Использовать только явные координаты/ID, как crash inspector. |
| F5 | Данные модовых ресурсов и каталог по U9/U10; код модов не исполнять. |
| F6 | Проверить оставшийся серверный цикл на локальных копиях; Changed files не гарантирует синхронизацию или остановку удалённого сервера. |
| F7 [РЕШЕНИЕ] | Batch-правки мира с dry-run: удаление сущностей ID/UUID в области и чанков по F1 для регенерации. Сейчас batch экспортирует структуру; изменение записи требует решения. |

## Сущности и окружение: F8–F14, V1, V9

F8–F12, V1 и сохранённые позы/клипы V9 уже запрошены пользователем; повторное
подтверждение не требуется. Живой rig всей сцены V9-C — отдельное решение.
F13 исследован, F14 остаётся кандидатом. Каждый визуальный блок имеет отдельную приёмку.

### F8. Reload entities nearby

Явная кнопка перечитывает payload ограниченного радиуса доступных колонок.
Заголовок 8 KiB/timestamps — кандидаты, не доказательство неизменности:
обнаружить две записи за секунду и замену с тем же заголовком через содержимое/digest.
Контракт Document/WorldFiles → ограниченная доставка Streaming, без второй копии мира.
Правленые колонки/черновики пропустить с причиной; Save дождаться или отказать.
При конкурирующей записи один повтор, затем ошибка. Результат updated/unchanged/
skipped/failed; Cancel и устаревшая ревизия не публикуются. Без нажатия новых I/O/
таймеров нет. Это последний Save сервера; RCON и живой тик не входят.
Откат не перекрывает локальные правки; цену чтения/пересборки измерить.

### F9/F10. Экипировка и общий skin

F9: зомби/скелет с бронёй/оружием → заменить предмет → Preview/Apply/Undo/Save/reopen;
независимые пиксели и NBT. Native minecart/armor trim сохраняют namespace по
[0056](decisions/0056-native-entity-and-trim-identities.md); неизвестное помечается явно.
Гипотезы подмены `mod:chicken`/`mod:diamond_sword` сняты по коду и CPU-проверке.
Далее body armor животных, предметы на голове и equipment assets нужной версии;
чужие components сохраняются. Нет постоянной новой работы на кадре.

F10: один готовый результат внешности (источник, texture key, classic/slim, слои,
ревизия) для scene/Individual/maps/thumbnail/preview/export. Assets разрешает данные,
Meshing строит части, Rendering принимает результат. Сначала явный PNG/профиль и
правила default по UUID: 64×64 RGBA = 16 KiB, старый 64×32 требует правил игры.
Локальный cache без связи hash↔UUID не доказывает skin. Автоматический сетевой
источник — при включённом режиме, с разрешением на скачивание, ограниченными
очередью/кэшем/Cancel; Open/полёт/выбор не ждут. Поздний ответ не меняет другого игрока,
обновляются только зависимые экземпляры, без перепаковки атласа/всего мира.
Offline-mode/SkinsRestorer может требовать серверную texture-property или явный PNG;
player .dat не хранит исторический skin. Без источника честный default/unknown.
Проверки: контрастные PNG, classic/slim, слои/экипировка, два игрока, поздние ответы,
scene/preview/thumbnail. Cape/elytra — следующий слой.

### V9. Позы, клипы и жест головы

- **A:** статические позы из сохранённых NBT: Sitting/Sleeping/Crouching, LastPoseTick,
  state, BatFlags, Peek, sleeping_pos, FallFlying, DeathTime/HurtTime/TicksFrozen,
  Pose стойки. Экстрактор той же версии вызывает setupAnim с нужными флагами и
  выгружает трансформы для ArticulatedModel.local; замерить bundle/память/пересборку.
  Rotation не восстанавливает отдельный взгляд головы, шаг или атаку.
- **B:** клипы Individual/выделения Idle/Walk/Sit/Sleep, AnimationDefinition
  linear/catmullrom; процедурный setupAnim сэмплировать в клипы. Модели/анимации из
  одной версии, начало с необфусцированного 26.x; цена одной preview-сущности во время Play.
- **C [РЕШЕНИЕ]:** живые экземпляры с матрицами частей на GPU, малый радиус,
  выключено по умолчанию. On требует постоянных кадров; Off сравнить по R512/кадру.
- **D:** предел ручного взгляда извлекать по типу/версии; AI-предел 40° не запрещает
  исходный NBT, глобально его не обрезать. Сохранённая поза и ручной жест различаются.
- GeckoLib: сначала статические `.geo.json`, затем `.animation.json`/подмножество
  Molang вместе с F5. Связь entity→ресурс проверить через GeoModel, не угадывать по ID.

### F11. Эффекты в 3D

Один результат внешности для scene/Individual/preview: сохранённые Effects с ID,
amplifier/duration/ambient/show_particles и чужими полями, огонь/glint/glowing/
доступные particles по правилам версии. EntityAura — обводка редактора.
Duration не отсчитывать от Open как состояние сервера; Invisible/показ скрытых
имеют явные правила. Галочка Entity effects и Pause на состоянии Save.
Particles/glint ограничены радиусом/числом/GPU-временем. Фазы игрового тика не
сохранены; не обещать исторический кадр. Unknown-модовые эффекты сохраняются,
Java не исполняется. Выключенная ветка не добавляет таймер.

### V1. Только сохранённый свет

Прямое ограничение пользователя: свет никогда не считать и не пересчитывать,
BFS/light engine запрещены. Читать SkyLight/BlockLight по запросу On/Off:
2048 bytes/канал секции 16³, до 4 KiB сырого света плюс GPU/cache.
Изменённая/отсутствующая секция unknown/stale: writer удаляет свет и ставит isLightOn=0.
Off не разворачивает nibble-данные/не создаёт GPU-ресурсы; переключение использует
готовые данные. Сначала отдельный buffer/texture; четыре угла, интерполяция, стыки,
stale и A/B. Упаковка в старший байт Quad.tint — только после ABI/пикселей/замера,
учесть cache version и merge. Спавн — отдельная приблизительная диагностика
с правилами версии/биома/моба/коллизии, не вывод из одного света.

### F12. Небо, облака и погода

Game environment: Sky/Clouds/Weather и Pause animation; по умолчанию Off до A/B.
Это показ без записи в мир. WorldFiles → immutable WorldModel → Assets → Rendering;
I/O из Metal и второй набор правил Shell не допускаются. Ресурсы активного клиента/
паков, сохранённое время/погода, dimension type/биом: Overworld цикл/луна/звёзды/
рассвет, Nether своя атмосфера без обычных осадков, End skybox, custom limitations.

Старые версии: level.dat; 26.1: `data/minecraft/world_clocks.dat` и
`data/minecraft/weather.dat`. С 1.21.11 `data/<namespace>/timeline/<id>.json`
подключается через dimension type; 26.1 добавляет world clock. Один evaluator
visual attributes dimension→biome→timeline→weather; формат проверять по версии,
unknown track/easing не подменять linear, cubic Bézier решать по x.
Общий gameplay interpreter не нужен, погода не полностью data-driven.

Сначала небо, затем облака, затем осадки — отдельные блоки. Seeded stars готовятся
один раз (1500 попыток, seed 10842 в изученной игре), не random на кадре.
Облака: игровые texture/геометрия/высота, клеточный reuse + shader offset;
2D DDA — измеряемая альтернатива. Не задавать всем версиям одну высоту/текстуру.
Осадки: ограниченные GPU instances, доступные биомы/высоты/крыши вне кадра;
обновлять при включении и смене доступных колонок, после правки крыши инвалидировать.
Не расширять terrain demand. Свет — отдельный V1. Pause сохраняет время; переходная
сила дождя, молнии и фаза particles не восстанавливаются полностью.

Offscreen: день/ночь/фазы, облака сверху/снизу, дождь/снег/сухой биом/крыша,
Nether/End/custom, повторный On/Off. Off сохраняет прежние пиксели без новых I/O/
таймеров. Проверить порядок с водой/translucent в общем pass; дополнительные
passes — по depth/blending и цене attachments. Измерить encode/GPU/overdraw,
память, toggle и cold/warm R512. Idle display link — отдельный PERFORMANCE-блок.

### F13/F14. Звук и сохранённый декор

F13: выбрать объект/event → Play/Stop одного audition-голоса активного клиента/пака.
Связь event извлекается по версии. Assets: sounds.json/namespaces/override/веса/
ссылки/volume/pitch/attenuation/stream с лимитом циклов и глубины; 1.21.1 hashed assets
в assets/indexes/17.json. Декодировать выбранное вне GUI, PCM cache по digest в бюджете.
Не скачивать весь набор/не декодировать все события при Open. AVAudioEngine —
отдельный владелец при реализации; realtime callback без I/O/выделений.
AVAudioEnvironmentNode: mono positional, stereo остаётся stereo; pitch меняет
скорость/длительность, без time stretch. Поддержку Ogg на macOS 15 проверить отдельно.
Off останавливает engine/подготовку, поздний ответ после смены мира не звучит.
Далее явные biome/dimension/weather/ближние lava/fire/portal и звук правки;
кандидат ≤16 голосов с замером и отбором без скана мира. Random tick sampling
требует проверки вероятностей/условий; музыка/мобы отдельно opt-in. Save не хранит
события звука, шаги камеры/случайный гром не являются реконструкцией сервера.
Тесты: Ogg/override/namespace/cycle/битый файл, offline rendering left/right/
attenuation, Off/смена мира во время decode, память/голоса. PHASE пока избыточен.

F14 кандидат: сначала item_frame/glow_item_frame с ItemRotation и painting variant/
размер/направление, затем block/item/text display transformation/текст.
Общий mesher/glyphs/внешность, без копии для Individual. Map data в рамках читать
по запросу, bounded texture cache. Настоящее сохранение: четыре направления,
Preview/Apply/Undo, unknown без ванильной подмены. Книги/крышки/beacon/portal shaders позже.

Для всех новых режимов: ограниченные buffers/instances/frustum, прозрачный overdraw
измерить; ICB/GPU culling только по encode/видимости. Новый ECS/scene graph/particle
framework/Metal 4 не является предпосылкой. On/Off проверяются отдельно от R512:
CPU, GPU, RAM/VRAM, idle, 1/16 audio voices; дальность/качество сохраняются.

## Остальные кандидаты: V2–V8

Выбор и приоритет требуют сценария пользователя; они не расширяют текущий блок.

| ID | Минимальная полезная версия |
|---|---|
| V2 | Diff с бэкапом: region→payload→section→cell mask, timestamps только подсказка; preview было/стало, Restore участка через Apply/Save. |
| V3 | Связная постройка без ground/foliage, bounded 6/26 flood fill с контуром/Cancel; обычное выделение для Move/Export. |
| V4 | X/Y/Z clip plane и Find/Scan сквозь стены. Томография использует Slice; пространственный Cut требует новых внутренних граней. |
| V5 | Surface heatmaps density/InhabitedTime/возраст из F1, Go to. |
| V6 | Производный bounded Bloom-индекс F1 по palette/entity/item ID; decode кандидатов, свежесть по содержимому. Неполный охват не говорит «не найдено». |
| V7 | Плавный Go to через карту; загрузка цели начинается сразу. |
| V8 | Совпавший уникальный item ID в разных местах — факт с обоими путями, без обвинения. |

Material/Structure Health Lens начинают с загруженного выделения и unknown-охвата;
Time Scrubber с travel, Three-Way Diff с выбранной базой и конфликтами NBT/UUID.
Cartographic Poster — bounded offscreen/tile: RGBA 32768² = 4 GiB.
Boolean Sculpt/Thickness/Placement Magnet используют текущие маски/опоры; EDT только
для выбранного инструмента (128³ UInt32 = 8 MiB без scratch, radius 256 ≈70 млн клеток).
Block-to-World Zoom/Cave Anatomy/LOD — отдельные функции; точный R32 не замедлять,
unknown не воздух. Torch Laboratory не разрешает перерасчёт V1. Ribbon/Watershed/
Weathering/Growing Facade — отдельные прототипы, без shared framework заранее.

## 8.1 Контекст, граф и проверки

- Прототип MemberImportVisibility (SE-0444), прямые imports/extension members и
  20 рёбер аудита — гипотезы. Проверить package/app/Xcode Debug/Release; стоимость
  сборки отдельно от скорости мира, действующие запреты/исключения сохраняются.
  Проверки графа уже принадлежат Package.swift по [0034](decisions/0034-package-target-architecture-check.md).
- Наборы владельцев: явные сценарии и package/Xcode-маршрут, обязательные соседние
  gates в карточке. Импорт не доказывает владение тестом, перенос только при касании.
- Ablation — отдельный явный запуск с SHA/командой/логом, не pre-commit;
  счётчики try?/actors/Any/imports и regex исторических имён не являются находками.

## 8.2 Аудит 12.10: добавления и уточнения

Здесь только оставшиеся условия присланных аудитов; [долг](debt.md) хранит находки.

- Ресурсы: физически cold чтение, первый GPU-кадр, peak memory, content reuse
  специальных NBT-моделей. Два Open/смена пака/Cancel/закрытие, одинаковые кэш/fixtures.
- Типы: коды read/support/limit/conflict и один status formatter; StructureFileKind
  у Formats, quads/CameraFrame у RenderStyle с Swift/Metal ABI. Начать с одного пути.
- Lifetime: узкие услуги Composition, отмена/наблюдение по UI-сценарию, принятый Save
  сохраняет 0007. Главная сцена + Workshop: RSS/GPU, удержание после закрытия/pressure.
- Тесты/CI: малый синтетический pack и фиксированные входы; клиент отдельный opt-in
  с версией/digest. Пакетный CI без чужих assets; отсутствие клиента — явный skip.
- macOS/UX: dark theme/шрифт данных/accessibility, focus/числа/NBT/узкое окно;
  иконка/Finder/file types/Open Recent/drop/Orbit/трекпад/папки-паки — отдельные блоки.
  Monocraft/пиксельный стиль сохраняется; менять канон только согласованным решением.
- M5: Developer ID/notarization/macOS 15 и provenance/права ObjectModels/registry/
  fixtures перед публичным релизом. Существующий package smoke не закрывает эту приёмку.
- Диагностика: экспорт с удалением домашних путей/UUID; бинарное содержимое raw ZIP
  ещё не оценено. Cache version включает схему/алгоритм/ресурсы; bounded ZIP/NBT,
  битые входы, links/lease/конфликты проверять при изменении соответствующего пути.
  Runtime/DerivedData/runs очищать только после завершения процессов.

## 8.4 Упрощение без потери возможностей

[0015](decisions/0015-target-shape.md) задаёт направление, не новую архитектуру.
Общая таблица команд/Destination, явные preview/selection/OpenRequest/clipboard
переходы — отдельные малые блоки после проверки побочных эффектов.

- Миникарта/Expand/Top/Slice/Projection по [0014](decisions/0014-expandable-minimap.md);
  Isometric и XY/ZY сохраняются. Overview не заменяет точный click/depth/filter/height.
  Cave/Cutaway/Auto в моделях/растерах/тестах не удалять по невидимости UI.
- Анализ: материалы/связность/air pockets/door approaches и PlacementAnalysis/
  ComponentFilter имеют потребителей, включая JSON batch. Гистограмма — отдельный
  кандидат; удаление эстетики/entropy/compression/light/sparkline меняет контракт.
- Общий Move сохраняет Snap/дробные координаты/оси/90° блоков/шаг/повтор/Duplicate.
  CPU raster, USDZ/VOX/STL, Fragments, crash inspector/LegacyDraft сохраняют сценарии;
  WorldEdit дополняет DSL/NBT/seed. Compact tools оставляет видимый More tools.
- Player/level.dat/history/Save объединять только после typed round-trip,
  конфликтов/смены мира/частичного отказа; не обещать общей дисковой транзакции.
  Отмена не заменяет версии документа/ресурса/каталога/панели и ожидание записи.
- Overlay сохраняет deletion ghost/destination-only Move/показ до нового terrain;
  черновой DocumentView сравнить с откликом кисти. Targets/limits объединять по
  обязанности, не заданному числу. CPU-headless, performance report и input-to-present сохраняются.
- Очевидно неиспользуемое удалять после проверки вызовов; спорное удаление полезного
  сначала согласовать. Форматировать затронутое, массовый swift-format не требуется.

## 8.5 Разбор алгоритмических советов

Каждый кандидат проходит [0019](decisions/0019-optimization-complexity.md): текущий
сценарий, исходные числа, абсолютный порог пользы и условие остановки.

- **Палитры:** целая секция/условие только по состоянию, существующие SectionPage/
  SectionIndices. O(P) относится к палитре; masks/counts/NBT/dirty могут требовать
  клетки. JSON изменённой страницы/baseline профилировать отдельно. StateID/Dense16/
  persistent catalog и частичное упрощение height/NBT-условий — только по профилю.
- **Preview:** prepare от настоящего снимка, revision/source/edit-limit checks,
  UUID/NBT/seed совпадают с preview, один Undo. Временный пустой DocumentView не
  даёт нужный before/baseline; устаревшее подготовить заново. Контракт принятия —
  [0021](decisions/0021-prepared-edits-and-local-freshness.md). PreviewVertex не пригоден
  для прямого TerrainPacket: adoption готовых мешей только после совместимого формата
  и зависимых соседей, committedPreview до этого сохраняется.
  Incremental stroke только для идемпотентных действий; Smooth/накопление по порядку.
- **Секции:** сначала счётчики реальных builds; halo одного блока 1/2/4/8,
  всей секции до 27. BiomeBlend radius 2 и другие зависимости объявить отдельно.
  AO/жидкости/unknown/сложные модели сохраняются; binary fast path после профиля.
- **GPU:** opaque/cutout, sort, makeBuffer/install и submitted quads первыми.
  Секции не обязаны стать draws; arenas/ICB/meshlets/cave graph — независимые эксперименты.
  Presented fps и command-buffer GPU interval различаются; input-to-present/pacing
  измерить отдельно, не объявлять 120 Hz по одному числу.
- **Чтение/карты:** WorldStore уже общий source/decode, BlockRay уже DDA.
  Byte/MUTF-8/unpack/pread или второй selective NBT-parser — только по найденной цене,
  parser требует differential corpus. Общие material/camera, точный voxel Slice,
  дешёвый overview сохраняют pixels/depth/known и click. LOD не условие ускорения R512.
- **Запись:** clonefile сам не ускоряет writer полного Data; сначала Save/bytes written.
  Cold history/durable recovery меняют 0002. TerrainDiskCache сериализован/DELETE;
  batch touches — первый кандидат, multi-connection WAL без причины не вводить.

Сравнивать независимые процессы на одинаковых fixtures/кэше/дальности/качестве:
первое полезное изображение, точный результат, отклик, CPU/GPU, peak RSS/VRAM,
resident/selected/submitted quads, install stalls и bytes written отдельно.
Harness: 20 пар, bootstrap, допуск регрессии 5% + 0,2 ms; шум/inconclusive не закрывает
проверку. Off не добавляет работы в Open/terrain. Дополнительный allocator/scheduler/
pass/parser обосновывается пользой сценария; малый выигрыш при росте сложности — остановка.

## Нерешённые вопросы

- Пути/версии серверов и разрешение на скачивания для T1/T8; EULA решает пользователь.
- Приоритет F1–F7 и нужна ли F7; выбор остальных V-кандидатов после V1.
- Принять ли числа R1 как ориентир; цена новых визуальных режимов ещё не измерена.
- Менять ли 0002 ради Copy replaced files/вытеснения Undo; живой rig V9-C отдельно.

Выход/Esc, предпочтения, Clear history и карантин уже имеют решения в архиве;
повторные вопросы о них удалены. Источники исследований —
[архив исходных ссылок](archive/2026-10-14/admin-completed.md#источники).
