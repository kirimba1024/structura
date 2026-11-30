# Карта Structura

| Каталог исходников | Владеет | Не делает |
|---|---|---|
| Modules/Engine/Minecraft/Sources | Версия, идентификаторы, границы и vanilla-контейнеры | Не зависит от модели, I/O, UI. |
| Modules/Engine/FileIO/Sources | Ограниченное чтение, надёжная запись, lifetime SQLite statement | Не владеет соединениями, транзакциями документа и отменой операций. |
| Modules/Engine/WorldModel/Sources | Общие значения: координаты, состояния блоков и воздух, компактные immutable-страницы 16³ и колонки, NBT/Codable и пути, биомы, сущности/UUID, профили игроков, clipboard, версии колонок, оси, высота и рамка выделения | Зависит только от Minecraft, не читает файлы и не планирует работу. |
| Modules/Engine/Document/Sources | Ревизии и наложение точных правок, накопленные изменения страниц и NBT, selection, атомарные команды; контекст DocumentContext отдельно от портов DocumentBacking и PreparedDocumentSave; история только в памяти | Не читает файлы, не зависит от WorldFiles/Streaming, не вычисляет клетки Fill, не знает GPU residency, камеры и виджетов. |
| Modules/Engine/Formats/Sources | NBT/SNBT, ZIP/LZ4, форматы самостоятельных файлов, версии Java/Bedrock, поставляемые схемы block data и typed-NBT преобразования | Не читает мир, не ведёт Save-транзакции, не зависит от Document/Resources/GUI; блокирующее исполнение задаёт вызывающий владелец. |
| Modules/Engine/WorldFiles/Sources | Anvil и файловые источники, реализации портов Document, история, транзакционная запись и профили игроков | Не определяет LOD и порядок показа; байтовые кодеки и схемы — в Formats. |
| Modules/Engine/JigsawCore/Sources | Профиль Java jigsaw, неизменяемые шаблоны, соединители, ссылки, импорт и экспорт пака | Не зависит от GUI, Metal и состояния документа. |
| Modules/Features/Jigsaw/Sources | Неизменный входной пак, текущая сборка, выбор и один отменяемый запрос генерации | Без редакторских полей, истории и Save; Composition показывает результат через общий renderer. |
| Modules/Engine/Assets/Sources | Загрузка ресурсов, неизменяемые модели/квады, текстуры, материалы и их версия | Не хранит копию атласа у каждого меша. |
| Modules/Engine/Voxel/Sources | Чистые операции над клетками, выделениями, NBT, Terrain и переносом его объектов; пространственный и структурный анализ с общей подготовкой сетки | Не зависит от Document/GUI, не планирует работу. |
| Modules/Engine/Meshing/Sources | Геометрия блоков/сущностей, OrthographicProjection, камера, растрирование и построение мешей; ссылки на подготовленный показ без GPU-данных | Не меняет документ, не загружает мир и не зависит от MapsCore. |
| Modules/Engine/MapsCore/Sources | MapFrame, область и режимы карты, колонки, проекции, сетки и кэш тайлов | Не знает окно и состояние редактирования; использует общий растеризатор Meshing. |
| Modules/Engine/AtlasCore/Sources | Read-only каталог, поверхность и собственная пирамида мирового атласа | Чистая подготовка для Atlas worker и headless-прототипа; не зависит от Maps/MapsCore/Streaming/Rendering/Shell. |
| Modules/Features/Atlas/Sources | Клиент и worker полного атласа, проверка источника, протокол, квота и ограниченные изображения | Нет GUI/Metal и WorldStore; тяжёлая подготовка в отдельном процессе, поколения закрывают поздние ответы. |
| Modules/Tools/AtlasPrototype/Sources | Headless CLI атласа, PNG, эталон качества и метрики | Не запускает окно, не пишет исходный мир, не подключает атлас к приложению. |
| Modules/Engine/Streaming/Sources | Store, Products и Coordinator: спрос, reuse, задания, receipts, квоты | Не владеет точными правками и GPU-показом. |
| Modules/Engine/Streaming/Sources/Cache | Ограниченные RAM/SQLite, сериализация готовых packets, проверка целостности | Не определяет спрос, не читает мир и не строит меши. |
| Modules/Engine/Concurrency/Sources | Ограниченные CPU/I/O-исполнители, отмена, владение последним запросом, общий прогресс и оценка оставшейся работы | Не знает данные документа, продукты, GPU и UI. |
| Modules/Engine/Diagnostics/Sources | Ограниченные измерения кадра, снимки и кодирование отчётов | Не меняет документ, спрос и сцену; файловая запись остаётся в WorldFiles. |
| Modules/Engine/Rendering/Sources | Metal-ресурсы, покрытие сцены, кадр, upload/replace/retire | Не читает Minecraft и не вычисляет изменение документа. |
| Modules/UI/PixelUI/Sources | Общие контролы, палитра, шрифт и пиксельный текст | Не знает документ и возможности. |
| Modules/UI/DataUI/Sources | Формы инвентаря, NBT, координат и выбора ресурсов | Получает данные/действия явно; не знает DocumentSession. |
| Modules/Features/*/Sources | Модели Maps, Inspection, Analysis, Editing, DataEditing, Batch; Analysis готовит ресурсные превью и состояние модели, DataEditing — ввод отдельного шаблона | Не зависят от Shell и DocumentSession. |
| Modules/Features/*/Composition | Формы и координация возможности; собираются Shell | Не создают собственные копии моделей/форматов. |
| Modules/Shell/Sources/App | AppSession, DocumentSession, окно, ввод, меню и связывание | Не содержит decoder/mesher и циклы по блокам. |

Направление: общие значения → форматы/ресурсы → вычисления → документ/файлы →
доставка → рендер/оболочка. WorldFiles реализует порты Document; Document не знает
WorldFiles и GPU. Voxel/Meshing/MapsCore не зависят от Document. WorldModel зависит только от Minecraft; Concurrency независим.
App собирает приложение; GUI и batch используют готовые операции.

Карточки по задачам — [Minecraft](../Modules/Engine/Minecraft/AGENTS.md), [FileIO](../Modules/Engine/FileIO/AGENTS.md), [WorldModel](../Modules/Engine/WorldModel/AGENTS.md), [Concurrency](../Modules/Engine/Concurrency/AGENTS.md),
[Diagnostics](../Modules/Engine/Diagnostics/AGENTS.md), [Formats](../Modules/Engine/Formats/AGENTS.md), [Assets](../Modules/Engine/Assets/AGENTS.md),
[Voxel](../Modules/Engine/Voxel/AGENTS.md), [Meshing](../Modules/Engine/Meshing/AGENTS.md), [MapsCore](../Modules/Engine/MapsCore/AGENTS.md), [Document](../Modules/Engine/Document/AGENTS.md), [WorldFiles](../Modules/Engine/WorldFiles/AGENTS.md),
[Streaming](../Modules/Engine/Streaming/AGENTS.md), [Rendering](../Modules/Engine/Rendering/AGENTS.md).

Мировой атлас — [Atlas](../Modules/Features/Atlas/AGENTS.md), [AtlasCore](../Modules/Engine/AtlasCore/AGENTS.md)
и независимый [AtlasPrototype](../Modules/Tools/AtlasPrototype/AGENTS.md). Первый этап —
[0248](decisions/0248-headless-world-atlas.md), подключение приложения — [0320](decisions/0320-world-atlas-workspace.md).

Это текущие владельцы. Фактические пути соответствуют коду, граф — `./dev map`.
Один локальный пакет и минимальный внешний вход — [решение 0001](decisions/0001-local-swift-package.md).

Инварианты: неизвестное не равно пустому; ошибки сохраняют исправные данные;
поздний ответ не меняет другой документ; принятый Save завершается для исходного
документа и не помечает более новый ввод сохранённым. Ресурс загружается из bundle
своего владельца. Производные кэши ограничены и не заменяют исходные данные.

Контракты читаются по задаче:

- [Значения, вычисления и NBT](architecture/values.md).
- [Хранение и запись](architecture/storage.md), с приоритетом решения 0002.
- [Исполнение и доставка](architecture/execution.md).
- [Интерфейс и владельцы сеансов](architecture/interface.md).

После структурного переноса оптимизируется один измеренный сценарий за блок.
Новый модуль, протокол, универсальный кэш или исполнитель требует реальной общей
обязанности. Свойства и названия типов не создают её сами по себе.
По [канону смысловых границ](product/core.md#смысловые-границы-и-минимализм)
владелец собирает совместно меняющееся знание; зависимости передают необходимые
входы и результаты. Общая реализация не объединяет самостоятельные задачи продукта;
краткий локальный повтор может быть дешевле связующего универсального слоя.

Критерии долговечности при следующем изменении — [ядро продукта](product/core.md).
Конкретные места для укрепления и границы выводов — [разбор 06.11](proposals/2026-11-06-core-strengthening.md).
