# 0222 — Save player проверяет свой профиль

PlayerSession.hasUnsavedChanges(for:) объединяет изменённый NBT, непринятый ввод
и незавершённую публикацию одного профиля. dirtyCount, pendingProfiles и saveAll
используют то же правило. Изменённый B не делает чистый A несохранённым.

PlayerSession.saveRestriction задаёт общую причину для Players, формы данных
и EditorCommand, через который проходят меню и клавиатура. Непринятый preview
перемещения игрока в сцене также допускает Save: существующее действие сначала
принимает его в профиль. После принятия Properties/Inventory сама операция
повторно проверяет dirty и не вызывает writer для чистого профиля.

UI26-04 проверяет `.dat` и локального игрока в `level.dat`: ноль записей чистого A,
изменённый B, pending Quantity/Properties, повторный Save и отказ после публикации.
Offscreen Players/DataWorkspace и native menu используют одну причину; исправление
сохраняет чужие поля, профиль B и путь сохранения из сцены.

Снимок `773190833f62` прошёл
278 проверок Debug, PID 77532
и 49 пакетных DataEditing.
Команды: `./dev test opening editing save players NavigationRegressionTests InventoryItemWorkflowTests WorkflowQualityTests DataEntryBoundaryTests CommandAvailabilityTests CommandAcknowledgementTests WorkspaceCommandFeedbackTests`
и `./dev test DataEditing`.
327 проверок Release, PID 78189
прошли на том же снимке; команда объединяет эти наборы с `--configuration Release`.
