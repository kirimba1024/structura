# 0225 — ошибка чтения не удаляет выделение сущности

refreshSelectedEntity снимает выделение только после успешной проверки исходной
и затронутых колонок без найденной сущности. Ошибка чтения сохраняет прежнюю цель
и передаёт причину с адресом чанка в существующие fail/IssueSink. Cancel сохраняет
цель без ошибки.

После ожидания проверяется прежний targetVersion из EditingSelectionModel,
ревизия документа и текущее значение сущности. Поэтому A → B → A не позволяет
раннему чтению снять или обновить вернувшееся выделение. Новых поколений, очередей,
чтений и построений не добавляется.

Второй потребитель maint:M1: EntityRefreshTests проверяет отказ, Cancel, отсутствие
колонки и сущности, обновлённые данные, поздние успех и отказ после A → B → A.
Прежние перемещения и Undo/Redo проверяют EntityPlacementWorkflowTests.

Снимок `d7af1c345c86` прошёл по 64 проверки:
[Debug, PID 81954](../../build/dev/runs/20261026T154701.709004Z-8bd229/run.json),
[Release, PID 82094](../../build/dev/runs/20261026T154830.800727Z-3292f5/run.json).
Команда: `./dev test editing EntityRefreshTests EntityPlacementWorkflowTests SceneEditingRegressionTests IsolatedStructureTests`
с `--configuration Release` для второго прогона.
