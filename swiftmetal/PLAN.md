# Swift + Metal: план полного переноса

30.09.2026. **Функции прежнего редактора перенесены, включая workbench-мелочи: иконки инструментов, Issues, Blocks/Creatures при вставке, сетку чанков, выбор существ в сцене, иконки мобов на карте, вращающийся 3D-вид выделения и поблочный Reapply. Не перенесена карта всего измерения с уровнями zoom (PARITY «Карты и срезы»). Прежний Python-редактор, geo и конвейер публикации удалены из рабочей папки; core и render остаются библиотеками для сообщества. Открыта приёмка M1–M5: интерактивная, числовая и поставка.** Один Mac-редактор в этом
каталоге: данные, вычисления, графика и инструменты на Swift; GPU-шейдеры на Metal
Shading Language. Python/Qt/VTK/Rust в поставке не будет. Собственных библиотек,
отдельных репозиториев и runtime-мостов тоже. Системные Apple API остаются зависимостями.

Это дополнение к [общему плану](https://github.com/kirimba1024/structura-edit/blob/124e63114c19507b10cce14202c8ddd2af427a71/docs/structura-edit-roadmap.md):
его требования и численные цели сохраняются, очередь исполнения теперь **M0–M5 ниже**.
Прежний выбор Rust/PyO3 и соревнование VTK/wgpu отменены. [F0–F7](../theory/flow-contract.txt)
задают поток данных; здесь — его реализация на Apple. Поведение — [EXPERIENCE](../EXPERIENCE.md).

## [SCOPE] Что именно переносим

Первый выпуск — macOS на Apple Silicon; исходный deployment target macOS 15,
Swift 6 language mode, базовый Metal без обязательных Metal 4-only функций.
M0 собран с deployment target 15; фактический запуск проверен на macOS 26.6.2.
Минимальная macOS 15 отдельно ещё не проверена. На этом Mac проверены Xcode 27.0 (27A266a),
Swift 6.4 и macOS SDK 27.0. Пользователь получает `.app`, компилятор ему не нужен.
iPad/iPhone — дальнейшие продукты: данные и числовые алгоритмы переносимы, но ввод,
файловый доступ и пределы памяти требуют своей приёмки. Мобильный UI сейчас не строим.

Прежний редактор и geo удалены из рабочей папки 30.09 (история — Git и их репозитории
на GitHub); core и render — отдельные Python-библиотеки для сообщества, приложение их
не импортирует, не запускает Python и не получает меши из старого worker. Функции
переносились по контрактам, а не построчно с прежними барьерами.
Мир A не преобразуем в новый формат; эксперименты записи — только на копиях.

| Нынешняя часть | Куда переходят обязанности |
|---|---|
| core | WorldIO + Document: структуры/миры, точные страницы, NBT, версии, безопасная запись. |
| render | Resources + Geometry + Rendering: модели, текстуры, meshing, LOD, кадр и экспорт. |
| edit | App + Tools + Streaming: ввод, инструменты, карта, команды и доставка. |
| geo | Geometry/Tools: связность, комнаты, метрики, морфология и явные операции подготовки. |
| Python API/панель рецептов | Обычные команды и пакетный режим того же executable. Произвольный Python не переносится; универсальный новый язык скриптов не добавляем. |
| Workspace pipeline | Пакетный импорт/экспорт и анализ того же executable; публикация библиотек в папки не переносится (решение 29.09, конвейер удалён 30.09). |

## [OWNERS] Одно приложение, явные обязанности

Один `Structura.xcodeproj`, один app target и тестовые targets. Внутренние каталоги
не отдельные пакеты; собственные framework/SwiftPM-продукты не создаём. SwiftUI —
панели и состояние интерфейса, AppKit — окно/ввод и Metal viewport. Один источник
команд, общие настройки оформления из [UI](../UI.md), английский интерфейс.

| Каталог будущих исходников | Владеет | Не делает |
|---|---|---|
| Document | Точные immutable-страницы 16³, ревизии, selection, команды, history/draft | Не знает GPU residency, камеры и виджетов. |
| WorldIO | Anvil/NBT/структуры, проверка входа, источник и транзакционная запись | Не определяет LOD и порядок показа. |
| Resources | Состояния блоков, модели, текстуры, материалы и их версия | Не хранит копию атласа у каждого меша. |
| Geometry | Чистые числовые decode/reduce/mesh и пространственный анализ | Не меняет документ/сцену, не запускает вложенный пул. |
| Streaming | Store, Products и Coordinator: спрос, reuse, задания, receipts, квоты | Не владеет точными правками и GPU-показом. |
| Cache | Ограниченные RAM/SQLite, сериализация готовых packets, проверка целостности | Не определяет спрос, не читает мир и не строит меши. |
| Rendering | Metal-ресурсы, покрытие сцены, кадр, upload/replace/retire | Не читает Minecraft и не вычисляет изменение документа. |
| Tools | Намерение инструмента, preview, запрос карты/среза, планы команд | Не создаёт второй мир и не пишет region-файлы. |
| App | Композиция владельцев, окно, ввод, SwiftUI/AppKit, доставка событий | Не содержит decoder/mesher и циклы по блокам. |

Направление зависимостей: App связывает части; Tools использует Document/запросы;
Streaming вызывает WorldIO/Geometry и выдаёт готовые продукты; Rendering получает
их через явные значения. Document и числовые алгоритмы не импортируют UI/Metal.
Общие адреса/ключи живут у данных, GPU-layout — у Rendering; нет безразмерного `Common`.
Один target не обеспечивает изоляцию каталогов компилятором: границы проверяем по
зависимостям и контрактам. Не вводим протокол на каждую структуру ради «модульности».

```text
XYZ + профиль / карта / инструмент
        → спрос → совместимое готовое → недостающее → допуск по байтам
Minecraft → локальный read/decode → точные страницы + версии
        → нужные mesh / кубический LOD / map → receipt → RAM-ready
        → согласованный FramePlan → Metal → показ → освобождение после GPU
                                         ↘ необязательная запись производного кэша
команда → точные страницы → durable Apply/Undo → локальная инвалидация → кадр
Save → снимок ревизии → проверка источника → журнал/запись → результат этой ревизии
```

## [EXECUTION] Параллелизм без мешанины владельцев

- MainActor ведёт только интерфейс и ввод. Один actor принимает версии документа;
  один coordinator принимает спрос/результаты. Долгие расчёты и файловые операции
  выполняются вне этих владельцев. После `await` ревизия проверяется заново.
- Один ограниченный `OperationQueue` выполняет синхронные CPU-порции; отдельно
  ограниченные файловое чтение и последовательная запись, чтобы диск не занял все
  CPU-слоты. Это ограничения работ, не обещание фиксированных системных потоков.
  Terrain сейчас использует четыре CPU-слота; сравнение 1/2/4/8 ещё не выполнено.
- Задание получает immutable `Sendable`-входы и возвращает продукт с receipt.
  Не actor/Task на блок или чанк мира, не `await` в каждом вокселе. Незаконченные
  зависимости разрешает coordinator; workers не ждут друг друга, удерживая слот.
- `Task {}` в MainActor не считается выносом CPU. Строгая проверка concurrency
  включена; `@unchecked Sendable` не средство скрыть гонку. Unsafe buffer допустим
  только в малом kernel с проверенными границами и временем жизни владельца.
- Плоские числовые buffers, палитры/constant shortcuts и битовые маски вместо
  объектов/строк на воксель. Array COW не бесплатен: учитывать клонирование,
  удержание больших входов, ARC и освобождение. SIMD/Accelerate — где полезны по профилю.
- Renderer единолично владеет Metal-ресурсами на своём последовательном исполнителе;
  AppKit-изменения viewport остаются на main. Между ними снимок параметров/события,
  а не общий изменяемый граф. Completion GPU возвращает события владельцу.

Swift isolation защищает доступ к состоянию, но не доказывает отсутствие позднего
устаревшего результата или правильность LOD. Это отдельно проверяют версии и F0–F7.
Основание: [Swift concurrency](https://docs.swift.org/swift-book/documentation/the-swift-programming-language/concurrency/).

## [TERRAIN] Быстрое появление и устойчивое покрытие

Сохраняем фиксированные вложенные зоны по XYZ, цилиндр — исходный вариант сравнения;
широкая точная поверхность и доступная пещера внутри подробной зоны. Взгляд/скорость
не меняют очередь и качество. Frustum culling сокращает только draw готовой сцены.
Каждая работа имеет причину: текущий запрос, зависимость, переход, фиксированный
запас либо сохранность правок. Карта, диск и все родители не задерживают первый меш.

Ближнее и дальнее — один владелец покрытия. Точные страницы независимы от мешей;
coarse строится прямо из числовых данных, не из точной геометрии. Чтение общее,
публикация локальная. Unknown не воздух; известная пустота — полноценный результат.
Поверхность приоритетнее доказанно закрытой внутренности; heightmap не доказательство
невидимости пещеры. Нет обязательного Full Build или инвентаризации всего мира до кадра.

Для LOD используем кубическую редукцию и согласованные граничные данные. Разница 2:1
лишь ограничивает варианты стыка. В M1 проверяем грань/ребро/угол, тонкую стену,
склон, воду/стекло/листву, отрицательные координаты и отсутствующего соседа. Владелец
каждой граничной поверхности один; полная топология и материалы определяют стык.
Пока правило не прошло эти случаи, оно кандидат, а не «гарантированный шов».

Старое покрытие в текущем охвате остаётся до готовности согласованной замены на GPU.
Замена в обе стороны включает границу; память старого/нового и scratch резервируется
до допуска. Группа локальна и ограничена, не ждёт всё дерево/кольцо. Новая правка
принимается документом независимо; запоздалый mesh старой ревизии её не возвращает.
Перекрытие воды, skirts и depth bias не служат маскировкой дыр. При нехватке памяти
откладываем новые работы, проверяя возможность завершить хотя бы одну замену.

## [METAL] Что даёт платформе конкретную работу

- Растровый terrain: общие buffers и таблицы материалов, компактные quad records
  для кубов, отдельный числовой формат сложных моделей. Батчи по материалу/странице;
  не объект сцены на грань. Сначала прямые draw; indirect/compute добавлять только
  при измеренном пределе и доступных GPU features. Дублирующий GPU-mesher не строим.
- Один display-driven цикл через `CAMetalDisplayLink`/`CAMetalLayer` в AppKit viewport,
  без второго таймера 16 мс. Частота экрана определяется во время работы. Проверяем
  Retina/resize/смену экрана/сворачивание. SwiftUI не получает состояние на каждый воксель.
- Ограниченный набор переиспользуемых frame buffers, исходно до трёх в полёте;
  не накапливаем кадры ради throughput. MainActor не ждёт GPU/worker/свободный drawable.
  Upload/retire ограничены; память нельзя перезаписать/освободить до completion GPU.
  Общая память Apple Silicon не делает конкурентный доступ автоматически безопасным.
- Opaque и alpha-test рисуются с записью глубины; вода/стекло — отдельные материалы.
  Текстуры общие, mipmaps с сохранением alpha coverage. Прозрачный pass с сортировкой
  проверяем пересекающимися поверхностями; если не проходит — выбираем точный порядок
  или обоснованную OIT-модель на тех же fixtures, без обещания идеальной прозрачности.
- Camera-relative координаты и reversed-Z проверяем на глубине; они не исправляют
  совпавшие поверхности воды. AO/fullbright/оттенение граней, tint биомов и анимация
  жидкостей — явные свойства материала, а не побочный эффект старого VTK.
- Отдельные CPU/GPU времена, фактическая презентация drawable, покрытие/детальность
  по секторам, вход→показ, память и причины ожидания. Dropped/unpresented кадр не
  считается мгновенно показанным. API validation/capture — диагностический прогон;
  итоговый performance — Release без этого вмешательства.

Основание: [Apple: буферы CPU/GPU](https://developer.apple.com/library/archive/documentation/3DDrawing/Conceptual/MTLBestPracticesGuide/TripleBuffering.html),
[Apple: frame pacing](https://github.com/apple/game-porting-toolkit/blob/main/game-porting-skills/skills/presenting-metal-drawables/references/frame-pacing.md),
[время презентации](https://developer.apple.com/documentation/metal/mtldrawable/presentedtime).
Выбор описанной схемы — наше проектное решение, не результат замера Structura.

## [DATA] Кэш, форматы и правки

Store держит точные входы, востребованные производные и ограниченную историю отдельно.
При попадании проверяется receipt, а не загружается весь voxel payload. Ключ включает
адрес/продукт/LOD, версии использованных данных/halo/ресурсов/compiler. Камеры в ключе нет.
Числовую сводку можно получить заодно в пределах recipe; полный комплект всех мешей
и карт после первого касания не обязателен. RAM-ready не ждёт writer; eviction GPU
не удаляет диск. При изменении ресурса/блока инвалидируются реальные зависимости.

Производный кэш — новый namespace SQLite, один writer, ограниченные очереди/байты и
явная версия формата. Старые Python-меши не мигрируем и не объявляем совместимыми.
Draft/Undo — отдельное долговечное хранилище, не удаляемый кэш. Все поколения,
временные файлы, входы workers и GPU одновременно входят в учёт памяти/диска.

| Обязательная совместимость | Проверка при переносе |
|---|---|
| Java world/Anvil | Палитры, высоты/измерения, DataVersion, отрицательные координаты, внутренние/внешние chunks и реальные compression envelopes. Незнакомый формат — явная ошибка. |
| NBT/SNBT и структуры | Типы тегов/массивов, неизвестные поля, entities/block entities, authored air/unknown/structure void, origins; typed round-trip. |
| `.nbt`, `.snbt`, `.schem`, `.litematic`, `.mcstructure`, `.schematic` | Сохраняется [нынешняя матрица](../libs/structura-core/docs/formats.md), с явными ограничениями переводов; legacy writer теперь допускается для проверенных обратимых numeric states без непереводимого NBT. Bedrock/version tables переносятся без Python runtime; не заявлять все версии по нескольким fixtures. |
| Ресурсы Minecraft | JSON blockstates/models, варианты и преобразования, текстуры/анимации, tint/alpha, resource packs, блок-сущности/иконки. Использовать пользовательские assets, учитывать их версии. |
| Save | Snapshot ревизии, конфликт с внешним изменением, временная запись/журнал, восстановление после сбоя; неизвестные теги не теряются. Timestamp не доказательство неизменности. |
| Export/анализ | Mesh/USD/VOX форматы и геометрические операции по [контракту render](../libs/structura-render/docs/formats.md) и [geo](https://github.com/kirimba1024/structura-geo/blob/9271967a41118de213e0e2e95b05525b1748da60/README.md); предупреждения о потерях/strict сохраняются. Экспорт изображений и пакетная публикация не переносятся (решение 29.09). |

Apple Compression не считать универсальным reader gzip/zlib/LZ4/ZIP. В M0 составить
матрицу реальных контейнеров/кодеков/экспорта: системный API либо минимальный встроенный
кодек с проверенными fixtures и лицензией, без Python-зависимостей. Пробел не маскировать
собственным «почти совместимым» decoder. Метаданные не превращать в объекты на каждый блок.
Несколько region-файлов не обновляются одной атомарной заменой: гарантии журнала,
порядка и восстановления переносятся из [world-writing](../libs/structura-core/docs/world-writing.md).

## [STEPS] Единственная очередь M0–M5

M0 закрыт в указанном ниже объёме; M1–M5 открыты. Реализация идёт большими связными
блоками, затем проверка и исправление обнаруженного; тесты не запускаются после каждого редактирования файла.
Каждый этап оставляет запускаемое приложение и проверяемый пользовательский маршрут.

| Этап | Сделать одним блоком | Готовность |
|---|---|---|
| M0. Проект и первый настоящий кадр — проверен | Xcode app, MainActor/input + Metal viewport, локальный Anvil/NBT reader, минимальные страницы/материалы/точный mesh, ограниченный исполнитель и трасса. Матрица функций/кодеков; сохранённый маршрут из общего плана. | Release открывает неизменённую копию A, показывает точные блоки без старого Python и полного обхода мира; камера работает во время чтения. Есть время первого показанного кадра и input/CPU/GPU/memory, не только пустое окно/треугольник. |
| M1. Единый terrain и переходы | Числовые LOD, XYZ-зоны/guard, receipts, допуск, общий Store, производный кэш, upload/replace/retire. Полные модели/материалы; маленькая команда selection→Fill→Undo через тот же Document. | Указанные стыки и задержанные/переставленные ответы проходят; нет исчезновения старого покрытия и двойной воды, пещера/подъём/телепорт корректны. Тёплый возврат использует совместимое; один read на совместное требование. Простая правка сразу проверяет инвалидацию сцены. |
| M2. Скорость и изображение | На фиксированных R256/R1024 устранить подтверждённые decode/mesh/копии/draw/retire ограничения; CPU-пул, общий atlas/mips, frame pacing и RAM/disk профиль. | Численные цели §2–4 общего плана пройдены на cold/warm/flight/teleport; нет ранних булыжников, щелей, водяной сетки, просвечивающей листвы и мерцания травы на fixtures/маршруте. Результаты с качеством и памятью, сравнение Minecraft отдельно. |
| M3. Редактирование целиком | Миникарта/большая карта/срезы, inspect/preview, clipboard/объекты/entities/NBT, Move/Fill/Replace/Erase/формы/кисть/маски, connected selection, undo/redo/draft, большие правки страницами. | Полёт→выделение→переход по карте→preview→Apply/Cancel→Undo; форма не зависит от residency, поворот не отменяет телепорт, карта не сбрасывает zoom, UI не имеет общего busy. Cancel/поздние результаты/более 500k блоков проверены. |
| M4. Форматы, Save и восстановление | Все оставшиеся входы/выходы матрицы, версии/кодеки, экспорт/анализ/пакетные команды, Save/journal/conflicts, перенос сохранённых пользовательских drafts/fragments/settings, если присутствуют. | Typed round-trip/strict-loss и исходные данные сохранны; Save→новая правка, внешнее изменение, disk-full/crash/reopen проходят на временных мирах. Новый документ не зависит от старого runtime. |
| M5. Поставка и удаление старого | Полный маршрут в установленной `.app`, отдельные диагностика/Release замеры, подпись/упаковка; таблица паритета закрыта. Edit/geo, publishing/build/worker/VTK-пути удалены из workspace 30.09; core/render остаются библиотеками для сообщества по решению пользователя. | Приложение работает без Python/Xcode/пакетов; цели подтверждены после полной интеграции. История остаётся в Git. Пользовательские миры/документы/неперенесённые drafts не удалены; библиотеки не нужны для запуска и сборки. |

Связь с прежним планом: P0→M0/M2; P1→M0/M1; P2/P3→M1/M2; P4→M0/M2;
P5→M3–M5. Обязательства остаются в очереди; конкретные разрывы сверены в PARITY ниже. Прежние реализации
не считаются автоматически правильным эталоном изображения.

## Порядок исполнения после указания 28.09.2026

Крупными проходами сначала довести до рабочего покрытия главные сценарии всего
остатка M3/M4 из PARITY, затем равномерно уточнять реализацию. Не задерживать
перенос точечной полировкой M1/M2, микрозадачами или повторными замерами одного
места. Сохранность данных и честный список незакрытого обязательны на каждом
проходе. Численные и визуальные gates остаются условиями итоговой приёмки.

## [STATE] Реализовано и оставшиеся условия

[Короткая памятка для продолжения сеанса](NEXT.md).

| Этап | Уже в приложении | Что не закрыто |
|---|---|---|
| M0 | Самостоятельный Swift/Metal executable, Anvil/NBT, display link, bounded workers; точность 3072 страниц сверена с прежним reader. | Закрыт в исходном объёме; числа M0 не выдаются за скорость нынешних моделей. |
| M1 | Общий Store/Products/receipt/cache; LOD 0–3/collar; JSON-модели, статические объекты, биомы, AO кубов, уровни жидкостей/waterlogging, resource packs. Halo включает восемь соседних колонок; recipe12; 5×5 biome blend, сохранённый SkyLight/BlockLight без расчёта света, расширенные font providers, held items/trims и 48 young layers; сетка чанков/секций. | Широкая топологическая/визуальная приёмка, вертикальный H. |
| M2 | Greedy quads, LOD/culling/mips, CPU4. Recipe10: AO offsets/fluids вынесены из повторных вычислений, плоская вода объединяется. На копии A R256/R1024 первый кадр 0,704 с, полный радиус 19,054 с, GPU p95 11,329 мс, RSS 1,107 GB. | Один статичный прогон без derived cache, OS cache не очищался. Полные cold/warm/flight/teleport цели и visual comparison остаются; новые числа не доказывают весь gate. |
| M3 | Формы с толщиной/Interior/Above/Exposed, кисть/Extrude, Copy/Move/Paste/Take с Blocks/Creatures, handles/anchor/fragments, NBT/слоты инвентаря/batch scalar, каталог 1060 blocks/defaults/recent, Undo/draft/preview; выбор существ в сцене и на карте, рамка будущего выделения; шесть карт/Auto/Cave/slices, texture zoom, иконки мобов Auto/Icons/Dots/Off, 3D Cut/Layer; вращающийся 3D-вид выделения; Issues и журнал действий. | 884736 клеток Apply/Undo/Redo и отмена поздних I/O результатов проверены; entity deletion ghost, model tiles и офскрин-рендер 3D-вида проверены тестами. Осталась интерактивная приёмка. |
| M4 | Save/journal/conflicts/backup/Undo после reopen; Java/Sponge/Litematic, little-endian Bedrock и numeric legacy с ограниченным переводом; dimensions/empty columns, Java/Sponge growth; checkpoints/fragments; geo, envelope/aura/cavern и шесть сторон выделения; экспорт выделения в USDZ/OBJ/GLB/STL/VOX. | 30 Java DataVersions/18 исторических Bedrock схем, common container/sign NBT с allow-loss, structure SQLite Undo/Redo реализованы. Reapply отложенных правок поблочный. Остались crash/disk-full/in-game reopen. |
| M5 | Release app без Python и сторонних Swift packages; локальная упаковка ad-hoc. Edit/geo/pipeline удалены из workspace 30.09 по решению пользователя; core/render — библиотеки для сообщества. | Полная установленная приёмка, Developer ID/notarization. |

Текущий LOD сохраняет точную границу колонки и прозрачные ячейки, а interior
огрубляет независимо. Это убирает зависимость переключения от готовности соседнего
LOD, но сохраняет заметную цену границ/воды. Улучшать представление только с теми
же тестами покрытия, без возвращения дыр/двойной воды ради меньшего mesh.

[README](README.md) — текущие команды, архитектура и пределы;
[первая интеграция](measurements/native-integration.json) и
[актуальный профиль M2](measurements/m2-throughput.json) — условия, числа и проверки. Функциональный перенос закрыт, кроме карты всего измерения;
дальше интерактивная приёмка на разблокированном Mac, числовые gates M1/M2 и поставка M5.
Вторая очередь работ не создаётся. [Широкий проход M3/M4](measurements/editor-pass.json) фиксирует общий сценарий и границы первого покрытия.

## [PARITY] Сверка с Python-контрактами

Сверено 28.09.2026 по [workbench](https://github.com/kirimba1024/structura-edit/blob/124e63114c19507b10cce14202c8ddd2af427a71/docs/workbench.md),
[API операций](https://github.com/kirimba1024/structura-edit/blob/124e63114c19507b10cce14202c8ddd2af427a71/docs/api.md),
[матрице core](../libs/structura-core/docs/formats.md),
[world writer](../libs/structura-core/docs/world-writing.md),
[выходам render](../libs/structura-render/README.md#outputs),
[geo](https://github.com/kirimba1024/structura-geo/blob/9271967a41118de213e0e2e95b05525b1748da60/README.md) и Python publication pipeline (не переносится,
удалён 30.09). 30.09 функции workbench сверены повторно пункт за пунктом; оставшиеся
расхождения ниже названы как решения, а не как недоделки, кроме отмеченных «Не сделано»
(сверка с удалённой theory 30.09). Это детализация незакрытых
M1–M5, не вторая очередь; зелёный native-набор не заменяет интерактивную приёмку.
Сравнение быстродействия с Python и Minecraft не выполнено.

| Контракт | Нативный путь и конкретный остаток | Этап |
|---|---|---|
| Открытие документов | Worlds/Open A и saves picker; Overworld/Nether/End/custom directories; Java/Sponge/Litematic/Bedrock/legacy структуры через Document. Java/Sponge/Litematic/Bedrock extent с отрицательным origin и Undo, пустые современные world columns/custom heights (−2048…2047). GUI выбора palette/region, включая overlap chooser, отдельные drafts/cache keys и сохранение вариантов. | M3/M4 |
| Форматы | NBT/SNBT, Sponge1–3, Litematic5–7; Bedrock little-endian native copy сохраняет все поля, редактирование поддержанных состояний сохраняет root/nested/palette metadata. Legacy Alpha reader/writer: 4016 проверенных numeric mappings, writer strict без object NBT. Bedrock1.21.0: 14215 states, 8303 обратимых Java states, waterlogging; 1504 записей с потерями/context flags. Java Save меняет выбранную палитру по клеткам, остальные сохраняет. Добавлены 18 исторических Bedrock схем, common container/sign NBT с allow-loss и исходным payload, legacy signs/hanging entities. 16 Java format pairs ×3 cycles и независимые 1620 исторических Bedrock states проверены. Произвольные NBT schemas/версии остаются ограниченными. | M4 |
| Версии clipboard | `BlockClipboard` несёт исходный DataVersion; импорт требует известную версию, Copy отвергает смешанные версии, Paste/Move — несовпадение с назначением. Исправлено принудительное `3955` в writer. Общая GUI/batch Upgrade операция переводит 30 старых Java DataVersions в3955 по таблицам; strict отвергает неподтверждённые entity/object NBT upgrades. Произвольные целевые версии не реализованы. | M4 |
| Anvil и запись | gzip/zlib/raw/Java LZ4, internal/external .mcc, terrain/entities; dimension-aware root/session locks, Save/journal/backups/recovery и Undo после reopen. Есть empty-column creation для Java1.18–1.21.1, включая custom heights, без terrain generation. Undo creation → Save удаляет terrain/entity/POI column references; Redo/reopen проверены. Backups…: список/Verify/Restore нативных и Python-копий `.structura/backups` через журнал с удалением созданных файлов; restore сам откатываемый. Копии без дубликатов new/; хранятся 10 последних и самые ранние версии каждого файла. Мир, изменённый вне Structura, открывается как есть, прежний draft переносится в Preserved с notice. Reapply возвращает только клетки, изменённые draft относительно исходного мира (PagePatch.changedCells), остальное сохраняет правки Minecraft; drafts до 30.09 без отметок заменяют секции целиком. Disk-full/crash/in-game reopen остаются. | M4 |
| Выделение и формы | Формы с Layers (Shell/Hollow/Walls/Interior/Floor/Ceiling), Connected/Planar/cell masks, Surface/Above/Exposed, Paint/Erase strokes и Extrude профиля. Мазок → preview → Apply одним Undo, потеря фокуса отменяет. До 4,194,304 клеток/область. Проверены 884736 клеток одним Apply/Undo/Redo и Cancel при задержанном I/O без позднего commit; проверка отклика окна остаётся. | M3 |
| Условия и материалы | Name/state/property/height/block NBT/path=typed SNBT, !/&/OR; seeded weighted mix/gradient, пипетка/nudges. Каталог 1060 Minecraft1.21.1 blocks с точными default states из официального data generator; поиск/recent. State predicates сопоставляют указанные свойства. Полная пользовательская приёмка From/Only остаётся. | M3 |
| Перенос построек | Copy/Move/Paste с block NBT/entities/passengers/masks/UUID/overlap, Repeat одним Undo; anchor и библиотека fragments. Rotate/Mirror XYZ известных block properties, Y-rotation/mirrors существ/скорости/yaw/leash; tilted creatures отклоняются. Take/follow cursor/click-to-freeze и XYZ handles реализованы; Blocks/Creatures выбирают содержимое переноса; Apply принимает перенос. Sleeping/Tile/Bound/Patrol/Hive/Flower/ExitPortal/BeamTarget и UUID leash anchors, hanging Facing/ItemRotation перенесены; неизвестные entity-specific schemas не преобразуются автоматически — как и в прежнем редакторе («not guessed»). | M3/M4 |
| Preview и Inspect | Текстурный ghost того же mesher, точные изменённые клетки/красные удаления до 131,072 клеток и граней, рамка для более крупного. Coordinates/nudges/typed inspector есть. XYZ handles и красный entity deletion ghost реализованы. Наведение и клик выбирают существо перед блоком (hitbox Minecraft, дети вдвое меньше); подпись с CustomName. Вращающийся 3D-вид выделения с паузой при наведении и поворотом мышью. Полная визуальная/интерактивная приёмка ещё открыта. | M3 |
| Entities и NBT | Find objects: blocks/creatures/block data по словам ID в выделении, структуре или 8 чанках вокруг камеры, страницы по 64 до 10000 строк, Show/Select/Inspect. Fields: дерево typed NBT с поиском по свёрнутым ветвям и Set с сохранением типа/int64. Find/typed SNBT edit/remove, слоты Items с сохранением типов/components, batch path scalar; Preview/Apply/Undo. Copy/Move/passengers/UUID/Player exclusions и save/reopen проверены. Articulated armor-stand poses/head pitch/armor slots/leather dye/collars/saddles реализованы. Добавлены small/invisible stands, объёмные предметы в обеих руках, armor trim palette permutations и 48 young layers из реального рендера игры (42 с hierarchy). Специальные poses/display transforms не рисуются, как и в прежнем render. | M3/M4 |
| Карты и срезы | Top mini, шесть проекций, Surface/Cave/Auto/X/Y/Z Slice, pan/pinch/follow; structure zoom/pan; texture tiles при приближении, маркеры существ Auto/Icons/Dots/Off с иконками голов (порт entity_icons), 3D All/Cut/Layer; выбор в сцене учитывает срез. Texture tiles строятся из SurfaceMesh: ступени/плиты/cross models/alpha, NBT и biome учитываются; cache2048 tiles. Не сделано: большая карта и срезы охватывают до 33×33 колонок (528 блоков) и перестраиваются после жеста, а прежний overview держал zoom levels всего измерения и масштабировал вокруг курсора; требование — отдаление до всего мира (i_ask 142/673). Нужна тайловая пирамида с parent fallback и точной высотой перехода ([VIEWS](../theory/overview.txt)). 3D Cut/Layer режут только GPU clip: без граней среза A AND B сплошной грунт на плоскости не закрыт. Интерактивный gate остаётся. | M3 |
| History и восстановление | Apply/Undo/Redo/draft; панель History показывает Now/Saved и возвращает к любой строке одной командой с draft, Saved остаётся на снимке Save при правках во время записи; Save/checkpoint/backups/journal/conflicts, selection/Close. Native Fragments с anchor/tags и importer старых bundles. Recover восстанавливает legacy checkpoint; пять личных checkpoint сверены с Python по всем блокам/block NBT, players сохранены отдельно. SQLite schema1–3 snapshot+SCS1 overlay+typed NBT восстанавливаются read-only; синтетический проект и предыдущая revision проверены. Structure SQLite history полностью переносит cursor/Undo/Redo/resize/entities/block NBT и работает после Save/reopen; до4096 команд/native history32MiB. Multi-dimension world history остаётся в исходном SQLite с notice: таких проектов у пользователя нет, проверять перенос не на чем. Power-loss gate остаётся. | M3/M4 |
| Материалы и модели | JSON/static models, .mcmeta animation, до восьми resource ZIP overlays, biome colormaps/overrides, AO полных кубов, fullbright, fluid levels/slopes/waterlogging; Unicode bitmap providers для табличек. Articulated poses/head pitch/armor/collars/saddles добавлены. Добавлены 5×5 biome blending, сохранённый SkyLight/BlockLight, space/Unihex/TTF/legacy_unicode providers, held items/trims/young models. View переключает fullbright, face shading, AO, анимацию текстур и существ без перестройки мешей; detail/view distance меняются без переоткрытия. Swamp grass noise сверен с клиентом 1.21.1 бит-в-бит; vine/sugar cane/pink petals/water cauldron берут цвет биома. Свет не рассчитывается по решению пользователя: сохранённый свет, Fullbright и AO. Unifont из asset index не подключается сознательно (атлас 34 → 128 МиБ ради редких знаков). Текстуры блоков приводятся к 16×16: HD resource packs показываются упрощёнными. | M1/M2 |
| 3D-экспорт | Export 3D model и batch export: один файл по расширению из общего SurfaceMesh — USDZ (USDC через системный usdcat, tint как постоянный scale текстуры; usdchecker и usdrecord проходят), OBJ с MTL и папкой текстур, GLB, STL, VOX (allow-loss). Export structure выбирает формат в окне сохранения. PNG/WebP/SVG, renders и vector plans удалены по решению 29.09. Полная визуальная/strict-loss матрица 3D остаётся. | M4 |
| Geo и пакетные операции | Materials/faces/components/enclosed air, dilate/erode, Manhattan distance; doors/approaches/enclosed omitted pockets, largest component, placement preparation. Общие GUI/batch, set-nbt и recover-draft. Cleanup с 3×3×3 closing/внутренним воздухом/окнами/дверными подходами, trim и aesthetic report реализованы. Добавлены component filters6/26/minimum size/maximum count и weighted luminance/p10/p90/warm-share texture metrics. Analyze показывает сводку и предупреждения прежнего analyze (oracle на canonical). Six sides: шесть проекций выделения с envelope/aura/cavern/ground по историческому envelope.py; маски совпали бит-в-бит на 215 canonical, height field без margin исправлен. Полная oracle-матрица geo остаётся. | M4 |
| Original-only pipeline | Не переносится: по решению 29.09 publish/generate/generate-tree, review folders, копии original с SHA и снимки убраны из приложения; 30.09 Python-конвейер, sources и geo удалены из рабочей папки. Сохранённый результат переноса: вся библиотека canonical (235 .nbt, до 310×136×365 и 284 МБ NBT) читается и анализируется нативно, потоковое чтение blocks и типы block entity по реестру. | — |
| Журнал и диагностика | Issues… с Copy details (32 последних проблемы) и `Logs/actions.jsonl` с действиями и проблемами, ротация 4 МиБ; как ActionLog и Issues прежнего редактора. Не сделано: метрики кадра и этапов пишутся только в `--smoke`; профиль этапов обычной работы с текстовым доступом для ИИ (i_ask 530–535) не заложен. | M3 |
| Приёмка и поставка | 204 XCTest passed без failures/skips; панели SwiftUI проверяются offscreen-рендером в InterfaceTests; Release/ad-hoc package. Runtime-проверка записана в editor-pass.json; её export-часть относится к удалённой публикации, нынешний 3D-экспорт проверен тестами, usdchecker и usdrecord 29.09. CUA подтвердил блокировку Mac; пользователь попросил продолжать код без UI. Presentation gate не засчитан. Нет полного cold/warm/flight/teleport gate и visual comparison с Python/Minecraft; macOS15/DeveloperID/notarization и полный ручной маршрут остаются. | M1/M2/M5 |

Осознанно не переносим произвольный Python panel, Qt/VTK, Python runtime и отдельные
пакеты: согласованная замена — команды одного Swift executable. Переносятся полезные
сценарии и сохранность данных, а не прежние классы/схемы кэша. Пользовательское
legacy-состояние (drafts, fragments, `.structura/backups`) не удаляется и читается.


## [DONE] Когда перенос действительно закончен

- Выполнены цели холодного входа, широкой точной поверхности, дальней кубической
  геометрии, кадра и повторов из общего плана. Миллисекунды одного kernel не заменяют
  измерение показанного мира. До A/B «быстрее Minecraft» остаётся целью.
- Негативные сценарии пользователя воспроизведены и закрыты: пропадание при полёте,
  преждевременный LOD, швы/вода/листва, исчезнувшее выделение, задержанная отмена,
  блокировка tools загрузкой и ошибочная отметка сохранённости.
- Форматы/команды имеют отмеченный паритет; неподдерживаемое не теряется молча.
  Основной путь не содержит legacy fallback, второго terrain/decoder или лишнего
  общего framework. Модульность подтверждается зависимостями и малыми контрактами.

Идеальность архитектуры и преимущество в скорости заранее не доказаны. Платформа
выбрана; оставшиеся развилки — конкретные алгоритмы/представления в пределах этой
схемы, с входом, критерием и условием удаления неудачного варианта.
