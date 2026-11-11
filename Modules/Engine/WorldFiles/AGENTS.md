# WorldFiles

Anvil/Bedrock и файловые источники, реализации портов Document, Save и профили. Не решает спрос, LOD и показ. Байтовые кодеки принадлежат Formats.
Не зависит от Meshing/MapsCore; файловая запись работает с точными данными документа.
AnvilReader.documentDigest(terrain:entities:) задаёт одну версию исходника для Streaming, чтения документа и проверки конфликтов Save.

Исходники — [Modules/Engine/WorldFiles/Sources](Sources).
Доступ package, зависимости заданы в Package.swift; внешний вход только Launcher.
Контракты — [архитектура](../../../docs/architecture.md), проверки — [разработка](../../../docs/dev.md).

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map WorldFiles`; тесты — `./dev test WorldFiles`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
