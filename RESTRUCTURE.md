# Как менялась структура проекта

В октябре 2026 года код приложения разделили на модули [одного Swift-пакета](Modules/Package.swift). Интерфейс и командная строка используют общие операции над миром и постройками. Правки и история отмены хранятся в памяти открытого документа. Эти решения описаны в [0001](docs/decisions/0001-local-swift-package.md) и [0002](docs/decisions/0002-session-storage.md).

При переносе исходников пути сверяли по [таблице миграции](https://github.com/kirimba1024/structura/blob/v0.3.0/docs/archive/2026-10-11/RESTRUCTURE-files.tsv). После завершения переноса её [заменили графом пакета](docs/decisions/0061-archive-migration-inventory.md).

Текущие границы описаны в [карте модулей](docs/architecture.md). Для поиска файлов запустите `./dev map` с именем модуля, например `./dev map Editing`. [Команды сборки и проверки](docs/README.md).
