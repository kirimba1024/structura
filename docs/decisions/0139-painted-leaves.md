# 0139. Новая листва Paint

Paint задаёт новым листьям persistent=true, включая смеси и постановку без
поверхности. Явное persistent=false, distance и waterlogged сохраняются.
Распознаём три семейства листвы каталога 1.21.1, а не любое состояние с таким
именем свойства. Fill, Replace и Paste сохраняют свои точные правила.

Расчёт остаётся в SurfacePlacement; hover и мазок используют его вместе.
Парсер смеси получает тот же resolver до заполнения defaults. Новых очередей,
кэшей, модулей и симуляции тиков нет.

SurfacePlacementTests проверяет десять видов и шесть граней.
SurfacePlacementWorkflowTests проверяет обычный Paint, постановку, смесь,
явный false, точный preview, Apply и один Undo/Redo. Игровой тик 1.21.1
остаётся отдельной приёмкой на временном мире.

Debug и Release: по 68 пакетных и 10 сценарных проверок без пропусков;
[снимки, PID и результаты](../../measurements/painted-leaves-2026-10-20.json),
[исходные логи](../../measurements/painted-leaves-2026-10-20-raw.zip).
