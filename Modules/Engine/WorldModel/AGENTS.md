# WorldModel — общие значения

Immutable-страницы и колонки, block states, координаты/границы, typed NBT/пути,
clipboard, сущности/игроки и версии. Вход — значения, выход — значения.
Общие сведения игры берутся из Minecraft; файловое чтение, планирование и GPU запрещены.

Доступ package ограничен локальным приложением. Explicit init повторяют прежние
memberwise-конструкторы и их defaults; алгоритмы и Codable-схемы не менялись.
Подробности — Sources/WorldData.swift, WorldObjects.swift, NBT.swift,
CoordinateLimits.swift, SectionIndices.swift. История/Save принадлежат Document/WorldFiles.

`./dev test WorldModel` — SectionIndicesTests, включая packed-байты для хеша, без Launcher;
распаковка/сохранение и геометрия дополнительно покрываются интеграционными тестами.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map WorldModel`; тесты — `./dev test WorldModel`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
