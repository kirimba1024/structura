# DataEditing

NBT/инвентари/игроки: drafts, InventoryInputSession/InventorySlotSession и PlayerSession.
NBTFieldSession/NBTTreeInput готовят типизированные поля без View и Metal; DataUI передаёт ввод и показывает результат.
Draft.hasCapturedChanges читает сохранённые значения снимка; живой isDirty не используется для проверки уже захваченного ввода.
Не зависит от DataUI/PixelUI; формы инвентаря — DataUI, файловая запись — WorldFiles.
Прямых зависимостей на Assets/Voxel/Meshing/MapsCore нет; операции NBT получает от Document/Formats.
PlayerSession передаёт ошибку Save all через throws; status не является результатом операции. Принятая запись завершается независимо от смены мира.

Individual хранит один текущий шаблон; изменённый ввод защищён до явного Discard, старые ссылки не восстанавливают копии.
Sources компилируется DataEditing; Composition рядом компилируется Shell.
Числовые операции — в Engine; связывание DocumentSession — в Composition.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map DataEditing`; тесты — `./dev test DataEditing PlayerDraftTests InventoryItemWorkflowTests WorkflowQualityTests`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
