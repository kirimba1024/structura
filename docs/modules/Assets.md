# Assets

Материалы, модели/квады, текстуры, каталоги клиента и ресурсные заметки. Не хранит атлас у каждого меша. GPU-ресурсы принадлежат Rendering.

Исходники — [Modules/Engine/Assets/Sources](../../Modules/Engine/Assets/Sources).
Доступ package, зависимости заданы в Package.swift; внешний вход только Launcher.
Ресурсы читаются из Bundle.module своего target; hosted-тесты используют bundle владельца.
Контракты — [архитектура](../architecture.md), проверки — [разработка](../dev.md).
