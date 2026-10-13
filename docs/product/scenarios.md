# Проверка опыта

| ID | Сценарий | Автоматическая проверка | Остаток |
|---|---|---|---|
| S-OPEN-01 | Open, reopen, error, Cancel сохраняют прежний документ; чанки 1.13, серверные Nether/End; полёт отправляет terrain при смене колонки/документа | OpeningTests, ModernWorldTests, ServerWorldTests — [B13/B15/T9](../decisions/0031-server-world-layouts-and-legacy-status.md); TerrainDemandTests, StreamingTests — [П55](../decisions/0038-terrain-column-requests.md) | живое окно, Minecraft |
| S-MAP-01 | Миникарта → Expand/Collapse; Top view по умолчанию, Slice/Projection, глубина, точный клик, сохранение zoom | MapSessionTests, MapPresentationTests, MapWorkflowTests, MapLocalTests, MapSurfaceRasterTests | движение и ввод |
| S-EDIT-01 | Move/Rotate/кисть → Apply/Cancel → Undo/Redo; точный ghost без A–B, дальний мазок, открытые грани, компас; поздний pick и точные ревизии hover | CurrentPlacementTests, RotationGizmoTests, BlockRotationWorkflowTests, InteractionWorkflowTests, GestureCompletionTests, BrushPreviewWorkflowTests, GhostTerrainTests, LatestTaskCoalescingTests, PointerLifetimeTests — [П54](../decisions/0037-typed-hover-key.md) | мышь/тачпад |
| S-DATA-01 | Выбор, Fields/Raw NBT, Inventory, новый ввод во время работы; глубокие typed NBT | NBTEditingTests, InventorySlotSessionTests, NBTDepthTests, DeepNBTSaveTests — [512 уровней](../decisions/0028-bounded-deep-nbt.md) | фокус в окне |
| S-PLAYER-01 | 5000 профилей, ленивый выбор, ошибки/поздние ответы, ограниченный кэш без потери черновиков, Save player/Save all | PlayerLifetimeTests, PlayerSaveRecoveryTests, PlayerStorageTests, LazyPlayerProfileTests — [B5/T9](../decisions/0032-lazy-player-catalog.md) | игра, живой фокус |
| S-SAVE-01 | Частичный Save, повтор, конфликт, Undo, reopen; новые vanilla-имена проверяются по версии чанка до принятия правки; чужие поля/соседи сохраняются | SaveTests, SaveRetryTests, SectionBiomeTests, DocumentPortTests, WorldStoreInvalidationTests; WorldSavePreservationTests, MultiFileSaveFailureTests, DocumentSequenceTests — [T2/T3/T5](../decisions/0025-save-preservation-and-retry.md); WorldBlockRegistryTests — [B8 имена](../decisions/0039-world-block-name-registry.md) | свойства/experimental flags, игровой корпус, Save all с профилем, перенос UUID между регионами |
| S-CRASH-01 | Crash report → координаты и единственное известное измерение; неоднозначность сохраняется | CrashReportHintsTests, четыре [реальных фрагмента](../../Modules/Engine/Diagnostics/Tests/Fixtures/README.md) — [B3](../decisions/0024-crash-report-level-dimension.md) | полный T6 и проверка в Minecraft |
| S-RESOURCE-01 | namespace, клиент, текстуры/модели, ошибки; hover и повторный Open, порядок/замена файлов; Open/Page/Category каталога без поисковой паузы | MinecraftClientTests, ModelInspectionTests, CursorPreviewCacheTests, ResourceReuseTests, OpeningTests, ResourceBrowserWorkflowTests — [R6](../decisions/0035-resource-browser-input-delay.md) | новые версии и первый GPU-кадр |
| S-IMAGE-01 | AO, затенение, overlay, late GPU frames; ноги курицы с четырёх сторон при наклоне головы; Add/Paste → preview/6 sides/Isometric → Undo/Redo | LightingRegressionTests, GrassLayerTests, EntityPreviewTests, EntityPlacementWorkflowTests, ModelInspectionTests | живой кадр; каталог моделей — очередь; скины/эффекты/небо — план F10–F12 |
| S-PERF-01 | cold/warm/edit/map/brush, CPU/GPU/memory; дайджест 1/16/64 секций, условия Fill | Release performance profile, DocumentDigestTests, PalettePredicateTests; [дайджест](../../measurements/document-digest-2026-10-12.json), [условия](../../measurements/palette-predicate-2026-10-12.json); OpenReusePerformanceTests/DurabilityPerformanceTests — [CPU Open/Undo/Save](../decisions/0027-open-and-durability-profile.md) | физически cold чтение, R512, GPU и input-to-present |
| S-EXIT-01 | Закрытие окна предлагает Save/Don't Save/Cancel; Esc отменяет; Quit ждёт принятую запись и журнал, включая игрока | ApplicationExitTests, PlayerCloseTests, NavigationRegressionTests, SaveResponsivenessTests, WindowDialogsTests | native sheets |
| S-RESPONSE-01 | Десять команд сразу показывают принятие; heartbeat выключается в простое; камера обновляет компас/подписи/карты без периодического опроса | CommandAcknowledgementTests, MainThreadHeartbeatTests, DiagnosticsTests — [R2/R3](../decisions/0033-scoped-main-thread-diagnostics.md); CompassLayoutTests, MapPresentationTests — [R6/П53](../decisions/0036-camera-presentation-events.md) | input-to-present, R4/R512, живой простой |

Числа, границы и подробные отказы сохранены в [контрактах 1](scenarios/contracts-1.md)
и [контрактах 2](scenarios/contracts-2.md). Они не означают выполненную ручную приёмку.
Точные отчёты прогонов и исходники — в журнале dev; результаты другого снимка не
подтверждают текущий код. Отдельно остаются macOS 15, подпись и проверка в Minecraft.

Короткий маршрут `./dev test fast` покрывает контракты данных, отмены, истории
и Save; его границы — [0026](../decisions/0026-fast-contract-tests.md).
13.10 добавлены глубина, версии мировых источников и конкретный пакетный класс
[T4 повреждений](../decisions/0030-malformed-world-contracts.md).
