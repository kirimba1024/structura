# 0059 — Один выбранный экран

WorkspaceDestination раньше был только аргументом перехода; выбранный экран
хранился отдельными dataEditor/toolWorkspace и shown карты. Показ и ввод повторяли
проверку трёх значений, допуская несовместимые панели.

DocumentSession хранит один WorkspaceDestination. Экран выбирается исчерпывающим
switch, ввод и dock проверяют сцену; контексты данных и инструментов — только
читаемые представления этого состояния. Переход находится рядом с его записью,
сбрасывается при retirement и не сбрасывается при неудачном Open.

MapSession сохраняет параметры, готовые изображения и вход детализации shown;
переход передаёт его явно. Источник мира, NBT-черновики, Preview и история не
переносятся в состояние экрана. M из редактора данных делает один переход,
сохраняя прежнюю отмену незавершённой подготовки. Новых модулей/зависимостей нет.
Это следующий небольшой шов [0015](0015-target-shape.md) по практикам [0058](0058-shared-command-rules.md).

Проверки: opening, WorkspaceNavigationTests, NavigationRegressionTests,
MapNavigationTests, MapPresentationTests, IndividualWorkflowTests, PlayerDraftTests,
CommandAvailabilityTests, PlayerCloseTests и затронутые offscreen-формы InterfaceTests.

[Результат](../../measurements/one-workspace-destination-2026-10-14.json):
105 в каждом Debug/Release, без пропусков, один снимок; найденный обход shutdown исправлен.
