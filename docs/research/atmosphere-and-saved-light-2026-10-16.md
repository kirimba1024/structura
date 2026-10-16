# Атмосфера и сохранённый свет — 16.10.2026

Цель: открыть мир и увидеть сохранённую погоду/освещение; одним Weather убрать
всю погоду, не запуская расчёт света и перестройку terrain. Базовая сцена — Java,
R512, 1920×1080, временная копия, отдельно цена GPU, подготовки и удержания данных.
Сравнение с Bedrock Vibrant Visuals не является контрактом Java-редактора.

## Что сверено

- [Java 1.21.6](https://www.minecraft.net/en-us/article/minecraft-java-edition-1-21-6):
  изменения облаков/тумана, cloud_height, разделение атмосферных данных и lightmap.
- [Java 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1):
  новая цветовая формула lightmap, блоковый tint и ambient color, вынесенные файлы
  weather.dat/world_clocks.dat. Это отображение уже готовых уровней, не их распространение.
- [Java 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3)
  и локальные 1.21.8/26.3 JAR: lightmap.fsh, dimension_type, biome и timeline/day,
  SkyRenderer, CloudRenderer, WeatherEffectRenderer, Biome и ClockState.
  Подтверждены клетки облаков 12×4×12, seed звёзд 10842, 1500 кандидатов,
  температура/высота/шум осадков, стандартная gamma 0.5 и block factor 1.4.
- [CloudRenderer API](https://maven.fabricmc.net/docs/yarn-1.21.8+build.1/net/minecraft/client/render/CloudRenderer.html)
  и [WeatherRendering API](https://maven.fabricmc.net/docs/yarn-1.21.8+build.1/net/minecraft/client/render/WeatherRendering.html):
  отдельные ограниченные геометрии, без пересборки мира ради анимации.
- Apple: [persistent objects](https://developer.apple.com/library/archive/documentation/3DDrawing/Conceptual/MTLBestPracticesGuide/PersistentObjects.html),
  [triple buffering](https://developer.apple.com/library/archive/documentation/3DDrawing/Conceptual/MTLBestPracticesGuide/TripleBuffering.html),
  [command buffers](https://developer.apple.com/library/archive/documentation/3DDrawing/Conceptual/MTLBestPracticesGuide/CommandBuffers.html).
  Ресурсы создаются один раз, CPU не ждёт GPU, атмосфера использует существующие attachments.

## Выбранная цена

Не нужны ray marching облаков, volumetric lighting, shadow maps, трассировка
лучей и очередь распространения света. Готовые nibbles усредняются на углах меша;
таблица 16×16 задаёт цвет. Данные погоды/крыши входят в ограниченный terrain packet.
Это добавляет подготовку и память при Open даже до включения света; взамен
галочки и время не вызывают повторный mesh/read. Рост quad 16→20 байт учитывается
существующими бюджетами и версией кэша. CPU подготовки, GPU кадра и RSS нельзя
сводить к одному числу или объявлять ускорением без независимого baseline.

## Приёмка и ограничения

Проверяются старые/новые часы и погода без записи, повреждения света, отрицательные
координаты, границы секций/чанков, инвалидация правкой, greedy merge, дождь под крышей,
день/ночь/Nether/End, мгновенное Off и отсутствие геометрической замены при облаках.
Release-замер чередует 20 готовых пар после четырёх прогревов и сохраняет PNG/JSON.
Это описательный замер данной машины, не обещание FPS на другом мире/устройстве.

[Результат R512](../../measurements/atmosphere-2026-10-16.json), снимок
58359aa6ba22: медиана GPU Editor 6,28 ms, свет/небо 6,31 ms, с облаками 6,52 ms,
гроза 6,71 ms; геометрия 240,33 MiB. Журнал — 20261016T085747.049886Z-3fcd4f,
10 целевых проверок прошли, снимок не менялся. Один процесс, четыре прогрева
и 20 чередующихся раундов на временной копии A.

Отдельная подготовка всего R512: 5,51 s wall, 19,16 s CPU процесса при четырёх
параллельных продуктах, 3346 мешей и 3598 декодирований. После неё RSS — 779,14 MiB,
physical footprint — 690,78 MiB; это весь тестовый процесс с ресурсами и Metal,
не только новая атмосфера. Включены повторная загрузка materials, I/O, mesh и upload;
первое создание renderer/pipelines/textures уже завершено. Дискового terrain cache
нет, page cache ОС не контролировался. Один образец не доказывает ускорение или
регрессию; это не время Open, первого кадра или input-to-present. Цена Save не измерялась.

Финальный снимок 12b19ab04c26: полные Debug/Release, пакетный ASan и независимая
проверка записи прошли (`20261016T090052.847886Z-7c3c91`). Общий ASan приложения
остановлен для выдачи результата; он не считается завершённым.

Остаток: живая сверка с клиентом, все world data pack overrides, плавное
пространственное смешивание биомных visual attributes, transient lightning/End flashes.
Случайные события не выдумываются по одному сохранённому rain/thunder флагу.
