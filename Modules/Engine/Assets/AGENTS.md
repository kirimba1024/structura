# Assets

Материалы, модели/квады, текстуры, каталоги клиента и ресурсные заметки. Не хранит атлас у каждого меша. GPU-ресурсы принадлежат Rendering.
MaterialLibrary.identity сохраняется у копий одного значения; загрузка нового набора создаёт новую identity независимо от fingerprint.
WikiLibrary читает типизированные статьи Bundle вне GUI, проверяет профиль/хеши и держит два пакета; drafted не означает accepted.

Исходники — [Modules/Engine/Assets/Sources](Sources).
Доступ package, зависимости заданы в Package.swift; внешний вход только Launcher.
Ресурсы читаются из Bundle.module своего target; hosted-тесты используют bundle владельца.
Контракты — [архитектура](../../../docs/architecture.md), проверки — [разработка](../../../docs/dev.md).

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Assets`; тесты — `./dev test Assets`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
