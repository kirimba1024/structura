# Streaming

Спрос, доставка, reuse, receipts и ограниченные производные кэши. Sources/Delivery содержит доставку, Sources/Cache — хранение результатов. Не владеет точными правками и GPU.

Исходники — [Modules/Engine/Streaming/Sources](../../Modules/Engine/Streaming/Sources).
Доступ package, зависимости заданы в Package.swift; внешний вход только Launcher.
Контракты — [архитектура](../architecture.md), проверки — [разработка](../dev.md).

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
