# 0772. Состояние самостоятельного шаблона принадлежит DataEditing

Статус: принято; BOUND22-07 выполнен.

IndividualInput находился в Composition и компилировался как Shell. Там же
повторялись приёмка root, Quantity и значения между Validate и Place; choose
читал level.dat повторно, хотя версия уже захвачена EditingSession.

IndividualInput перенесён в существующий DataEditing. Он хранит значение,
начальный ввод, общий NBTRootSession, Quantity/Properties/Inventory/Tree,
актуальность Preview и изменённость. Snapshot фиксирует ID владельца, полный
IndividualTemplate и IndividualCountInput. При сравнении учитываются точные
UTF-8, state, kind, DataVersion, typed baseline и весь ввод количества.

prepare принимает worker, catalog и проверку текущего контекста явно; формирует
Prepared с исходным снимком, значением, typed root, количеством и clipboard.
Единая accept принимает их вместе только текущим неизменённым вводом. Validate
и Place используют этот путь; физическое размещение и его адресат остаются
в Composition, как и навигация, LatestTask и Issues.

Версия choose берётся из структуры/worldDataVersion загруженного редактора,
с прежним target fallback при отсутствии версии. Повторное чтение metadata
удалено. Voxel добавлен к DataEditing только для готового BlockClipboard;
новых модулей, очередей, кэшей или общего состояния с объектом/игроком нет.

Проверки: подготовка/приёмка без Shell, точные байты, typed NBT и один root,
отказ каталога, устаревшее количество/версия/baseline/владелец, отсутствие
level.dat после открытия; прежние Quantity, Validate/Place и отказ позднего ответа.
Итоговые 25 Debug и 25 ASan прошли на неизменном снимке. Исправлены подготовка
fixture и импорт перемещённого типа; два прежних ожидания хранения закрытой формы
сверены с 0768 только в общем checkout и оставлены с той отдельной работой.
В этом коммите сохраняются прочие изменения жизненного цикла; ссылки на прежнее
имя IndividualDraft заменены механически вместе с переносом типа.
[Результат и хеши](../../measurements/individual-input-owner-2026-11-27.json).
