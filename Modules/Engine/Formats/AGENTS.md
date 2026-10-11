# Formats

NBT/SNBT, ZIP/LZ4 и самостоятельные форматы. Собственные таблицы версий/блоков и лицензия. Чтение мира и Save остаются в WorldFiles.

Исходники — [Modules/Engine/Formats/Sources](Sources).
Доступ package, зависимости заданы в Package.swift; внешний вход только Launcher.
Ресурсы читаются из Bundle.module своего target; hosted-тесты используют bundle владельца.
Контракты — [архитектура](../../../docs/architecture.md), проверки — [разработка](../../../docs/dev.md).

ItemStackSchema выбирает новый count по версии, сохраняет существующий NBT-тип
и строгую очередность count/Count при проверке данных. Мягкая подпись ObjectNames
сохраняет прежний fallback числа и не служит валидацией. `./dev test Formats` —
чистые проверки типов, чужих полей и переполнения без Launcher.
Пустые списки в Items/Inventory/EnderItems восстанавливаются по уникальному Slot,
чтобы сортировка/удаление не переносили типы чужих полей к другому предмету.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Formats`; тесты — `./dev test Formats`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
