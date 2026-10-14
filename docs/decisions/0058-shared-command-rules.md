# 0058 — Одно правило для основных команд

Раньше EditorCommand отдельно вычислял Bool и объяснение отказа; часть меню,
ActionBar и Enter обходили DocumentSession. Это позволяло оставить доступной
команду retired-редактора и не применяло player preview по Enter.

Теперь отсутствие причины отказа означает разрешение. Открытие, закрытие и
решение о выходе проверяются в одном месте; меню, кнопки и клавиши используют
общий переход через документ. Повторы построения пунктов/кнопок убраны.
Отдельные правила Save player, текстовый Undo и защита старого меню сохраняются.

Выбор практик: [Fowler](https://martinfowler.com/bliki/OpportunisticRefactoring.html)
— небольшой рефакторинг у реального изменения;
[YAGNI](https://martinfowler.com/bliki/Yagni.html) — гибкость через простой текущий код;
[Metz](https://sandimetz.com/blog/2016/1/20/the-wrong-abstraction) — объединять одну обязанность,
не подгонять разные сценарии под общую абстракцию. Здесь достаточно существующего
EditorCommand, без нового фреймворка, модуля или внешней зависимости.

Проверки: CommandAvailabilityTests, CommandAcknowledgementTests, PlayerCloseTests,
WorkspaceNavigationTests; opening/editing/save, NavigationRegressionTests,
PlayerTransformLifetimeTests, PlayerDraftTests, ObservationBoundaryTests и offscreen InterfaceTests.

[Результат](../../measurements/shared-command-rules-2026-10-14.json):
174 проверки в каждом Debug/Release, без пропусков, один снимок.
