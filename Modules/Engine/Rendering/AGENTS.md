# Rendering

Metal-показ, upload/replace/retire и ресурсы шейдеров. Получает готовую геометрию, не читает Minecraft и не меняет документ.
Preview/Apply и ожидание установки мешей не переключают сохранённый свет чанка на Editor; пересчётом после Save распоряжается Minecraft ([0404](../../../docs/decisions/0404-saved-light-and-complete-move-preview.md)).

Исходники — [Modules/Engine/Rendering/Sources](Sources).
Подготовка для Editing возвращает PreparedPreview/PreparedIsolation без Metal-значений. Буферы остаются у renderer; записи с истёкшими слабыми ссылками удаляются при подготовке, разрешении кадра и finish.
EditorSceneResources сохраняет только последнее размещение каждого живого Preview по origin, size и remeshColumns; неподвижный кадр переиспользует колонки/границы без нового обхода объёма. Запись не удерживает Resource.
Доступ package, зависимости заданы в Package.swift; внешний вход только Launcher.
Ресурсы читаются из Bundle.module своего target; hosted-тесты используют bundle владельца.
Изоляция показывает только подготовленную геометрию: пока её нет, исходный меш мира не используется как обрезанный заменитель.
RenderMaterialStore держит слабые ссылки на неизменяемые текстуры/модели по identity библиотеки и устройству; изменяемые буферы кадра и анимации остаются у renderer.
Модель готовится через prepareModel и передаётся явно в drawModel; renderer не хранит текущую модель или её ревизию. Тесты используют тот же путь.
До установки мешей нужной ревизии принятые копии сохраняют ограниченный набор границ; новые команды не накапливают прежние GPU-тела. Принятое тело ждёт также первый меш видимой колонки из affected/remeshColumns; наличие прежней geometry не определяет зависимости. History скрывает текущие отметки.
GeometryPass и BlendSource именуют проходы и источники прозрачности внутри renderer. При равной глубине/адресе сохраняется прежний ранг rawValue; reuse сортировки разрешён только terrain.
cameraFrame получает готовый DrawableFrame по borrowing и возвращает uniform-значение; проекция, Clip/Isolate и volume section не меняют Metal-состояние.
sceneCamera/prepareSceneGeometry готовят камеру, видимость и позы; scenePass/bindSceneEncoder сохраняют общий pass и viewport до и после объёмов. Маска сущностей применяется до чтения geometry.
drawWeather кодирует погоду, drawVolumeOverlay возвращает продолжение encoder, encodeCapture добавляет blit. draw резервирует слот и вызывает encoded; submitFrame связывает present/completion, completed возвращает слот после GPU.
Контракты — [архитектура](../../../docs/architecture.md), проверки — [разработка](../../../docs/dev.md).

Принятые удаления сохраняют красный контур до установки нужной ревизии; объединённые разные типы правок имеют нейтральный контур. Тип захватывается с операцией, не берётся из текущего инструмента.
Контур намерения strokeOutline получает готовые рёбра и захваченный erase; Paint/Erase показываются объёмом, Terrain поверхностью. Renderer не восстанавливает тип мазка по текущему инструменту.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Rendering`; тесты — `./dev test LightingRegressionTests`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
