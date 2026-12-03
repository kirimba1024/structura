# Streaming

Спрос, доставка, reuse, receipts и ограниченные производные кэши. Sources/Delivery содержит доставку, Sources/Cache — хранение результатов. Не владеет точными правками и GPU.
MapRasterCache и MapHistoryCache хранят и инвалидируют тайлы; сборкой MapRasterProduct владеет MapsCore.MapRasterAssembly. MapRasterCache и MapSurfaceCache берут секции версий из MapGeometry.rasterDependencies, как ключ кадра; верхний сосед жидкости — одна клетка, гранулярность версий секционная.
Предыдущая сборка учитывается в прежнем бюджете своего кэша и уступает место тайлам; отдельного бюджета удержания нет.
Отказ подготовки Surface, включая колонку без Anvil-источника, идёт в MapIssue с проверкой поколения конфигурации/ревизии. История и callback отказа сохраняют владельца при A→B→A; отказ не записывает готовый тайл.
Отказ чтения не означает отсутствие колонки. NBT/распаковка удаляет receipt совпавшего digest ([0654](../../../docs/decisions/0654-retry-malformed-chunk-reads.md)); notGenerated и отмена отдельны.
Surface ждёт смены terrain/entities; отказ каталога сохраняет bytes ([0655](../../../docs/decisions/0655-recover-surface-after-malformed-input.md)).
Отмена каталога передаётся в файловый обход через runCancellable; поколения защищают публикацию.

Исходники — [Modules/Engine/Streaming/Sources](Sources).
Доступ package, зависимости заданы в Package.swift; внешний вход только Launcher.
Контракты — [архитектура](../../../docs/architecture.md), проверки — [разработка](../../../docs/dev.md).

Бюджеты владельцев (MiB): WorldStore 256, MapSurfaceRetention 256,
WorldCartographySources и поверхностные источники по 64, MapRasterCache 48/8192
записи, MapHistoryCache 16, MapSurfaceCache 8/2048 записи, MapProjectionCache 96/12
записей, TerrainCache RAM 128. MapVolumeCache в MapsCore — 128. Terrain writer
ограничен 8 заданиями/16 MiB; disk cache — 2 GiB, учитывает payload и SQLite pages.
Это отдельные пределы, не доказательство общего потолка RSS приложения.
Индекс fingerprint локальной карты ограничен 4761 адресом текущей окрестности;
вытеснённые источники читаются повторно только для ранее известных колонок.

RecencyOrder общий; политика active/inactive и pin остаётся у владельца.
Универсальные BoundedCache/MemoryBudget пока не вводятся: единого контракта нет.
Изменение бюджетов, clear-all в Materials и суммарная память требуют замера
из очереди PERFORMANCE; перенос каталогов сам по себе их не оптимизирует.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
WorldStore держит маркеры центра и соседей через чтение, кэш и подготовку terrain. TerrainCoordinator переносит порядок запроса при смене центра, а при пересечении с новой правкой отменяет прежнюю перестройку. Замены и удаления одной ревизии атомарны. При отказе чтения сохраняется прежний набор. TerrainProducts переиспользует секции из совместимого пакета в TerrainCache ([0850](../../../docs/decisions/0850-exact-preview-light-and-local-remeshing.md)).
EntityColumnIndex хранит границы подготовленных сущностей только для retained-колонок; выбор не зависит от GPU residency, invalidate/retire удаляют старые границы.
Terrain recipe 37 обновляет производные пакеты объектов и их диагностику. Пакет хранит геометрию сохранённой позы и параметры поворота display к камере. Packet допускает flow-флаг только на верхней грани жидкости, сохраняя угол и высоты.
DocumentContent собирает документ и общий store без показа; open читает метаданные через ограниченный pool.
Из корня: `./dev map Streaming`; локальный Save и late results —
`./dev test Streaming StreamingTests SaveResponsivenessTests MapCartographyTests MapReuseTests SaveTests SaveRetryTests`.
Streaming запускает локальный пакет: инвалидизация и reuse.
StreamingTests — отдельный Xcode-класс сцен.
MapNoticeTests: готовый Surface проецируется до уведомления; 200 ms объединяют
поступление данных, stop отменяет публикацию. Новые/неизвестные данные не объявлять готовыми.
Подробности и открытые находки: [долг](../../../docs/debt.md).
