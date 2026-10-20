# 0129. Клавиши формы и понятные команды

20.10.2026. По аудиту U1/U2/U9 и запросу исправить его: Tab/Shift-Tab остаются
форме. Без модификаторов Tab переключает Cursor/Fly только при фокусе сцены;
меню и отдельные рабочие панели сохраняют свою навигацию. Esc отменяет текущий
контекст, затем возвращает обзор; повторный Esc не предлагает выход. Закрытие
окна и ⌘Q сохраняют проверку несохранённых изменений.

Общая команда показывает Save world / Save structure / Save player. Редактор
объекта принимает его ввод и пишет документ; профиль записывается отдельно.
Review changes перечисляет объектные черновики, профили и непринятый preview.
Список доступен при preview; переход к другой цели ждёт Apply/Cancel. Принятие
ввода остаётся явным для каждой цели, общий список ничего не применяет молча.

Undo/Redo в меню и подсказках называют следующую запись общей истории, включая
профили. Подсказка и результат показывают число изменённых блоков. Камера остаётся
на месте; восстановленное выделение доступно через Frame selection. Отдельный
Show changed area без выделения остаётся предложением U9.

Основания: [Apple — Keyboards](https://developer.apple.com/design/human-interface-guidelines/keyboards/),
[Undo and redo](https://developer.apple.com/design/human-interface-guidelines/undo-and-redo/),
[Design principles](https://developer.apple.com/design/human-interface-guidelines/design-principles/).
Регрессии: NavigationRegressionTests, WorkspaceCommandFeedbackTests,
CommandAvailabilityTests; компоновка ActionBar/Review — InterfaceTests без окна.
Живая навигация фокуса и понятность подписей требуют отдельной приёмки.
