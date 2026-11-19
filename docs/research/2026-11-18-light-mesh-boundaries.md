# Свет, меши и границы геометрии — дополнительный аудит 18.11.2026

Статус на 19.11: все семь LGM18 закрыты в проверенных сценариях —
[01/02 по 0621](../decisions/0621-native-fluid-solidity-and-preview-light-context.md),
[03/04/05/06/07 по 0622](../decisions/0622-physical-saved-light-and-unambiguous-models.md). Связан с
[общим аудитом PRED18](2026-11-18-predictability-audit.md) и
[R7/S4](2026-11-13-remeshing-preview-audit.md), не заменяет их результаты.
Пользователь назвал световые, mesh-дефекты и грани геометрии наиболее опасными;
внутри этого блока сначала исправляются LGM18-01…03/05/06, затем LGM18-04/07.
LGM18-05…07 добавлены вторым проходом по просьбе продолжить исследование.

## Граница гарантии

Сохранённый свет до Save/игрового пересчёта остаётся источником по
[0404](../decisions/0404-saved-light-and-complete-move-preview.md).
Не выключать его для целого чанка, не осветлять дыру константой, не добавлять
собственное распространение света. Ошибку выбора samples, их пространства или
окружения отличать от ожидаемо устаревших значений. Меш, GPU-маска, колонки
и ревизия должны описывать один согласованный результат перехода.

Ниже подтверждены конкретные несогласованности кода и численные контрпримеры.
На момент аудита новые случаи ещё не были воспроизведены в собранном приложении.
Текущая приёмка — в 0621/0622; ниже сохранены причины, входы и условия исправлений.
Общий диагноз пользовательского тёмного Erase этим чтением не установлен.

## LGM18-01 — solid для формы жидкости отделён от occlusion граней

Приоритет P1. Владельцы: Meshing; готовые native-сведения Formats/Assets.
Код: [TerrainMesher](../../Modules/Engine/Meshing/Sources/TerrainMesher.swift),
[FluidSurface](../../Modules/Engine/Meshing/Sources/FluidSurface.swift),
[JavaBlockSupport.isSolid](../../Modules/Engine/Formats/Sources/JavaBlockSupport.swift).

`TerrainMesher` передаёт в `FluidSurface.shape(solid:)` массив `occludes`:
все шесть occlusion-масок блока должны быть полными. Это правило закрытия граней,
а не native-признак препятствия при усреднении угла жидкости. Для glass и ice
полное occlusion отключено, хотя извлечённый native isSolid=true.

Проверка локального клиента 1.21.1: private
`gfu.a(Ldbz;Lepd;Ljd;Ldtc;Lepe;)F` вызывает `BlockState.e()Z` (`isSolid`)
для клетки с другой жидкостью/без нужной жидкости. Тот же признак уже хранится
в бите 6 JavaBlockSupport для 3955; glass/stone/ice имеют его установленным.
Это согласуется с разделением методов в первичных
[FluidRenderer](https://maven.fabricmc.net/docs/yarn-1.21.1%2Bbuild.3/net/minecraft/client/render/block/FluidRenderer.html)
и [AbstractBlockState](https://maven.fabricmc.net/docs/yarn-1.21.1%2Bbuild.3/net/minecraft/block/AbstractBlock.AbstractBlockState.html#isSolid()).

Контрпример — одиночный source water без жидкости сверху, окружённый четырьмя
стеклянными стенками. В каждом углу own=8/9 и две соседние клетки стекла.
Текущий код учитывает их как нулевые высоты: `(8/9×10)/12 = 0.7407407`,
packed height=94/127. Native solid исключает эти samples: высота 8/9,
packed=113/127. Разница 19/127, около 0,15 блока. У каменных стен такой подмены
нет; поэтому прежние shore/overhang-тесты с gravel этот случай не обнаруживают.

Исправление: подготовить отдельный признак solid для расчёта жидкости из готового
подтверждённого профиля. Сохранить occlusion, joinDirections, отсечение соседних
граней и текущую упаковку углов как самостоятельные правила. Неподтверждённый
профиль должен сохранять явное ограничение показа, не останавливать открытие
всего мира и не превращать alpha текстуры в физическое свойство.
Не копировать registry-запрос/декодирование/строковый разбор в цикл каждой клетки.

Цена: одна подготовка на уникальное состояние палитры, прежний O(1) доступ в
горячем цикле; готовую таблицу не дублировать. TerrainQuad остаётся 20 байт.
Приёмка: water/lava, source/flow/falling, glass/ice/stone и неполная опора,
размещение внутри секции и на тройном стыке x/z/y. Сверить углы с native,
плоскости — с независимым expected; затем узкий offscreen-кадр резервуара и
регрессия FluidOcclusionTests/FluidShoreRenderingTests. Геометрию жидкости
проверить также через Preview и Isolate; игровой flow/Save здесь не меняется.

## LGM18-02 — восстановленные соседи Preview используют одно окружение света

Приоритет P1. Владелец: Meshing; интеграция Rendering/Editing.
Код: [PreviewBlocks](../../Modules/Engine/Meshing/Sources/PreviewBlocks.swift),
[TerrainMesher](../../Modules/Engine/Meshing/Sources/TerrainMesher.swift),
[TerrainLighting.packed](../../Modules/Engine/Meshing/Sources/TerrainLighting.swift).

PreviewBlocks убирает changed-клетки в `cutout`, чтобы показать нужные поверхности
соседа рядом с ghost, и передаёт итоговые `columns` как `surfaceContext`.
TerrainMesher уже строит `surfaceHalo`. AO читает его, но `light()` передаёт
в TerrainLighting прежний `halo` из cutout. Следовательно, один угол может иметь
AO итогового твёрдого блока и усреднённый свет временно пустого места.

Численный случай для видимой верхней грани неизменного stone: base и два боковых
samples имеют sky=15, диагональный новый solid имеет известный sky=0. В cutout
он считается воздухом и входит в среднее: `(15+15+15+0+2)/4 = 11`. В итоговом
terrain его sample исключён как solid: `(15+15+15+1)/3 = 15`. AO при этом уже
совпадает с итоговым. Местный `PreviewSurfaceContextTests` проверяет AO и back
coverage, но не это согласование packed light.

Исправление: разделение cutout для наличия грани и итогового поверхностного
контекста должно распространяться и на классификацию samples света. Использовать
уже подготовленный `surfaceHalo`; значения сохранённого света не пересчитывать.
Не подменять весь cutout итоговым terrain: это вернуло бы исчезновение нужных
граней рядом с ghost. Почему важна локальная согласованность углов, объясняет
[оригинальный разбор voxel AO и greedy meshing](https://0fps.net/2013/07/03/ambient-occlusion-for-minecraft-like-worlds/).
Применение того же окружения к нашему усреднению света — вывод по коду Structura,
а не утверждение этой статьи о реализации Preview.

Цена: выбор существующего halo, без нового чтения/массива/обхода мира.
Приёмка: указанный ненулевой градиент при вставке диагональной опоры, все шесть
сторон и перенос через (-1,15,-1), чанковые и секционные границы. Сравнить packed
samples по физическим углам и offscreen-пиксели неизменных соседних поверхностей
в Preview → Apply → частичная установка → полный remesh → Undo/Redo.
Добавить отдельный Erase-пример; не объявлять им объяснённым прежний симптом UX11
без совпавшего воспроизведения. Отсутствующий свет и известный ноль различаются.

## LGM18-03 — свет сущности выбирается по мировой колонке sample

Приоритет P1. Владельцы: Meshing/Streaming; связанные Preview и Shell.
Код: [ObjectMesher.append](../../Modules/Engine/Meshing/Sources/ObjectMesher.swift),
[ChunkColumn.savedLight](../../Modules/Engine/WorldModel/Sources/SavedLight.swift),
[TerrainProducts](../../Modules/Engine/Streaming/Sources/Delivery/TerrainProducts.swift).

Пассажир сохраняет `containerColumn` корня, хотя его позиция может находиться в
соседнем чанке. ObjectMesher явно разрешает геометрию вне локальных x/z=0…15,
но вызывает `column.savedLight(x:point.x,...)` для колонки хранения. Sampler
применяет `& 15`, поскольку его вход принадлежит уже выбранной колонке.
В результате позиция x=16.25 в packet колонки 0 читает её x=0, а не x=0 колонки 1.
При тёмной колонке 0 и светлой колонке 1 пассажир получает чужой тёмный sample.
Отрицательный x=-0.25 аналогично оборачивается в x=15 прежнего чанка.

Исправление: передать подготовленное окружение/узкий sampler и сначала выбрать
колонку по мировой позиции, затем локальный индекс. Обычный sample внутри
владельца сохраняет прямой быстрый путь. Соседние terrain-источники уже входят
в ключ TerrainInputs; для новых зависимостей явно обеспечить ту же свежесть.
Если нужной колонки в подготовленном покрытии нет, вернуть unknown с существующей
диагностикой, сохранив геометрию. Не читать мир внутри append или GPU-кадра.
Не менять этим блоком высоту sample у всех семейств и override яркости display.
Первичный ориентир — API
[EntityRenderer.getBlockLight/getSkyLight(entity, BlockPos)](https://maven.fabricmc.net/docs/yarn-1.21.1%2Bbuild.3/net/minecraft/client/render/entity/EntityRenderer.html):
точка освещения и адрес файлового хранения являются разными входами.

Цена: прежний путь обычной сущности; для выходящего sample — O(1) выбор готовой
колонки, без дополнительного постоянного кэша. Приёмка: корень/пассажир по разные
стороны положительного и отрицательного чанкового стыка, независимые SkyLight и
BlockLight, unknown neighbor, display override. Проверить мир, неподвижный Preview,
анимированную выбранную сущность и их равенство до/после выбора. Обновление света
нужного соседа не должно использовать прежний packet из RAM/disk cache.

## LGM18-04 — пересекающиеся variants не выбираются по специфичности

Приоритет P2. Владелец: Assets; отражение ограничений в Meshing/Issues.
Код: [BlockModelLoader](../../Modules/Engine/Assets/Sources/BlockModelLoader.swift),
[BlockModels.groups](../../Modules/Engine/Assets/Sources/BlockModels.swift).

Loader сортирует селекторы по числу свойств, затем лексически. groups фильтрует
совпадения, но для variants возвращает первое. JSON с `""` и `"facing=north"`
присваивает north-состоянию две разные модели; Structura молча выбирает вторую.
Это повторяемая эвристика, не проверка однозначности входа. Для multipart несколько
совпадений, напротив, являются штатной композицией.

Выбранное правило: ровно одно совпадение для variants; неоднозначность явно
пометить при подготовке состояния/материалов, сохранив исходные ресурсы и данные.
Использовать прежний путь видимого missing/approximate результата, не отклонять
весь мир из-за одного блока. Несколько weighted choices внутри одной variant
и все подходящие multipart остаются допустимыми. Эти различия подтверждает
[Forge 1.21: VariantBlockStateBuilder / MultiPartBlockStateBuilder](https://docs.minecraftforge.net/en/1.21.x/datagen/client/modelproviders/#variantblockstatebuilder).

Цена: текущий код уже обходит все подходящие rules; не добавлять полный декартов
перебор registry состояний или проверки в shader. Приёмка: пересечение пустого
и частного селектора, двух частных селекторов, перестановка JSON-ключей,
однозначная variant, weighted models и multipart. Достаточно синтетических JSON
в BlockModelResourceTests; моды и новые resource packs скачивать не нужно.

## LGM18-05 — свет частичной грани зависит от положения её вершин

Второй проход. Приоритет P1. Владельцы: Assets/Meshing; показ Rendering.
Код: [BlockModelLoader](../../Modules/Engine/Assets/Sources/BlockModelLoader.swift),
[ModelFace.ambientCorners](../../Modules/Engine/Assets/Sources/BlockModels.swift),
[TerrainLighting](../../Modules/Engine/Meshing/Sources/TerrainLighting.swift).

Loader сопоставляет каждую вершину с одним из четырёх углов полного куба.
Если точного совпадения нет, `firstIndex … ?? 0` назначает угол 0. Эти индексы
используются не только для AO: TerrainMesher передаёт их в packed saved light.
Для боковой грани полублока верхние вершины не являются углами куба; обе получают
свет угла 0, независимо от собственной стороны. Это не осознанное усреднение.

В установленном 1.21.1 `models/block/slab.json` задаёт [0,0,0]…[16,8,16],
east имеет cullface=east. Её нормализованные точки:
(1,0,1), (1,0,0), (1,0.5,0), (1,0.5,1). Loader получает [0,1,0,0].
Численный вход: полублок в (8,8,8); все samples света известны, BlockLight=0,
в области внешней east-плоскости x=9 SkyLight зависит только от z: при z=9
равен 15, при z=7/8 равен 0, независимо от y=7/8/9; прочие samples SkyLight=0.
Окружение — воздух.
Текущие канонические samples дают [8,0,0,8], а частичная грань — [8,0,8,8].
Верх z=0 внезапно светлеет, хотя поле не зависит от высоты. Сохранение этой
симметрии требует [8,0,0,8] в нашей существующей округлённой шкале.
Это независимое условие, не сравнение двух вызовов одного mesher.

Первичный ориентир —
[BlockModelRenderer.getQuadDimensions](https://maven.fabricmc.net/docs/yarn-1.21.1%2Bbuild.3/net/minecraft/client/render/block/BlockModelRenderer.html)
и [AmbientOcclusionCalculator](https://maven.fabricmc.net/docs/yarn-1.21.1%2Bbuild.3/net/minecraft/client/render/block/BlockModelRenderer.AmbientOcclusionCalculator.html).
Native учитывает box и четыре веса. Прочитанный `gfv$b.a(IIIIFFFF)I` отдельно
взвешивает sky/block-каналы, затем упаковывает их; он не подставляет угол 0.
Полное совпадение нашего округления с native этим проходом не установлено.

Исправление: при подготовке axis-aligned partial face вычислить координаты/веса
освещения из геометрии, а не из texture UV. Точный путь четырёх углов полного
куба оставить быстрым. В meshing применить подготовленные веса к сохранённым
каналам и записать прежние четыре результата light. Не округлять дробную вершину
к ближайшему углу и не расширять этим пунктом AO всех произвольных моделей.
Для неосевой/неподтверждённой формы явно сохранить границу приближения.

Цена: подготовка один раз на baked face, постоянная работа только частичной
грани; без нового halo, чтения мира, per-pixel выборки или увеличения TerrainQuad.
Дополнительные параметры учитывать по числу частичных faces; не разворачивать
матрицы весов для каждого полного куба или клетки мира.
Приёмка: указанный z-only градиент, независимый y-only градиент и постоянное поле;
bottom/top slab, снег 1…7, четыре боковые ориентации, поворот/uvlock, SkyLight
и BlockLight отдельно, известный ноль/unknown. Сверить реальный native пример,
затем mesh/offscreen world → Preview → Apply → Isolate на стыках секций/чанков.
Расширить BlockModelResourceTests, SavedLightingMeshTests и WorldLightingStabilityTests.

## LGM18-06 — smooth/flat выбирается по native-смыслу состояния и модели

Второй проход. Приоритет P1. Владельцы: Assets/Formats/Meshing.
Код: [TerrainMesher.ambient](../../Modules/Engine/Meshing/Sources/TerrainMesher.swift),
[ModelDefinition](../../Modules/Engine/Assets/Sources/BlockModelDefinition.swift),
[BlockRenderRules](../../Modules/Engine/Assets/Sources/BlockRenderRules.swift).

Native `gfv.a(Ldbz;Lgsm;Ldtc;Ljd;Lfbi;Lfbm;ZLayw;JI)V` выбирает smooth только
при включённом AO, `dtc.h()I == 0` и `gsm.a()Z == true`; иначе вызывает flat.
Это подтверждено чтением начала метода и ссылок constant pool.
Методы сопоставлены по
[BakedModel.useAmbientOcclusion](https://maven.fabricmc.net/docs/yarn-1.21.1%2Bbuild.3/net/minecraft/client/render/model/BakedModel.html#useAmbientOcclusion())
и [BlockState.getLuminance](https://maven.fabricmc.net/docs/yarn-1.21.1%2Bbuild.3/net/minecraft/block/AbstractBlock.AbstractBlockState.html#getLuminance()).

В Structura ambient зависит от occlusion/coverage и translucent, но не от
излучения самого состояния. ModelDefinition вообще не читает ambientocclusion.
Sea lantern имеет штатную cube_all модель, непрозрачную RGB-текстуру и
canOcclude=true в подтверждённом BlockRenderRules. У видимого верхнего угла с
двумя твёрдыми боковыми samples текущий AO=3 и множитель цвета 0.4; native flat
не добавляет этот AO-множитель. Речь о коэффициенте linear RGB, не о заявленном
проценте изменения экранных пикселей. Та же проверка нужна для lit/unlit lamp:
один ID сам по себе не определяет ветку.

Выбранный механизм: отдельно подготовить право состояния/модели на smooth/AO.
Унаследовать ambientocclusion по цепочке model parent; для потребляемых состояний
взять проверенное versioned-сведение о нулевом/ненулевом luminance. У нынешнего
BlockCatalog такого поля нет: не выдавать ограниченный список BlockTraits.lights
из 0535 за полную native-таблицу и не расширять этой работой метрику Analysis.
На этом основании выбрать AO и нужные flat samples; сохранить действующую
договорённость 0404 об исходном сохранённом свете. Не помечать любой излучающий
блок shader-emissive, не задавать ему искусственный fullbright, не пересчитывать
распространение света. Неподтверждённое состояние остаётся явным приближением показа.

Цена: один признак на подготовленное состояние/модель и O(1) ветка в mesher;
переиспользовать подготовку LGM18-01, не создавать второй registry в renderer.
Приёмка: sea lantern/stone, lamp lit=false/true и состояние с неполным излучением,
AO on/off; parent=false и child override, включая синтетическую полную модель.
Проверить отсутствие лишнего AO и сохранность known-zero/unknown света, общий
путь world/Preview/Isolate, прежние правила face shading, partial faces из 05.
Native-данные получать только из доступного установленного клиента; отсутствие
другого профиля не даёт разрешения скачивать его автоматически.

## LGM18-07 — порядок quads учитывает сохранённый свет

Второй проход. Приоритет P2. Владелец: Meshing; потребители Rendering/Streaming.
Код: [QuadMerge](../../Modules/Engine/Meshing/Sources/QuadMerge.swift),
[MetalRenderer.depthWrite](../../Modules/Engine/Rendering/Sources/MetalRenderer.swift).

Ключ Plane различает light, поэтому две одинаковые грани с uniform light=0
и light=0xf0f0f0f0 остаются разными группами. Но обе финальные сортировки
сравнивают только position, surface, shape и tint. После перебора Dictionary
две такие грани для comparator равны, хотя их результат показа различается.
QuadMergeTests проверяет обратный порядок входа теми же четырьмя полями;
SavedLightingMeshTests проверяет запрет слияния, но не итоговый порядок light.

Путь возникновения — допустимый multipart из полного opaque куба и совпадающей
opaque грани, у которой нет cullface. Геометрия и материал одинаковы; граничная
грань получает соседний свет, вторая — uniform sample своей клетки. Этот проход
не нашёл штатный vanilla-блок с такой парой, поэтому приоритет ниже 05/06;
контрпример относится к уже допустимому входу модели/packet, а не ко всем мешам.

У [Swift Dictionary](https://github.com/swiftlang/swift/blob/main/stdlib/public/core/Dictionary.swift)
порядок вне неизменного экземпляра не задан; обычный
[Hasher](https://github.com/swiftlang/swift/blob/main/stdlib/public/core/Hasher.swift)
имеет случайный seed. Стабильная сортировка не разрешает неразличённый ключ.
В нашем opaque pass включены depth write и
[greaterEqual](https://developer.apple.com/documentation/metal/mtlcomparefunction/greaterequal):
при равной глубине поздняя совпавшая поверхность тоже проходит тест.
Поэтому это не только различие байтов кэша: порядок способен выбрать другой свет.
Конкретное чередование кадров/GPU здесь ещё не воспроизводилось.

Исправление: завершить существующий лексикографический порядок полем light
в обеих ветках, с одним владельцем comparator. Полностью одинаковые quads
могут оставаться равными. Не отключать случайное хеширование Swift, не удалять
совпадающие поверхности и не менять blend/depth-политику. Порядок по полям
обеспечивает воспроизводимость; он не решает физическую неоднозначность всех
пересекающихся поверхностей, которая остаётся за существующим аудитом.

Цена: одно дополнительное сравнение только при равенстве прежних полей,
без нового прохода/буфера. Приёмка: сохранение разных light и полный порядок
при перестановках входа, обе стороны порога 32768, codec round-trip, неизменная
coverage/multiplicity. Узкий offscreen-тест совпавшей пары должен связывать цвет
с выбранным воспроизводимым порядком, не требовать массового dedupe моделей.

## Отдельно проверенное и отброшенное

| Подозрение | Почему общей замены не требуется |
|---|---|
| Greedy merge размывает четыре разных значения света | QuadMerge уже требует uniform AO/light; ключ включает light. Менять этот быстрый путь без нового контрпримера не нужно |
| Модели за пределами клетки обязательно обрезаются packet bounds | RenderMaterials считает общий modelMargin по вершинам; CameraSnapshot расширяет bounds им по всем осям |
| Любое округление масок создаёт дыры | ModelGeometry различает внешнюю coverage и внутреннюю occlusion; нестандартная грань без доказанного покрытия не получает cullface |
| Большие мировые координаты всегда ломают preview mask | Два пространства маски и целочисленные offsets уже отделены; при source mask выбирается локальный camera anchor |
| Полный свет/новый mesh исправят любой Erase | Это противоречит 0404; нужен конкретный ошибочный sample и сравнение фаз |
| Пересекающийся BLEND требует немедленного OIT | Известный остаток уже открыт в аудите поверхностей. Полная замена сортировки без отдельного измеренного сценария не принята |
| Любой clipped quad требует немедленной переделки AO | У поддержанного пути clipped backface AO часто уже нулевой; достижимость ненулевого отказа не установлена. Геометрическое несоответствие partial light отдельно доказано в 05 |
| Отсутствие matching variant обязательно превращает блок в воздух | Для variants groups возвращает nil, а не []; остаётся видимый fallback. Это не тот случай, что законный пустой результат multipart |
| Поворот камеры к Y всегда даёт NaN от cross | FlightCamera сохраняет yaw и вычисляет Float-forward из Double sin/cos; для этого маршрута нулевой cross не получен. Общую замену камеры не планировать |

Отдельное условное наблюдение второго прохода — TextureMipmaps выбирает
coverage-коррекцию по бинарности alpha, без режима поверхности. Для синтетического
BLEND с одним opaque pixel на каждый 2×2 блок усреднение даёт 64/255, затем
нынешняя коррекция повышает его до 128/255; дымка становится плотнее с расстоянием.
[Исследование автора собственного renderer](https://lisyarus.github.io/blog/posts/exploring-ways-to-mipmap-alpha-tested-textures.html)
и [API Godot generate_mipmaps](https://docs.godotengine.org/en/latest/classes/class_image.html#class-image-method-generate-mipmaps)
отделяют coverage для alpha test от обычного усреднения; ссылка Godot ведёт
к документации latest.
Штатный затронутый vanilla-ресурс этим проходом не установлен. В ближайший план
не включено: корректное разделение shared texture по режимам может потребовать
дополнительных слоёв и явного бюджета; к нему возвращаться при конкретном
используемом входе. Нынешний цветовой фильтр с учётом alpha сам по себе не удалять.

Эти наблюдения сохраняют применимые защиты; они не доказывают отсутствие иных
дефектов, T-junctions, сложных прозрачных пересечений или всех численных краёв.

## Конечные блоки и проверка баланса

1. LGM18-01 — корректные формы жидкости у прозрачных препятствий.
2. LGM18-02 — свет видимых соседей Preview без скачка при Apply/remesh.
3. LGM18-03 — правильная колонка света пассажира и согласованность путей показа.
4. LGM18-05/06 — физические координаты samples частичных граней и native-выбор smooth/flat.
5. LGM18-04 — явное ограничение неоднозначного описания модели.
6. LGM18-07 — законченный порядок quads с разным светом.

Для исправления сначала зафиксировать конкретный регрессионный вход и expected,
затем выполнить доступные правки, ревью и один выбранный итоговый набор. Использовать
существующие FluidOcclusionTests, PreviewSurfaceContextTests, SavedLightingMeshTests,
SurfaceNeighborPolicyTests, BlockModelResourceTests и узкие offscreen-сценарии
GrassEditRenderingTests/WorldLightingStabilityTests/EntityLightingPreservationTests.
Добавлять проверки смысла, не только сравнение двух результатов одного mesher.

Независимый oracle границ: одну маленькую сцену перенести из середины секции
на (15,15,15), (-1,-1,-1), (511,31,511); после вычитания origin сравнить
плоскости/покрытие и свет физических углов. Для кубов сверить развёртку greedy
с аналитическим набором внешних единичных граней. Для жидкости expected берётся
из native, для света — из заданных разных samples. Не запускать полную матрицу
содержимого × размеров × операций. Существующие пределы Preview сохраняются.

Изменённые алгоритмы требуют версии terrain recipe для прежнего disk cache;
изменение формата packet или общего C/Metal ABI из этих причин не следует.
Проверить cache hit/miss после смены нужного источника, а не очищать все кэши.
У LGM18-01 подготовка нового признака должна оставаться на палитре; у LGM18-02
не должно появиться нового halo; у LGM18-03 — чтений на каждую грань/кадр.
Для затронутого горячего пути нужен один ограниченный замер готового блока:
полная подготовка колонки и Preview p50/p95, число source reads/meshes, удержание
CPU/GPU. Сравнивать с исходным механизмом в общем кэше, без копии дерева.
Release нужен только этому обоснованному замеру, не всей матрице приложения.

Не отключать greedy, culling, свет, кэш или слой проверки ради зелёного кадра.
Если механизм дорожает, зафиксировать абсолютную цену и пользу по 0019 до принятия;
добавление общей инфраструктуры без такого основания останавливается. Расходы
runner, Xcode Play и бюджет 30/20 ГиБ — по [разработке](../dev.md).
Незавершённые memory/energy/live input-to-present из R7 остаются своими задачами;
отложенные пользователем проверки 0572 не возобновляются.

## Снимок и проверяемость исследования

Снимок первого прохода, общий с PRED18: `d848ee4921994a2dd2adc5913f36fee2d9e1366b`.
В момент фиксации все 13 файлов совпали с HEAD, 133 520 байт:

- Formats/NBTTypePreservation.swift; WorldFiles/StructureSource.swift и WorldSaveUpdates.swift.
- Meshing/SelectionFraming.swift, TerrainMesher.swift, TerrainLighting.swift,
  FluidSurface.swift, ObjectMesher.swift, PreviewBlocks.swift.
- WorldModel/SavedLight.swift; Assets/BlockModelLoader.swift и BlockModels.swift;
  Streaming/Delivery/TerrainInputs.swift.

Пути Sources соответствуют ссылкам выше. SHA-256 агрегата:
`550bbb4b5fcc1382d0ec6f5221b4b2fd91b7b97d789d20722314118f647b141c`.
Формула: для лексически отсортированных полных путей соединить
`path + NUL + sha256(file bytes) + LF`, затем SHA-256 UTF-8 результата.
Локальный client 1.21.1: SHA-256
`499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99`;
перед чтением class-файлов проверен manifest SHA-1.

Выполнены анализ кода/действующих решений/покрытия тестов, веб-сверка,
чтение bytecode без Java и численные контрпримеры на Python. Приложение,
GPU и игра не запускались; ускорение и исправление пользовательского кадра
не заявляются. Итог этого поручения — выбранные механизмы и очередь их проверки,
без изменения исходников приложения, миров, зависимостей и кэшей.

## Снимок второго прохода

На просьбу продолжить добавлены LGM18-05…07 и PRED18-05. Это четыре новые
задачи, всего 12 выбранных в двух разборах. Проверены дополнительные пути
подготовки моделей, mipmaps, сортировки, лучей и режимов native-света; прежние
восемь не выдаются за исправленные и не запускаются заново.

Снимок `58dd9dc9031b7ac638ca682f534512c3a17acf33`: следующие 15 файлов
в момент фиксации совпали с HEAD, 344 522 байта:

```text
Modules/Engine/Assets/Sources/BlockModelDefinition.swift
Modules/Engine/Assets/Sources/BlockModelLoader.swift
Modules/Engine/Assets/Sources/BlockModels.swift
Modules/Engine/Assets/Sources/BlockRenderRules.json
Modules/Engine/Assets/Sources/TextureMipmaps.swift
Modules/Engine/Meshing/Sources/BlockRay.swift
Modules/Engine/Meshing/Sources/SelectionFraming.swift
Modules/Engine/Meshing/Sources/QuadMerge.swift
Modules/Engine/Meshing/Sources/TerrainLighting.swift
Modules/Engine/Meshing/Sources/TerrainMesher.swift
Modules/Engine/Rendering/Sources/MetalRenderer.swift
Modules/Engine/Rendering/Sources/RenderMaterials.swift
Modules/Engine/Rendering/Sources/Terrain.metal
Modules/Engine/RenderStyle/include/RenderStyle.h
Modules/Engine/WorldModel/Sources/FluidKind.swift
```

SHA-256 по той же формуле полного пути/хеша/LF:
`51804ef85f0b45ed5cee352a7746012acf6ffdc757c30cfa7bc0f2fb6a5f3ba3`.
Установленный JAR повторно проверен по manifest SHA-1; SHA-256 совпал с первым
проходом. Нативный slab.json имеет SHA-256
`bd869ebe3ba380d46349e5c6e988b9b1ccf1ab25212ab1de66e2fdcc067edc1d`.
Из 2137 block-model JSON прочитано 766 872 байта; 126 явно содержат
ambientocclusion=false. Это число описаний, не 126 доказанных дефектов:
частичные/несолидные модели часто уже получают нулевой AO по другой причине.

Проверены численные модели индексов/света/alpha и неполный ключ сортировки,
реальные JSON и bytecode gfv/gfv$b/dge без запуска Java. Swift/GPU/native-кадры
не исполнялись; performance выбранных замен остаётся условием реализации.
Отдельной копии дерева, runner, кэша или фоновой нагрузки не создавалось.
