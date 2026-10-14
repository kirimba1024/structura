# Админские блоки Structura: результаты к 14.10.2026

Архив выполненного и проверенной базы из подробного плана 11.10.
Снимок до уборки документов — `4550b58c44b5d370e9f02e52092a6f7aa8169b25`.
Очередь — [plan.md](../../plan.md), оставшиеся условия — [подробный документ](../../codex-plan-2026-10-11.md).
Записи ниже относятся к указанным снимкам и scopes; headless не заменяет живую
приёмку, проверка синтетического мира не означает проверку настоящим Minecraft.
Команды, PID, логи, результаты и SHA-256 — в связанных отчётах и build/dev/runs.

## Сохранение и сохранность

| ID | Результат | Решение / проверки |
|---|---|---|
| B1 | Выход ждёт принятые записи и ActionJournal, включая queued Save и прежний профиль после смены мира. GPU не ждёт. | [0007](../../decisions/0007-accepted-writes-on-exit.md), [0022](../../decisions/0022-safe-workspace-exit.md); ранние Debug/Release: 49 hosted и 11 package + 49 hosted без пропусков. |
| B2/T4 | Битые entity/BE сохраняются raw-NBT с причиной; колонка читается, Issues/Preview/Apply/Undo удаляют только выбранное, обычный Save сохраняет остальные байты. | [0050](../../decisions/0050-raw-nbt-list-records.md), [0051](../../decisions/0051-world-record-quarantine.md), [165 Debug/Release/ASan и A/B](../../../measurements/world-quarantine-2026-10-13.json). |
| B6 | 90%-предупреждение лимита 4096, явный Clear history сохраняет правки/dirty/Save/retry; нет молчаливой обрезки. | [0043](../../decisions/0043-explicit-history-clear.md), [0045](../../decisions/0045-save-all-with-cleared-history-and-player.md). |
| B7/B12 | Неподдерживаемая колонка отклоняется до Preview/Apply; исходный DataVersion entities сохраняется, новый задаётся явно. | [0029](../../decisions/0029-world-write-versions.md). |
| B8, имена | Подготовка world-backed правок проверяет ванильное имя по версии чанка; чужие states не стираются. Свойства/experimental flags не закрыты. | [0039](../../decisions/0039-world-block-name-registry.md). |
| B9 | Старый `.mcc` удаляется после публикации региона; все digest проверяются до записи. Temp PID/UUID очищается только при подтверждённо завершённом владельце под lease. Legacy/active/links остаются. | [0008](../../decisions/0008-save-file-cleanup.md), AnvilWriterTests/PlayerStorageTests. |
| B10 | Общий лимит глубины NBT 512, binary/SNBT/type restoration обходят дерево стеком; byte/node limits сохраняются. Простое повышение depth переполняло worker stack. | [0028](../../decisions/0028-bounded-deep-nbt.md). |
| B11 | Sparse-секция получает целый NBT ближайшего исходного биома; unknown dimension без исходных данных отклоняется. | [0013](../../decisions/0013-new-section-biomes.md), SectionBiomeTests. |
| T2/T5 | Typed NBT/чужие поля/соседи и последовательности Document проверены на синтетических мирах. Игровой корпус остаётся отдельной работой. | [0025](../../decisions/0025-save-preservation-and-retry.md). |
| T3 | Полный перебор отказов совместного Save мира/структуры/профиля, переносов UUID и циклов; retry сходится, родитель/пассажир не теряются. | [0053](../../decisions/0053-save-all-failures-and-entity-transfer-publication.md), [279 проверок в каждом Debug/Release/ASan](../../../measurements/save-failure-2026-10-13.json). |

T3: 96 вариантов Save all по шести файлам, 40 переносов UUID между регионами,
16 циклических отказов. Поздний отказ отдельного/вложенного профиля обновляет receipt
и сохраняет dirty до retry. Каждый установленный файл целиком старый или новый;
после успешного повтора нет `.structura-write-*`. Обычный Save имеет A/B в отчёте.

Карантин: 20 независимых Release-пар decode/карты/R512/offscreen GPU прошли допуск.
Ранний полный прогон и два ASan-сбоя сохранены в отчёте; финальный scope указан отдельно.
Живое окно и серверный oracle этим не закрыты. Общие malformed-контракты T4 —
[0030](../../decisions/0030-malformed-world-contracts.md): NaN/20 000 records/дубли BE/
Position/depth/компрессия/обрезанный чанк/legacy Status, причина видна в Issues.

## Серверные данные и ежедневный UI

| ID | Результат | Решение / проверки |
|---|---|---|
| B3 | Crash report сохраняет Level dimension между секциями; четыре настоящих фрагмента, неоднозначность/unknown и поздние метаданные проверены. | [0024](../../decisions/0024-crash-report-level-dimension.md). |
| B4 | Ники из parent/usercache.json dedicated server; локальный world cache приоритетнее, лимит 4 MiB прежний. UUID case/override/битый cache, неизменность исходника покрыты. | PlayerStorageTests; серверные имена/смеси/cleanup — `1e59dc2a`. |
| B5/T9 | Каталог 5000 игроков без чтения всех NBT, выбранный профиль в фоне, кэш 16 чистых профилей; dirty drafts сохраняются, metadata limit даёт Issue. | [0032](../../decisions/0032-lazy-player-catalog.md), PlayerStorageTests/LazyPlayerProfileTests. |
| B13/B15 | Готовые 1.13 postprocessed/fullchunk до DataVersion 1911, исходный Status; Paper/Spigot sibling Nether/End, свои level.dat/высоты, общий каталог игроков, Save/reopen. Запись старых версий не расширена. | [0031](../../decisions/0031-server-world-layouts-and-legacy-status.md), ServerWorldTests. |
| B14 | Пробелы/переносы смеси `2 * stone` не меняют результат, пустые/malformed/overflow явно отклоняются. | BrushMaskTests; новый тест воспроизвёл прежний баг. |
| U1/U2 | Закрытие как ⌘Q с Save and quit/Don't Save/Cancel, двойной Esc не выходит; Return/Esc листа соответствуют Save/Cancel. | [0022](../../decisions/0022-safe-workspace-exit.md), выход `7a005c66`; живая M3 остаётся. |
| U3 | Changed files перечисляет записанные/удалённые пути, включая профиль и partial Save; недавние level.dat/ближние регионы дают предупреждение без полного скана. | [0047](../../decisions/0047-session-changed-files.md), [0048](../../decisions/0048-recent-world-write-notice.md). |
| U4 | UserDefaults: клиент/паки/недавние/вид/карта/материалы/экспорт; документ открывается явно, Undo/правки в памяти. Пункт предпочтений 0002 заменён. | [0049](../../decisions/0049-persistent-workspace-preferences.md). |

Решения по выходу/Esc, Clear history, предпочтениям и направлению карантина приняты.
Прежние вопросы 10.1/10.3/10.4/10.6 не являются открытыми запросами на подтверждение.
U8 не отдельная новая задача: B2/B5/B10 уже разделили защитные лимиты и сохранность.

## Подготовка, ресурсы, карты и отклик

| Блок | Проверенный результат | Решение / база |
|---|---|---|
| Document | Составной digest pageDigests/entityDigest без повторной кодировки всех секций колонки; JSON изменённой страницы/baseline остаётся. | [0016](../../decisions/0016-composed-column-digests.md). |
| Voxel | Палитровые результаты целого state-only predicate; height/NBT остаются поклеточными, seed/gradient сохраняются. 65 536 клеток: 12,26→2,80 ms; plain Fill 6,47→6,36 ms без заявления ускорения. | [0017](../../decisions/0017-palette-predicate-results.md). |
| Preview | Дешёвая freshness/volume layers и prepared edits от реального снимка; принятые изменения/Undo/UUID/NBT сохраняются. | [0020](../../decisions/0020-cheap-freshness-and-volume-layers.md), [0021](../../decisions/0021-prepared-edits-and-local-freshness.md). |
| Кисть/сущности | Точный ghost, bounded preview, цель размещения, 6 sides/Isometric; жесты/курица/подготовка — `5a5d4c73`. | [0011](../../decisions/0011-brush-ghost-and-bounded-preview.md), [0012](../../decisions/0012-entity-placement-target.md). |
| Карты | Миникарта с Expand, Top по умолчанию, Slice/Projection; остальные виды сохраняются. | [0014](../../decisions/0014-expandable-minimap.md). |
| Cursor/Open | Content-image обычного блока и bounded session reuse; два документа, смена/порядок файлов и Cancel покрыты. CPU Open A/B 685→25 ms не доказывает cold GPU/RSS. | [0018](../../decisions/0018-cursor-content-images.md), [0023](../../decisions/0023-session-resource-reuse.md), [0027](../../decisions/0027-open-and-durability-profile.md). |
| R7 | Локальная инвалидизация Save; соседние чтения продолжаются, late result отвергнут. Независимая доставка 3D/карты отклонена по CPU/памяти, общий decode сохранён. | [0009](../../decisions/0009-local-source-invalidation.md), [0010](../../decisions/0010-independent-map-delivery.md), [синтетическое сравнение](../../../measurements/streaming-save-2026-10-11.json). |
| R2/R3 | Scoped heartbeat без idle-таймера; 20 независимых процессов/режим, верхняя CPU overhead Profile 0,64% при пороге 1%. Десять команд сразу показывают принятие до исполнения task. | [0033](../../decisions/0033-scoped-main-thread-diagnostics.md), CommandAcknowledgementTests в fast. |
| R5 | ActionBar и основные native menu команды объясняют отказ; разрешения сохраняются. Остальные busy-гейты/очередь Save не закрыты. | [0040](../../decisions/0040-primary-command-restrictions.md), [0046](../../decisions/0046-native-menu-command-reasons.md). |
| R6/П53–П55 | Снимок камеры для компаса/подписей/карт, typed hover key, terrain demand при смене колонки/поколения. | [0036](../../decisions/0036-camera-presentation-events.md), [0037](../../decisions/0037-typed-hover-key.md), [0038](../../decisions/0038-terrain-column-requests.md). |
| R6, каталоги | Open/Page/Category без поисковой паузы; resourceSearch задерживает только ввод трёх каталогов; inventory click не ждёт 35 ms. | [0035](../../decisions/0035-resource-browser-input-delay.md), [0041](../../decisions/0041-resource-search-input-policy.md), [0042](../../decisions/0042-inventory-read-without-click-delay.md). |
| R6, 33/200 ms | Готовые hit/Surface и отдельный pick не ждут hover/notice; gates удерживают задержки. Первая доставка плиток/present/живой idle открыты. | [0044](../../decisions/0044-hover-and-map-notice-boundaries.md). |
| Граф | Architecture-check читает Package.swift, реальные владельцы/пути/рёбра/ссылки, прежние исключения сохранены. | [0034](../../decisions/0034-package-target-architecture-check.md). |

Старые оценки 21,01 ms/27–216× не являются базой нового ускорения.
[Обзор мира](../../../measurements/map-overview.json): savedColumns=183 292,
замер 4,8–5,4 s читал 6951 колонку; поздний Surface с 19 713 reads — 15,08 s,
incomplete. Полная точная карта не подтверждена.
[119 fps](../../../measurements/m2-throughput.json) считались presented drawables;
GPU 9,37/9,79 ms — интервал command buffer, input-to-present отсутствует.
Не доказаны стабильные 120 Hz или ускорение насыщенного игрового R512.

## Проверки и подготовленные инструменты

### T7: независимый реестр 1.21.1

Установленный клиент 1.21.1 дал report без скачиваний: все 1060 имён, defaults
и свойства совпали. JavaBlockReportTests/компактная fixture ловят намеренно неверный
default; полный report в build. [24 Formats в каждом Debug/Release/ASan,
provenance и mutation-red](../../../measurements/java-block-report-2026-10-14.json).
1.20.1, experimental flags и допустимость свойств старого мира остаются открытыми.

### T1/T8: харнесс готов, серверная приёмка открыта

[0054](../../decisions/0054-local-server-oracle-harness.md): стандартный Python владеет
локальным vanilla nogui-процессом и новой копией; WorldOracle вызывает Document/WorldFiles,
не вводит второй Save или зависимость приложения. Источник сверяется до/после;
подготовка проверена синтетическими мирами и console-имитатором.
[Debug/Release/ASan и ограничения](../../../measurements/server-oracle-harness-2026-10-13.json).
Скачивания и принятие EULA не автоматизированы. Настоящий Minecraft и Forge/NeoForge
не запускались в этой приёмке; нужны файлы и разрешение пользователя.

### T11: история fast

[0026](../../decisions/0026-fast-contract-tests.md) задала быстрый контур ≤3 min.
Каждая строка ниже относится к своему снимку, а не текущему всему приложению.

| Снимок/добавление | Passed / skipped | Время | Доказательство |
|---|---|---|---|
| 12.10, исходный fast | 147 / 0 | 24,30 s, тёплая сборка | 0026 |
| 13.10, B5/R3/T4 | 194 / 0 | 61,35 s | [отчёт/top-20](../../../measurements/fast-contracts-2026-10-13.json) |
| После B8 | 200 / 0 | 64,10 s | [отчёт](../../../measurements/fast-block-registry-2026-10-13.json) |
| Clear history/native menu | 208 / 0 | 85,25 s | [отчёт/top-20](../../../measurements/fast-current-contracts-2026-10-13.json) |

Последний включает реальные 4096 правок, без уменьшения correctness-fixtures.
15 package smoke на `e1c3e5481725` соответствуют тому же fast/product-снимку —
[отчёт](../../../measurements/package-current-contracts-2026-10-13.json).
Developer ID, macOS 15 и живая игра остаются отдельной приёмкой.

### T12: проверенные scopes TSan

- `304fd522…`: Concurrency/Document 37 passed/0 skipped, без sanitizer reports;
  команда/PID/лог — `build/dev/runs/20261011T191715.802569Z-9c5fde/run.json`.
- Hosted Streaming/карты/Save: 70 passed/0 skipped, без reports —
  [отчёт](../../../measurements/streaming-save-2026-10-11.json).
- После R2/R5/R6/B8: Concurrency/Document/Diagnostics и hosted opening/player lifetime/
  Save/callbacks — [134 passed/0 skipped](../../../measurements/thread-safety-2026-10-13.json),
  отдельный derived и неизменный снимок.
- Clear history/поиск/навод/Save all на `e7614df08561` —
  [48 passed/0 skipped](../../../measurements/current-contracts-tsan-2026-10-13.json),
  без reports; scope ограничен отчётом. Metal lifetime/macOS 15 не закрыты.

### Исследовательские пробы

F13: AVAudioFile на macOS 27.0.1 прочитал три chicken/say и два click Ogg 1.21.1
с ненулевыми PCM без playback/внешней библиотеки. Команда
`xcrun swift build/dev/audio-decode-20261011.swift`, PID 61305,
лог/результат `build/dev/audio-decode-20261011.{log,json}`.
Это decode, не скорость/качество mixer или совместимость macOS 15.

Диагностика 12.10: домашние пути в 22 из 26 tracked ZIP, без совпадений ключей/
токенов в проверенных текстовых частях. Бинарные данные этим не оценены.
Цифры количества тестов/времени full от 11.10 и старый порядок работ удалены
из активных условий: они не описывают нынешний snapshot/остаток очереди.

## Источники

- Kent Beck, Test Desiderata: https://newsletter.kentbeck.com/p/desirable-unit-tests
- Konstantinou, Degiovanni, Papadakis, Can we find bugs using LLM-generated oracles?
  v2 от 05.10.2026: https://arxiv.org/abs/2410.21136v2 (24 Java-репозитория;
  перенос вывода на Swift — рекомендация о независимости ожиданий, не измерение Structura).
- Google SWE Book, Unit Testing: https://abseil.io/resources/swe-book/html/ch12.html
- Swift Testing, официальная документация: https://developer.apple.com/documentation/testing/parameterizedtesting ,
  https://developer.apple.com/documentation/testing/attachments ;
  XCTest attachments: https://developer.apple.com/documentation/xctest/adding-attachments-to-tests-activities-and-issues ;
  Swift 6.2: https://www.swift.org/blog/swift-6.2-released/
- NN/g, Response Times: The 3 Important Limits: https://www.nngroup.com/articles/response-times-3-important-limits/
- Minecraft data generators (`--reports`, blocks.json): https://wiki.vg/Data_Generators
- MCA Selector, фильтр чанков (InhabitedTime, Palette, Entities, удаление): https://github.com/Querz/mcaselector/wiki/Chunk-filter
- Поиск лага: Observable https://help.akliz.net/docs/observable , spark https://support.aternos.org/hc/en-us/articles/12608558942493
- GameTest/headless серверы для автотестов: https://docs.fabricmc.net/1.21.4/develop/automatic-testing

- GeckoLib, пути ресурсов определяются GeoModel, не универсально выводятся по ID:
  https://github.com/bernie-g/geckolib/wiki/Geo-Models-(Geckolib4)
- Код 26.2 (декомпиляция, сверить с установленным клиентом перед извлечением):
  https://github.com/Renekovski/26.2-mcp/blob/main/src/net/minecraft/client/renderer/entity/state/LivingEntityRenderState.java ,
  https://github.com/Renekovski/26.2-mcp/blob/main/src/net/minecraft/client/animation/AnimationDefinition.java ,
  https://github.com/Renekovski/26.2-mcp/blob/main/src/net/minecraft/world/entity/Mob.java
- Скин и его classic/slim — отдельный ресурс профиля, вместе с cape/elytra:
  https://github.com/Renekovski/26.2-mcp/blob/main/src/net/minecraft/client/resources/SkinManager.java ;
  fallback по UUID: https://github.com/Renekovski/26.2-mcp/blob/main/src/net/minecraft/client/resources/DefaultPlayerSkin.java ;
  официально о classic/slim: https://www.minecraft.net/en-us/article/what-is-minecraft-skin
- Сохранение эффектов/экипировки и создание частиц игровым tick:
  https://github.com/Renekovski/26.2-mcp/blob/main/src/net/minecraft/world/entity/LivingEntity.java
- GeckoLib layers связывают броню/предмет с костями через код render layer:
  https://github.com/bernie-g/geckolib/wiki/Render-Layers-(Geckolib4)
- Небо, облака и осадки: код 26.2, правила проверять по активной версии клиента:
  официальные attributes/timelines: https://www.minecraft.net/en-us/article/minecraft-java-edition-1-21-11 ;
  clocks и пути файлов: https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1 ;
  DDA (выбор для GPU требует замера): https://www.eecs.yorku.ca/~amana/research/grid.pdf ;
  https://github.com/Renekovski/26.2-mcp/blob/main/src/net/minecraft/client/renderer/SkyRenderer.java ;
  https://github.com/Renekovski/26.2-mcp/blob/main/src/net/minecraft/client/renderer/CloudRenderer.java ;
  https://github.com/Renekovski/26.2-mcp/blob/main/src/net/minecraft/client/renderer/WeatherEffectRenderer.java
- Звуковые ресурсы и воспроизведение игры:
  https://github.com/Renekovski/26.2-mcp/blob/main/src/net/minecraft/client/sounds/SoundManager.java ;
  https://github.com/Renekovski/26.2-mcp/blob/main/src/net/minecraft/client/sounds/SoundEngine.java
- Apple: нативное чтение PCM и позиционный mixer:
  Swift executor preference: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0417-task-executor-preference.md ;
  cooperative cancellation: https://docs.swift.org/latest/documentation/swift/task/cancel()/ ;
  https://developer.apple.com/documentation/avfaudio/avaudiofile ;
  https://developer.apple.com/documentation/avfaudio/avaudioenvironmentnode ;
  совместимость WebKit не равна AVAudioFile: https://webkit.org/blog/16574/webkit-features-in-safari-18-4/
- Apple WWDC23: render pass/load-store reuse, ICB только при дорогом CPU encoding:
  https://developer.apple.com/videos/play/wwdc2023/10125/

- Прямые импорты членов типов: [SE-0444](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0444-member-import-visibility.md), реализовано в Swift 6.1; opt-in меняет поиск имён, ABI не меняется.

Дополнительные источники алгоритмической сверки 12.10:

- Opaque/cutout/translucent: [Apple WWDC20](https://developer.apple.com/videos/play/wwdc2020/10632/).
- Metal feature sets: [Apple](https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf).
- Границы benchmark/AO: [Binary Greedy v2](https://github.com/cgerikj/binary-greedy-meshing).
- WAL/version caveats: [SQLite](https://www.sqlite.org/wal.html).
- COW/ENOSPC: [clonefile](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/man/man2/clonefile.2).
- Локальные distance fields: [EDT](https://www.cs.cornell.edu/dph/papers/dt.pdf).
- Публикация/условия использования: [Minecraft EULA](https://www.minecraft.net/en-us/eula),
  [Usage Guidelines](https://www.minecraft.net/en-us/usage-guidelines); это не заключение о правах конкретного набора.
- Дополнительная системная диагностика: [MetricKit](https://developer.apple.com/documentation/metrickit).
