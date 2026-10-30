# Structura: карта работы

Приложение Swift + Metal; очередь — [docs/plan.md](docs/plan.md), владельцы —
[docs/architecture.md](docs/architecture.md). Перестройка завершена;
[RESTRUCTURE.md](RESTRUCTURE.md) ведёт к результатам и фактическим путям.

Сначала открыть [продуктовый индекс](docs/product/README.md), затем только нужный
сценарий. Перед работой прочитать [разработку](docs/dev.md); перед UI-правкой —
[каноны](docs/ui.md). Архивы и исследования читаются по конкретному вопросу.

Навыки по запросу: `$slop-review`, `$gc-sweep`, `$new-feature`, `$new-format`.
Общий источник — `.agents/skills`; Claude читает ссылки из `.claude/skills`.

- Проверять пользу по цепочке: опыт человека → сценарий с числами → механизм → код.
- Очевидно лишний код можно удалить; перед спорным удалением с возможной потерей полезной функции кратко и простым языком спросить пользователя. Советы аудита не заменяют его одобрение.
- Интерфейс только на английском. Код понятный и компактный; комментарии в код не добавлять.
- Новые решения записывать коротко в docs/decisions; не повторять текущую архитектуру отчётами.
- Внутренние модули одного локального Swift-пакета разрешены. Внешние библиотеки и репозитории не добавлять.
- Любые скачивания файлов, модов, инструментов и зависимостей — только после явного разрешения пользователя.
- Модуль выделяется по реальной обязанности и направлению зависимости; число файлов само по себе ничего не требует.
- Данные/форматы/вычисления не зависят от GUI и Metal; готовые результаты передаются явно.
- Общую логику и значения хранить у одного владельца; GUI и batch используют одни операции.
- Тяжёлые вычисления и I/O — вне GUI; обновлять затронутое, ограничивать очереди и кэши.
- Оптимизировать измеренный сценарий; отклик, готовый результат, память и цена записи измеряются отдельно.
- Неизвестные данные не превращать в пустые; сохранять NBT-типы и чужие поля; ошибки видны в Issues.
- Мир A и пользовательские исходники не изменять: записи проверять только на временных мирах/копиях.
- Окна и Computer Use не запускать без разрешения; используем headless/offscreen-проверки.
- Перед изменением определить конечный блок и проверки. Завершить ревью, зафиксировать снимок, выполнить нужные наборы один раз.
- Во время ожидания не расширять рефакторинг. Повтор проверки имеет конкретную причину.
- У прогонов сохранять команду, PID, лог, результат и снимок; после восстановления контекста продолжать существующий процесс.
- Искать пути через rg --files, символы через rg -n; читать диапазоны, полные логи оставлять в файлах.
- Работать в текущей ветке, сохранять чужие изменения; не обновлять submodules вслепую.

`./dev build`, `./dev test <группа/класс>`, `./dev check --quick`, `./dev full`,
`./dev status`, `./dev health`, `./dev map` описаны в docs/dev.md.

Python-библиотеки libs/structura-core и libs/structura-render независимы от приложения;
тестовые структуры — fixtures. Прежний Python-редактор и geo — только в истории Git.

Карточка читается только для затронутого владельца. Источник карты — Package.swift.

<!-- generated -->
| Владелец | Карточка |
|---|---|
| Concurrency | [Modules/Engine/Concurrency](Modules/Engine/Concurrency/AGENTS.md) |
| Minecraft | [Modules/Engine/Minecraft](Modules/Engine/Minecraft/AGENTS.md) |
| PixelUI | [Modules/UI/PixelUI](Modules/UI/PixelUI/AGENTS.md) |
| RenderStyle | [Modules/Engine/RenderStyle](Modules/Engine/RenderStyle/AGENTS.md) |
| WorldModel | [Modules/Engine/WorldModel](Modules/Engine/WorldModel/AGENTS.md) |
| Diagnostics | [Modules/Engine/Diagnostics](Modules/Engine/Diagnostics/AGENTS.md) |
| FileIO | [Modules/Engine/FileIO](Modules/Engine/FileIO/AGENTS.md) |
| Formats | [Modules/Engine/Formats](Modules/Engine/Formats/AGENTS.md) |
| Assets | [Modules/Engine/Assets](Modules/Engine/Assets/AGENTS.md) |
| JigsawCore | [Modules/Engine/JigsawCore](Modules/Engine/JigsawCore/AGENTS.md) |
| Voxel | [Modules/Engine/Voxel](Modules/Engine/Voxel/AGENTS.md) |
| Document | [Modules/Engine/Document](Modules/Engine/Document/AGENTS.md) |
| Meshing | [Modules/Engine/Meshing](Modules/Engine/Meshing/AGENTS.md) |
| Analysis | [Modules/Features/Analysis](Modules/Features/Analysis/AGENTS.md) |
| MapsCore | [Modules/Engine/MapsCore](Modules/Engine/MapsCore/AGENTS.md) |
| Rendering | [Modules/Engine/Rendering](Modules/Engine/Rendering/AGENTS.md) |
| Workshop | [Modules/Features/Workshop](Modules/Features/Workshop/AGENTS.md) |
| WorldFiles | [Modules/Engine/WorldFiles](Modules/Engine/WorldFiles/AGENTS.md) |
| AtlasCore | [Modules/Engine/AtlasCore](Modules/Engine/AtlasCore/AGENTS.md) |
| DataEditing | [Modules/Features/DataEditing](Modules/Features/DataEditing/AGENTS.md) |
| Inspection | [Modules/Features/Inspection](Modules/Features/Inspection/AGENTS.md) |
| Jigsaw | [Modules/Features/Jigsaw](Modules/Features/Jigsaw/AGENTS.md) |
| Streaming | [Modules/Engine/Streaming](Modules/Engine/Streaming/AGENTS.md) |
| TestSupport | [Modules/TestSupport](Modules/TestSupport/AGENTS.md) |
| WorldOracle | [Modules/Tools/WorldOracle](Modules/Tools/WorldOracle/AGENTS.md) |
| Atlas | [Modules/Features/Atlas](Modules/Features/Atlas/AGENTS.md) |
| AtlasPrototype | [Modules/Tools/AtlasPrototype](Modules/Tools/AtlasPrototype/AGENTS.md) |
| Batch | [Modules/Features/Batch](Modules/Features/Batch/AGENTS.md) |
| DataUI | [Modules/UI/DataUI](Modules/UI/DataUI/AGENTS.md) |
| Editing | [Modules/Features/Editing](Modules/Features/Editing/AGENTS.md) |
| Maps | [Modules/Features/Maps](Modules/Features/Maps/AGENTS.md) |
| Shell | [Modules/Shell](Modules/Shell/AGENTS.md) |
<!-- /generated -->
