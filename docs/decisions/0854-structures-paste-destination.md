# 0854. Адресат вставки в Structures

29.12.2026. Библиотека закрывает сцену, а в заголовке окна видно только
Structures. Когда одновременно открыты мир и структура в Isolate, по словам
«текущий документ» нельзя понять, где начнётся размещение.

В [подсказках Paste и Paste file](../ui/editing.md#общие-операции-после-unify28)
вместо этих слов показываем тип и имя активного документа из заголовка редактора.
Подсказка, запуск вставки и проверка после чтения файла используют один способ
выбора документа. В Jigsaw вставка недоступна, даже если открыт мир.
Правила [отклонения устаревшей вставки](0795-structures-paste-marks-and-refresh.md)
сохраняются.

## Проверка

Внеэкранный Debug прошёл 6 из 6 тестов. Для обеих кнопок сверены системная
подсказка и текст доступности без документа, в Isolate, в мире и в Jigsaw.
Paste с карточки подготовил копию в `Tower.nbt`, Paste file после возврата
в мир — в `Riverbank`. Показ под указателем и озвучивание вживую не проверялись.

```sh
./dev test \
  StructureCollectionWorkflowTests/testPasteHintsFollowThePlacementDestinationAndExplainUnavailableTargets \
  StructureCollectionWorkflowTests/testCollectionLayoutRendersOffscreenWithReadyPreviewsAtCompactAndWideSizes \
  StructureCollectionWorkflowTests/testCollectionPageStartsAtTopAndRefreshingThePagePreservesItsScroll \
  UnifiedLibraryAndShellTests/testOneLibraryPastesBothKindsAtTheirAnchorsAndOpensSavedCopiesWithoutChangingSources \
  UnifiedLibraryAndShellTests/testClosingTheLibraryRejectsALatePasteAndKeepsTheCurrentClipboard \
  UnifiedLibraryAndShellTests/testPasteFileSurvivesRefreshAndRejectsChangedContext
```

База `f4cbcd87`, SHA-256 неизменных исходников
`3864618596ab551283653c1c233eb6fc6cdaae6780be255d206eaa9e4c1e6671`.
SHA-256 `git diff HEAD -- Modules` на этой базе
`37ed04fb75bdc152bdbe435d585977b9fe9a3bf5d351c1023f2775cadda42ffc`.
Прогон `20261229T080011.171765Z-83ab1a`, PID 77872 / 77884, 68,7 с.
Первый запуск `20261229T075958.172244Z-f6cf78`, PID 77792 / 77802, остановился
до тестов из-за запрета записи в кэши Xcode. Журналы обоих запусков хранятся
в `build/dev/runs/<идентификатор>/tests.log` в пределах срока хранения runner.
