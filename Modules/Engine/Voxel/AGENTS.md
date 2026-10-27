# Voxel

Чистые операции над блоками, выделениями и NBT; пространственный анализ.
BlockStateTransform владеет смыслом пространственных свойств; VoxelRayTraversal — чистым обходом луча.
VoxelSupport задаёт обоим отчётам опору по 26 соседям до нижнего занятого слоя — [0250](../../../docs/decisions/0250-exact-geometry-and-conversion-contracts.md).

Исходники: `Modules/Engine/Voxel/Sources`.
Границы проверяет компилятор локального пакета.
Контракты: [значения и вычисления](../../../docs/architecture/values.md).
Временные Map* в Meshing остаются до отдельной перестройки карты из очереди.
Material Replace в обоих путях BlockFill сохраняет совместимые свойства и поддержанный NBT; неизвестная схема/содержимое/карантин дают отказ.
SurfacePlacement задаёт новым листьям Paint persistent=true до defaults, сохраняя явные значения; Fill/Replace/Paste не меняются.
SurfacePlacementPairs расширяет Paint дверей/кроватей и наземных double_plant/tall_flower; BlockFill проверяет обе клетки и готовит NBT кровати до атомарного принятия Document.
BlockPattern.Entry сохраняет выбор автоматической воды до defaults; SurfacePlacementWater применяет его к исходной клетке для Paint/Erase и очистки foliage, точные операции не заливает.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Voxel`; тесты — `./dev test Voxel`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
