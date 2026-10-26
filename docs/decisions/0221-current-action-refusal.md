# 0221 — текущая причина отказа

WorkspaceToolbar показывает actionError прежде saveNotice. Предупреждение Save
сохраняется в модели и подробностях статуса, пока Save не завершится успешно.
Успешная правка снимает свой actionError существующим обновлением message.

Встроенный DataWorkspace показывает actionError в начале строки без служебных
префиксов. Затем выбирает текущую подготовку Preview; прежнее сообщение Save
не перекрывает новый отказ или подготовку. Сообщение успешного Save не описывает
непринятые поля. Существующие savedMessage и actionError задают различие;
нового хранилища уведомлений нет.

UI26-03 проверяется настоящим WorkspaceView 1040×480 и встроенным редактором
320×480: Save failure → edit failure → успешная правка → Save retry;
Save success → invalid NBT → исправление → Apply. Отказ сохраняет историю,
непринятый текст и файлы; Apply меняет память до явного Save.

Снимок `494a41073025` прошёл
[200 проверок Debug, PID 76145](../../build/dev/runs/20261026T145714.761002Z-94c146/run.json).
Команда: `./dev test opening editing save NavigationRegressionTests InterfaceTests WorldSaveFeedbackTests DataRejectionTests NBTPreviewAcceptanceTests`.
[10 проверок Release, PID 76581](../../build/dev/runs/20261026T150103.219137Z-844cf6/run.json)
на том же снимке завершились успешно. Кадры: `build/dev/ui26-03-snapshots`.
