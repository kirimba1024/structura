# 0060 — Модели отдельно от форм и камеры рендера

DataEditing зависел от DataUI/PixelUI: две модели инвентарного ввода лежали у UI,
а InventoryPanel/InventoryWorkspace со SwiftUI — у данных. Модели и формы обменялись
владельцами; DataUI получает DataEditing, обратных зависимостей больше нет.
Callbacks, отмена, конфликт текущего NBT, типы и чужие поля сохранены.

Analysis тянул Rendering ради CameraSnapshot.tangent в ModelOrbit. Теперь eye
получает projectionTangent явно; композиция передаёт прежнее значение камеры.
Математика подходит другой проекции без смены владельца. Из Analysis и его
потребителя Batch убрана зависимость на Rendering; нового механизма не требуется.

Два существующих набора инвентарных моделей и PreviewReuseTests переехали из
оболочки в DataEditingTests/AnalysisTests. Это тесты прежних операций, а не новые
возможности. Они выполняются пакетным XCTest без окон и объектов DocumentSession.
Формы, player workflow и GPU-показ остаются в соседних offscreen-проверках.

Практики и границы — [0058](0058-shared-command-rules.md), [0019](0019-optimization-complexity.md).

[Результат](../../measurements/data-ui-decoupling-2026-10-14.json):
88 в каждом Debug/Release/ASan, без пропусков, один снимок; 25 пакетных и 63 соседних offscreen.
