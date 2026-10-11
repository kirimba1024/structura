# Карта Structura

| Каталог исходников | Владеет | Не делает |
|---|---|---|
| Modules/Engine/Minecraft/Sources | Версия, идентификаторы, границы и vanilla-контейнеры | Не зависит от модели, I/O, UI. |
| Modules/Engine/FileIO/Sources | Ограниченное чтение, надёжная запись, lifetime SQLite statement | Не владеет соединениями, транзакциями документа и отменой операций. |
| Modules/Engine/WorldModel/Sources | Общие значения: координаты, состояния блоков и воздух, компактные immutable-страницы 16³ и колонки, NBT/Codable и пути, биомы, сущности/UUID, профили игроков, clipboard, версии колонок, оси, высота и рамка выделения | Не зависит от других владельцев, не читает файлы и не планирует работу. |
| Modules/Engine/Document/Sources | Ревизии и наложение точных правок, накопленные изменения страниц и NBT, selection, атомарные команды; порты DocumentBacking и PreparedDocumentSave; история только в памяти | Не читает файлы, не зависит от WorldIO/Streaming, не вычисляет клетки Fill, не знает GPU residency, камеры и виджетов. |
| Modules/Engine/Formats/Sources | NBT/SNBT, ZIP/LZ4, форматы самостоятельных файлов, версии Java/Bedrock, поставляемые схемы block data и typed-NBT преобразования | Не читает мир, не ведёт Save-транзакции, не зависит от Document/Resources/GUI; блокирующее исполнение задаёт вызывающий владелец. |
| Modules/Engine/WorldFiles/Sources | Anvil и файловые источники, реализации портов Document, история, транзакционная запись и профили игроков | Не определяет LOD и порядок показа; байтовые кодеки и схемы — в Formats. |
| Modules/Engine/Assets/Sources | Загрузка ресурсов, неизменяемые модели/квады, текстуры, материалы и их версия | Не хранит копию атласа у каждого меша. |
| Modules/Engine/Voxel/Sources | Чистые операции над клетками, выделениями, NBT и пространственный анализ | Не зависит от Document/GUI, не планирует работу. |
| Modules/Engine/Meshing/Sources | Геометрия блоков/сущностей, растрирование и построение мешей | Не меняет документ и не загружает мир. |
| Modules/Engine/MapsCore/Sources | Колонки, проекции, сетки и кэш тайлов карты | Не знает окно и состояние редактирования. |
| Modules/Engine/Streaming/Sources | Store, Products и Coordinator: спрос, reuse, задания, receipts, квоты | Не владеет точными правками и GPU-показом. |
| Modules/Engine/Streaming/Sources/Cache | Ограниченные RAM/SQLite, сериализация готовых packets, проверка целостности | Не определяет спрос, не читает мир и не строит меши. |
| Modules/Engine/Concurrency/Sources | Ограниченные CPU/I/O-исполнители, отмена, владение последним запросом, общий прогресс и оценка оставшейся работы | Не знает данные документа, продукты, GPU и UI. |
| Modules/Engine/Diagnostics/Sources | Ограниченные измерения кадра, снимки и кодирование отчётов | Не меняет документ, спрос и сцену; файловая запись остаётся в WorldIO. |
| Modules/Engine/Rendering/Sources | Metal-ресурсы, покрытие сцены, кадр, upload/replace/retire | Не читает Minecraft и не вычисляет изменение документа. |
| Modules/UI/PixelUI/Sources | Общие контролы, палитра, шрифт и пиксельный текст | Не знает документ и возможности. |
| Modules/UI/DataUI/Sources | Формы инвентаря, NBT, координат и выбора ресурсов | Получает данные/действия явно; не знает EditorSession. |
| Tools | Намерение инструмента, preview, запрос карты/среза, планы команд | Не создаёт второй мир и не пишет region-файлы. |
| App | Композиция владельцев, окно, ввод, SwiftUI/AppKit, доставка событий | Не содержит decoder/mesher и циклы по блокам. |

Направление зависимостей: App связывает части; Tools использует Document/запросы;
WorldIO реализует порты Document и использует Formats; Resources использует схемы Formats.

Направление: общие значения → форматы/ресурсы → вычисления → документ/файлы →
доставка → рендер/оболочка. WorldIO реализует порты Document; Document не знает
WorldIO и GPU. Voxel/Meshing/MapsCore не зависят от Document. WorldModel зависит только от Minecraft; Concurrency независим.
App собирает приложение; GUI и batch используют готовые операции.

Карточки по задачам — [Minecraft](modules/Minecraft.md), [FileIO](modules/FileIO.md), [WorldModel](modules/WorldModel.md), [Concurrency](modules/Concurrency.md),
[Diagnostics](modules/Diagnostics.md), [Formats](modules/Formats.md), [Assets](modules/Assets.md),
[Voxel](modules/Voxel.md), [Meshing](modules/Meshing.md), [MapsCore](modules/MapsCore.md), [Document](modules/Document.md), [WorldFiles](modules/WorldFiles.md),
[Streaming](modules/Streaming.md), [Rendering](modules/Rendering.md).

Это текущие владельцы. Фактические пути обновляются при переносе, граф — `./dev map`.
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
