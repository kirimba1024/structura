# Inspection

Выбор цели, осмотр, курсорные превью и поиск объектов/инвентарей.

Sources компилируется Inspection; Composition рядом компилируется Shell.
Числовые операции — в Engine; связывание DocumentSession — в Composition.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Inspection`; тесты — `./dev test InspectionWorkflowTests HoverCadenceTests`.
SceneInspection показывает попадание до 33 ms паузы; явный pick от неё не зависит.
Подробности и открытые находки: [долг](../../../docs/debt.md).
