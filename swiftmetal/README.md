# Structura · Swift + Metal

M0: нативный просмотрщик Java-мира. Один Xcode app target, без Python и сторонних
Swift packages. Swift 6, macOS 15+, Apple Silicon. Состояние этапов — [PLAN](PLAN.md).

```sh
./swiftmetal/run.sh --world "$HOME/Library/Application Support/minecraft/saves/A"
```

Первая команда собирает Release, затем запускает `.app`. Если Xcode сообщает об
отсутствующем компиляторе Metal: `xcodebuild -downloadComponent MetalToolchain`. В Xcode открыть
`Structura.xcodeproj`, схема `Structura`. Готовое приложение:
`swiftmetal/build/Build/Products/Release/Structura.app`. Конечному пользователю Xcode
не потребуется; распространение подписанной сборки относится к M5.

WASD/стрелки — полёт; E/Space/Q — вверх/вниз; Shift — быстрее; +/− — скорость;
Tab или удержание правой кнопки — поворот. Escape возвращает курсор. Уход фокуса
снимает нажатые клавиши. Open world выбирает каталог с `level.dat` и `region/`.
`--radius 256` — точный радиус в блоках; `--assets PATH.jar` — свой Minecraft client.
По умолчанию текстуры берутся из установленной 1.21.1, соответствующей миру A.

## Границы M0

Мир только читается. Есть точные состояния блоков/секции, числовой mesher с halo,
текстуры, свободная камера, загрузка от ближнего к дальнему и Metal display link.
Геометрия сложных блоков пока заменяется кубами/простыми растениями, жидкости имеют
упрощённую форму, анимации/биомные tint/AO/mips ещё не перенесены. HUD показывает
число известных упрощений. Нет LOD, инструментов правки, карты или долговечного
производного кэша; это следующие этапы, не завершённый перенос редактора.
Источники считаются снимком до повторного открытия. Внешние правки автоматически
не подхватываются; полный контракт инвалидации — M1/M4.

Локальные region-файлы читаются по нужным адресам; полного обхода каталога мира нет.
Store объединяет одинаковые reads; I/O и CPU имеют отдельные ограниченные очереди.
Новый мир создаёт новые владельцы; поздний ответ предыдущего не попадает в его сцену.
Запоздалая квитанция смены области не стирает уже принятую установку меша.
Соседи участвуют в meshing до публикации: общая водяная/непрозрачная граница не
генерирует внутренние грани. Отсутствующая колонка — отдельный результат, не редактируемый воздух.
Некорректные типы sections/palette/Properties/data и повторные секции отклоняются;
ошибка формата не превращается в пустую колонку.
Renderer принимает целые packets, единолично держит Metal buffers; completion
освобождает frame slot, CPU не перезаписывает используемую GPU память. Frustum culling
сокращает только draw: поворот не меняет спрос, порядок загрузки или готовую сцену.
Две узкие границы `@unchecked Sendable` нужны для неаннотированных Metal handles:
DrawableFrame передаёт drawable одному renderer; FrameCapture передаёт отдельный
readback buffer writer только после GPU completion. Их поля неизменяемы; до completion
CPU не читает readback, после передачи GPU больше его не пишет. Нет общего разрешения
на пересылку произвольных изменяемых Metal buffers.

## Проверки

```sh
xcodebuild -destination "platform=macOS,arch=arm64" -project swiftmetal/Structura.xcodeproj -scheme Structura -configuration Debug -derivedDataPath swiftmetal/build CODE_SIGNING_ALLOWED=NO test
swiftmetal/build/Build/Products/Release/Structura.app/Contents/MacOS/Structura --benchmark --world COPY_OF_WORLD --columns 32 --output /tmp/native-cpu.json
caffeinate -d -i -u swiftmetal/build/Build/Products/Release/Structura.app/Contents/MacOS/Structura --world COPY_OF_WORLD --smoke --duration 20 --output /tmp/native-frame.json --screenshot /tmp/native-frame.png
```

Benchmark использует те же reader/store/mesher, но не включает GPU. Smoke открывает
настоящее окно, поднимает камеру на 48 блоков от Player.Pos (иначе Spawn), летит вправо и поворачивается; сохраняет
показанные timestamps, CPU/GPU/input интервалы, память и снимок Metal. Это воспроизводимый
маршрут, не полная приёмка ручного ввода и не сравнение с Minecraft. GPU validation
запускать отдельным проходом (`MTL_DEBUG_LAYER=1`); финальные скорости — Release без
диагностики. Окно должно быть видимым, дисплей активным. Срок smoke независим от
display link. Ошибки открытия, подгрузки, GPU/снимка, отсутствие показанных кадров
дают `fatal_error` в JSON и exit 1; ошибка записи самого отчёта — stderr и exit 1.

## Проверенный результат M0 · 27.09.2026

Apple M4 Pro, 24 GiB RAM, macOS 26.6.2; viewport 2400×1370, точный круг R256,
полная высота колонок. Копия A, клиент 1.21.1. Новый процесс, производного кэша нет;
системный файловый кэш не очищался. [Полный набор чисел](measurements/m0-baseline.json).

| Измерено | Результат |
|---|---|
| CPU: чтение + mesh первых 128 колонок, включая загрузку ресурсов | 0,517 с |
| Mesh одной колонки, p50 / p95 | 2,27 / 2,69 мс |
| Первый показанный кадр с terrain от команды Open | 151 мс |
| В конце 20-секундного полёта | 877 / 877 запрошенных колонок; 978 с запасом |
| Интервал показанных кадров p99 / CPU encode p95 / GPU p95 | 16,67 / 0,36 / 14,91 мс |
| Синтетический ввод → показ p95 / пиковый RSS процесса | 49,92 мс / 549 MiB |

При первичной приёмке прошли 11 XCTest и отдельный Metal API Validation. SHA-256 палитр и массивов индексов
3072 секций (12 582 912 блоков) совпал с Python reader на тех же 128 колонках.
Исходный A не записывался; размеры и mtime всех 683 файлов сохранились.
Снимок построенного ландшафта просмотрен. Счётчик первого кадра означает present
с отправленной в видимую область геометрией; это не время готовности всего радиуса.
Сроки 90/99% и R1024 ещё не измерены. Цель GPU ≤8,3 мс не достигнута; превосходство
над Minecraft не проверено. Упрощения материалов и отсутствующие модели видны в кадре;
этот результат не закрывает M1/M2. Ручной полный маршрут UI также ещё не принят.

После исправлений M0: 15 XCTest, включая управляемую задержку квитанции смены
области, повреждённые поля чанка и потерю фокуса. Release и 12-секундный полёт по
копии A с Metal Validation прошли: 877/877 колонок, без ошибок. Ошибки открытия,
записи отчёта и снимка отдельно проверены по exit 1. Это проверка корректности;
таблица скорости выше сохраняет исходный замер без validation.

## Форматы и зависимости

| Область | M0 | Оставшееся обязательство |
|---|---|---|
| Anvil Java с палитрами | На A 1.21.1 проверен zlib; raw проверен fixture, gzip — level.dat. Реализованы gzip/zlib/raw через системный zlib, внешние `.mcc`, оба варианта bit packing | Fixtures gzip-чанков/`.mcc`, LZ4Block stream, матрица версий/измерений, conflict-safe Save. |
| NBT | Все 12 типов, endian/bounds/depth guards, modified UTF-8, неизвестные поля | Typed writer, SNBT и полная матрица round-trip. |
| Minecraft jar | ZIP store/deflate + CRC; PNG через ImageIO/CoreGraphics | ZIP64/прочие ресурсы явно отклоняются; packs/models/animation в M1/M4. |
| Структуры/Bedrock | Ещё не перенесены | Все поддержанные маршруты core по PLAN; без скрытого Python runtime. |
| Экспорт/geo/редактирование | Ещё не перенесены | M3/M4, включая strict-loss и восстановление. |
| GPU | Metal/QuartzCore, MSL, системные frameworks | M1/M2: полные материалы, LOD/стыки, mips и общий performance gate. |

Monocraft поставляется с исходной OFL в `Sources/Resources/OFL.txt`.
Minecraft-текстуры не включаются в репозиторий и читаются из локального client jar.
