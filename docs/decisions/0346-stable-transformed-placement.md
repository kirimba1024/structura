# 0346 — устойчивое преобразование размещаемой копии

30.10.2026, UI30-17. После Mirror copy повторный stamp терял готовый preview:
замена буфера очищала hint и требовала нового события указателя. Отдельно
ячейка entity-only stamp вычислялась по смещению буфера, а не по фактическому
положению сущности. При дробной координате или отражении по Y корень оказывался
вне selection, и подготовка правки обоснованно отказывала.

PlacementSession сохраняет одну последнюю точную поверхность. Преобразование
готовит новый stamp и hint до их публикации, без промежуточного пустого preview
и повторного чтения мира. Новая самостоятельная копия по-прежнему сбрасывает
старый hint. Ячейка entity-only stamp содержит фактический корень; дробные Pos,
NBT-типы и чужие поля сохраняются. Обычный placement после преобразования
сохраняет фактическую позицию корня. Ответ прежнего преобразования не заменяет
более новый clipboard.

Проверки: MirrorPlacementTests, CurrentPlacementTests, StampPreparationTests,
StampPlacementTests, EntityPreservationTests и PlacementRayPreparationTests.
В Debug и Release все 30 прошли, включая native-геометрию Minecart без нового события
указателя, два отражения по X/Y/Z, полный цикл вращений, fixed/following,
Apply/Undo/Redo, отказ и поздний ответ. Живой ввод и
GPU-кадр этим headless-набором не проверялись.

Общий Debug: 104/104, runner `20261030T092302.201752Z-f09ec5`, PID 58021,
37,237 s. Целевой Release: 30/30, runner `20261030T093346.279411Z-ad1565`,
PID 58987, 393,524 s; `./dev test MirrorPlacementTests CurrentPlacementTests
StampPreparationTests StampPlacementTests EntityPreservationTests
PlacementRayPreparationTests --configuration Release`. Логи и команды —
`build/dev/runs/<runner>/run.json` и `tests.log`; успешный xcresult удаляется.
SHA-256 исходников обоих прогонов:
`be8daa7aff219bfedc8c7b8c2d1ec98edfff96856d26108e977d302523f62f69`.
