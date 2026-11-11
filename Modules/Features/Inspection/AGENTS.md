# Inspection

Выбор цели, осмотр, курсорные превью и поиск объектов/инвентарей.

Sources компилируется Inspection; Composition рядом компилируется Shell.
Числовые операции — в Engine; связывание DocumentSession — в Composition.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Inspection`; тесты — `./dev test InspectionWorkflowTests HoverCadenceTests`.
SceneInspection показывает попадание до 33 ms паузы; явный pick от неё не зависит.
Промах, отмена, недоступная колонка и ошибка чтения различаются. Недоступность видна в hover без Issue; актуальная ошибка чтения остаётся в Issues, поздний ответ не публикуется.
Find считает notGenerated отдельно как пропущенные чанки и показывает partial coverage; повреждённые данные остаются в Issues.
ObjectSearchSession сохраняет область запущенного поиска с результатом, отдельно от новых настроек; Stop и поздний ответ не подменяют её.
Подробности и открытые находки: [долг](../../../docs/debt.md).
