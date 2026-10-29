# Проверки при изменениях

Одноразовый аудит 11.10 сохранён в [архиве](archive/2026-10-14/test-improvement-plan.md).
Его числа и рекомендации относятся к прежнему снимку. Очередь — [plan.md](plan.md),
контракты — [сценарии](product/scenarios.md), порядок прогонов — [разработка](dev/verification.md).

| Риск изменения | Существующие проверки |
|---|---|
| Ось, знак поворота, клетки и typed NBT | [RotationExpectationTests](../Modules/Engine/Voxel/Tests/RotationExpectationTests.swift), [CatalogRotationTests](../Modules/Shell/Tests/CatalogRotationTests.swift) |
| Общая ошибочная маска кисти | [BrushMaskTests](../Modules/Engine/Voxel/Tests/BrushMaskTests.swift), [BrushFootprintTests](../Modules/Shell/Tests/BrushFootprintTests.swift) |
| Preview/Cancel/Apply/Undo и непустые грани на стыке | [WorldEditGeometryTests](../Modules/Shell/Tests/WorldEditGeometryTests.swift), [TerrainMovingTests](../Modules/Shell/Tests/TerrainMovingTests.swift), [RenderingTests](../Modules/Shell/Tests/RenderingTests.swift) |
| Поля, инвентарь, снаряжение и чужой NBT игрока | [PlayerProfileWorkflowTests](../Modules/Shell/Tests/PlayerProfileWorkflowTests.swift), [PlayerDraftTests](../Modules/Shell/Tests/PlayerDraftTests.swift), [PlayerTransformLifetimeTests](../Modules/Shell/Tests/PlayerTransformLifetimeTests.swift) |
| Последовательность истории и повреждённые записи | [DocumentSequenceTests](../Modules/Engine/WorldFiles/Tests/DocumentSequenceTests.swift), [MalformedWorldDataTests](../Modules/Engine/Streaming/Tests/MalformedWorldDataTests.swift) |
| Немедленный отклик команды и актуальность ресурсов | [CommandAcknowledgementTests](../Modules/Shell/Tests/CommandAcknowledgementTests.swift), [ResourceReuseTests](../Modules/Shell/Tests/ResourceReuseTests.swift); готовые материалы — [0063](decisions/0063-prepared-assets-for-command-tests.md) |

Это указатели для затронутого сценария, не обязательный общий набор. Чистый
рефакторинг сохраняет ожидания; новое ожидание требует конкретной ошибки и
независимого результата. Действительный состав показывает `./dev test ... --dry-run`.
Открытые T11/T12 — [условия](codex-plan-2026-10-11.md#быстрый-контур-и-конкурентность-t11t12);
автоматические проверки игрового корпуса — [серверный харнесс](codex-plan-2026-10-11.md#настоящие-входы-и-независимая-проверка-t1t2t6t7t8t9).
