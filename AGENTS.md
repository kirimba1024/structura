# Structura: карта работы

Swift + Metal. [Очередь](docs/plan.md), [владельцы](docs/architecture.md), [команды](docs/dev.md).
Перестройка завершена; [RESTRUCTURE](RESTRUCTURE.md) ведёт к результатам и фактическим путям.

## Контекст задачи

Продолжать текущую просьбу пользователя. Брать пункт очереди, только если поручена работа по очереди.
После восстановления вернуть цель, принятые границы, незавершённый шаг и статус проверки:
[возврат к задаче](docs/dev/verification.md#возврат-к-задаче). Не начинать заново обзор проекта.

- Оформление, текст и взаимодействие: [UI-каноны](docs/ui.md) → нужная тема.
- Смысл операции, данные, запись и переходы: [продуктовый индекс](docs/product/README.md) → нужный сценарий.
- Код: явно открыть карточку затронутого владельца ниже. Проверки выбирать по [разработке](docs/dev.md).
- Регрессии и старые находки разбирать по [действующему контракту и проверкам](docs/dev/verification.md#разбор-регрессий).

Подгружать недостающее; актуальное прочитанное не перечитывать. Локальное оформление не требует всех контрактов.
Ссылка не равна прочитанному правилу. Перед завершением сверить результат с применимым каноном.
Действующий контракт читать прежде истории; решения объясняют причины и явные замены. При противоречии
найти явное уточнение, не выбирать по дате файла. Существенную неоднозначность уточнить.

## Интерфейс по умолчанию

Только английский. Спокойная компактная оболочка macOS; Minecraft — в содержимом.
Использовать общие контролы PixelUI. Убирать дубли и пустые растяжки, сохраняя читаемость, смысл действий и данные.
Знакомые команды — иконки с hint; режимы, основные шаги, Save и выход — с понятными словами.
Точные размеры, исключения и поведение принадлежат [канонам](docs/ui.md) и продуктовому сценарию.

## Ресурсы ноутбука — обязательное ограничение

[Инцидент 30.10.2026](docs/incidents/2026-10-30-development-resource-exhaustion.md): служебные данные заняли почти 250 ГиБ.
Экономия диска, RAM, CPU/GPU и времени — часть корректности.

- История кода — Git; снимок — commit/diff и SHA-256 фактических исходников. По умолчанию запрещены полные клоны/копии дерева, архивы кода и отдельные кэши на чат/правку/проверку; не дублировать fixtures, картинки и прежние архивы.
- Полная изолированная копия — только при острой технической необходимости, которую не закрывает текущее дерево. До создания объяснить причину, байты/время и срок удаления; получить явное разрешение. После задачи удалить.
- `build/` воспроизводим: один общий полезный ограниченный кэш. После блока удалить ненужные варианты и промежутки; полезный итог хранить компактно вне build. Не обнулять полезный кэш и не восстанавливать удалённое без необходимости.
- Перед тяжёлой работой: свободно ≥30 ГиБ, весь build ≤20 ГиБ; большие временные миры учесть до создания отдельно. При нехватке остановиться, не обходить отказ другим каталогом, scratch или повтором.
- Минимальный достаточный сценарий. Полная матрица, ASan, долгий GPU-прогон или повтор — по конкретному риску, один раз на завершённый блок. Документация и простая локальная правка не требуют пересборки приложения.
- Не более двух параллельных заданий сборки, один общий runner и ограниченный кэш. Фоновую нагрузку не создавать; увеличение обосновать. Остановленную пользователем работу не возобновлять и не инициировать работу других чатов.
- Пользователь запускает Play в Xcode: `./dev` не управляет Play, DerivedData и кэшами приложения. Учитывать их отдельно; свою сборку/тяжёлый прогон одновременно с пользовательской сборкой или проверкой запускать лишь при необходимости.
- Сохранять компактно команду, PID, лог, итог и хеши. Уникальное полезное извлечь; полные xcresult, дампы, бинарники и копии проекта не хранить бессрочно.
- [0343](docs/decisions/0343-compact-development-history.md): проверять текущий чистый коммит без копии; пять последних собственных отчётов, успешный лог ≤256 КиБ, без успешных xcresult. Новые архивы доказательств и файлы >512 КиБ по умолчанию не входят в Git; необходимые входы — явные исключения.

## Работа над задачей

Навыки по запросу: `$slop-review`, `$gc-sweep`, `$new-feature`, `$new-format`.
Источник — `.agents/skills`; Claude читает ссылки из `.claude/skills`.
«Проведи смысловой аудит» → [метод в каноне](docs/product/core.md#смысловой-аудит): поиск дублей, расслоений и смешения задач; не ограничен текущим diff.

- Проверять пользу: опыт человека → сценарий с числами → механизм → код. Каждая сущность, проверка и сохраняемый материал оправдывает цену: [0019](docs/decisions/0019-optimization-complexity.md).
- [Смысловые границы и минимализм](docs/product/core.md#смысловые-границы-и-минимализм): самостоятельные темы и явные связи; общий механизм/буфер не доказывает одну задачу. Объединение сверять по цели, результату, адресату и гарантиям; сокращение интерфейса не оправдывает смешение областей.
- [0342](docs/decisions/0342-context-and-judgment.md): соседство просьб не доказывает связь. Различать намерение, решение, факт, гипотезу и чужой совет; объяснять реальные противоречия. Очевидное обратимое решать самостоятельно, существенную неоднозначность уточнять.
- Очевидно лишний код можно удалить. Перед спорным удалением с риском потери полезной функции кратко спросить пользователя; совет аудита не заменяет его одобрение.
- Принятое уточнение поведения или вкуса в том же блоке внести в действующий UI-канон/продуктовый контракт; причину и явную замену — коротко в docs/decisions. Чата или исследования недостаточно; архитектуру отчётами не повторять.
- [Без черновиков](docs/product/core.md#работа-без-черновиков): нет отдельных сохранения, восстановления и удержания незавершённых форм; общий Preview/Apply/Cancel сохранён пользователем.
- Код понятный и компактный; комментарии в код не добавлять.
- Внутренние модули одного локального Swift-пакета разрешены; внешние библиотеки и репозитории не добавлять. Любые скачивания файлов, модов, инструментов и зависимостей — только после явного разрешения пользователя.
- Модуль выделять по обязанности и направлению зависимости, не числу файлов. Данные/форматы/вычисления не зависят от GUI и Metal; готовые результаты передавать явно.
- Общая логика и значения — у одного владельца; GUI и batch используют одни операции. Тяжёлые вычисления и I/O — вне GUI; обновлять затронутое, ограничивать очереди и кэши.
- Оптимизировать измеренный сценарий; отклик, готовый результат, память и цену записи измерять отдельно.
- Неизвестное не превращать в пустое; сохранять NBT-типы и чужие поля; ошибки видны в Issues.
- Мир A и пользовательские исходники не изменять; запись проверять на временных мирах/копиях. Окна и Computer Use — только с разрешения; по умолчанию headless/offscreen.
- До изменения определить конечный блок и проверки; завершить ревью, зафиксировать снимок, выполнить нужные наборы один раз. Во время ожидания не расширять рефакторинг. Повтор — с конкретной причиной; после восстановления продолжать существующий процесс.
- Искать пути через `rg --files`, символы через `rg -n`; читать диапазоны, полные логи оставлять в файлах.
- Работать в текущей ветке, сохранять чужие изменения; submodules вслепую не обновлять.

## Владельцы

`../structura-py/` содержит самостоятельные structura-core и structura-render со своими Git-историями и публикациями.
В Swift-проект они не входят. Структуры приложения — fixtures; прежний Python-редактор и geo — в Git.
Читать карточку только затронутого владельца. Источник карты — Package.swift; живые пути — `./dev map <Владелец>`.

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
