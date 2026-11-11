# 0457. Пространственные маркеры и отмена незавершённого жеста

07.11.2026. Пользователь: временный показ предметов, существ и эффектов должен
сохранять их дробное положение и отдельность внутри клетки. Escape до отпускания
отменяет весь жест, включая Apply immediately; правило относится ко всем инструментам.

Во время мазка entities показываются отдельными округлыми каркасами по EntityBounds;
предметы — маленькими сферами. Координаты, количество и NBT берутся из будущих
правок; блоковые границы остаются только у блоковой части штампа. Подробный меш
готовится после Release. Маркеры рисуются инстансами, один upload на изменение,
не более 8192 маркеров / 256 КиБ; превышение явно обозначено в статусе и не меняет
полный результат правки.

Первый Escape при активном жесте возвращает состояние перед этим жестом:
Paint, Erase, Raise/Lower/Level/Smooth, размещение копий/entities, Move, поворот,
Expand и изменение границ. Инструмент, шаблон, прежний Preview и выделение
сохраняются в соответствии с началом жеста. Release после отмены и поздние ответы
не принимают правку. Immediate принимает законченный жест при Release; один
принятый жест — один Undo. Следующий Escape отменяет оставшийся Preview/размещение
или продолжает обычный выход из контекста.

Основания: [Apple HIG: Escape отменяет текущее действие](https://developer.apple.com/design/human-interface-guidelines/keyboards/),
[Blender 4.5: общие Confirm / Cancel](https://docs.blender.org/manual/en/4.5/interface/keymap/introduction.html),
[GIMP: Escape отменяет все незавершённые сегменты выделения](https://docs.gimp.org/3.0/en/gimp-tool-free-select.html).
Единый контракт мазка и приоритет активного жеста — наше применение этих правил.

Проверки: EntityStrokeFeedbackTests, ToolGestureCancellationTests; соседние
StructureStrokePathTests, BrushPathTests, TerrainStrokeFeedbackTests,
RotationGizmoTests, SelectionBoundsHandleTests и TrackpadRotationTests.
