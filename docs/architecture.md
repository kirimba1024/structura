# Карта модулей Structura

Рассмотрим замену блоков. **Editing** получает выделение и выбранный материал. **Voxel** вычисляет, какие клетки изменятся. **Document** принимает правку и хранит данные для отмены. Когда пользователь нажимает **Save world**, **WorldFiles** проверяет исходные файлы и записывает изменения. За показ тех же блоков на экране отвечают **Meshing** и **Rendering**.

Ссылки ниже ведут к описаниям модулей и их тестам. Исходники и зависимости можно найти командой `./dev map <модуль>`. Граф строится по [Modules/Package.swift](../Modules/Package.swift).

## Данные и файлы

| Модуль | Ответственность |
|---|---|
| [Minecraft](../Modules/Engine/Minecraft/AGENTS.md) | Версии игры, идентификаторы, ограничения и стандартные контейнеры |
| [WorldModel](../Modules/Engine/WorldModel/AGENTS.md) | Координаты, блоки, страницы 16³, колонки, биомы, сущности, NBT и буфер обмена |
| [Document](../Modules/Engine/Document/AGENTS.md) | Выделение, ревизии, применение и отмена команд, подготовка сохранения |
| [Voxel](../Modules/Engine/Voxel/AGENTS.md) | Операции над клетками и объектами, рельеф, геометрический анализ |
| [Formats](../Modules/Engine/Formats/AGENTS.md) | Чтение и кодирование NBT, SNBT, ZIP, LZ4 и форматов построек, преобразование версий |
| [FileIO](../Modules/Engine/FileIO/AGENTS.md) | Ограничения на чтение, запись файлов и работа с запросами SQLite |
| [WorldFiles](../Modules/Engine/WorldFiles/AGENTS.md) | Файлы регионов Anvil, источники документов, профили игроков, проверка и запись изменений |

WorldModel зависит только от Minecraft. Document определяет интерфейсы `DocumentBacking` и `PreparedDocumentSave`. WorldFiles реализует их. При сохранении записывается принятая ревизия исходного документа. Более поздние правки остаются несохранёнными.

[Представление данных и NBT](architecture/values.md) · [Чтение и запись](architecture/storage.md) · [История в памяти](decisions/0002-session-storage.md)

## От чтения чанка до кадра

| Модуль | Ответственность |
|---|---|
| [Concurrency](../Modules/Engine/Concurrency/AGENTS.md) | Очереди вычислений и ввода-вывода, отмена, прогресс |
| [Streaming](../Modules/Engine/Streaming/AGENTS.md) | Выбор нужных данных, порядок загрузки и повторное использование результатов в пределах квот памяти и SQLite |
| [Assets](../Modules/Engine/Assets/AGENTS.md) | Модели, материалы и текстуры из локального клиента и ресурс-паков |
| [Meshing](../Modules/Engine/Meshing/AGENTS.md) | Геометрия блоков и существ, камера, ортографическая проекция и растеризация |
| [RenderStyle](../Modules/Engine/RenderStyle/AGENTS.md) | Формат данных, общий для кода на CPU и шейдеров Metal |
| [Rendering](../Modules/Engine/Rendering/AGENTS.md) | Ресурсы Metal, загрузка и замена геометрии, отрисовка кадра |
| [Diagnostics](../Modules/Engine/Diagnostics/AGENTS.md) | Измерения по кадрам и подготовка отчётов |

Отсутствие данных о чанке отличается от известного пустого чанка. При ошибке чтения исправные данные сохраняются. После смены документа запоздавший результат относится к старому документу. [Исполнение и доставка результатов](architecture/execution.md).

## Карты, мастерская и редактор

| Модули | Что в них искать |
|---|---|
| [MapsCore](../Modules/Engine/MapsCore/AGENTS.md) и [Maps](../Modules/Features/Maps/AGENTS.md) | Координаты, проекции, кэш фрагментов карты и навигация |
| [AtlasCore](../Modules/Engine/AtlasCore/AGENTS.md) и [Atlas](../Modules/Features/Atlas/AGENTS.md) | Индекс регионов и уровни масштаба карты всего мира. Подготовка идёт в отдельном процессе. |
| [Inspection](../Modules/Features/Inspection/AGENTS.md) и [Analysis](../Modules/Features/Analysis/AGENTS.md) | Осмотр выбранного объекта, анализ постройки и предварительный просмотр |
| [Editing](../Modules/Features/Editing/AGENTS.md) и [DataEditing](../Modules/Features/DataEditing/AGENTS.md) | Правки в сцене, размещение, формы свойств и шаблоны |
| [Workshop](../Modules/Features/Workshop/AGENTS.md) и [Batch](../Modules/Features/Batch/AGENTS.md) | Работа с постройками и команды без окна |
| [JigsawCore](../Modules/Engine/JigsawCore/AGENTS.md) и [Jigsaw](../Modules/Features/Jigsaw/AGENTS.md) | Шаблоны, соединители, чтение пака и просмотр вариантов сборки |

Вычисления Voxel, Meshing и MapsCore получают данные явно и не зависят от Document. Интерфейс и пакетные команды используют общие операции. Вспомогательные программы для тестов — [AtlasPrototype](../Modules/Tools/AtlasPrototype/AGENTS.md) и [WorldOracle](../Modules/Tools/WorldOracle/AGENTS.md).

## Окно и ввод

[Shell](../Modules/Shell/AGENTS.md) связывает окно, меню и ввод с `AppSession` и `DocumentSession`. В модулях возможностей модели находятся в `Sources`, а код, связывающий их с интерфейсом, — в `Composition`. [PixelUI](../Modules/UI/PixelUI/AGENTS.md) предоставляет общие элементы управления, шрифты и палитру. [DataUI](../Modules/UI/DataUI/AGENTS.md) собирает из них формы NBT, инвентаря и выбора ресурсов.

[Устройство интерфейса](architecture/interface.md) · [Границы модулей](product/core.md#смысловые-границы-и-минимализм) · [Сборка и тесты](README.md)
