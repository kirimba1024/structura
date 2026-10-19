# 0123. Подгонка рамки и дискретные повороты

19.10.2026. Блоки используют пары ±90° с будущими границами при наведении.
Перенос — стрелки из центра; R / Shift-R и трекпад вращают по Y.
У сущности диск Facing находится у ног, ручка взгляда начинается у якоря головы.
Look at camera/point меняют общий yaw и pitch; отдельный сохранённый yaw головы не изобретается.

Почти направленная в камеру ось скрыта при |dot| ≥ 0.99; один перенос ограничен
512 блоками. Жест использует исходную проекцию, готовый манипулятор следует ghost.
Видимые контролы имеют приоритет над моделью; Esc/потеря фокуса отменяют активный
жест, позднее отпускание не принимается. Смена цели не восстанавливает старую цель.

Рамка имеет углы, центры граней и захват рёбер. Грань меняет одну границу,
ребро/угол — две устойчивые экранные оси; третью можно изменить другой гранью
или Page Up/Down. Противоположные границы фиксированы, пересечение зажимается до
одной клетки. При drag рисуется только рамка; Document не читается и не правится.
Отпускание меняет выделение один раз, в Isolate также обновляет его границы.
Стрелки/Shift подгоняют выбранную ручку на 1/10.
Обычный клик и Shift-click остаются прежними. Idle не инвалидирует overlay.

Источники: [Axiom selection](https://axiomdocs.moulberry.com/editor/selections.html),
[Blender scale cage](https://docs.blender.org/manual/en/latest/scene_layout/object/tools/scale_cage.html),
[three.js TransformControls](https://threejs.org/docs/pages/TransformControls.html).
Проверки: SelectionResizeTests, SelectionBoundsHandleTests, RotationGizmoTests,
BlockRotationWorkflowTests, UsabilityRegressionTests. Offscreen не заменяет ручную оценку жестов.
