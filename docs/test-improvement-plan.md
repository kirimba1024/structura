# Проверки при изменениях

Выберите сценарий по риску изменения. [Как запустить проверку](dev.md) · [Как оценить результат](dev/verification.md) · [Что проверяют сценарии](product/scenarios.md).

| Риск изменения | Существующие проверки |
|---|---|
| Ось, знак поворота, клетки и typed NBT | [RotationExpectationTests](../Modules/Engine/Voxel/Tests/RotationExpectationTests.swift), [CatalogRotationTests](../Modules/Shell/Tests/CatalogRotationTests.swift) |
| Общая ошибочная маска кисти | [BrushMaskTests](../Modules/Engine/Voxel/Tests/BrushMaskTests.swift), [BrushFootprintTests](../Modules/Shell/Tests/BrushFootprintTests.swift) |
| После Release точные клетки мазка принимаются одним Apply и одним Undo при задержанном показе | [Правило Apply и очереди](decisions/0491-apply-independent-of-preview-and-queued-gestures.md), [ApplyGestureQueueTests.testApplyAcceptsExactDataWhilePreviewUploadIsHeld](../Modules/Shell/Tests/ApplyGestureQueueTests.swift) |
| Preview/Cancel/Apply/Undo и непустые грани на стыке | [WorldEditGeometryTests](../Modules/Shell/Tests/WorldEditGeometryTests.swift), [TerrainMovingTests](../Modules/Shell/Tests/TerrainMovingTests.swift), [RenderingTests](../Modules/Shell/Tests/RenderingTests.swift) |
| Быстрое тело Move/Paste оставляет исходные поверхности видимыми до готовности полной замены | [Правило маски](decisions/0745-placement-masks-wait-for-complete-surfaces.md), [PlacementSurfaceHandoffTests](../Modules/Shell/Tests/PlacementSurfaceHandoffTests.swift) |
| Копия сущности в Isolate использует DataVersion захваченного NBT. Move, Undo/Redo и Save сохраняют типы полей и байты исходного файла | [Версия сущностей при переносе](decisions/0705-native-entity-versions-in-transfer.md), [IsolatedEntityTransformTests](../Modules/Shell/Tests/IsolatedEntityTransformTests.swift) |
| Поля, инвентарь, снаряжение и чужой NBT игрока | [PlayerProfileWorkflowTests](../Modules/Shell/Tests/PlayerProfileWorkflowTests.swift), [PlayerDraftTests](../Modules/Shell/Tests/PlayerDraftTests.swift), [PlayerTransformLifetimeTests](../Modules/Shell/Tests/PlayerTransformLifetimeTests.swift) |
| Закрытие формы снимает локальный ввод. Apply, Undo и Save продолжают работать с принятыми данными | [Работа без черновиков](product/core.md#работа-без-черновиков), [NoSeparateDraftWorkflowTests](../Modules/Shell/Tests/NoSeparateDraftWorkflowTests.swift), [ExplicitSavingTests](../Modules/Shell/Tests/ExplicitSavingTests.swift) |
| После Jigsaw Stop генерация остаётся занята до завершения процесса и удаления временного мира. Stop при подготовке показа сохраняет принятую сборку | [Правило Stop](product/jigsaw-structure-packs.md#граница-просмотра), [JigsawRuntimeTests](../Modules/Features/Jigsaw/Tests/JigsawRuntimeTests.swift), [JigsawOperationTests](../Modules/Features/Jigsaw/Tests/JigsawOperationTests.swift) |
| Последовательность истории и повреждённые записи | [DocumentSequenceTests](../Modules/Engine/WorldFiles/Tests/DocumentSequenceTests.swift), [MalformedWorldDataTests](../Modules/Engine/Streaming/Tests/MalformedWorldDataTests.swift) |
| Немедленный отклик команды и актуальность ресурсов | [CommandAcknowledgementTests](../Modules/Shell/Tests/CommandAcknowledgementTests.swift), [ResourceReuseTests](../Modules/Shell/Tests/ResourceReuseTests.swift); готовые материалы — [0063](decisions/0063-prepared-assets-for-command-tests.md) |

Это указатели для затронутого сценария, не обязательный общий набор. Чистый
рефакторинг сохраняет ожидания; новое ожидание требует конкретной ошибки и
независимого результата. Действительный состав показывает `./dev test ... --dry-run`.
Открытые T11/T12 — [условия](https://github.com/kirimba1024/structura/blob/v0.3.0/docs/codex-plan-2026-10-11.md#быстрый-контур-и-конкурентность-t11t12);
автоматические проверки игрового корпуса — [серверный харнесс](https://github.com/kirimba1024/structura/blob/v0.3.0/docs/codex-plan-2026-10-11.md#настоящие-входы-и-независимая-проверка-t1t2t6t7t8t9).
