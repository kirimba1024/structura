# Meshing

Построение геометрии и растрирование; не запускает работу и не меняет документ.
EditPreview получает готовые колонки до/после от Document; вычисление правки остаётся у Document.

Исходники: `Modules/Engine/Meshing/Sources`.
Границы проверяет компилятор локального пакета.
Контракты: [значения и вычисления](../../../docs/architecture/values.md).
Временные Map* в Meshing остаются до отдельной перестройки карты из очереди.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Meshing`; тесты — `./dev test Meshing ModelInspectionTests EntityPreviewTests`.
NativeEntityIdentityTests не требует клиента: чужие minecart/trim остаются unknown,
исходный ID/NBT и броня сохраняются. ObjectModels fingerprint версионирует алгоритм.
Предмет кровати содержит обе части; illager выбирает один набор рук по экипировке. Отсутствующая модель брони явно попадает в Issues, исходный NBT сохраняется.
Подробности и открытые находки: [долг](../../../docs/debt.md).
