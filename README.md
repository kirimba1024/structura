# Structura

Редактор миров Minecraft и самостоятельных структур, Swift + Metal.

- Сборка и запуск приложения: `Structura.command`.
- Сборка исходников: `./dev build`; проверки: `./dev test`, `./dev check --quick`.
- [Как пользоваться](docs/guide/README.md).
- [Поведение](docs/product/README.md), [архитектура](docs/architecture.md).
- [Разработка](docs/dev.md), [интерфейс](docs/ui.md).
- [Очередь](docs/plan.md), [решения](docs/decisions/0001-local-swift-package.md).

Приложение не зависит от Python-библиотек сообщества. Локальные structura-core и
structura-render находятся отдельно в соседней `../structura-py/`, каждый со своей Git-историей.
