# 0769. Явный Terrain и вычисление грунта в Voxel

Статус: принято; BOUND22-02 выполнен.

Terrain был Paint с brushOperation != paint. Выбор требовал флага terrain,
а последнее действие хранилось второй копией в lastTerrainOperation.
PointerTool теперь принадлежит Editing и явно содержит Select/Paint/Erase/Terrain.
Операция Terrain хранится отдельно; Paint не меняет её и не становится Terrain
из-за изменения этого значения. Меню, кнопки, навигация и Isolate выбирают один
enum; повторное определение Terrain и отдельная запись меню удалены.

TerrainBrush, TerrainProfile, TerrainAttachments и TerrainCanopy перенесены
из Meshing в Voxel. TerrainOperation содержит только Raise/Lower/Level/Smooth;
недопустимый paint и его недостижимая ветка исключены. Числовое тело сохранено.
Проверка world effects использует тот же EntityCatalogGroup.isWorldEffect напрямую,
вместо фасада EntityEffect в Meshing. Нового модуля и обратной зависимости нет.
Meshing получает готовый профиль/данные; Edit/Preview/Apply/Undo сохраняют владельцев.

Общая ширина 1…33, Apply mode, отдельные height/amount и материал Paint сохраняются.
Очередь жеста учитывает операцию только для Terrain. Возврат из Select/Paint,
Fly, карты и Wiki сохраняет явный инструмент и выбранную операцию. Луч Terrain
по-прежнему ограничен brushBounds. Числовые TerrainBrushTests принадлежат Voxel.

Проверки охватывают независимость выбора, возврат и Preview, целый перенос
дерева/контейнера/пассажиров, подводный грунт, Undo/Redo/Save, чётный размер
и интерфейс операции. Перенос четырёх файлов отдельно сверен с прежними телами;
только imports, имя enum, недостижимый paint и прямой вызов прежнего классификатора.
64 проверки Debug прошли; под ASan прошли те же 64. Одна ASan-проверка не
дождалась цикла раскладки и прошла отдельным повтором без изменения кода.
Проверен текущий общий checkout; параллельные изменения данных отдельно отмечены.
[Результат и хеши](../../measurements/terrain-tool-ownership-2026-11-27.json).
