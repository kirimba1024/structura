# Streaming

Спрос, доставка, reuse, receipts и ограниченные производные кэши. Sources/Delivery содержит доставку, Sources/Cache — хранение результатов. Не владеет точными правками и GPU.

Исходники — [Modules/Engine/Streaming/Sources](Sources).
Доступ package, зависимости заданы в Package.swift; внешний вход только Launcher.
Контракты — [архитектура](../../../docs/architecture.md), проверки — [разработка](../../../docs/dev.md).

Бюджеты владельцев (MiB): WorldStore 256, MapSurfaceRetention 256,
WorldCartographySources и поверхностные источники по 64, MapRasterCache 48/8192
записи, MapHistoryCache 16, MapSurfaceCache 8/2048 записи, MapProjectionCache 96/12
записей, TerrainCache RAM 128. MapVolumeCache в MapsCore — 128. Terrain writer
ограничен 8 заданиями/16 MiB; disk cache — 2 GiB, учитывает payload и SQLite pages.
Это отдельные пределы, не доказательство общего потолка RSS приложения.

RecencyOrder общий; политика active/inactive и pin остаётся у владельца.
Универсальные BoundedCache/MemoryBudget пока не вводятся: единого контракта нет.
Изменение бюджетов, clear-all в Materials и суммарная память требуют замера
из очереди PERFORMANCE; перенос каталогов сам по себе их не оптимизирует.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Вход: WorldStore доставляет колонки; TerrainCoordinator принимает спрос и правки.
Из корня: `./dev map Streaming`; локальный Save и late results —
`./dev test Streaming StreamingTests SaveResponsivenessTests MapCartographyTests MapReuseTests SaveTests SaveRetryTests`.
Streaming запускает локальный пакет: инвалидизация, reuse и независимая доставка
3D/карт в MapDeliveryTests. StreamingTests — отдельный Xcode-класс сцен.
Подробности и открытые находки: [долг](../../../docs/debt.md).
