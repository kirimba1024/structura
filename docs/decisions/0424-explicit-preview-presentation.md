# 0424 — Явная публикация показанного Preview

EditingSession закрывает прямую запись в presentedPreview. Одна операция
presentPreview устанавливает готовое значение, снимает контур мазка и обновляет
проекции; скрытого didSet у показанного Preview больше нет. Модуль, очереди,
буферы и владельцы подготовки остаются прежними.

awaitingSurface неизменяем и задаётся конструктором PreviewPresentation.
Временное тело размещения публикуется сразу с этим флагом, без второй записи
и повторного обновления проекций. Когда тело уже подготовлено, pending-ветка
использует его публикацию из updatePlacementBody; без тела создаёт полный
снимок ожидания. Предложение правки preview этим блоком не переносится.

Ticket задачи, поколение запроса и ревизия документа сохраняют отдельные
проверки после await. Apply по-прежнему может ждать точной подготовки;
передача принятого render в сцену и сохранение прежнего показа до замены не меняются.

Проверки: поздний результат после Cancel/замены/retire, объединённые запросы,
NBT после отмены Apply, локальные преобразования и Undo, reuse/upload временного
тела и offscreen-показ масок/принятого Preview. Ускорение FPS не заявляется.

По 33 теста Debug/Release без ошибок и пропусков, исходники неизменны.
Набор: PreparedEditWorkflowTests, AcceptedPreviewHandoffTests, PlacementBodyTests,
NBTPreviewAcceptanceTests, TransformPreviewTests, ObservationBoundaryTests,
PreviewHandoffRenderingTests, PlacementBodyRenderingTests.
Общий runner: build-for-testing + прямой XCTest; прогон
`20261106T102316.456318Z-895462`, PID 18754, XCTest PID 19169/19684.
SHA-256 исходников: `c9c4845cc2dbf1b25fc0c49c1125d931894385b8d355762db107dc6824402a70`.
