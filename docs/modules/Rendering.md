# Rendering

Metal-показ, upload/replace/retire и ресурсы шейдеров. Получает готовую геометрию, не читает Minecraft и не меняет документ.

Исходники — [Modules/Engine/Rendering/Sources](../../Modules/Engine/Rendering/Sources).
Доступ package, зависимости заданы в Package.swift; внешний вход только Launcher.
Ресурсы читаются из Bundle.module своего target; hosted-тесты используют bundle владельца.
Контракты — [архитектура](../architecture.md), проверки — [разработка](../dev.md).
