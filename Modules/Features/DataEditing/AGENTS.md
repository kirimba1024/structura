# DataEditing

NBT/инвентари/игроки: один NBTEditInput активной операции, InventoryInputSession/InventorySlotSession и PlayerSession. [Без черновиков](../../../docs/product/core.md#работа-без-черновиков).
PlayerSession.storedProfile возвращает исходный загруженный профиль для Info, отдельно от текущих typed/raw данных. NBTPropertiesInputSession принимает общие флажки через тот же NBTProperties и снимок.
NBTFieldSession/NBTTreeInput готовят типизированные поля без View и Metal; DataUI передаёт ввод и показывает результат.
Set в Fields использует общий NBTInputPreparation.setField для Properties/Inventory/Fields одной операции: подготовка атомарна, независимые поля согласованы, конфликт с Raw или тем же полем не принимает часть ввода.
NBTRootSession — одно чтение точного текста текущего владельца для Properties/Inventory/Fields/разделов; смена цели освобождает root. Типизированный результат переиспользуется, снимки и история его не удерживают. InventoryGridData готовит версионные слоты и вместимость отдельно от изображений. InventorySlotSession сохраняет явный custom slot в снимке/истории; обычная приёмка и copy проверяют один диапазон.
Quantity, Preview и Place предмета используют этот же root; новое количество и соответствующий root принимаются вместе после проверок свежести. Неизменное количество сохраняет точный Raw без повторной сериализации.
Возврат к уже готовому тексту отменяет чтение другого текста, сохраняя готовые root и revision; поздний результат или ошибка не подменяют текущий снимок.
NBTEditInput.Value владеет состоянием блока и NBT одной активной цели; команды и Copy to Isolate получают согласованный Snapshot. Новая цель/закрытие освобождают ввод; нет коллекции прежних целей и восстановления форм из истории. Свежесть проверяет matches, текст сравнивается по UTF-8.
NBTTreeInput принадлежит текущей операции: typed-снимок, раскрытие, поиск и локальный ввод. PlayerSession отменяет локальные поля при смене профиля и закрытии; история профиля хранит только данные файла.
NBTFieldSession готовит только совпадения поиска; при пустом запросе передаёт root без плоских строк. IndividualInput и Quantity различают точные UTF-8 входы для dirty, Preview и поздней приёмки.
Snapshot.hasCapturedChanges читает сохранённые значения снимка; живой isDirty не используется для проверки уже захваченного ввода.
Не зависит от DataUI/PixelUI; формы инвентаря — DataUI, файловая запись — WorldFiles.
Assets/Meshing/MapsCore не подключаются; Voxel нужен только для готового BlockClipboard подготовленного шаблона. Операции NBT получает от Document/Formats.
PlayerSession передаёт ошибку Save all через throws; status не является результатом операции. Принятая запись завершается независимо от смены мира.
SaveOperation связывает задачу с ID записи и игроком; acceptedSaves отдельно удерживает принятые записи прежних миров до завершения.

IndividualSession в Composition хранит только текущую открытую форму копии. Закрытие и замена освобождают её; нет Resume, отдельного Discard, участия в Save/выходе или запрета следующего предмета.
IndividualInput в Sources владеет Raw/state, Quantity, общим root и вводом полей, preview и изменённостью. Snapshot фиксирует владельца, полный шаблон и количество; prepare получает worker/catalog и проверку актуальности явно. Prepared принимается тем же снимком, версия/typed baseline/точные UTF-8 и новое количество проверяются вместе. Размещение, навигация и Issues — у Composition; версия берётся из уже загруженного документа.
Create/Validate/Place используют каталог выбранных материалов; одна Validate copy принимает весь шаблон, Enter в Quantity вызывает её же, отдельной Update quantity нет. Результат и ошибка принимаются только текущим редактором, вводом, навигацией и экземпляром ресурсов. Отказ сохраняет ввод и попадает в Issues.
Sources компилируется DataEditing; Composition рядом компилируется Shell.
Авто-NBT Preview сохраняет показ той же активной операции до замены; Apply требует совпадения полного Snapshot. Чистый ввод и Reject снимают прежний показ.
PlayerLifetimeTests и PlayerSaveRecoveryTests находятся в DataEditingTests, используют общую PlayerSaveScenario и реальные временные файлы; оконная композиция проверяется Shell.
Числовые операции — в Engine; связывание DocumentSession — в Composition.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map DataEditing`; тесты — `./dev test DataEditing PlayerDraftTests InventoryItemWorkflowTests WorkflowQualityTests`.
Подробности и открытые находки: [долг](../../../docs/debt.md).

SEM30: восстановление Inventory/Ender chest принадлежит вкладке Inventory. Повтор Restore items в PlayerSupportPanel удалён; операции восстановления и их история сохраняются.

NBTInputPreparation готовит дерево, свойства и инвентарь без изменения живого ввода; единая приёмка отклоняет конфликт/ошибку целиком. PlayerSession хранит принятую версию профиля для общего Undo, отдельный Preview её не принимает; закрытие отменяет локальный ввод. Move/Restore и трансформация проходят одну подготовку и проверку профиля (SEM34).

Players сохраняет актуальные отказы каталога/профиля в Issues; отмена чтения профиля завершает Reading и не публикует поздний результат или ошибку. Reload проверяет busy и отмену до очистки ввода.
