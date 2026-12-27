# Structura: карта работы

Swift + Metal. [Владельцы](docs/architecture.md), [команды](docs/dev.md), [очередь](docs/plan.md), [история перестройки](RESTRUCTURE.md).

## Контекст задачи

Продолжать текущую просьбу. Очередь брать по поручению. После перерыва [вернуть цель, границы, незавершённый шаг и статус проверки](docs/dev/verification.md#возврат-к-задаче).

Открывать только нужный раздел.

- UI и взаимодействие — [маршрут по канонам](docs/ui.md#что-читать-по-задаче).
- Смысл операции, данные и переходы — [продуктовый индекс](docs/product/README.md).
- Код — карточка затронутого владельца ниже. Проверки — [разработка](docs/dev.md).
- Регрессия или старая находка — [разбор по сценарию](docs/dev/verification.md#разбор-регрессий).

Сверить итог с действующим каноном. Актуальное прочитанное переиспользовать. При расхождении с историей найти явную замену. Существенную неоднозначность уточнять.

## Интерфейс по умолчанию

Английский. Компактная оболочка macOS, Minecraft в содержимом. Общие контролы PixelUI.
Убирать дубли и пустые растяжки, сохранять читаемость, смысл и данные. Знакомые команды — иконки с hint, режимы, ключевые шаги, Save и выход — словами.

## Ресурсы ноутбука — обязательное ограничение

- Перед тяжёлой работой свободно ≥30 ГиБ, `build/` ≤20 ГиБ. Отдельно учесть временные миры. При нехватке остановиться, без обхода через scratch, другую папку или повтор.
- Один общий runner и полезный кэш, до двух заданий сборки. Увеличение обосновать. Учитывать Play, DerivedData и кэши приложения отдельно от `./dev`. Тяжёлый прогон рядом с пользовательской сборкой или проверкой — только при необходимости.
- История — Git, снимок — commit/diff и SHA-256 фактических исходников. Без полных копий, архивов кода и отдельных кэшей на чат, правку или проверку. Не дублировать fixtures, картинки и архивы. Изолировать всё дерево только при необходимости, которую не закрывает текущее. До создания объяснить причину, размер, время и срок удаления, получить явное разрешение. После задачи удалить копию.
- Убрать ненужные варианты `build/`, сохранить полезный кэш и компактный итог вне `build/`. Восстанавливать удалённое только при необходимости. Команду, PID, лог, результат и хеши хранить по [0343](docs/decisions/0343-compact-development-history.md). Новые архивы доказательств и файлы >512 КиБ в Git требуют явного исключения.
- Минимальная достаточная проверка. Документы и простая локальная правка обходятся без пересборки. Полная матрица, ASan, долгий GPU-прогон и повтор — по конкретному риску, один раз на готовый блок.
- Фоновую нагрузку и другие чаты не запускать. Остановленную пользователем работу не возобновлять. [Инцидент и основания](docs/incidents/2026-10-30-development-resource-exhaustion.md).

## Работа над задачей

Навыки по запросу из `.agents/skills`: `$slop-review`, `$gc-sweep`, `$new-feature`, `$new-format`. Для Claude — ссылки в `.claude/skills`.
«Проведи смысловой аудит» → [метод и охват](docs/product/core.md#смысловой-аудит).

- Проверять пользу по цепочке опыт → сценарий с числами → механизм → код. Учитывать цену сущностей, проверок и материалов. [0019](docs/decisions/0019-optimization-complexity.md).
- Сверять [смысловые границы](docs/product/core.md#смысловые-границы-и-минимализм) по цели, результату, адресату и гарантиям. Различать намерение, решение, факт, гипотезу и совет. Очевидное обратимое решать самостоятельно, спорное удаление и существенные противоречия уточнять у пользователя. [0342](docs/decisions/0342-context-and-judgment.md).
- Принятое поведение или вкус в том же блоке фиксировать в UI-каноне или продуктовом контракте. Причину и явную замену кратко записать в решениях. Архитектура остаётся у владельца.
- Общая операция Preview/Apply/Cancel. Незавершённые формы живут только в текущей операции. [Без черновиков](docs/product/core.md#работа-без-черновиков).
- Понятный компактный код. Комментарии не добавлять. Модули — по обязанностям и зависимостям. Данные, форматы и вычисления независимы от GUI и Metal, результат передаётся явно.
- Во всём проекте [переиспользовать существующий код и данные](docs/dev.md#переиспользование-кода-и-данных), когда подходит их контракт. Общая логика и источники данных у одного владельца, операции общие для GUI и batch. Тяжёлые вычисления и I/O вне GUI. Обновлять затронутое, ограничивать очереди и кэши.
- Оптимизировать измеренный сценарий. Отклик, готовый результат, память и запись измерять отдельно.
- Различать неизвестное и пустое. Сохранять NBT-типы и чужие поля. Ошибки показывать в Issues.
- Внутренние модули Swift-пакета разрешены. Без новых внешних библиотек или репозиториев. Скачивать файлы, моды, инструменты и зависимости только с явного разрешения.
- Мир A и исходники пользователя открывать для чтения, запись проверять на временных мирах и копиях. По умолчанию headless/offscreen, окна и Computer Use только с разрешения.
- До правки выбрать конечный блок и проверки. После ревью проверить неизменный снимок. Расширение блока отложить до результата. [Цикл проверки](docs/dev/verification.md#цикл-изменений-и-проверок).
- Искать через `rg --files` и `rg -n`, читать нужные диапазоны. Полные логи оставлять в файлах.
- Работать в текущей ветке, сохранять чужие изменения. Submodules обновлять осознанно.

## Владельцы

`../structura-py/` содержит самостоятельные structura-core и structura-render со своими Git-историями и публикациями.
В Swift-проекте структуры — fixtures. Прежние Python-редактор и geo сохранены в Git.
Карта из Package.swift, живые пути — `./dev map <Владелец>`.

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
| MapsCore | [Modules/Engine/MapsCore](Modules/Engine/MapsCore/AGENTS.md) |
| Rendering | [Modules/Engine/Rendering](Modules/Engine/Rendering/AGENTS.md) |
| WorldFiles | [Modules/Engine/WorldFiles](Modules/Engine/WorldFiles/AGENTS.md) |
| Analysis | [Modules/Features/Analysis](Modules/Features/Analysis/AGENTS.md) |
| AtlasCore | [Modules/Engine/AtlasCore](Modules/Engine/AtlasCore/AGENTS.md) |
| DataEditing | [Modules/Features/DataEditing](Modules/Features/DataEditing/AGENTS.md) |
| Inspection | [Modules/Features/Inspection](Modules/Features/Inspection/AGENTS.md) |
| Jigsaw | [Modules/Features/Jigsaw](Modules/Features/Jigsaw/AGENTS.md) |
| Streaming | [Modules/Engine/Streaming](Modules/Engine/Streaming/AGENTS.md) |
| TestSupport | [Modules/TestSupport](Modules/TestSupport/AGENTS.md) |
| Workshop | [Modules/Features/Workshop](Modules/Features/Workshop/AGENTS.md) |
| WorldOracle | [Modules/Tools/WorldOracle](Modules/Tools/WorldOracle/AGENTS.md) |
| Atlas | [Modules/Features/Atlas](Modules/Features/Atlas/AGENTS.md) |
| AtlasPrototype | [Modules/Tools/AtlasPrototype](Modules/Tools/AtlasPrototype/AGENTS.md) |
| Batch | [Modules/Features/Batch](Modules/Features/Batch/AGENTS.md) |
| DataUI | [Modules/UI/DataUI](Modules/UI/DataUI/AGENTS.md) |
| Editing | [Modules/Features/Editing](Modules/Features/Editing/AGENTS.md) |
| Maps | [Modules/Features/Maps](Modules/Features/Maps/AGENTS.md) |
| Shell | [Modules/Shell](Modules/Shell/AGENTS.md) |
<!-- /generated -->
