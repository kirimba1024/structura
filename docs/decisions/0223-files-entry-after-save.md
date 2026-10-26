# 0223 — Files в рабочих панелях

WorkspaceToolbar и ModelStudyWorkspace показывают существующий ChangedFilesButton
рядом с Save, когда появились receipts. Кнопка открывает прежний Files and fragments;
список, относительные пути, копирование и удалённые `.mcc` имеют прежнего владельца.
Счётчик объединяет receipts документа и профилей тем же SavedFileChange.merging,
что список: повтор одного пути не добавляет второй файл.

UI26-05: настоящий WorkspaceView 1040×480 и 1440×900 проверяет обе компоновки,
пустое состояние и receipts при ошибке Save. Открытие существующей панели сохраняет
receipts и предупреждение; текст списка содержит два записанных пути и удалённый
`.mcc`. Проверка видимости выполняется offscreen; живая доставка клика и содержимое
системного буфера после нажатия Copy list остаются в общей приёмке ввода.

Снимок `9c1bbdef9440` прошёл
[130 проверок Debug, PID 79271](../../build/dev/runs/20261026T151858.149900Z-366931/run.json).
Команда: `./dev test opening editing save NavigationRegressionTests ChangedFilesTests SaveRetryTests PlayerSaveRecoveryTests InterfaceTests/testSavedFilesEntryReachesTheSameListFromBothWorkspacesAfterPartialSave InterfaceTests/testCompactUtilitiesGrowWithContentAndLeaveTheSceneVisible`.
Кадры: `build/dev/ui26-05-snapshots`.
[15 проверок Release, PID 79601](../../build/dev/runs/20261026T152309.312217Z-d01dec/run.json)
прошли на том же снимке: ChangedFilesTests, SaveRetryTests, PlayerSaveRecoveryTests
и две затронутые offscreen-проверки InterfaceTests.
