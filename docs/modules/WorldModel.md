# WorldModel — общие значения

Immutable-страницы и колонки, block states, координаты/границы, typed NBT/пути,
clipboard, сущности/игроки и версии. Вход — значения, выход — значения.
Зависимостей от других targets нет; файловое чтение, планирование и GPU запрещены.

Доступ package ограничен локальным приложением. Explicit init повторяют прежние
memberwise-конструкторы и их defaults; алгоритмы и Codable-схемы не менялись.
Подробности — Sources/WorldData.swift, WorldObjects.swift, NBT.swift,
CoordinateLimits.swift, SectionIndices.swift. История/Save принадлежат Document/WorldIO.

`./dev test WorldModel` — четыре прежних SectionIndicesTests без app host;
распаковка/сохранение и геометрия дополнительно покрываются интеграционными тестами.
`./dev map` сохраняет семантическое имя Model для сверки с прежним графом.
