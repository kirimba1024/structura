# TestSupport

Общие временные миры, ресурсы, typed player/save fixtures. SaveWorldFixture — синтетические typed NBT и четыре файла записи; prepareForOpening явно добавляет level.dat для проверки полного Open. Общий для correctness и профилей. Приложение этот target не линкует.
EntityRegionMoveFixture и FileInstallFault — UUID/пассажиры между регионами и границы отказа общего Save all.
NativeSavedLookProfile, NativeSpecialRootProfile, NativeDeathRootProfile и NativeNamedRootProfile задают общие типизированные NBT-входы native-сверки матриц и offscreen GPU.

Перед изменением: [контракт](../../docs/product/README.md), [проверки](../../docs/dev.md).
Из корня: `./dev map TestSupport`; тесты — `./dev test all`.
Подробности и открытые находки: [долг](../../docs/debt.md).

MeshColumnsFixture создаёт небольшие общие in-memory колонки с заданными saved-light samples; замена блоков переиспользует свет. EntityBudgetFixture задаёт общий in-memory порог десяти text_display и последующей свиньи; CPU, Editing и offscreen проверки используют один вход без дисковых миров. NativeFluidOracle читает один сохранённый expected из установленного клиента; tests не генерируют его.
