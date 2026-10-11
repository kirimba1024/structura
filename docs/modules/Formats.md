# Formats

NBT/SNBT, ZIP/LZ4 и самостоятельные форматы. Собственные таблицы версий/блоков и лицензия. Чтение мира и Save остаются в WorldFiles.

Исходники — [Modules/Engine/Formats/Sources](../../Modules/Engine/Formats/Sources).
Доступ package, зависимости заданы в Package.swift; внешний вход только Launcher.
Ресурсы читаются из Bundle.module своего target; hosted-тесты используют bundle владельца.
Контракты — [архитектура](../architecture.md), проверки — [разработка](../dev.md).
