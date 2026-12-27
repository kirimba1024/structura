# 0852. Подготовка размещения, щелчки карты и поиск файлов

03.12.2026.

- Paste, Paste structure и Place in source/world готовят содержимое до смены сцены. Для свободного размещения проверяется минимальный след копии. У плотной структуры 128 × 1 × 128 при выравнивании 64 колонки, со сдвигом по двум осям 81. Точная проверка выполняется для выбранной позиции, а для Paste at original position перед открытием закреплённого Preview. Отказ подготовки сохраняет прежнюю работу. [Размещение](../product/editing.md), [Isolate](../product/structures.md).
- Плоская карта различает щелчки по системному интервалу macOS. Ожидание задерживает выбор на этот интервал и сохраняет инструмент и выделение при переходе двойным щелчком. Цель определяется по показанному кадру при отпускании. Isometric применяет тот же учёт текущего сдвига при зуме, что плоская карта. [Карты](../product/maps.md).
- Tools использует доступность верхней панели. Поиск проверяет отображаемые имя и путь до лимита выдачи и ставит выбранную папку первой. Верхние границы обхода сохраняют отзывчивость, о неполном результате сообщает лист. [Рабочая область](../ui/workspace.md), [поиск](../product/open-and-fly.md#поиск-файлов).

## Проверка

Внеэкранный Debug на временных данных прошёл 25 сценариев. Исходники общего дерева
не менялись в ходе прогона. Для Find проверены прямой обход и обработка списка
кандидатов Spotlight, включая объединение системных псевдонимов пути.

База `3382208d` ([соответствие с main](../../measurements/README.md#проверки-3-декабря-2026-года)), SHA-256 исходников
`ad8e9abb647c236d1362a959bc856d9bbbd738100bc04696fa7032a89bdfdc93`.
PID 20346 / 20356, 28 с. Прогон `20261203T133258.052465Z-6f832e`.

```sh
./dev test \
  PasteWorkflowTests/testRejectedPasteKeepsPreviewAndAlignedCopyCanBeArmed \
  PasteWorkflowTests/testChangingCopyCountKeepsTheCurrentBrushAndItsSeparateClipboard \
  PasteWorkflowTests/testPasteUsesAcceptedClipboardOptionsAndAcceptingDefaultsReturnsToOneCursorCopy \
  PasteWorkflowTests/testPasteKeepsTheClipboardActiveForTheNextClickInsteadOfThePreviousBrush \
  PasteWorkflowTests/testOriginalPositionPreviewsTheKnownSourceWithoutRestoringSelectionOrApplying \
  WorkshopReplacementTests/testRejectedPlaceKeepsIsolateAndSourceTool \
  PaintContentWorkflowTests/testIsolateTransfersCurrentContentToParentPaintAndSwitchesMaterialDirectly \
  UnifiedOperationsWorkflowTests/testSavedAnchorCanArmPasteBeforeAnAlignedDestinationIsPicked \
  UnifiedOperationsWorkflowTests/testFileAndCardPasteShareDefaultsAndKeepExplicitSavedAnchorsAndTypedData \
  ExternalEntityStampWorkflowTests/testPasteFilePlacesAnOutsideRootAcrossTheSeamInPreviewAndImmediateModes \
  MapHitBoundaryTests \
  MapViewportTests/testIsometricZoomDuringDragKeepsTheWorldPointThroughRelease \
  CommandAvailabilityTests/testToolsMenuReturnsFromFlyToPaintWithItsPendingPreview \
  StartupWorkflowTests/testFileFindCommandsUseTypedSearchAndKeepTheDirectScanInsideItsFolder \
  StartupWorkflowTests/testFileFindMatchesDisplayedNamesAndPathsBeforeTheLimitAndPrioritizesTheChosenFolder \
  --configuration Debug
```

### Запрос к системному Spotlight

Внеэкранный вызов `FileDiscovery.indexed` на проиндексированных фикстурах Structura
нашёл одну структуру по имени, 81 структуру по пути папки и один мир по имени его
папки. Широкий запрос вернул 200 строк, обозначил неполную выдачу и поставил
совпадение из выбранной папки первым. PID 27231, 1,33 с, код завершения 0.

[Проверенная версия FileDiscovery.swift](https://github.com/kirimba1024/structura/blob/776c8a737ca117c53dbf04798451bcd25f4d9505/Modules/Shell/Sources/App/FileDiscovery.swift),
SHA-256 `eb7c6a9c70872bb08286b8f3e52df91327e45c66200737658192a6087c611e29`.
Временный сценарий и его журнал удалены.
