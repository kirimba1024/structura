# Rendering

Metal-показ, upload/replace/retire и ресурсы шейдеров. Получает готовую геометрию, не читает Minecraft и не меняет документ.

Исходники — [Modules/Engine/Rendering/Sources](Sources).
Доступ package, зависимости заданы в Package.swift; внешний вход только Launcher.
Ресурсы читаются из Bundle.module своего target; hosted-тесты используют bundle владельца.
Контракты — [архитектура](../../../docs/architecture.md), проверки — [разработка](../../../docs/dev.md).

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Rendering`; тесты — `./dev test LightingRegressionTests`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
