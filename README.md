# Structura

**[Скачать Structura для Mac (ZIP)](https://github.com/kirimba1024/structura/releases/latest/download/Structura-macOS-arm64.zip)** · Apple Silicon · macOS 15+

Structura — редактор миров и построек Minecraft Java. Понадобится установленная игра. Xcode и Python не нужны.

## Как открыть мир

1. Распакуйте ZIP, перенесите `Structura.app` в «Программы» и откройте приложение. У сборки локальная подпись без нотариализации Apple. [macOS может заблокировать первый запуск](https://support.apple.com/ru-ru/102445).
2. Structura ищет Minecraft Java автоматически. Чтобы выбрать версию вручную, откройте **Resources → Choose Minecraft client…** и укажите файл `.jar` из папки `versions`. Для полного набора моделей выберите `1.21.1/1.21.1.jar`.
3. Нажмите **⌘O** или выберите **File → Open world…**. В `saves` выберите папку мира или его файл `level.dat`. Нажмите **M**, чтобы открыть карту.

Чтобы найти `versions` и `saves`, в окне выбора файла нажмите **⇧⌘G** и вставьте `~/Library/Application Support/minecraft/`.

Сохранение изменений мира поддерживается для Java 1.18–1.21.1. Перед правкой сделайте резервную копию мира.

## Документация

- [Как пользоваться](docs/guide/README.md).
- [Поведение](docs/product/README.md), [архитектура](docs/architecture.md).
- [Разработка](docs/dev.md), [интерфейс](docs/ui.md).
- [Очередь](docs/plan.md), [индекс решений](docs/decisions/README.md).

## Запуск из исходников

Откройте `Structura.command` для сборки и запуска. Отдельно собрать проект можно через `./dev build`, запустить проверки — через `./dev test` и `./dev check --quick`.

Приложение не зависит от Python-библиотек сообщества. Локальные structura-core и
structura-render находятся отдельно в соседней `../structura-py/`, каждый со своей Git-историей.
