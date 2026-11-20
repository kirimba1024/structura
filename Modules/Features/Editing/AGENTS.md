# Editing

Редактирование и его модели: выбор, Preview, кисть, история, Apply, Save. Получает узкие услуги явно. Paint начинается с Place; явно выбранный Replace сохраняется при смене инструмента в том же документе.

Sources компилируется Editing; Composition рядом компилируется Shell.
Sources не зависят от Rendering или Metal. PreviewPresentation хранит PreparedPreview; буферы принадлежат renderer, перемещение тела переиспользует ту же ссылку.
History хранит принятые данные и связанное выделение; UI/Preview шагов не создают. Выполняется через EditingOperations с kind history: общие busy, отмена и ожидание принятой записи; Save не ставится в очередь за Undo.
SelectionAfterEdit задаёт одно намерение выделения после принятой правки; refreshStatus и запись выбора в историю сохраняют прежний порядок. Extend layer хранит собственное направление в EditingBrushModel; prepareExtrusion подбирает его по толщине. Результат идёт через PlacementPlan и существующую привязку выделения к одной команде Undo.
EditingPreferences принадлежит Editing; общий applyMode передаётся явно, остальные модели и History создаются для документа. brushWidth — видимая ширина Paint/Erase/Terrain, brushRadius — внутренняя геометрия; второго смысла размера нет. PointerTool имеет внутренний setter; restorePointerTool сохраняет Preview и Terrain, отменяет старые pick/hover и отклоняет retirement. Sources не зависят от GUI; гизмо — в Composition.
Числовые операции — в Engine; связывание DocumentSession — в Composition.
Путь первого Save выбирает Shell; Editing получает URL и проверяет источник перед записью.
Import/Export получают явный URL или EditingFileRequest через chooseFile; нативных диалогов здесь нет.
Поздний выбор сверяется с clipboard/выделением; принятая запись завершается после retirement.
Replace mode добавляет явный Material; исходный target сохраняет явные свойства до defaults, Exact state остаётся начальным режимом.
clipboardWillCopy/clipboardCopied обозначают начало запроса и готовое значение для общего clipboard без зависимости на Shell. Paint и Replace хранят отдельные материалы и условия; Paste использует собственный predicate. selectionBlockPredicate отклоняет прежние ограничения высоты до чтения колонок; Select задаёт область. MaterialEditInput задаёт удаления при создании; фильтры/pattern и геометрия с ростом меняются проверяемыми методами RegionEdit. История сохраняется.
Cleanup хранит операцию, материал Expand и расстояние в EditingGroundModel; Shrink не читает материал Paint или неиспользуемый fill. Remove ground в Isolate — правка документа, копия сохраняет явный asCopy. Свежесть генерации проверяет выбранный генератор, seed и applicable-профиль; параметры остаются у генератора без шага истории.
Hover и мазок готовят пару двери/кровати в существующем previewPool; после ожидания проверяется тот же ticket ввода.
Явные направления соединений Paint проходят через BlockPattern.Entry в ту же подготовку Document; hover и Apply не пересчитывают соседей разными операциями.
Палитра сущностей/предметов использует прежний Stamp; Erase не наследует фильтр Paint. Snap центрирует X/Z, сохраняя высоту и отдельный наклон головы.
Стрелки перемещения начинаются в центре модели/объёма, не на диске; ручка головы сохраняет yaw тела. ConstraintDrag остаётся общим вычислением смещения.
Изоляция берёт baseline из снимка Document; неизвестный terrain не становится пустым, повтор внешней отмены чтения ограничен одним. Сеанс хранит только последний допустимый результат IsolationMesher, принятый вместе с показом после проверки ревизии и материалов. Источники перечитываются для свежести; смена области/цели/материалов, окончательный отказ и retirement освобождают повторно используемую геометрию.
Copy to Isolate читает чистую цель прямо из Document; загрузка/замена чистого инспектора не меняет ввод. Изменённый снимок проверяется по сохранённым NBT/Inventory/Properties/Fields.
entityDataRequest включает выбранную группу отдельно от блочных операций. Состав/анализ Info принадлежат одному request/revision или UUID копии. NBT-снимок передаётся вместе с командой submit и принадлежит её Preview; другая команда не принимает чужой ввод. Отменённый Apply сохраняет проверку более нового ввода при повторе.
Структура-кисть сохраняет лучи и Release в общей ограниченной очереди мазков; во время жеста публикует границы штампов, точную команду готовит после Release. CopyIntent различает Copy, Move и единый повторяемый Duplicate; Move/Duplicate берут весь состав новой цели, а не флажки прежней копии. Пауза сохраняет готовый hint и pinnedCopy, но отменяет незаконченный жест.
Follow cursor может показывать временную позу на последней найденной грани; клик, Apply и выключение Follow cursor проверяют сохранённый луч. Временный показ не имеет PreparedDocumentEdit.
Показанный Preview меняется только через presentPreview у EditingSession; awaitingSurface входит в готовое неизменяемое значение до публикации. displayedGroup и рамка читают то же показанное значение. Трекпад получает контекст тела через read-only prepareEdit и переиспользует его при изменении угла. Проверки свежести остаются у publishPreview и подготовки. PlacementBodyState хранит последний готовый свет/биомы одиночной копии; placementBodyWork отклоняет смену цели/ревизии, движение переиспользует буферы, принятие не ждёт холодной загрузки ([0645](../../../docs/decisions/0645-placement-body-world-light.md)). Move передаёт исходные shape/thickness/cells начальной маске и обновлению контекста ([0650](../../../docs/decisions/0650-selection-shape-survives-source-removal.md)). BlockTransformSession владеет привязкой копии и сохранением непроверенного луча; entity-only сохраняет дробную позу. transformStamp публикует новую подсказку одним переходом ([0649](../../../docs/decisions/0649-transform-body-and-placement-continuity.md)).
preview доступен только для чтения; replacePreview(_:accepting:) явно получает NBT-снимок, nil снимает правку и снимок. beginPreviewPreparation и describePreview сохраняют своих владельцев; generation, detail и failure имеют закрытые setters.

EditingStrokeState хранит значения одного мазка и сбрасывается целиком. Контроллеры LatestTask остаются у EditingSession. BrushHoverKey связывает точный hover с ревизией, материалами и применимыми ограничениями; готовый Preview несёт этот запрос. takeHint передаёт показ жесту без очистки. Release хранит режим Paint/Erase; publishPreview завершает ожидающий мазок перед общим Apply. waitForStroke ждёт CPU, waitForReleasedStroke — также публикацию. brushCursorTarget выдаёт только актуальный контур; пауза отменяет незавершённый жест.
Analyze получает каталог материалов; поздний отказ проверяет цель, зависимости и владельца материалов, успешный результат — семантический fingerprint.

strokeOutline хранит намерение мазка до точного Preview: объём Paint/Erase либо поверхность Terrain с захваченным признаком удаления. Тот же признак передаётся с принятой операцией в acceptPreview/acceptBounds; следующий курсор не меняет вид принятой правки.
Первое попадание Terrain задаёт слой всего мазка и передаётся до вычисления правки; промах его не меняет, новый жест выбирает слой заново.

ReplacementContext связывает Preview с точными UTF-8 входами, SelectionRequest и revision; изменение параметров запрещает старый Apply до обновления. Отмена жеста сохраняет эту принадлежность; Immediate требует явного повторного запуска. ReplacementFeedback отдельно хранит его текущий результат; смена входа, цели или ревизии скрывает прежний ответ, отмена нейтральна.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Для Composition и видимого поведения: [общие UI-каноны](../../../docs/ui.md), [редактирование](../../../docs/ui/editing.md).
Из корня: `./dev map Editing`; пакетные `./dev test Editing` проверяют операции и NBT без Shell/Metal device; `./dev test editing` — интеграцию приложения.
Подробности и открытые находки: [долг](../../../docs/debt.md).
