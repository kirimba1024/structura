# Карта решений для высокопроизводительного voxel renderer

**Техническое исследование для Minecraft-подобного редактируемого мира.** Дата проверки источников: **15 сентября 2026**. Основная целевая модель — непрозрачные и прозрачные кубические блоки, пещеры, постройки, динамические правки и большая дальность. Smooth scalar-field terrain рассмотрен отдельной веткой; его алгоритмы не переносятся на block IDs автоматически.

**Состав:** 150 техник, 44 столбца основной XLSX-матрицы, 11 архитектур LOD, 3 согласованных engine pipelines, 10 независимых рейтингов, 8 фаз roadmap, 18 сценариев, 30 проверок и 68 первичных источников. Дополнительно приложен воспроизводимый Python-тест корректности базовых meshing-операций.

## 1. Результат исследования и границы уверенности

Наиболее практичная отправная точка — **разреженное внешнее индексирование, плотные локальные секции, удаление внутренних граней, mesher по сроку жизни геометрии, компактные GPU records, общие буферы и ограниченные асинхронные очереди**. Для действительно большой дальности к этому добавляется **иерархия данных и укрупняющихся chunks**, а не только менее детальный меш внутри прежних маленьких чанков. Это инженерный синтез, а не описание одного «идеального» существующего движка. Компоненты подтверждаются Voxy, Voxel Tools, Sector’s Edge и Vulkan-практиками. [S03](#s03) [S04](#s04) [S06](#s06) [S10](#s10) [S21](#s21) [S31](#s31)

Не существует одного лучшего алгоритма, если одновременно оптимизировать CPU work, CPU critical path, GPU time, bytes, edit latency и качество картинки. Ключевой вопрос: **какую работу система вообще может не выполнять, не нарушая принятый visual/gameplay contract?** Например, greedy уменьшает геометрию, но может увеличить rebuild latency; бюджет загрузки уменьшает spikes, но повышает время ожидания результата; GPU culling снимает CPU work, но добавляет compute и barriers. [S01](#s01) [S04](#s04) [S06](#s06) [S37](#s37)

### Что в исследовании является доказательством

**CODE / ENGINE / API** означает, что механизм можно проследить в реализации или контракте API. Это не автоматически controlled benchmark. **PUBLISHED BENCH** — опубликованное авторами измерение с указанной областью; здесь оно не повторялось на той же машине. **PAPER / RESEARCH** — первичная исследовательская работа или авторский материал. **SYNTHESIS** — предложенная архитектура/политика на основе проверенных компонентов; не утверждается, что какой-либо источник реализует её целиком.

**HIGH / MEDIUM / LOW** относится к обоснованности механизма и рекомендаций в указанной области. Это не вероятность получить определённый процент ускорения. Даже HIGH не означает «внедрять независимо от профиля». Hardware-dependent методы имеют дополнительные ограничения. Исторические источники используются для устойчивых алгоритмических идей; старые GPU/API детали не выдаются за современный оптимум.

Здесь **не запускались реальные Minecraft renderers, GPU benchmarks, Vulkan/OpenGL sample suites и чужие meshing benchmarks**. Локально выполнены только 247 структурных тестов: independent scalar vs bitset hidden-face extraction и точное покрытие unit faces greedy-прямоугольниками. Не проверялись AO, прозрачность, неполные модели блоков, shader interpolation, LOD seams, GPU synchronization и производительность. Все эти проверки вынесены в план тестов.

Некоторые материалы недоступны целиком: большой Nanite SIGGRAPH PDF не был прочитан, поэтому его авторская страница подтверждает только общий production pipeline; для конкретных свойств использована доступная документация **UE5.4**, явно как зафиксированная историческая версия, не current support matrix. Для DDA использована авторская инженерная реализация, а не недоступный оригинальный PDF. Для meshlet compression использован research abstract, без переноса опубликованных чисел. [S62](#s62) [S63](#s63) [S64](#s64) [S65](#s65)

## 2. Основные выводы: что делать и чего не делать

1. **Сначала удалять лишнюю работу, потом ускорять оставшуюся.** Empty/uniform fast paths, dirty-set coalescing, отмена obsolete jobs и range rejection часто полезнее смены структуры всего мира. Их выгода зависит от доли исключённой работы, а не от модного названия. [S06](#s06) [S19](#s19) [S49](#s49)
2. **Не объединять storage chunk, meshing unit и GPU allocation region в один размер.** Малый edit unit и большой GPU arena совместимы. Large buffer не означает один неделимый visibility object. [S06](#s06) [S22](#s22) [S31](#s31)
3. **Редактируемый block world обычно выигрывает от плотного hot массива внутри разреженного мира.** Pointer-rich octree на каждый voxel не является обязательным шагом к большой дальности. GPU-friendly sparse trees нужны для своих traversal/residency задач. [S10](#s10) [S19](#s19) [S48](#s48)
4. **Greedy — не минимальное edit latency по определению.** Для стабильных плоскостей ценна компактность; для разрушений — быстрый rebuild. Sector’s Edge даёт реальный контрпример приоритету максимального слияния. [S01](#s01) [S04](#s04)
5. **Binary meshing особенно силён вместе с поддерживаемой occupancy-маской.** Время её создания, snapshot, material checks и output всё равно входит в полный pipeline. [S03](#s03)
6. **Vertex pulling и indexing ортогональны.** Отказ от indexed reuse способен испортить сравнение. Упакованные quad records сильны по bytes, но shader ALU, attributes и hardware всё ещё имеют значение. [S03](#s03) [S47](#s47)
7. **Persistent mapping не отменяет synchronization.** Coherent memory не разрешает overwrite диапазона, который ещё читает GPU. [S23](#s23) [S50](#s50)
8. **MDI уменьшает API submission, не число GPU subdraws и не стоимость shading.** Если после MDI CPU submit дешёв, GPU-driven или parallel command recording могут не окупиться. [S21](#s21) [S30](#s30) [S37](#s37)
9. **Пещеры и открытый terrain требуют разной visibility стратегии.** Connectivity полезна при закрытой топологии; Hi-Z — когда действительно остаётся дорогая скрытая геометрия. [S09](#s09) [S35](#s35) [S37](#s37)
10. **LOD — это data, geometry, quality, residency и scheduling одновременно.** Fixed-footprint chunk LOD может снизить triangles и почти не решить metadata/IO/object-count bottleneck. [S10](#s10) [S11](#s11) [S17](#s17) [S53](#s53)
11. **Корректный resident cut важнее «загрузить все уровни».** Сохранять готовое покрытие обязательно; загружать всех детей и все intermediate payloads — часто лишняя работа. [S53](#s53)
12. **Transvoxel предназначен для согласованных smooth isosurfaces 2:1.** Blocky worlds требуют категориального reducer и собственной boundary semantics; skirts лишь маскируют часть артефактов. [S12](#s12) [S15](#s15) [S17](#s17) [S67](#s67)
13. **OR и AND дают разные доказательства.** «Где-то занято» не означает «весь объём непрозрачен» и не может автоматически служить solid occluder. Это прямой логический вывод из определений occupancy, согласованный с требованиями conservative occlusion. [S35](#s35) [S36](#s36)
14. **Память надо считать по всем lifetime слоям.** Visible meshes — только часть: queued/running snapshots, old meshes, GPU-retired allocations, transition payloads, caches и staging способны определять peak. [S06](#s06) [S31](#s31) [S53](#s53)
15. **Extreme не является обязательным финалом.** Mesh shaders, virtual geometry, SVO и SVDAG имеют рабочие реализации, но решают разные задачи. Для больших greedy-quads проблема микротреугольников уже может отсутствовать. [S20](#s20) [S25](#s25) [S46](#s46) [S65](#s65)

## 3. Карта решений по наблюдаемому bottleneck

| Симптом | Проверить первым | Следующий шаг | Не начинать автоматически с |
|---|---|---|---|
| Правка долго появляется, CPU занят | Повторные dirty jobs, copied snapshots, obsolete work, collider/light queue | Run/greedy A/B, microtiles, binary masks | GPU renderer rewrite |
| Средний FPS хороший, при полёте spikes | Allocation/free, main-thread publish, shader compilation, queue age | Arena retirement, budgets, pipeline warmup | Ещё worker threads |
| GPU vertex/geometry bound | Внутренние грани, compact vertices/quads, LOD | Direction groups, indexed reuse, visibility | Более сложного pixel shader |
| GPU fragment/shadow bound | Opaque ordering, прозрачность, shadow distance, material LOD | Hi-Z/prepass A/B, texture formats, far shading | Только уменьшения meshing time |
| CPU submission bound | Resource/state churn, compatible batching | Arenas + MDI + shared metadata | Mesh shaders до изменения submission |
| RAM растёт при движении | Queued snapshots, caches, retired data, leaks | Byte budgets, cancellation, admission, hot/cold storage | Только codec всего мира |
| Рост view radius ломает всё | Count selected chunks, generation и IO на far detail | Hierarchical chunks + direct coarse generation | Только low-poly variant прежних чанков |
| GPU простаивает при CPU bottleneck | Работа generation/meshing или command submission? | SIMD/queues/MDI; GPU meshing только с native GPU data | Readback-driven compute pipeline |

Таблица — инженерная диагностическая схема, а не численная гарантия. Основания: реальные separation/layout/queue cases в Voxel Tools, CPU/GPU API guidance, GPU-driven examples и LOD selection в Cesium. [S06](#s06) [S22](#s22) [S24](#s24) [S37](#s37) [S53](#s53)

### Рейтинги не должны подменять dependency graph

В XLSX есть отдельные поля **Applicable**, **Status**, **Priority**, **Phase**, **Dependencies** и **Effect/complexity score**. Последний — только screening среди уже применимых кандидатов. Он не учитывает автоматически все отрицательные эффекты и не может отменить correctness prerequisites.

Шесть gains оценены от 0 до 4: NONE, LOW, MEDIUM, HIGH, VERY HIGH. Потенциал условный: высокий GPU gain от Hi-Z означает возможность сэкономить много при сильной окклюзии, а не обещание на открытой равнине. Memory overhead и conflicts записаны текстом отдельно. Шкала реализации/debug1–5; объём кода — XS…XL по поверхности изменений. Число строк кода не выдумывается: готовый renderer framework и собственный backend требуют несопоставимых объёмов.

Скрининговая формула:

`score = 100 × weighted_gain / (4 × sum_weights) × confidence_factor / (1 + a×(implementation−1) + b×(debug−1)) × applicability`.

Веса и коэффициенты редактируются. Это **не проценты ускорения**, не физическая модель и не объективный научный рейтинг. Методики измерения и инварианты корректности имеют нулевой прямой gain, но высший приоритет. Также gains не складываются: если X уже убрал работу, Y больше нечего ускорять.

## 4. Модель затрат: считать работу, память и задержку отдельно

### 4.1 Кадр и pipeline

Для перекрывающихся CPU/GPU стадий steady-state frame time грубо ограничен максимумом critical-path CPU time, GPU time и presentation budget, а не их арифметической суммой. Это модель для reasoning, не точное уравнение scheduler. Меньше суммарного CPU work может повысить throughput jobs, но не FPS, если main thread или GPU остались bottleneck. И наоборот, удаление одного sync wait способно заметно сократить кадр почти без изменения общего объёма вычислений. Контракты и рекомендации по barriers/waits подтверждают необходимость такого разделения. [S24](#s24) [S26](#s26) [S29](#s29)

Для потока обновлений следует отдельно мерить:

`edit → dirty queue → snapshot → generation → meshing → waiting upload → GPU ready → published → visible`.

Также нужны возраст oldest job, распределение queue latency, fraction cancelled/stale work, copied bytes, allocated bytes, bandwidth, count visible candidates после каждого cull, и время отдельных passes. p50 недостаточен: stutter определяется хвостом и распределением indivisible tasks. Voxel Tools документирует как main-thread бюджеты, так и реальные задержки создания/освобождения ресурсов и colliders. [S06](#s06)

Если поток demand `λ` jobs/s превышает service capacity `μ` самой медленной последовательной стадии, backlog растёт. Bounded queue ограничивает память, но не создаёт пропускную способность: нужно отменять work, снижать качество/радиус/частоту или увеличивать capacity. При связанной единице работы `μpipeline ≤ min(μgen, μmesh, μupload)`; при heterogeneous jobs rates в штуках могут вводить в заблуждение — нужны predicted cost/bytes. Это аналитическая queue модель; staged queues/admission применяются в реальных streaming системах. [S06](#s06) [S53](#s53)

### 4.2 Память и числа геометрии

Обозначим сторону секции `N`, unit exposed faces `F`, итоговые quads `Q`, bytes/vertex `V`, bytes/index `I`, число candidate chunks `C`, visible chunks `Cv`, уровни `L`, machine word bits `W`.

Для изолированного homogeneous solid cube: naive `6N³` faces, culled `6N²`, greedy `6` quads. Для `N=32`: `196608 → 6144 → 6`. Для чётного occupancy checkerboard половина voxels занята, все шесть faces каждой клетки открыты: `F=Q=3N³`; при 32³ это 98304. Для полностью заполненного cube с шахматными материалами visible6144 faces остаются 6144 quads, если materials не сливаются. Эти аналитические counts проверены локальным script; они не являются FPS multipliers. [S01](#s01) [S02](#s02)

Для обычного quad `nonindexed=6QV`; `indexed=4QV+6QI`. Без shared template индексы экономят bytes только при `2V>6I`. При `V=4`, `I=2` получается 24B против 28B. Shared template может амортизировать storage индексов на много мешей, но GPU всё равно их читает. Packed quad storage `Qq+side_tables` меняет модель: Binary Greedy использует конкретный 8B record, но world origin, materials, lighting и команды живут отдельно. [S03](#s03) [S04](#s04)

Raw occupancy требует `N³/8` bytes. Если массив voxel IDs содержит 16-bit значения,32³ payload —65536B, occupancy —4096B; это без света, metadata, allocator alignment и masks. Одно-cell halo увеличивает raw snapshot на `((N+2)/N)³−1`: около 42.4% при 16³,19.9% при 32³,9.7% при 64³. Это собственный геометрический расчёт. Экономия случайных соседних обращений должна окупить копирование и эту память.

### 4.3 Гранулярность и Amdahl-style эффект

Удвоение N уменьшает число секций в фиксированном объёме примерно в 8раз и в фиксированной 2D покрываемой площади примерно в 4раза. Но полный meshing scan растёт какN³; локальная правка начинает затрагивать более крупный output. Halo относительно основного объёма дешевеет; frustum становится грубее; fragment overdraw не обязан улучшаться. Поэтому нет универсального «идеального 32³». Практически полезнее замерить 16/32/64 при одном quality/radius и **развязать** data section, dirty tile и GPU arena. [S06](#s06) [S22](#s22)

## 5. World representation, compression и locality

### 5.1 Рекомендуемое разделение слоёв

**Authoritative world data** содержит постоянные блоки/правки и не зависит от существования GPU. **Hot representation** предназначено для быстро читаемых массивов и workers. **Derived mesh/LOD cache** можно восстановить и инвалидировать. **GPU resident resources** имеют собственный asynchronous lifetime. Смешение этих слоёв превращает смену камеры, codec или renderer в дорогое изменение всей системы. Это архитектурная рекомендация, поддержанная отдельными практиками section storage, snapshots, caches и residency. [S06](#s06) [S10](#s10) [S53](#s53)

На горячем пути предпочтительнее один lookup section, затем прямой scan с известными strides, а не hash/tree lookup на каждый voxel. Выбор X/Y/Z order зависит от основного прохода: Voxel Tools, например, документирует ZXY layout с contiguous Y. Это не требование всем движкам выбрать Y: требование — согласовать loops с фактической памятью. [S06](#s06)

**EMPTY / UNIFORM / PALETTE / DENSE** — полезный набор состояний. EMPTY пропускает meshing. UNIFORM не требуетN³ одинаковых IDs, но solid section может иметь видимые внешние faces. Palette может резко сократить bytes, однако рост числа materials требует repack или перехода к direct storage. В Prismarine видны конкретные single/indirect/direct variants; поиск значения в palette там не является автоматически O(1). [S19](#s19) [S68](#s68)

Сжатые cold данные декодировать в bounded число hot snapshots. Не держать raw копию на каждую ожидающую задачу. Hysteresis между hot/cold и palette widths нужен, когда последовательность правок вызывает повторные repacks. Рекомендация hysteresis — синтез по стоимости преобразований, а не готовый универсальный порог. [S06](#s06) [S68](#s68)

### 5.2 Где RLE, Morton, SoA и sparse trees помогают

RLE подходит протяжённым одинаковым колоннам/полосам; худший noisy pattern создаёт много коротких runs. Palette — более предсказуемая compact residency, но плохо выбранный packed hot access тоже может стоить CPU. LZ4/Zstd уместны для cold IO; нельзя считать ZIP-подобный codec GPU-native representation. Decode, checksum, disk latency и peak staging входят в сравнение. [S03](#s03) [S59](#s59) [S60](#s60) [S68](#s68)

SoA полезен, когда meshing читает ID/occupancy, lighting — другие channels, а GPU — компактный derived mesh. Когда почти каждая операция читает все свойства одного voxel, AoS или небольшой AoSoA могут быть лучше. Morton/swizzling улучшает некоторые spatial neighborhoods, но полный последовательный scan уже обладает хорошей locality, и bit-interleave/address arithmetic могут перевесить. Microtiles — промежуточная альтернатива, которую также надо измерять. [S06](#s06) [S55](#s55)

Pointerless sparse trees вроде NanoVDB предназначены для своих задач переносимости и traversal. Они не доказывают, что часто редактируемый Minecraft hot chunk следует хранить так же. SVO и DAG стоит оценивать по bytes/active voxel, steps/ray, cache misses, build/edit latency и real shading, а не только по степени сжатия пустоты. [S19](#s19) [S20](#s20) [S48](#s48)

## 6. Meshing: механизм и практический выбор

### 6.1 Hidden-face elimination и семантика блоков

Базовая opaque cube грань видима, если сосед не закрывает её соответствующую часть. Для unit opaque cubes проверка проста. Для partial models, cutout foliage, glass, water и различающихся transparent materials решение не равно `neighbor != air`. Нужно определить **coverage**, material/interface semantics и render pass. Face-coverage LUTs могут сделать это дешёвым, но неверный LUT делает culling некорректным. [S07](#s07)

Bitset выражение `occupied & ~neighbor_occupied` вычисляет много независимых предикатов за word operation. Поддержанная occupancy-маска может обслуживать meshing, summaries и traversal. Но материал, AO, output allocation и model flags не исчезают. Худший случай binary greedy всё ещё выпускаетΘ(N³) quads; masks лишь снижают часть scalar work. [S03](#s03)

### 6.2 Greedy, runs, monotone и двухступенчатый meshing

| Mesher | Главное достоинство | Цена | Когда выбирать |
|---|---|---|---|
| Culled unit faces | Простая reference-корректность и дешёвый control flow | Большой output | Baseline, быстрый initial mesh, pathological geometry |
| Runs / strips | Простой linear merge, низкая rebuild latency | Больше quads на 2D плоскостях | Много разрушений и short-lived meshes |
| Greedy rectangles | Компактные плоские поверхности | Merge rules, scan/output и потеря incremental locality | Статичные/стабильные opaque surfaces |
| Binary greedy | Word-parallel masks и compact output | Occupancy maintenance, ограничения формата/models | CPU-bound blocky meshing после базовых улучшений |
| Monotone | Может выгодно уменьшить vertices для определённой topology | Другой decomposition/triangulation cost | A/B alternative, не универсальная замена greedy |
| Fast now + quality later | Быстрее initial visible result | Две работы и потенциальный backlog | Когда spare CPU и достаточный срок стабильности |

Основания сравнения — исходные 0fps материалы, Sector’s Edge и Binary Greedy implementation; никакой mesher не объявляется победителем по всем метрикам. [S01](#s01) [S02](#s02) [S03](#s03) [S04](#s04)

**Правило выбора:** измерять `snapshot+mask maintenance+meshing+allocation+upload+publish`, отдельно показывая время самого алгоритма. МинимумQ интересен только если выгода от последующего хранения/рисования окупает build cost в течение срока жизни mesh. При редких edits качественный greedy может окупаться тысячи кадров; при непрерывном взрыве его второй pass следует отменить.

### 6.3 Merge key — это не просто material ID

Возможный packed key включает face direction, pass, material/texture layer, orientation/UV phase, face coverage, AO/light compatibility и признаки special rendering. Но совпадение дискретного key — только необходимое условие: после удаления внутренних vertices должна оставаться допустимой интерполяция shader inputs. Нельзя слить грани с отличающейся внутренней световой функцией и заявить, что картинка сохранена только потому, что углы совпали. AO patterns и triangulation diagonal требуют отдельной проверки. [S02](#s02) [S40](#s40)

Хранение света независимо от geometry снимает часть merge restrictions и глобальных remeshes, но добавляет GPU fetch, память и filtering semantics. Это tradeoff CPU against GPU bandwidth, а не бесплатная победа. Sky/block компоненты позволяют менять общий sky intensity uniform без изменения каждого меша; изменения светопереноса всё равно нуждаются в propagation. [S42](#s42)

### 6.4 Incremental update не всегда локален по output

Изменение одного voxel имеет локальный geometric dependency stencil, однако optimal/greedy разбиение большого plane может перестроиться далеко от места правки. Variable-length output меняет offsets. Поэтому «upload только изменившихся 6faces» не является общим свойством greedy renderer.

Практичные варианты — rebuild небольшого mesh tile, либо rebuild целой секции с relocate+swap в arena. Exact local patching имеет смысл, когда прежний topology stable и fixed slots либо компактный allocator реально выигрывают. Небольшой дополнительный Q от tile boundaries может быть приемлемой ценой за p99 latency. Эта рекомендация — вывод из locality/output модели и tradeoff размеров, а не универсальный benchmark. [S01](#s01) [S06](#s06)

## 7. Jobs, caches и lifetime: не дать системе работать против себя

### 7.1 Базовая state machine

Рекомендуемая модель: `unloaded → data_ready → queued → running → cpu_mesh_ready → upload_pending → gpu_ready → published → retired`. Отдельно существуют desired world version, job generation token, versions соседних halo данных и independent lighting/physics readiness. Это синтез: реальная реализация может хранить несколько флагов вместо enum, но не должна смешивать эти значения. Staged worker/main-thread loading и отдельные renderable states существуют в Cesium. [S53](#s53)

Одна dirty section — не более одной pending задачи данного типа/целевой версии; новые edits coalesce. При старте job — короткая consistent read transaction и snapshot в worker-local storage. Во время длинных стадий проверять cancel token с coarse granularity. Перед publish снова сравнить dependency versions. Cancel и stale-result rejection решают разные проблемы: первое экономит оставшуюся работу, второе защищает корректность. [S06](#s06) [S53](#s53)

Нельзя безусловно захватывать 27 соседних mutexes в случайном порядке. Нужно определить lock order, spatial read transaction, copy-on-write или другие безопасные ownership rules. Voxel Tools описывает переход к spatial locks, а также риск накопления preemptive copies; конкретную стратегию выбирать по своему workload. [S06](#s06)

### 7.2 Ключ derived cache

Концептуальный ключ:

`(world/region identity, level, coordinates, data version, relevant neighbor versions, generator version, mesher version, material/coverage schema, lighting representation version, vertex/codec format)`.

Включать только реальные зависимости. Когда light хранится отдельно, изменение shader-time sun intensity не должно инвалидировать geometry key. Когда baked AO влияет на merge, соседние occupancy зависимости обязательны. Disk cache — derived, не authoritative world; при неизвестном schema безопаснее регенерация, чем использование потенциально неверного payload. Это инженерная рекомендация по dependency completeness; неизбежность связанных lifetime/transforms видно в async terrain и streaming системах. [S06](#s06) [S53](#s53)

LRU считать в bytes, а не chunks. Parent/root fallback и resident transition dependencies иногда pinning; чтобы pinning не пробил весь budget, нужны admission/quality policies. Cost-aware eviction может удержать дорогой regeneration и выбросить дешёвый пустой coarse block, но усложнять его имеет смысл только после простого byte-LRU. Prefetch расстояние можно начать с `speed × measured pipeline latency + margin`; резкий поворот/teleport показывает предел этой эвристики. [S53](#s53)

### 7.3 Математика преподсчёта

Если построение стоит `Cb`, прямое использование `Cd`, lookup `Cl`, то при неизменяемом результате кэш начинает экономить время после `N > Cb/(Cd−Cl)`, если `Cd>Cl`. Это прямое сравнение `N×Cd` и `Cb+N×Cl`. Добавить memory opportunity cost, bandwidth/cache misses, eviction и вероятность инвалидации. Для часто меняющегося результата N — число использований **до следующей инвалидации**, а не lifetime игры.

Сильные случаи:2D noise cache при 3D sampling, небольшие face/AO/LUT tables, repeated topology cases, immutable coarse meshes. Слабые: гигантская LUT с плохой locality, заранее все possible transitions с редко повторяющимися materials, кэш результата, который почти каждый кадр меняется. Range-based generator graph может не только переиспользовать вычисления, но и исключать целые ветви. [S49](#s49) [S61](#s61)

## 8. GPU buffers, индексы, batching и synchronization

### 8.1 Сначала bytes и resources

Хороший общий baseline: persistent GPU arenas с suballocation по lifetime/размеру, компактный mesh payload, маленькие shared section/material tables, staging batches и fence/timeline-based retirement. Объединять buffers можно без объединения visibility granularity: каждый mesh хранит offset/count/bounds, draw commands ссылаются на нужный диапазон. [S21](#s21) [S22](#s22) [S31](#s31)

Распределители по size classes/buddy/free list имеют разные internal/external fragmentation tradeoffs. Не стоит сразу строить perfect moving compactor: сначала считать total free bytes, largest free range, live/retired ratio, allocation failures и churn. Дефрагментация копирует live bytes, требует spare destination и обновления ссылок; VMA не исправляет сам пользовательские mesh offsets. [S31](#s31) [S51](#s51)

Ring подходит transient upload/commands; immutable resident meshes требуют другой allocator и retirement. Буфер освобождать после последнего GPU use, а не после удаления CPU mesh handle. Излишне длинное удержание «на всякий случай» тоже стоит VRAM и может вызвать pressure. [S23](#s23) [S31](#s31)

### 8.2 Persistent mapping и API barriers

Persistent mapping сокращает map/unmap overhead, но не отменяет ownership. CPU writes должны завершиться/стать видимыми до transfer/shader reads согласно API. Noncoherent memory требует корректного flush диапазона и alignment. CPU не пишет туда, где незавершённая GPU command ещё читает; precise fence/timeline bookkeeping предотвращает глобальный `waitIdle`. [S23](#s23) [S26](#s26) [S29](#s29) [S50](#s50)

На discrete GPU часто выгодны host staging → device-local payload. На UMA direct host-visible путь может избежать копии; но общий memory bandwidth, coherence и memory type flags всё равно важны. Нельзя объявлять системную память «почти VRAM» только из-за BAR/доступности mapping. [S50](#s50)

Async compute/transfer не гарантирует overlap: зависимость generation→mesh→draw, тот же memory bandwidth и resource barriers могут сериализовать работу. Сначала смотрят GPU timeline. Конкурентное выполнение двух bandwidth-bound jobs способно ухудшить обе задержки. Vendor performance guides важны именно как набор conditional constraints. [S24](#s24) [S26](#s26)

### 8.3 MDI, bindless, GPU-driven и mesh shaders

MDI меняет `O(Cv)` CPU API calls на `O(number of compatible batches)`, но GPU читает commands и обрабатывает прежние subdraws. Pipeline/material/texture state всё ещё определяет batch boundaries. Texture arrays могут решить большую часть material binding задачи проще bindless; массивы имеют ограничения на dimensions/format/layers. [S21](#s21) [S32](#s32) [S33](#s33)

GPU-driven culling убирает CPU visible-list construction и обеспечивает indirect commands без roundtrip. Но compute dispatch, bounds reads, compaction, barriers и command processing расходуют GPU budget. Если MDI уже сделал submit почти бесплатным, это может оказаться обменом свободного CPU на дефицитную GPU. [S37](#s37)

Prefix scan/subgroup compaction полезны при большом candidate list и contention: локально вычислить offsets, зарезервировать один общий span и записать плотный список. Work-efficient scan даётO(C) work; subgroup size/features нельзя жёстко предполагать одинаковыми на всех устройствах. Для маленького списка один atomic на item может быть проще и быстрее. [S52](#s52) [S56](#s56)

Mesh/task shaders дают управление amplification/culling/emission, но meshlet partition, task stage, registers/shared memory и limits стоят ресурсов. Для axis-aligned quads прямой vertex pulling уже может давать достаточный выигрыш меньшим кодом. GPU meshing особенно интересен, когда data уже GPU-resident и gameplay не требует немедленного readback. Compressed meshlet decode стоит отдельного prototype при bandwidth limit; после 8B quad format свободного выигрыша может быть мало. [S03](#s03) [S25](#s25) [S62](#s62)

## 9. Visibility: дешёвые доказательства до дорогих предположений

### 9.1 Уровни rejection

Порядок-кандидат: пустой summary → distance/LOD relevance → hierarchical frustum → cave connectivity/other coarse reject → optional occlusion → backface/direction groups → early depth. Порядок меняется по данным: портальный обход уже имеет собственные bounds/graph semantics. Не каждый stage должен существовать в каждой архитектуре. Sodium демонстрирует real connectivity traversal; Vulkan/GPU sources — другие stages. [S09](#s09) [S35](#s35) [S37](#s37)

Plane-mask inheritance — небольшая полезная структура: если parent полностью внутри frustum plane, потомки не проверяют эту плоскость снова. Это верно только при вложенных conservative bounds. Если shader displacement выводит child за parent bound, доказательство ломается. Bounds должны учитывать skirts, animation, geometry expansion и конкретный pass. Реальные проблемы внешних деформаций обсуждаются в issue Sodium; это контрпример безусловному reuse штатных chunk bounds. [S44](#s44)

Backface culling не эквивалентен удалению всей vertex work. Directional buckets могут дополнительно отвергнуть группу axis-aligned faces до vertex shading, но добавляют диапазоны/commands. Front-to-back помогает early depth для opaque; не сортировать blend тем же порядком и не ожидать одинакового эффекта при alpha discard или heavy transparency. [S03](#s03) [S35](#s35)

### 9.2 Правильный Hi-Z

Для normal-Z (near0, far1) conservative rejection прямоугольника использует **максимальную**, то есть наиболее далёкую, записанную depth по всем покрываемым texels. Если ближайшая возможная depth объекта глубже этого значения с нужным bias — весь объект закрыт. Background depth1 делает такой тест осторожным. Для reversed-Z (near1, far0) меняется порядок: pyramid **min**, background0, объект скрыт только если его ближайшая reversed-depth меньше regional minimum. Это вывод из порядка глубины; точная sampling/bias convention обязана совпадать с raster API. [S34](#s34) [S35](#s35) [S37](#s37)

Один случайный/центральный texel не представляет весь projected rectangle. Нужно выбрать mip/набор texels, которые консервативно покрывают весь rectangle, корректно обработать near-plane clipping, camera-inside-bounds и precision. Occludee bounds должны охватывать объект; occluder representation не должна выдумывать более толстую закрывающую поверхность. **OR-upsampled coarse solids нельзя автоматически использовать как accurate occluders.** [S35](#s35) [S36](#s36)

### 9.3 Temporal coherence без false hidden

Прошлая visibility — хороший predictor. Прошлая depth после телепорта, разрушенной стены или сместившегося occluder — не доказательство текущей закрытости. Безопасная политика должна консервативно перепроверять uncertain candidates, учитывать invalidation и camera cuts. Один вариант: сначала рисовать вероятно видимое, построить current Hi-Z, затем перепроверить отложенных и дорисовать. Это инженерная конструкция; конкретная выгода и correctness должны подтверждаться no-occlusion reference на adversarial camera paths. [S35](#s35) [S37](#s37)

Синхронное ожидание hardware occlusion query текущего кадра часто разрушает benefit. Delayed queries/предыдущие результаты имеют смысл лишь с безопасным fallback. Masked software occlusion — рабочий альтернативный CPU подход, но конкурирует с meshing за CPU. Важно для выбора зависимости: **Intel MaskedOcclusionCulling архивирован 7 сентября 2026; Intel больше не поддерживает этот репозиторий.** Алгоритм от этого не становится неверным, однако стоимость сопровождения переходит к пользователю/fork. [S35](#s35) [S36](#s36)

## 10. LOD: архитектурные развилки, ошибки и бесшовность

### 10.1 Почему LOD внутри прежнего чанка — только первый шаг

Independent chunk LOD оставляет fixed world footprint. Даже если каждый дальний меш состоит из нескольких quads, движку всё равно нужно адресовать, выбирать, учитывать, стримить и часто рисовать огромное число small chunks. На поверхности count растёт примерно сR², в заполненном объёме — сR³. MDI сокращает API overhead, но не число records и traversal candidates. Это аналитическое различие между geometry density и spatial metadata density. [S06](#s06) [S21](#s21)

В hierarchical chunks каждый уровень хранит примерно одинаковый resolution brick, но его world footprint удваивается по осям. Дальнюю область можно закрыть одним coarse node вместо множества fine. Sparse high-level metadata + dense bricks хорошо сочетают hierarchical rejection и простые локальные loops. Voxy даёт конкретные section/mip structures; Cesium — независимый пример error-driven traversal/residency. [S10](#s10) [S11](#s11) [S53](#s53)

Выбор дерева chunks не означает выбор дерева на каждый voxel. Октодерево — spatial organization; brick storage — physical layout; LOD selector — политика качества; raster/ray backend — алгоритм отрисовки. Эти решения связаны, но не тождественны.

### 10.2 Memory: три разных суммы

**Полная 3D mip-chain одного footprint:** `N³ + (N/2)³ + … < (8/7)N³`. Это только число density/voxel samples при указанной структуре. Meshes, materials, halos, temporary old/new и transition state сверху.

**Heightfield geometry clipmaps:** `O(Ln²)` samples, fixed grid footprints и toroidal updates. Если камера сдвигает окно на одну клетку, обновляется полосаO(n) per level, а не весьn². Скачок камеры может потребовать полного refill. Regular grid даёт простые morph/fix-up transitions. Но heightfield не выражает caves/overhangs. [S13](#s13) [S14](#s14)

**3D voxel clipmaps:** `O(Ln³)` для плотных окон, даже если шаг world-space растёт. При сдвиге `(dx,dy,dz)` на уровне число вошедших cells равно `n³−max(0,n−|dx|)max(0,n−|dy|)max(0,n−|dz|)`. При небольшом движении это slabs порядкаn²d; при телепорте — полный refill. Это собственное геометрическое обобщение toroidal reuse, а не benchmark3D реализации. Sparse bricks могут уменьшить фактическую память, но добавляют своё indexing/residency.

### 10.3 Screen-space error и его ограничения

При перспективной камере и small displacement вдали от near plane:

`e_px ≈ ε_world × H / (2 tan(FOV_y/2) × z)`.

ДляH1440, FOV70°, ε4 и z2000 получается примерно 2.06px. Это аналитический пример. В реальном selector z/дистанция выбирается по conservative bounding volume; камера внутри bounds требует refine/visible fallback. Для нескольких views используется самый строгий relevant error, а не среднее. Cesium документирует такую модель выбора. [S18](#s18) [S53](#s53)

Самое важное — **откуда ε**. Размер coarse voxel — удобная эвристика, но не автоматически строгий geometric/topology error после исчезновения тонкой арки. QEM минимизирует свой quadratic surrogate и тоже не выдаёт бесплатную global Hausdorff guarantee. Нужны отдельно geometry displacement, material/appearance error и retention policy для landmarks/thin structures. [S15](#s15) [S54](#s54)

Если имеется корректная метрика и ограничение `δi` между parent representation и представлением child, а у child известна ошибкаεi относительно исходного контента, то triangle inequality даёт безопасную конструкцию `εparent ≥ max_i(δi+εi)` для совместимых покрытий/сопоставлений. Просто взять максимум локальныхδ, игнорируя накопленную ошибку, недостаточно. Это аналитический bound; применимость зависит от определения метрики и соответствия областей. Важно не превращать необоснованный error number в опасное hierarchical acceptance. [S53](#s53) [S54](#s54)

### 10.4 Occupancy/material downsampling

Для 2×2×2 группы можно вычислять anyOccupied=OR, allOpaque=AND, material mode/priority, coverage, light summaries и feature flags отдельно. Эти значения отвечают на разные вопросы. Scalar material IDs нельзя усреднять как цвет. Dominant material полезен как appearance reduction, но может уничтожить мост/дверь/тонкую трубу; важные features иногда должны повышать LOD или храниться отдельным overlay. [S11](#s11) [S15](#s15)

Полезная амортизация: после локальной правки пересчитать parent summary; если весь relevant summary/error/material payload не изменился, вверх идти не нужно. Но это не освобождает от remeshing уже изменившегося ancestor: reducer path может бытьO(L), а полный build affected mesh levels —O(LN³). Нельзя рекламировать первое как стоимость всей операции.

### 10.5 Blocky seams: определить геометрию, а не приклеить универсальный алгоритм

Для full opaque axis-aligned blocks практически понятная модель — **граница объединения непересекающихся adaptive cells выбранного LOD cut**. На coarse/fine интерфейсе coarse face разбивается по более мелкой соседней lattice; для каждой общепринятой face patch выводится грань только там, где occupancy по сторонам различается, с правильной ориентацией. При 2:1 одной coarse face соответствуют четыре fine patches. Частичные blocks/transparency требуют расширенной coverage/material semantics.

Эта конструкция задаёт *какую поверхность* нужно рисовать. Она не является обещанием готового production stitcher и здесь не реализована/не проверена. Требуются единое integer world alignment, однозначный owner boundary patches, согласованные vertices на перпендикулярных границах/углах и triangulation policy: длинные greedy edges необходимо согласовать с более мелкими boundary vertices, если нужен conforming mesh. Edge/corner contacts могут быть non-manifold даже в обычном block world; это отдельная topology семантика.

Выигрыш модели — возможность проверять boundary output против reference union occupancy, а не лечить случайные cracks bias. Ограничение — резкие ступени, silhouette changes и потеря тонких features coarse representation остаются. Skirts могут скрыть raster gap, но не восстановят исчезнувшую пещеру; они могут закрыть вход, пересечь воду или дать неправильную тень. У Voxel Tools есть конкретный blocky skirt механизм, что подтверждает практичность компромисса, но не его эквивалентность exact stitch. [S67](#s67)

### 10.6 Smooth seams: другая задача

Для изоповерхности scalar field нужны согласованные sample locations, signs, extraction conventions и neighbor resolution2:1. Transvoxel добавляет transition cells; источник описывает 512raw cases/73 equivalence classes. Это локальное решение геометрической границы, не universal downsampling filter. [S12](#s12)

Усреднение field может менять число компонентов и уничтожать thin features, даже когда transition mesh непрерывен. Morphological filtering также меняет толщину/топологию. Нельзя одновременно заявлять «разрешение грубее», «любая topology сохранена», «ничего дополнительного не храним» и не предъявить специального доказательства/ограничения входа. Voxel Tools smooth terrain и 0fps filtering дают нужный контекст и предупреждения. [S15](#s15) [S17](#s17)

### 10.7 Popping, hysteresis, morph и streaming readiness — разные задачи

Hysteresis: refine при `e>τhigh`, coarsen при `e<τlow`, гдеτlow<τhigh. Он убирает oscillation около границы, но не устраняет appearance jump и не гарантирует готовность payload. Geomorph требует соответствия или согласованной sampling схемы; dither/crossfade временно рисует оба представления и может добавлять шум/overdraw. Geometry clipmaps имеют удобную regular-grid morph структуру; arbitrary blocky meshes её автоматически не получают. [S13](#s13)

В asynchronous renderer есть **desired cut** по качеству и **resident/renderable cut** по доступности. Последний должен сохранять корректное покрытие. Parent нельзя убирать раньше нужных ready children/seams; также нельзя выбрасывать готовых descendants, когда при отдалении ещё не готов coarse replacement. Cesium решает обе стороны, что важнее упрощённого правила «всегда ждём всех детей». [S53](#s53)

При этом **не обязательно загружать все невидимые siblings и каждый intermediate mesh**. Cesium прямо объясняет, почему такой blanket policy сильно увеличивает IO. Практическая рекомендация — transaction следующего выбранного покрытия и его dependencies, retaining last valid cut. Для новых областей при телепорте нужна отдельная политика: resident coarse root, prefetch coverage либо допустимые временные missing areas. Нельзя обещать отсутствие новых holes без таких данных. [S53](#s53)

### 10.8 Direct coarse generation и enormous distance

Если нужен target brick разрешенияN³ на уровнеl, не следует автоматически генерировать `(2^lN)³` fine samples, чтобы затем уменьшить их. Direct coarse generator, stored coarse hierarchy или cached derived LOD могут заменить эту работу. Но coarse generation должна учитывать deterministic filtering, low-frequency content и persistent edits. Просто убрать noise octaves недостаточно, если terrain topology/material assignments зависят от нелинейных thresholds/warps. [S13](#s13) [S49](#s49) [S61](#s61)

Для очень большого view radius часто дешевле **разные представления ближнего и дальнего мира**. Near3D поддерживает gameplay/строительство/пещеры; mid hierarchy сохраняет важный 3D content; outer heightfield/impostor разрешён только при соответствующем camera/gameplay contract. Это может дать больше, чем универсальная extreme voxel структура, но является явным упрощением задачи, а не точным сохранением всей геометрии. [S13](#s13) [S17](#s17)

Тени, lighting, textures, normal detail, collision и simulation должны иметь самостоятельные budgets. Far geometric LOD, который всё ещё участвует во всех full-detail shadow passes, способен оставить главный GPU bottleneck нетронутым. Shadow caching работает только при подходящей invalidation: движущийся солнце/light или deformation может уничтожить большую часть reuse. [S57](#s57)

## 11. Три архитектуры и их связь

### A. Простая высокопроизводительная

`world data → sparse map+dense sections → dirty set+versions → culled+run/greedy → bounded caches → arena upload → compact indexed vertices → CPU frustum/backface → optional distance LOD → batched rendering`.

Минимальный обязательный набор: EMPTY/UNIFORM, корректные faces, bulk edits, bounded queues, worker snapshots, compact output, conservative bounds, upload/free budgeting. Binary meshing, Hi-Z, bindless и mesh shaders не являются prerequisites. Data section и GPU region разделены, поэтому архитектура не блокирует рост кB. Выбор 16³/32³ — старт A/B, не фиксированная рекомендация.

Почему совместимо: простые массивы удобны CPU mesher; compact vertices уменьшают transfers; arena reuse снимает resource churn; небольшие sections сохраняют edit/visibility locality; отдельный cache lifetime позволяет удерживать старый mesh без сохранения всего task graph. Ожидаемая польза подтверждена на уровне компонентов, а не измерением этого полного pipeline. [S04](#s04) [S06](#s06) [S21](#s21) [S31](#s31)

### B. Продвинутая — рекомендуемая цель

`authoritative fine+edits → hierarchical dense bricks+summaries → versioned dirty DAG → binary/run meshing+boundary jobs → byte-budgeted data/mesh/LOD caches → ring+arenas → packed quads+indexed pulling+MDI → hierarchy/frustum/connectivity, optional Hi-Z → SSE+resident cut+hysteresis → pass/material/shadow LOD rendering`.

Для blocky full3D world это наиболее сбалансированная долгосрочная архитектура. Сначала фиксированные distance bands, затем error-driven selector. GPU compute visibility подключается только при большом списке candidates/измеренной выгоде. Не нужно выбирать C лишь потому, что дальность велика: coarse3D bricks и качественные budgets часто решают основной масштаб.

Почему совместимо: hierarchy сокращает число дальних объектов; dense brick mesher остаётся простым; retained occupancy полезна нескольким passes; versioned reducers делают cache keys точными; arena+MDI уменьшают submission; resident cut защищает streaming; per-pass far quality снижает остаточный fill/shadow cost. Реальные архитектуры подтверждают отдельные части, а комбинация — инженерный синтез. [S03](#s03) [S09](#s09) [S10](#s10) [S11](#s11) [S21](#s21) [S53](#s53)

### C. Extreme — отдельный backend budget

`fine hot world+sparse edits/direct coarse data → paged compressed far hierarchy → prioritized immutable generations → async mesh/cluster build → resident-root page cache → transfers/transcode → packed quads or compressed clusters → GPU traversal/compaction/current-depth occlusion → error+residency cut → virtual geometry rendering`.

Это не «включить все техники». Near dynamic geometry может оставаться CPU run/binary, far static — cluster compressed; GPU meshing нужен только там, где данные действительно GPU-native. Mesh shaders — опция target backend, не обязательная основа. Software raster microtriangles — ещё более узкая ветка, которая должна победить simple packed quads на ваших сценах. SVO/SVDAG/ray renderer — альтернативная специализация, а не обязательная добавка поверх paged raster architecture. [S20](#s20) [S25](#s25) [S46](#s46) [S62](#s62) [S65](#s65)

Почему совместимо: virtual pages ограничивают VRAM; resident roots дают fallback; GPU selector уменьшает CPU per-object work; exact generations и page IDs сохраняют lifetime; far quality снижает demands. Цена — loader feedback, overflow handling, resident metadata, page faults, complex synchronization и аппаратные fallback paths. Только сравнение полного pipeline на нескольких target devices оправдывает этот уровень разработки.

## 12. Dependency-aware порядок внедрения

**Phase0 — измерение.** Gate: reproducible scenes, CPU/GPU separation, quality fixed, p99, no correctness uncertainty. Без этого можно ускорить незаметную часть.

**Phase1 — удалить ненужную работу и spikes.** Hidden faces, summaries, dirty coalescing, bounded queues, snapshots-at-execution, baseline culling, time-of-day/light separation, shadow range. Gate: bounded memory/backlog и контролируемый edit latency.

**Phase2 — layout/sizing.** Профилировать contiguous traversal, hot/cold, palettes, scratch, workers, allocation. Gate: измеренные варианты granularity при одинаковом качестве. Не ставить Morton раньше обнаруженного locality bottleneck.

**Phase3 — meshing.** Сравнить run/greedy по whole update pipeline; затем binary, tiles и packing по bottleneck. Gate: material/AO/border correctness и worst-case output bounds, не только average μs.

**Phase4 — GPU submission/memory.** Arenas, ring transfer, MDI, metadata and exact barriers. Gate: no global waits, stable retirement, низкий CPU submit. Stop: если submit уже мал, не добавлять parallel command buffers без нового профиля.

**Phase5 — visibility.** Hierarchy/connectivity под тип мира; compute/Hi-Z только при net benefit. Gate: no false hidden на cuts/edits/near-plane и положительный полный CPU/GPU эффект. Open terrain может законно остановиться на frustum/front-to-back.

**Phase6 — LOD.** Начать с data contract и chosen geometry branch; hierarchical chunks, reducers, resident cut, seams, hysteresis, coarse generation и far quality. Gate: память/throughput/correctness сохраняются при росте radius и движении камеры. SSE использовать как строгий критерий лишь после определенияerror.

**Phase7 — extreme.** Отдельный prototype против уже сильногоB baseline. Gate: доказанное преимущество на полном кадре/latency/памяти при том же visual contract и target hardware. Красивый prototype, выигравший только synthetic triangles, не прошёл gate.

Этот порядок — рекомендуемая dependency-aware последовательность, не обязательная линейная разработка каждого ID. Например, conservative bounds нужны ещё в Phase1, а lighting/collision QoS развивается параллельно renderer. В XLSX детализированы prerequisites каждого ID; prerequisite graph проверен на отсутствие циклов. Synergies могут быть двусторонними и графом prerequisites не являются.

## 13. Что чаще всего не стоит сложности

**Полный SVO/DAG rewrite ради слова sparse.** Польза максимальна при подходящей occupancy/repetition и traversal workload; arbitrary materials/lighting/edits могут разрушить reuse. Editable DAG существуют, но не делают обновления автоматически дешевле dense chunks. [S20](#s20) [S46](#s46)

**Mesh shaders до профиля геометрии.** Не устраняют CPU generation и могут быть лишним layer поверх уже compact quads. [S03](#s03) [S25](#s25)

**Hi-Z в открытом мире без значимой окклюзии.** Пирамида/compute/barriers/prepass расходуют budget независимо от того, сколько удалось отбросить. [S35](#s35) [S37](#s37)

**Идеальный greedy для каждого промежуточного состояния.** При постоянном разрушении минимальный rebuild time важнее окончательногоQ. [S04](#s04)

**Точный локальный patch переменного greedy stream с дорогим allocator.** Иногда rebuild маленькой секции и atomic handle swap проще, быстрее и стабильнее. Это условная архитектурная рекомендация из модели output locality; её проверяет целевой workload, не общий slogan.

**Повсеместный bindless при одном наборе texture arrays.** Дополнительные lifetime/capability/descriptor concerns имеют смысл при настоящей material diversity/submission проблеме. [S32](#s32) [S33](#s33)

**Предподсчёт всех возможных данных.** Offline/runtime cache ценен лишь при reuse до invalidation. Большой LOD cache, не попадающий в budget, может ухудшить реальные load times. [S53](#s53)

**Все children до любого refinement.** Простое правило, но реальный Cesium counterexample показывает IO amplification. Correctness сохраняют выбранным resident coverage и dependencies, а не безусловной загрузкой всего дерева. [S53](#s53)

## 14. Как повторить и расширить проверку

В каталоге bundle есть `verify_voxel_algorithms.py`, `validation_summary.json` и `structural_counts.csv`. Команда:

```bash
python verify_voxel_algorithms.py --output validation
```

Требуется Python3.10+ и standard library. Seed фиксирован. Алгоритмы сравнивают exact oriented face/material maps, а не только количество примитивов: совпадение числа не доказывает правильную геометрию. Greedy output разворачивается обратно в unit faces и проверяется на отсутствие пропусков, дубликатов и смены материалов.

Для engine benchmark надо отдельно собрать cold-load, warm-stationary, destructive-edit, flythrough, teleport, cave, open horizon, material/AO checker, near/far LOD transitions, moving-sun и multi-view сценарии. Timing только release/production-equivalent build; profiler overhead и vsync фиксируются. Сравнивать при одинаковом output resolution/FOV/quality/world seed и отделять first-run shader/IO от steady state. Измерять несколько повторов и показывать dispersion, не лучшую единственную цифру. Это план эксперимента, а не утверждение о выполненных GPU замерах. [S06](#s06) [S39](#s39) [S47](#s47)

Ниже приведены полные таблицы выбора, архитектур, roadmap, доказательств и все 150 карточек. Идентификаторы стабильны между HTML, Markdown, JSON и XLSX.



## Приложение A. Dependency-aware roadmap

| Phase | Этап | Prerequisite | Technique IDs | Ожидаемая польза | Риск | Критерий перехода | Условие остановки |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | Измерение и correctness baseline | Рабочий renderer; одинаковые seed/camera/quality. | A01 A02 A06 J06 | Разделить CPU critical path, GPU passes, memory, throughput и edit p99. | Profiler/debug build/vsync и холодные caches искажают вывод. | Есть воспроизводимые p50/p95/p99, GPU timestamps без wait и counters всех стадий. | Не переходить к сложным оптимизациям без repeatable bottleneck. |
| 1 | Дешёвые крупные выигрыши | Phase0; понятна ownership world/render data. | A03 A04 B02 B08 C01 D01 D03 D04 D05 D06 D08 D10 D17 D18 F01 F03 F05 H03 H05 H09 H13 I01 | Убрать лишние грани/работу/копии; сгладить publish/free spikes; ограничить очередь. | Неверные dependency bounds, слишком жёсткий budget повышает latency. | Нет бесконечного backlog; CPU/GPU не ждут global idle; p99 укладывается в принятый budget. | Если целевые FPS/latency/view distance уже достигнуты, на этом можно остановиться. |
| 2 | Data layout и sizing | Phase1; замеры cache/allocator/memory доступны. | A05 B01 B03 B04 B05 B06 B09 B12 B15 C11 D07 D15 E15 I02 I03 I06 | Сократить bytes/voxel, allocations, random reads; подобрать granularity отдельно. | Palette repack, false sharing, halo/scratch memory peaks. | Проверены16³/32³/64³ или выбранный диапазон; измерен end-to-end update, не только mesh count. | Не внедрять Morton/SVO только ради теоретической локальности. |
| 3 | Mesher по сроку жизни геометрии | Phase2; scalar reference и merge contract. | B07 C02 C03 C04 C05 C07 C08 C10 C12 C15 H04 H06 H07 I04 I05 | Стабильное: compact greedy; разрушения: быстрые runs/tiles; затем binary при CPU bottleneck. | AO/material interpolation, worst-case checkerboard, edits на границе. | A/B полный pipeline на разных геометриях; нет false faces/holes; хороший mesh p99, bounded output. | Если уже GPU fragment-bound, следующий шаг — shading/visibility/LOD, не ещё один mesher. |
| 4 | GPU memory, upload и submission | Phase1 correctness; Phase2/3 stable output format; API-level profiling. | E01 E02 E03 E04 E05 E06 E08 E10 E14 E16 C09 C16 D12 | Меньше resource churn/API calls, компактный transfer, безопасные partial swaps. | Use-after-free in-flight buffers, noncoherent flush, defrag offset bugs. | Submission/upload overhead явно ниже budget, allocator stable under fly-through; GPU no starvation. | Если MDI уже снял CPU overhead, не добавлять parallel command recording/GPU-driven автоматически. |
| 5 | Visibility по типу мира | Phase4, conservative bounds F13; базовый frustum обязателен ещё в Phase1. | F02 F04 F06 F08 F09 F14 E07 E18 J09 | Пещеры: connectivity. Много candidates: hierarchy. Hi-Z/GPU compaction только когда отсекается дорогая работа. | False hidden при old depth/edits; extra prepass/compute может замедлить GPU. | Net GPU+CPU critical-path win > измерительный шум на целевом camera path; no missing geometry. | Open terrain может не окупать Hi-Z; это допустимый итог. |
| 6 | LOD architecture и residency | Стабильные data/versions/budgets; выбрана blocky или smooth ветка. | G01 G02 G03 G04 G05 G06 G07 G08 G11 G13 G20 G21 G22 G26 G30 G32; smooth: G12 G31 | Сократить не только triangles, но число секций, генерацию и resident fine data. | Seams, temporal readiness, потеря тонких объектов, recursive invalidation. | Fly/teleport/edit/seam tests; controlled coverage; latency/memory остаются bounded при росте radius. | Начать distance bands; SSE после корректного error contract. Не требовать всех промежуточных payloads. |
| 7 | Extreme только по конкретному пределу | Phase6 уже достигла измеренного архитектурного лимита; отдельный prototype/fallback. | G29 E12 E13 E17 J01 J02 J07 J08 | Virtual geometry, GPU decoding, специализированный ray/DAG backend как целевой качественный скачок. | Много кода, hardware limits, новый debug burden и новые узкие места. | Prototype выигрывает full frame/latency/memory при том же качестве на нескольких target GPUs. | Отклонить красивую технологию, если простой packed-quad baseline не побеждён. |


## Приложение B. Три согласованных pipeline

| Architecture | Цель и ограничения | Stage | Pipeline stage | Решение | Почему компоненты сочетаются | Technique IDs |
| --- | --- | --- | --- | --- | --- | --- |
| A · Simple | Минимальная сложность при хорошей скорости; не обещает огромную дальность без LOD. | 1 | World data | Integer world coords; sparse region map; dense sections с EMPTY/UNIFORM;16³/32³ — кандидаты для измерения. | Пустой мир бесплатнее, hot scan последователен. | B01 B02 B05 |
| A · Simple | Минимальная сложность при хорошей скорости; не обещает огромную дальность без LOD. | 2 | Representation | Хранить block IDs/light отдельно; compressed cold только при нужде; meshing size не привязан к GPU allocation region. | Можно менять granularity и backend без переписывания world state. | A03 A05 B06 |
| A · Simple | Минимальная сложность при хорошей скорости; не обещает огромную дальность без LOD. | 3 | Dirty tracking | Dirty set, neighbour stencil, monotonic versions; bounded priority queue; snapshot at execution. | Одна правка/взрыв не создаёт неограниченные redundant tasks и копии. | D01 D02 D03 D04 D06 |
| A · Simple | Минимальная сложность при хорошей скорости; не обещает огромную дальность без LOD. | 4 | Meshing | Culled faces + greedy для стабильного или runs для edit-heavy; packed integer vertices; scratch pool. | Обычный CPU код, понятный correctness reference; binary необязателен. | C01 C02 C03 C05 C08 C11 |
| A · Simple | Минимальная сложность при хорошей скорости; не обещает огромную дальность без LOD. | 5 | Cache | Live GPU mesh + временный old mesh; byte LRU для данных; disk derived cache только после IO profile. | Не платить за всё одновременно; invariant ready data отдельно от world truth. | D08 D09 D10 |
| A · Simple | Минимальная сложность при хорошей скорости; не обещает огромную дальность без LOD. | 6 | Upload | Shared GPU arenas; staging batches/ring с fences; bounded publish/free. | Мало GPU resources и нет unbounded main-thread burst. | E01 E02 E03 D05 |
| A · Simple | Минимальная сложность при хорошей скорости; не обещает огромную дальность без LOD. | 7 | GPU representation | Обычный indexed compact vertex layout + shared material texture arrays; optional packed quads later. | Широкий hardware target и простой debugger. | C10 H01 H03 |
| A · Simple | Минимальная сложность при хорошей скорости; не обещает огромную дальность без LOD. | 8 | Visibility | CPU AABB frustum, backface, opaque front-to-back; conservative per-pass bounds. | Самые дешёвые rejects до сложной occlusion. | F01 F03 F05 F13 |
| A · Simple | Минимальная сложность при хорошей скорости; не обещает огромную дальность без LOD. | 9 | LOD selection | Сначала no-LOD budget; при нужде2–3 distance variants как prototype с hysteresis и safe fallback. | Не тащить hierarchy complexity до настоящего radius bottleneck. | G03 G04 G05 G25 |
| A · Simple | Минимальная сложность при хорошей скорости; не обещает огромную дальность без LOD. | 10 | Rendering | Батчи по pass/material; MDI только при submission bottleneck; shadows отдельно ограничены. | Не включать весь far terrain во все дополнительные passes. | E04 E05 H09 |
| B · Advanced | Рекомендуемая цель для большого редактируемого3D мира и большой дальности. | 1 | World data | Sparse fine sections + persistent edits; cold compressed storage; coarse levels могут быть resident без fine. | LOD удешевляет весь data pipeline. | B01 B03 B04 G01 G20 |
| B · Advanced | Рекомендуемая цель для большого редактируемого3D мира и большой дальности. | 2 | Representation | Hierarchy of fixed-resolution dense bricks с растущим world footprint; summaries occupancy/error/material. | Снижает count far chunks, сохраняя быстрые local arrays. | G26 G07 B08 F12 |
| B · Advanced | Рекомендуемая цель для большого редактируемого3D мира и большой дальности. | 3 | Dirty tracking | DAG world/neighbor/light/reducer versions; coalesce jobs; priority screen error+distance+age; cooperative cancel. | No stale publish; near edits не блокируются far work. | D02 D03 D04 D17 D18 |
| B · Advanced | Рекомендуемая цель для большого редактируемого3D мира и большой дальности. | 4 | Meshing | Maintained occupancy + binary greedy для стабильных opaque blocks; runs/tiles near hot edits; seam jobs отдельные. | Выбор по geometry lifetime; не превращать весь мир в one-size mesher. | C04 C03 C07 G13 G30 |
| B · Advanced | Рекомендуемая цель для большого редактируемого3D мира и большой дальности. | 5 | Cache | Раздельные byte budgets data/CPUmesh/GPUmesh/LOD; fallback pinning; optional disk coarse cache. | Residency соответствует видимой error и цене восстановления. | D09 D10 D11 D12 G05 |
| B · Advanced | Рекомендуемая цель для большого редактируемого3D мира и большой дальности. | 6 | Upload | Suballocated arenas, staging ring, fence-based retirement; accurate barriers; memory path for target hardware. | CPU/GPU stages перекрываются без global idle. | E01 E02 E03 E08 E16 |
| B · Advanced | Рекомендуемая цель для большого редактируемого3D мира и большой дальности. | 7 | GPU representation | Packed quad records+indexed pulling or compact vertices; section metadata tables; MDI commands. | Мало geometry bytes/API calls; index reuse не потерян. | C09 C10 E04 E06 |
| B · Advanced | Рекомендуемая цель для большого редактируемого3D мира и большой дальности. | 8 | Visibility | CPU hierarchy/frustum и cave connectivity; compute/Hi-Z включать, только когда общий эффект положителен. | Не платить за occlusion в открытом мире без пользы. | F02 F06 E07 F08 F14 |
| B · Advanced | Рекомендуемая цель для большого редактируемого3D мира и большой дальности. | 9 | LOD selection | Desired cut по SSE/error+bands;2:1 balance; resident cut+seams готовятся транзакционно; quality feedback. | Стабильная картинка при streaming, no blanket all-child loading. | G02 G04 G05 G06 G11 G22 G30 G32 |
| B · Advanced | Рекомендуемая цель для большого редактируемого3D мира и большой дальности. | 10 | Rendering | MDI по opaque/cutout/blend; near/mid/far material и shadow policies; blocky transition или отдельная smooth branch. | Все стадии уменьшают дальнюю работу согласованно. | E04 H03 G21 H09 G13 |
| C · Extreme | Очень большие расстояния/наборы данных при высоком бюджете backend разработки. | 1 | World data | Fine authoritative hot region + persistent sparse edits; direct coarse procedural generation или offline hierarchy. | Не создавать/держать full fine world. | G20 G27 B12 D12 |
| C · Extreme | Очень большие расстояния/наборы данных при высоком бюджете backend разработки. | 2 | Representation | Dense near bricks + paged compressed far cluster hierarchy; resident roots и error metadata. | Полный world payload не обязан помещаться в VRAM. | G26 G29 G32 |
| C · Extreme | Очень большие расстояния/наборы данных при высоком бюджете backend разработки. | 3 | Dirty tracking | Versioned dependency graph; near updates priority; distant cluster rebuild lazy/batched; immutable published generations. | Локальные gameplay edits не заставляют перестраивать весь cluster tree немедленно. | D03 D14 D17 G30 |
| C · Extreme | Очень большие расстояния/наборы данных при высоком бюджете backend разработки. | 4 | Meshing | Near CPU binary/run mesher; far simplification/cluster build async; GPU meshing лишь для доказанно GPU-resident fields. | Не смешивать renderer throughput и latency authoritative gameplay. | C04 C03 G19 E13 |
| C · Extreme | Очень большие расстояния/наборы данных при высоком бюджете backend разработки. | 5 | Cache | Root pinned, bounded page cache+requests; cost-aware eviction; compressed disk/network; dual-resident refinement budget. | Faults не превращаются в missing geometry при существующем fallback. | G05 G29 D10 D11 C16 |
| C · Extreme | Очень большие расстояния/наборы данных при высоком бюджете backend разработки. | 6 | Upload | Page transfers/transcode pipeline; async copies; per-page fences/IDs; safe relocation and overflow fallback. | Работа ограничена нужными страницами и budget. | E02 E03 E08 E17 |
| C · Extreme | Очень большие расстояния/наборы данных при высоком бюджете backend разработки. | 7 | GPU representation | Compressed clusters or packed quads depending on content; mesh/task shaders optional with conventional path. | Не использовать дорогой codec/meshlet там, где8B quad уже дешевле. | E12 E17 C09 |
| C · Extreme | Очень большие расстояния/наборы данных при высоком бюджете backend разработки. | 8 | Visibility | GPU hierarchy walk / compaction; safe current-depth two-pass occlusion; feedback без CPU same-frame wait. | CPU не формирует тысячи individual visible draws. | E07 E18 F14 |
| C · Extreme | Очень большие расстояния/наборы данных при высоком бюджете backend разработки. | 9 | LOD selection | GPU desired selection bounded by error/residency; CPU handles requests; valid resident cut/transition generations. | LOD решает quality+availability вместе; root fallback не пропадает. | G02 G29 G30 G32 |
| C · Extreme | Очень большие расстояния/наборы данных при высоком бюджете backend разработки. | 10 | Rendering | Virtual geometry raster backend; far appearance simplification; optional microtriangle SW/HW branch только при соответствующем content. | SVO/DAG/ray-renderer — альтернативы, а не обязательная надстройка на этот pipeline. | J07 G21 G28 |


## Приложение C. Сравнение 11 архитектур LOD

| ID | Architecture | Целевая геометрия / масштаб | Technique IDs | Преимущество | Главная цена | Memory | Regeneration | Draw / object count | Seams | Selection | Topology / quality | Рекомендация | Confidence | Sources |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| L01 | Independent fixed-footprint chunk LOD | Blocky или smooth; умеренная дальность | G25 G03 G04 | Понятная grid address, локальные edits | Число чанков растёт с radius; много маленьких far objects | Variants sum зависит от mesh, не только voxel mips | Rebuild затронутого chunk/variants; высокая near edit locality | O(C_visible) subdraws; MDI снижает API calls, не C | Stitch/skirts на каждой mixed-level boundary | Bands → SSE; hysteresis | Caves сохраняются настолько, насколько reducer | Хороший первый LOD, не ultimate huge-distance architecture | MEDIUM–HIGH | S06 S17 S18 |
| L02 | Hierarchical chunks / dense bricks | Полный3D blocky world + большая дальность | G26 G07 G08 G30 | Сокращает count chunks, IO requests и triangles | Ancestors invalidation, residency cut, seams | O(resident bricks·N³)+hierarchy+fallback; regular shells logarithmic levels | Reducer O(L); remesh ancestors может O(LN³) | O(selected nodes) subdraws; хорошие hierarchical rejects | 2:1 balance + blocky boundary contract или smooth Transvoxel | SSE с error bound + memory quality controller | 3D topology возможна, но тонкие features reducer может потерять | Рекомендованная основа B для произвольного voxel world | HIGH architecture; implementation tradeoffs MEDIUM | S10 S11 S17 S53 |
| L03 | Adaptive octree down to individual voxels | Крайне разреженный объём, queries/ray traversal | J01 B13 | Не нужно хранить пустые ветви; adaptive space | Pointer chasing/branch divergence, сложные edits | O(active nodes); random dense world даёт большой overhead | Topology edits + compaction могут дороже dense brick update | Ray traversal вместо draws либо extraction selected nodes | Mesh seams требуют отдельного extraction contract | Octree depth + projected voxel size | Да, но визуальная ошибка coarse cells отдельна | Не default вместо sparse-map dense sections | MEDIUM conditional | S19 S20 S48 |
| L04 | Geometry clipmaps / heightfield | Дальний наружный terrain без навесов | G16 G20 | Регулярная fixed geometry, toroidal updates, predictability | Нельзя представить несколько поверхностей по одной вертикали | O(Ln²) height/normal windows; constant templates | Малый сдвиг O(n) entering texels/level; teleport O(Ln²) | O(L) fixed blocks/instanced patches до culling | Morph bands + canonical trim/fix-up grids | Ring distance / projected grid spacing | Нет: caves только отдельной3D системой | Лучшее simplification-of-problem при допустимом2.5D far | HIGH, historical implementation details | S13 S14 |
| L05 | 3D voxel clipmaps | Volume data вокруг камеры, регулярный streaming | G17 | Постоянный адресный шаблон и переиспользование entering slabs | N³ memory; diagonal moves/teleports costly; нужен mesher | O(Ln³), не8/7 одного уровня | Slabs≈O(n²d), teleport full-window refill | Mesh extracted separately; voxel clipmap сам не draw algorithm | Mixed-resolution extraction всё ещё требует seam solution | Level windows + hysteresis/admission | Да при объёмном представлении, occupancy filtering risks | Выбирать ради update regularity, не только красивого названия | MEDIUM | S13 S15 S17 |
| L06 | Mesh simplification / QEM LOD | Почти статичные surfaces, импортированные или cached meshes | G19 C14 C16 | Готовые codecs/simplifiers; сохраняет произвольную геометрию | Не снижает стоимость создания исходных fine voxels | LOD mesh chain плюс originals/build scratch; ratio topology-dependent | Edge collapse preprocess; edits часто требуют rebuild affected meshes | O(selected chunks/clusters); choose indexed/meshlet path | Lock borders или совместная cluster hierarchy; attrs seams | QEM surrogate + отдельно вычисленный screen error | Потенциально, но thin/topology constraints нужны | Хороший static/far derived layer, не замена data LOD | HIGH method / MEDIUM world transfer | S38 S54 S65 |
| L07 | Procedural regeneration at target LOD | Собственный terrain generator + edits overlay | G27 G20 I03 | Не создаёт миллиарды fine samples ради горизонта | Coarse/fine mismatch, lost edits, bandwidth noise aliasing | Target bricks + persistent sparse edit hierarchy | O(target samples)+overlay; edits may force ancestors | Как у underlying bricks/clipmap | Общие generator boundary samples и version contract | LOD-dependent signal bandwidth/error | Только если generator/reducer сохраняют relevant3D features | Очень сильный вариант при контроле генератора | MEDIUM correctness requires tests | S49 S61 S13 S15 |
| L08 | Impostor / far appearance field | Очень далёкие static объекты/острова/горизонт | G28 | Замена geometry/shading на небольшой видимый proxy | Параллакс, orbit, time-of-day, silhouettes, refraction | O(views×pixels×layers); может стать texture-bound | Bake/rebake дорог; cheap reuse при long lifetime | Один proxy/cluster; texture fetch instead geometry | Blend region, conservative depth/coverage; не exact topology | Projected size + angular validity | Внутри/вблизи не работает как3D replacement | Только outer zone с оговоренной visual contract | MEDIUM / application-specific | S63 S65 |
| L09 | Hybrid near3D / mid3D-LOD / outer2.5D | Игровая камера в основном у поверхности | G18 G16 G21 | Упрощает именно дальнюю задачу; общий бюджет можно удержать | Две системы и граница; полёт выявляет ограничения farfield | Сумма bounded near bricks + far grids/proxies | Near dirty jobs; far slow refresh / procedural rebuild | Небольшое число дальних patches; near standard | Cross-representation overlap mask/transition; shadows separate | Расстояние+screen error+ограничение камеры | Near yes, outer intentionally approximate | Часто лучше extreme universal3D, если gameplay позволяет | HIGH principle / MEDIUM integration | S13 S17 S53 |
| L10 | Paged cluster HLOD / virtual geometry | Огромные преимущественно статичные derived datasets | G29 J04 G32 | Fine-grained residency и GPU-selected clusters | Очень сложные loader/allocator/fallback/debug | Page budget+resident hierarchy+in-flight streams | Offline/async cluster build; dynamic near отдельно | GPU-driven indirect/mesh shaders; render work not just API count | Crack-free cluster boundaries должны быть построены согласованно | Monotone errors + resident cut + requests | Topology represented by source mesh, simplification policy needed | Extreme C после доказанного VRAM/metadata limit | MEDIUM for custom voxels | S65 S63 S38 |
| L11 | SVO/SVDAG ray-rendered LOD | Sparse repeated mostly-static volumes | J01 J02 | Сжатое occupancy дерево, rays вместо surface meshes | Traversal divergence, materials ломают sharing, edit complexity | Unique subtrees, worst no dedup, ray working set | Build/reduce/hash; editable DAG possible but specialized | Per-pixel traversal/rays, no conventional mesh draw count advantage metric | No triangle cracks, но LOD sampling/popping/filtering остаются | Projected voxel size / cone-ray footprint | Да, при соответствующем material/occupancy model | Альтернативный backend, не обязательное продолжение C | HIGH method / MEDIUM practical transfer | S20 S46 S48 |


## Приложение D. Сценарии выбора

| ID | Сценарий | Bottleneck | Внедрять сначала | Оговорка / следующий шаг | Счётчики |
| --- | --- | --- | --- | --- | --- |
| S01 | Частые локальные разрушения | CPU meshing + edit p99 | D01 D02 D17 C03 C07 | C02 quality stage только после покоя | Mesh bytes/frame, obsolete CPU-ms, collider p99 |
| S02 | Стабильные стены/строения | Geometry bytes + triangle/VS | C02 C05 C08 C09 | C13/C14 только A/B | Quads и GPU vertex time; fillrate может не измениться |
| S03 | Шахматная occupancy | Worst-case output | B07 C04 D04 D10 | Greedy не обязан что-либо сократить | Max output capacity, allocator overflow fallback |
| S04 | Разноцветные/AO-сложные поверхности | Merge restrictions | C05 H08 G08 | Не объединять по material ID alone | Image correctness, merge ratio by reason |
| S05 | Длинные пещеры | Hidden chunks | F06 F02 B07 | Hi-Z после portal culling может мало добавить | Visited graph ratio, net CPU+GPU |
| S06 | Открытый плоский мир | Distance/shadows/metadata | G26 G16 G21 H09 | F08 может замедлить | Radius scaling, shadow GPU time |
| S07 | Тысячи мелких visible draws | CPU submission | E01 E04 E05 E06 | E09 после MDI часто лишний | CPU submit time, draw command count отдельно от API calls |
| S08 | Нормальный средний FPS, spikes при полёте | Resource churn/main thread | D05 D06 E03 E01 D17 | Ещё threads не лечат освобождение GPU buffers | p99 retire/free, queued snapshots |
| S09 | VRAM мало, мир в основном статичен | Residency | C08 C09 H13 G20 D10 | J02/G29 только после simple budgets | Resident+retired+staging peaks, cache miss rate |
| S10 | Мощная GPU, слабый CPU | Generation/submission | D01 I03 I04 E04 | GPU meshing только без readback roundtrip | CPU critical path vs GPU slack |
| S11 | UMA/handheld/mobile target | Shared bandwidth | B05 C08 E16 H13 | Desktop assumptions о prepass/bindless не переносить | Total memory bandwidth, power/frame, frame p99 |
| S12 | Большой render distance и полный3D freefly | Object count+streaming | G26 G20 G27 G30 G22 | Heightfield far может нарушить gameplay expectations | Coverage quality в caves/underhang и teleport |
| S13 | Дальний горизонт только с поверхности | Far topology несущественна | G18 G16 G21 | Не нужна voxel octree на каждый far sample | Image error at allowed camera poses |
| S14 | Smooth caves и2:1 LOD | Seams/topology | G12 G31 G11 G30 | Blocky greedy не заменяет iso extraction | Boundary sign/morph/ambiguous case tests |
| S15 | Смена времени суток | Global remesh/cached shadows | H05 H06 H10 | Движущийся sun может инвалидировать shadow cache | Mesh rebuild count должен0 при одном коэффициенте |
| S16 | Прозрачная вода/стекло | Overdraw/order | H03 H11 H12 | OIT approximate; chunk order not exact | Order image tests, blend GPU bandwidth |
| S17 | Очень повторяющийся static voxel dataset | Memory structure | J02 B13 D16 | Random materials/light могут уничтожить dedup | Unique subtree ratio, edit cost, rays GPU |
| S18 | Много камер/тени/VR | Residency fairness/culling correctness | J09 G02 H09 D10 | Main-view visibility не может скрывать shadow caster | Per-view missing geometry, budget fairness |


## Приложение E. Опубликованные измерения и локальные проверки

| ID | Experiment | Workload / hardware | Результат | Интерпретация | Ограничение / воспроизведение | Sources | Evidence quality |
| --- | --- | --- | --- | --- | --- | --- | --- |
| B01 | Sector’s Edge initial optimization | 32³ chunks,807 chunks, single thread, map repeated3 times | Total4158→722ms; mean5.15→0.89ms | Смешанные улучшения алгоритма/layout; исторический hardware/software context | НЕ воспроизведён здесь; не сравнивать с62³ binary microbench | S04 | HIGH published / MEDIUM transfer |
| B02 | Sector’s Edge further optimization | Same family of workload; combined changes | Mean0.89→0.48ms | 46.1% reduction in time;1.85× throughput, not54% reduction | НЕ воспроизведён; нельзя приписать всё одной микрооптимизации | S05 | HIGH published / MEDIUM transfer |
| B03 | Binary Greedy v2 README | Ryzen3800X; max64³ incl neighbors, main function after occupancy preparation | Typical50–200μs; screenshot avg74μs single /108μs pool | Не включает подготовку occupancy внутри main function; AO/partial models coverage differs | НЕ воспроизведён; microbenchmark not full edit→visible pipeline | S03 | HIGH report / MEDIUM transfer |
| B04 | Kitware VTK pulling prototype | 11Jun2026; RTX A5000; driver580.159.04; nativeGL4.6 Linux;2M triangles/~1M shared vertices | GPU: nonindexed pulling0.31ms; indexed0.18ms; VBO/IBO0.19ms | ОднаGPU; shared indexed topology; voxel hard normals/AO have different reuse | НЕ воспроизведён; published test code available; no broad hardware claim | S47 | HIGH report / MEDIUM transfer |
| B05 | Local structural correctness | Python standard lib; seed20260915;240random+7structured volumes | 247/247 scalar-bitset equality;247/247 exact greedy coverage | Только opaque unit cubes; нет GPU, lighting, partial blocks, LOD seams | ВЫПОЛНЕНО; script and CSV included; это НЕ benchmark времени | LOCAL | HIGH within test scope |
| B06 | Solid32³ analytical count | All cubes same material, air outside, merge-compatible attrs | 196608 naive faces →6144 exposed unit faces →6quads | Output-size identity, NOT FPS ratio; fragment area similar | Аналитически выведено и подтверждено local structural test | LOCAL S01 | HIGH |
| B07 | Checker32³ analytical worst case | Alternating occupied/empty cells; all exposed opaque | 98304 faces →98304 greedy quads | No face merging possible; output allocator and GPU budget bound remain | Аналитически выведено и подтверждено local test | LOCAL S01 | HIGH |


## Приложение F. Критическая проверка главных тезисов

| ID | Тезис | Engine / code | Benchmark / cost model | Независимое основание | Контрпример | Confidence | Sources |
| --- | --- | --- | --- | --- | --- | --- | --- |
| C01 | Sparse outer index + dense hot bricks как default | Voxy WorldSection; Voxel Tools flat buffers | No controlled universal comparison; cost model/hash vs sequential access | OpenVDB/NanoVDB explain sparse alternatives | Крайне sparse immutable ray-volume может лучше служить tree | HIGH mechanism; recommendation conditional | S10 S06 S19 S48 |
| C02 | Greedy vs runs — разные оптимальные цели | Sector’s Edge; Binary Greedy | S04/S05/S03 benchmarks differ in scope, cannot directly compare | 0fps formulation and worst cases | Dynamic edits/AO/random materials weaken greedy benefit | HIGH | S01 S02 S03 S04 S05 |
| C03 | Bounded staged jobs решают stutter, не бесконечный demand | Voxel Tools; Cesium queues | Observed profiler cases in S06, no universal speedup | Queue stability λ<μ derived model | Soft per-frame budget не дробит indivisible long task | HIGH | S06 S53 |
| C04 | Compact format и pulling могут окупиться | Sector’s Edge/Binary Greedy | Kitware indexed-pulling single-GPU prototype | Index/vertex byte count derived separately | Pulling not always faster; private index overhead can exceed4-byte vertex duplication | MEDIUM transfer | S03 S04 S47 |
| C05 | Arenas/MDI уменьшают resource/API overhead | VMA; Vulkan MDI sample | Vendor samples are workload-specific | Khronos exact lifetime/barrier contracts | Уже дешёвый submit: compute-driven/parallelrecord may lose | HIGH mechanism | S21 S23 S24 S31 S50 |
| C06 | LOD должен сокращать данные и count объектов | Voxy hierarchy; Voxel Tools | No universal voxel viewdistance benchmark used | Clipmaps; Cesium screen-error selection | Fixed-footprint chunk LOD only reduces local mesh size | HIGH architecture | S10 S11 S13 S17 S53 |
| C07 | Сохранять resident coverage, не all-descendants payloads | Cesium Native ancestorMeetsSse/kicking | Документированный4tiles vs≈60 worst-case loading example; не hardware benchmark | State machine/selection documentation | Новая область при teleport нуждается в root/fallback residency | HIGH | S53 |
| C08 | Transvoxel не universal blocky seam fix | Voxel Tools smooth integration | No imported performance claims | Original author algorithm/tables2:1 | Несогласованное field filtering/topology не решается одними transition tables | HIGH scope | S12 S15 S17 S67 |
| C09 | Hi-Z требует conservative current visibility proof | Sodium bounds bugs; vkguide; Intel MOC | No user workload GPU benchmark | GPU Gems occlusion pipeline; bounds algebra | Old depth after camera cut/edit cannot prove hidden; open scene may not pay | HIGH correctness / MEDIUM payoff | S09 S35 S36 S37 S44 |
| C10 | Extreme geometry не default для blocky world | Nanite production hierarchy (pinned docs5.4) | No reproduced custom voxel comparison | SVO,editable DAG,meshlet research | Large packed greedy quads remove microtriangle bottleneck; dynamic updates expensive | MEDIUM | S20 S46 S62 S63 S65 |


## Приложение G. План верификации

| ID | Тест | Нагрузка / метод | Критерий | Execution status | Technique IDs |
| --- | --- | --- | --- | --- | --- |
| V01 | Scalar vs binary faces + halo | 247 seeded/structured unit-cube volumes | Exact oriented face+material equality;0 mismatches | ВЫПОЛНЕНО:247/247 | C01 C04 B09 |
| V02 | Greedy coverage equality | Развернуть quads в unit faces | Нет дубликатов/потерь/смены материала | ВЫПОЛНЕНО:247/247 | C02 C05 |
| V03 | Solid/checkerboard counts | 32³ и hollow16³ | Сверить analytical expected counts | ВЫПОЛНЕНО:7 сцен | C01 C02 |
| V04 | Face coverage для partial blocks | Ступени/заборы/двери/листва/water interfaces | Conservative correct occlusion, reference image | ТРЕБУЕТ ENGINE | C12 H03 |
| V05 | AO/light merge interpolation | Все локальные corner patterns и длинные quads | Image/reference field agreement, not only material equality | ТРЕБУЕТ ENGINE | C05 H04 H08 |
| V06 | Border edit invalidation | Interior/face/edge/corner edit + unloaded neighbor | Достаточный stencil, нет тотального remesh без причины | ТРЕБУЕТ ENGINE | D02 B09 |
| V07 | Stale jobs / ABA | Искусственно задержать старый job и повторно использовать section slot | Старый результат никогда не publish | ТРЕБУЕТ ENGINE | D03 D17 |
| V08 | Queue overload | Demand вдвое выше service в ограниченном интервале | Bounded bytes, latency metrics, graceful lower quality | ТРЕБУЕТ ENGINE | D04 D05 G22 |
| V09 | GPU allocator stress | Flythrough allocate/free/relocate while3 frames in-flight | No use-after-free; correct offsets; bytes accounting exact | ТРЕБУЕТ GPU | E01 E02 E03 |
| V10 | Noncoherent map / fences | Flush alignment, partial range overwrite, delayed completion | Validation clean + image stable; no global idle | ТРЕБУЕТ GPU | E02 E08 E16 |
| V11 | Greedy worst case capacity | Checker occupancy/material/noisy AO at max N | Allocation/command overflow fallback deterministic | ТРЕБУЕТ ENGINE | C04 C05 E13 |
| V12 | Frustum near-plane / displacement | Camera inside AABB; extreme FOV; WPO outside original bound | Ни одного false hidden | ТРЕБУЕТ GPU | F01 F13 |
| V13 | Hi-Z normal/reversed Z | Near crossing/background holes/thin wall | Correct mip reducer and full rectangle coverage | ТРЕБУЕТ GPU | F08 F12 |
| V14 | Temporal occlusion camera cut | Teleport,180°turn, remove wall, moving occluder | No visible holes vs no-occlusion reference | ТРЕБУЕТ GPU | F09 F14 |
| V15 | Portal connectivity | Open/close tunnel across section boundary; camera in solid | No false unreachable visible section; safe fallback | ТРЕБУЕТ ENGINE | F06 |
| V16 | LOD stationary threshold | Camera oscillates around refine boundary | Bounded switching count and stable error | ТРЕБУЕТ ENGINE | G04 |
| V17 | LOD transition permutations | Each face/edge/corner neighbor LOD orientation2:1 | No cracks, double faces, incorrect corner coverage | ТРЕБУЕТ ENGINE | G11 G12 G13 |
| V18 | LOD publication race | Parent/child/seam jobs complete out of order after edit | Valid resident cut every frame | ТРЕБУЕТ ENGINE | G05 G06 G30 |
| V19 | Thin features | One-voxel bridge/fence/tunnel/diagonal/waterfall | Documented retention/loss, not accidental disappearance | ТРЕБУЕТ ENGINE | G08 G09 G31 |
| V20 | Screen error | Resolution/FOV scale and camera within bounds | SSE consistent; bound vs heuristic explicitly labeled | ТРЕБУЕТ ENGINE | G02 G32 |
| V21 | Clipmap toroidal wrap | ±axis and diagonal moves, level stride, teleport | Enter slabs exact; stale cells never mapped to new coords | ТРЕБУЕТ ENGINE | G16 G17 |
| V22 | Procedural far/fine agreement | Same seed+generator versions across all levels with edits | Quantified geometric/material error; edits persistent | ТРЕБУЕТ ENGINE | G20 G27 |
| V23 | Cache version corruption | Change format/mesher/material/lighting rule | Old cache rejected or migrated; deterministic fallback | ТРЕБУЕТ ENGINE | D09 D12 G23 |
| V24 | Long flythrough memory | Camera never stops; return to old area; mixed active views | No monotonic leak; bounded live+retired+scratch+resident | ТРЕБУЕТ ENGINE | D10 E03 J09 |
| V25 | Warm/cold A/B | Disable vsync for timing; release build; fixed quality | GPU timestamps + CPU scopes; repeated confidence intervals | ТРЕБУЕТ GPU | A01 A02 |
| V26 | Hardware matrix | At least target dGPU vendors + intended UMA device | No performance/precision regression beyond budget | ТРЕБУЕТ HARDWARE | E12 E16 H13 |
| V27 | Shadows/transparency | Moving sun/observer; caster outside view; cyclic overlaps | Shadow cache correctness; documented alpha approximation | ТРЕБУЕТ GPU | H09 H10 H11 H12 |
| V28 | Generation bounds | Fine-sample blocks rejected by range/Lipschitz logic | False empty/full rejection exactly0 on test corpus | ТРЕБУЕТ ENGINE | I03 I08 |
| V29 | Packed arithmetic | All legal coordinate/light bit patterns; max indices | No overflow/carry between lanes; decode equality | ТРЕБУЕТ ENGINE | C08 C09 H07 |
| V30 | Multi-view quality and fairness | Disjoint cameras + shadow views + fast dominant player | No starvation; per-view SSE and independent shadow budget | ТРЕБУЕТ ENGINE | J09 G02 D18 |


## Приложение H. Десять независимых рейтингов

Ранги — инженерный выбор по указанному критерию. Это не общий benchmark leaderboard. Профилирование и корректность имеют нулевой прямой speedup, но предшествуют остальным работам.



### 01 · Максимальный эффект при подходящем bottleneck

| Rank | ID | Technique | Почему здесь | Confidence | Phase | Scale gate |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | C01 | Удаление внутренних граней | Наивные полные кубики: убирает внутреннюю поверхность. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 2 | G26 | Иерархия укрупняющихся chunks/bricks, не pointer на каждый voxel | Огромная дальность: сокращает число spatial objects, а не только triangles. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 3 | G20 | Не строить fine-world ради одного дальнего LOD | Не генерировать fine world ради far view. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 4 | G18 | Гибрид: полные 3D вблизи, упрощённая даль | Если допустима более бедная дальняя геометрия, меняет размер задачи. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 5 | D01 | Пакетные правки и dedup dirty-задач | Повторные правки одной секции: удалить повторные rebuilds. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 6 | I03 | Interval/range analysis для пропуска пустых блоков | Пропуск целого блока вместо полного sampling. | HIGH | 2 | Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог. |
| 7 | C02 | Greedy meshing прямоугольников | Большие стабильные одинаковые плоскости. | HIGH | 3 | Когда meshing/generation составляет заметную долю CPU critical path или edit latency. |
| 8 | F06 | Пещерный portal/connectivity culling | Закрытые caves: не обходить недостижимую область. | HIGH | 5 | Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб. |
| 9 | G21 | LOD материалов, света, теней и simulation отдельно | Не платить full shading/shadows/simulation за дальнюю геометрию. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |


### 02 · Эффект / сложность

| Rank | ID | Technique | Почему здесь | Confidence | Phase | Scale gate |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | C01 | Удаление внутренних граней | Наиболее сильный локальный шаг от наивного renderer. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 2 | B02 | Однородные EMPTY / UNIFORM секции | EMPTY/UNIFORM убирают данные и работу. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 3 | D01 | Пакетные правки и dedup dirty-задач | Coalesce edits до scheduling. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 4 | I01 | Кэш 2D noise/биомов вне вертикального цикла | Одно вычисление на xz вместо повторов по y. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 5 | B05 | Flat layout и порядок обхода по памяти | Следовать реальной памяти без смены модели мира. | HIGH | 2 | Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог. |
| 6 | C08 | Локальные целочисленные координаты и quantization | Не возить float3 и normals для регулярной lattice geometry. | HIGH | 3 | Когда meshing/generation составляет заметную долю CPU critical path или edit latency. |
| 7 | F01 | Frustum culling по AABB секций | Дешёвый консервативный reject. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 8 | H05 | Отдельные sky/block light и смена времени в shader | Смена суток не должна пересобирать все meshes. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 9 | G04 | Hysteresis и задержка переключения | Развести пороги refine/coarsen. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 10 | D06 | Snapshot при исполнении, не на всё будущее | Queued jobs не должны держать большие snapshots. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 11 | C11 | Переиспользование scratch и предвыделение вывода | Переиспользовать scratch и capacities. | HIGH | 2 | Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог. |


### 03 · Самые простые изменения

| Rank | ID | Technique | Почему здесь | Confidence | Phase | Scale gate |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | I01 | Кэш 2D noise/биомов вне вертикального цикла | Вынести независимые от y выражения. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 2 | I02 | Предвычисленные strides, координатные bases и LUT | Base/stride и loop invariant calculations. | HIGH | 2 | Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог. |
| 3 | F03 | Аппаратный back-face culling | Правильный backface state/winding. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 4 | F01 | Frustum culling по AABB секций | AABB-frustum early reject. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 5 | B02 | Однородные EMPTY / UNIFORM секции | Empty/uniform flag и fast paths. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 6 | D01 | Пакетные правки и dedup dirty-задач | Dirty-set вместо повторяющейся FIFO. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 7 | G03 | Distance bands — простой первый LOD | Distance bands как первый selector. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 8 | G04 | Hysteresis и задержка переключения | Два порога вместо одного. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |


### 04 · Алгоритмическая элегантность

| Rank | ID | Technique | Почему здесь | Confidence | Phase | Scale gate |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | F12 | Отдельные any-occupied и all-opaque сводки | Разные моноиды OR/AND для разных доказательств. | HIGH | 2 | Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог. |
| 2 | B07 | Occupancy bitsets, popcount и ctz | Машинное слово как64 независимых occupancy predicates. | HIGH | 3 | Когда meshing/generation составляет заметную долю CPU critical path или edit latency. |
| 3 | I08 | Аналитический sign/range bound по Lipschitz для пропуска блоков | Lipschitz bound доказывает отсутствие изоповерхности. | MEDIUM | 3 | Когда meshing/generation составляет заметную долю CPU critical path или edit latency. |
| 4 | G17 | 3D clipmap bricks и инкрементальные entering slabs | Тороидальный кэш обновляет только вошедшие slabs. | MEDIUM | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 5 | G07 | Пирамида 2×2×2 и инкрементальные dirty ancestors | Изменившийся reducer останавливает propagation, если значение не изменилось. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 6 | G32 | Монотонные bounds ошибки по иерархии | Triangle inequality даёт безопасную cumulative error hierarchy. | MEDIUM | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 7 | F02 | Иерархический culling и plane masks | Наследуем plane-mask: уже доказанное не проверять снова. | HIGH | 5 | Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб. |
| 8 | E18 | Prefix scan / subgroup ballot для compact visible lists | Prefix offsets заменяют contested atomic на каждый элемент. | HIGH | 5 | Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб. |
| 9 | G05 | Родитель остаётся до готовности покрытия детьми | Resident cut отделён от desired cut и loader tree. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |


### 05 · CPU / edit throughput

| Rank | ID | Technique | Почему здесь | Confidence | Phase | Scale gate |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | D01 | Пакетные правки и dedup dirty-задач | Не делать одинаковую работу несколько раз. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 2 | D17 | Кооперативная отмена устаревших jobs до завершения | Остановить obsolete work до конца. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 3 | I03 | Interval/range analysis для пропуска пустых блоков | Не вычислять гарантированно пустые/полные блоки. | HIGH | 2 | Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог. |
| 4 | B05 | Flat layout и порядок обхода по памяти | Последовательные memory reads. | HIGH | 2 | Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог. |
| 5 | C03 | Run-based / strip meshing | Дешёвый run mesher для разрушений. | HIGH | 3 | Когда meshing/generation составляет заметную долю CPU critical path или edit latency. |
| 6 | C04 | Binary greedy meshing | Bit-parallel meshing после поддерживаемых масок. | HIGH | 3 | Когда meshing/generation составляет заметную долю CPU critical path или edit latency. |
| 7 | E04 | Multi Draw Indirect для видимых диапазонов | Снизить CPU API submission. | HIGH | 4 | Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck. |
| 8 | D07 | Пулы workers без oversubscription | Параллелизм только до реального saturation. | HIGH | 2 | Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог. |
| 9 | H05 | Отдельные sky/block light и смена времени в shader | Убрать глобальный remesh при смене sky coefficient. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |


### 06 · GPU critical path

| Rank | ID | Technique | Почему здесь | Confidence | Phase | Scale gate |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | C01 | Удаление внутренних граней | Невидимая внутренняя геометрия не должна поступать на GPU. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 2 | G26 | Иерархия укрупняющихся chunks/bricks, не pointer на каждый voxel | Ограничить геометрию и количество далеких секций. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 3 | G21 | LOD материалов, света, теней и simulation отдельно | Снизить дальний shading/shadow cost. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 4 | F01 | Frustum culling по AABB секций | Убрать внеэкраные draws. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 5 | F05 | Opaque front-to-back и early depth | Early depth вместо дорогого overdraw. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 6 | C08 | Локальные целочисленные координаты и quantization | Снизить geometry fetch bandwidth. | HIGH | 3 | Когда meshing/generation составляет заметную долю CPU critical path или edit latency. |
| 7 | H13 | GPU-native texture block compression и корректные mip levels | Сжать texture working set. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 8 | F08 | Hi-Z occlusion с консервативными bounds | Только при большом реальном скрытом workload. | MEDIUM | 5 | Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб. |


### 07 · RAM / VRAM

| Rank | ID | Technique | Почему здесь | Confidence | Phase | Scale gate |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | B02 | Однородные EMPTY / UNIFORM секции | Не хранить N³ одинаковых значений. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 2 | B01 | Разреженная карта плотных секций | Не выделять отсутствующий world volume. | HIGH | 2 | Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог. |
| 3 | B03 | Локальная палитра и bit-packed индексы | Palette IDs вместо full material records. | HIGH | 2 | Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог. |
| 4 | D06 | Snapshot при исполнении, не на всё будущее | Не умножать snapshot на всю очередь. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 5 | C09 | Упакованные quad records и vertex pulling | Запись quad вместо размноженных вершин, с учетом side data. | MEDIUM | 4 | Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck. |
| 6 | G20 | Не строить fine-world ради одного дальнего LOD | Не держать fine world для дальнего вида. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 7 | D10 | Кэш ограничивать байтами, не числом чанков | Лимитировать все живые слои, включая retired/in-flight. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 8 | H13 | GPU-native texture block compression и корректные mip levels | Texture bytes часто превосходят geometry bytes. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 9 | B12 | Раздельное сжатие cold-данных и рабочей памяти | Cold IO и storage compression. | HIGH | 2 | Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог. |
| 10 | J02 | SVDAG / слияние одинаковых поддеревьев | Только при повторяющихся static subtrees, не универсально. | HIGH | 7 | Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype. |


### 08 · LOD correctness и эффективность

| Rank | ID | Technique | Почему здесь | Confidence | Phase | Scale gate |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | G01 | LOD данных, а не только упрощение готового меша | LOD начинается в данных. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 2 | G05 | Родитель остаётся до готовности покрытия детьми | Сохранить уже видимое корректное покрытие. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 3 | G30 | Транзакционная публикация LOD cut и совместимых seams | Публиковать совместимые cut/seams versions. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 4 | G04 | Hysteresis и задержка переключения | Не колебаться между уровнями. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 5 | G08 | Материалы LOD — категориальные данные | Категориальные материалы требуют reducer, не усреднения ID. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 6 | G02 | LOD по экранной ошибке, не только радиусу | Экранная ошибка вместо голого radius, когда есть metric. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 7 | G11 | Баланс соседних уровней 2:1 | Ограничить соседние ratios для transition scheme. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 8 | G20 | Не строить fine-world ради одного дальнего LOD | Генерировать нужную, не полную точность. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 9 | G12 | Transvoxel для scalar iso-surfaces | Для smooth2:1 — готовая transition методика, не для blocky. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |


### 09 · Огромная view distance

| Rank | ID | Technique | Почему здесь | Confidence | Phase | Scale gate |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | G26 | Иерархия укрупняющихся chunks/bricks, не pointer на каждый voxel | Укрупняющиеся chunks уменьшают spatial object count. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 2 | G27 | LOD-aware procedural generation + sparse overlay правок | Прямая coarse procedural generation c persistent edits. | MEDIUM | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 3 | G18 | Гибрид: полные 3D вблизи, упрощённая даль | Hybrid near/far при допустимой потере outer topology. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 4 | G21 | LOD материалов, света, теней и simulation отдельно | Дальний мир не равен дальним shadows/physics. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 5 | D12 | Дисковый кэш производных мешей/LOD | Повторно использовать готовую дальнюю структуру. | MEDIUM | 4 | Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck. |
| 6 | G22 | Адаптивный LOD по памяти и throughput | Адаптировать спрос к RAM/VRAM/throughput. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 7 | G16 | Geometry clipmaps для heightfield | Heightfield clipmaps, когда внешний мир действительно 2.5D. | HIGH | 6 | Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale. |
| 8 | G29 | Виртуальная геометрия: page table и demand residency | Pages только после исчерпания более простых residency budgets. | MEDIUM | 7 | Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype. |


### 10 · Что делать первым

| Rank | ID | Technique | Почему здесь | Confidence | Phase | Scale gate |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | A01 | Раздельные CPU/GPU таймеры и хвосты задержек | Понять critical path и хвост latency. | HIGH | 0 | Любой масштаб; до выбора архитектуры. |
| 2 | A02 | Воспроизводимые A/B-сцены и бюджет качества | Зафиксировать качество и воспроизводимый camera path. | HIGH | 0 | Любой масштаб; до выбора архитектуры. |
| 3 | A06 | Медленный эталон и проверки консервативности | Сохранить correctness reference. | HIGH | 0 | Любой масштаб; до выбора архитектуры. |
| 4 | A03 | Разделение данных мира, render cache и LOD | Разделить данные, задачи и GPU lifetime. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 5 | C01 | Удаление внутренних граней | Удалить внутренние грани. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 6 | D01 | Пакетные правки и dedup dirty-задач | Coalesce dirty edits. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 7 | D04 | Приоритетная ограниченная очередь и backpressure | Ограничить очередь и stale demand. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 8 | D06 | Snapshot при исполнении, не на всё будущее | Snapshots только для исполняемых jobs. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 9 | F01 | Frustum culling по AABB секций | Включить conservative frustum. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 10 | D05 | Бюджеты upload, publish и уничтожения за кадр | Бюджетировать publish/upload/free. | HIGH | 1 | Сразу при появлении соответствующего subsystem; нет обязательного порога чанков. |
| 11 | B05 | Flat layout и порядок обхода по памяти | Проверить порядок обхода до смены структуры. | HIGH | 2 | Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог. |


## Приложение I. Сводная матрица 150 техник

Gain/suitability: 0 NONE, 1 LOW, 2 MEDIUM, 3 HIGH, 4 VERY HIGH. Implementation/debug: 1 — мало, 5 — очень сложно. Все оценки условны. Для сортировки, весов, фильтров и всех 44 столбцов используйте XLSX; полные механизмы и ограничения приведены в карточках ниже.

| ID | Category | Technique | Phase | CPU | GPU | RAM | VRAM | BW | Latency | Impl | Debug | Dynamic | Static | LOD | Huge | Small | Confidence |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| A01 | Измерение и архитектура | Раздельные CPU/GPU таймеры и хвосты задержек | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 2 | 4 | 4 | 4 | 4 | 4 | HIGH |
| A02 | Измерение и архитектура | Воспроизводимые A/B-сцены и бюджет качества | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 2 | 4 | 4 | 4 | 4 | 4 | HIGH |
| A03 | Измерение и архитектура | Разделение данных мира, render cache и LOD | 1 | 3 | 2 | 2 | 2 | 3 | 3 | 2 | 3 | 4 | 4 | 4 | 4 | 2 | HIGH |
| A04 | Измерение и архитектура | Не обновлять невидимое и неизменившееся без причины | 1 | 4 | 2 | 2 | 2 | 3 | 4 | 1 | 2 | 4 | 4 | 2 | 4 | 3 | HIGH |
| A05 | Измерение и архитектура | Размеры хранения, meshing и draw-region отдельно | 2 | 3 | 3 | 2 | 3 | 3 | 3 | 2 | 3 | 4 | 4 | 3 | 4 | 3 | HIGH |
| A06 | Измерение и архитектура | Медленный эталон и проверки консервативности | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 2 | 3 | 4 | 4 | 4 | 4 | 4 | HIGH |
| B01 | Хранение и доступ к вокселам | Разреженная карта плотных секций | 2 | 3 | 3 | 4 | 4 | 3 | 3 | 2 | 2 | 4 | 4 | 4 | 4 | 4 | HIGH |
| B02 | Хранение и доступ к вокселам | Однородные EMPTY / UNIFORM секции | 1 | 3 | 2 | 4 | 4 | 3 | 3 | 1 | 2 | 4 | 4 | 4 | 4 | 4 | HIGH |
| B03 | Хранение и доступ к вокселам | Локальная палитра и bit-packed индексы | 2 | 0 | 0 | 4 | 4 | 3 | 2 | 2 | 3 | 3 | 4 | 4 | 4 | 2 | HIGH |
| B04 | Хранение и доступ к вокселам | Компактное хранение, распакованный hot snapshot | 2 | 3 | 2 | 4 | 3 | 2 | 3 | 2 | 3 | 4 | 4 | 4 | 4 | 2 | HIGH |
| B05 | Хранение и доступ к вокселам | Flat layout и порядок обхода по памяти | 2 | 3 | 0 | 0 | 0 | 2 | 0 | 1 | 1 | 4 | 4 | 4 | 4 | 4 | HIGH |
| B06 | Хранение и доступ к вокселам | Разделение горячих каналов: ID, light, flags | 2 | 3 | 2 | 2 | 2 | 2 | 2 | 2 | 2 | 4 | 4 | 4 | 4 | 3 | MEDIUM |
| B07 | Хранение и доступ к вокселам | Occupancy bitsets, popcount и ctz | 3 | 4 | 2 | 0 | 2 | 3 | 4 | 2 | 3 | 4 | 4 | 4 | 4 | 3 | HIGH |
| B08 | Хранение и доступ к вокселам | Сводки min/max, count и bounds занятости | 1 | 3 | 2 | 3 | 3 | 3 | 3 | 1 | 2 | 4 | 4 | 4 | 4 | 3 | HIGH |
| B09 | Хранение и доступ к вокселам | Halo/apron для соседних данных | 3 | 3 | 0 | 0 | 0 | 0 | 2 | 2 | 3 | 4 | 4 | 4 | 4 | 3 | HIGH |
| B10 | Хранение и доступ к вокселам | RLE / интервалы для слоистых колонок | 2 | 2 | 1 | 3 | 4 | 2 | 2 | 3 | 3 | 2 | 4 | 4 | 3 | 1 | MEDIUM |
| B11 | Хранение и доступ к вокселам | Morton/Z-order — измеряемая альтернатива | 2 | 2 | 2 | 0 | 1 | 2 | 0 | 3 | 3 | 3 | 3 | 3 | 3 | 1 | MEDIUM |
| B12 | Хранение и доступ к вокселам | Раздельное сжатие cold-данных и рабочей памяти | 2 | 0 | 0 | 2 | 4 | 4 | 2 | 2 | 2 | 3 | 4 | 4 | 4 | 2 | HIGH |
| B13 | Данные и локальность | Линеаризованное pointerless sparse-дерево с плотными листьями | 7 | 2 | 2 | 3 | 3 | 3 | 2 | 4 | 4 | 1 | 4 | 4 | 4 | 0 | MEDIUM |
| B14 | Данные и локальность | Микротайлы: линейный обход внутри небольших 3D-блоков | 2 | 2 | 2 | 0 | 0 | 2 | 0 | 3 | 3 | 3 | 3 | 3 | 3 | 1 | MEDIUM |
| B15 | Данные и локальность | Гистерезис переключения EMPTY/palette/dense/compressed | 2 | 3 | 0 | 2 | 0 | 0 | 2 | 2 | 3 | 4 | 4 | 3 | 3 | 2 | MEDIUM |
| C01 | Построение и формат мешей | Удаление внутренних граней | 1 | 4 | 4 | 4 | 4 | 4 | 4 | 1 | 2 | 4 | 4 | 4 | 4 | 4 | HIGH |
| C02 | Построение и формат мешей | Greedy meshing прямоугольников | 3 | 3 | 4 | 4 | 4 | 4 | 3 | 2 | 3 | 2 | 4 | 4 | 4 | 3 | HIGH |
| C03 | Построение и формат мешей | Run-based / strip meshing | 3 | 3 | 3 | 3 | 3 | 3 | 3 | 2 | 2 | 4 | 3 | 3 | 3 | 3 | HIGH |
| C04 | Построение и формат мешей | Binary greedy meshing | 3 | 4 | 2 | 0 | 2 | 2 | 3 | 3 | 4 | 4 | 3 | 4 | 4 | 2 | HIGH |
| C05 | Построение и формат мешей | Ключ слияния и совместимость интерполяции | 3 | 0 | 0 | 0 | 0 | 0 | 0 | 2 | 3 | 4 | 4 | 4 | 4 | 4 | HIGH |
| C06 | Построение и формат мешей | Быстрый меш сейчас, качественный после паузы | 3 | 0 | 2 | 2 | 2 | 2 | 4 | 3 | 4 | 2 | 3 | 4 | 3 | 2 | MEDIUM |
| C07 | Построение и формат мешей | Dirty subchunks / независимые mesh tiles | 3 | 4 | 0 | 0 | 0 | 2 | 4 | 3 | 4 | 4 | 2 | 2 | 3 | 3 | MEDIUM |
| C08 | Построение и формат мешей | Локальные целочисленные координаты и quantization | 3 | 0 | 2 | 4 | 4 | 3 | 2 | 2 | 2 | 4 | 4 | 4 | 4 | 4 | HIGH |
| C09 | Построение и формат мешей | Упакованные quad records и vertex pulling | 4 | 3 | 3 | 4 | 4 | 3 | 2 | 3 | 4 | 4 | 4 | 4 | 4 | 2 | MEDIUM |
| C10 | Построение и формат мешей | Общий индексный шаблон и 16-bit индексы | 3 | 0 | 2 | 2 | 3 | 3 | 2 | 1 | 2 | 4 | 4 | 4 | 4 | 3 | MEDIUM |
| C11 | Построение и формат мешей | Переиспользование scratch и предвыделение вывода | 2 | 3 | 0 | 3 | 0 | 0 | 3 | 1 | 2 | 4 | 4 | 3 | 4 | 3 | HIGH |
| C12 | Построение и формат мешей | Предвычисленные модели, face coverage и lookup tables | 3 | 3 | 3 | 3 | 3 | 3 | 3 | 2 | 3 | 4 | 4 | 3 | 4 | 3 | HIGH |
| C13 | Построение и формат мешей | Monotone meshing как сравнительный кандидат | 3 | 1 | 2 | 2 | 2 | 2 | 0 | 3 | 3 | 2 | 3 | 3 | 3 | 1 | MEDIUM |
| C14 | Построение и формат мешей | Index/vertex locality после meshing | 3 | 0 | 2 | 2 | 2 | 2 | 2 | 2 | 2 | 2 | 4 | 4 | 3 | 1 | HIGH |
| C15 | Построение и формат мешей | Детерминированные границы и T-junction tests | 3 | 0 | 0 | 0 | 0 | 0 | 1 | 2 | 3 | 4 | 4 | 4 | 4 | 4 | HIGH |
| C16 | Построение мешей | Lossless mesh codec для диска/сети, не hot vertex fetch | 4 | 0 | 0 | 3 | 3 | 4 | 2 | 2 | 2 | 2 | 4 | 4 | 4 | 2 | HIGH |
| D01 | Задачи, кэши и стриминг | Пакетные правки и dedup dirty-задач | 1 | 4 | 0 | 0 | 0 | 2 | 4 | 1 | 2 | 4 | 2 | 2 | 4 | 4 | HIGH |
| D02 | Задачи, кэши и стриминг | Граф зависимостей и точная dirty-область | 1 | 4 | 0 | 0 | 0 | 2 | 4 | 2 | 3 | 4 | 2 | 3 | 4 | 3 | HIGH |
| D03 | Задачи, кэши и стриминг | Версии задач и отбрасывание stale результатов | 1 | 3 | 0 | 0 | 0 | 2 | 3 | 2 | 3 | 4 | 4 | 3 | 4 | 3 | HIGH |
| D04 | Задачи, кэши и стриминг | Приоритетная ограниченная очередь и backpressure | 1 | 3 | 2 | 3 | 2 | 3 | 4 | 2 | 3 | 4 | 4 | 4 | 4 | 3 | HIGH |
| D05 | Задачи, кэши и стриминг | Бюджеты upload, publish и уничтожения за кадр | 1 | 0 | 0 | 0 | 0 | 0 | 4 | 2 | 3 | 4 | 4 | 4 | 4 | 3 | HIGH |
| D06 | Задачи, кэши и стриминг | Snapshot при исполнении, не на всё будущее | 1 | 3 | 0 | 4 | 0 | 0 | 4 | 2 | 3 | 4 | 4 | 3 | 4 | 3 | HIGH |
| D07 | Задачи, кэши и стриминг | Пулы workers без oversubscription | 2 | 4 | 0 | 0 | 0 | 0 | 3 | 1 | 3 | 4 | 4 | 4 | 4 | 3 | HIGH |
| D08 | Задачи, кэши и стриминг | Старый меш до готовности нового + безопасный swap | 1 | 0 | 0 | 0 | 0 | 0 | 4 | 2 | 3 | 4 | 4 | 4 | 4 | 3 | HIGH |
| D09 | Задачи, кэши и стриминг | Ключ кэша включает версии всех влияющих входов | 1 | 3 | 2 | 2 | 2 | 2 | 3 | 2 | 3 | 4 | 4 | 4 | 4 | 3 | HIGH |
| D10 | Задачи, кэши и стриминг | Кэш ограничивать байтами, не числом чанков | 1 | 0 | 0 | 4 | 4 | 3 | 4 | 1 | 2 | 4 | 4 | 4 | 4 | 3 | HIGH |
| D11 | Задачи, кэши и стриминг | LRU + pinning нужных родителей и приоритет воссоздания | 2 | 2 | 2 | 3 | 3 | 2 | 4 | 2 | 3 | 4 | 4 | 4 | 4 | 2 | MEDIUM |
| D12 | Задачи, кэши и стриминг | Дисковый кэш производных мешей/LOD | 4 | 4 | 3 | 0 | 0 | 2 | 3 | 3 | 3 | 2 | 4 | 4 | 4 | 2 | MEDIUM |
| D13 | Задачи, кэши и стриминг | Предзагрузка по движению и отмена obsolete работ | 4 | 3 | 2 | 1 | 2 | 2 | 3 | 2 | 3 | 4 | 4 | 4 | 4 | 2 | MEDIUM |
| D14 | Задачи, кэши и стриминг | Разные политики для hot-edit и static регионов | 3 | 3 | 3 | 2 | 2 | 2 | 4 | 2 | 3 | 3 | 4 | 4 | 4 | 2 | MEDIUM |
| D15 | Задачи, кэши и стриминг | Пакетирование I/O и независимые decode задачи | 2 | 3 | 0 | 0 | 0 | 4 | 3 | 2 | 3 | 3 | 4 | 4 | 4 | 2 | HIGH |
| D16 | Задачи, кэши и стриминг | Контентное переиспользование только при высокой повторяемости | 7 | 1 | 1 | 3 | 3 | 3 | 1 | 3 | 4 | 1 | 4 | 4 | 2 | 0 | MEDIUM |
| D17 | Обновления и кэш | Кооперативная отмена устаревших jobs до завершения | 1 | 4 | 0 | 0 | 0 | 3 | 4 | 2 | 3 | 4 | 3 | 3 | 4 | 2 | HIGH |
| D18 | Обновления и кэш | Отдельные бюджеты render/light/collision и QoS очередей | 1 | 3 | 0 | 0 | 0 | 0 | 4 | 3 | 4 | 4 | 4 | 3 | 4 | 3 | HIGH |
| E01 | GPU-буферы и отправка команд | Общие GPU-арены с suballocation | 4 | 3 | 2 | 3 | 3 | 2 | 2 | 2 | 3 | 4 | 4 | 4 | 4 | 3 | HIGH |
| E02 | GPU-буферы и отправка команд | Ring staging / persistent mapping с fences | 4 | 3 | 0 | 0 | 0 | 4 | 4 | 3 | 4 | 4 | 4 | 4 | 4 | 2 | HIGH |
| E03 | GPU-буферы и отправка команд | Deferred free и управляемая дефрагментация | 4 | 2 | 0 | 3 | 3 | 0 | 4 | 3 | 4 | 4 | 4 | 4 | 4 | 2 | HIGH |
| E04 | GPU-буферы и отправка команд | Multi Draw Indirect для видимых диапазонов | 4 | 4 | 1 | 0 | 0 | 0 | 0 | 3 | 3 | 4 | 4 | 4 | 4 | 2 | HIGH |
| E05 | GPU-буферы и отправка команд | Группировка по pipeline и материалам | 4 | 3 | 3 | 0 | 0 | 1 | 0 | 1 | 2 | 4 | 4 | 4 | 4 | 3 | HIGH |
| E06 | GPU-буферы и отправка команд | Общие таблицы данных секций и descriptor cache | 4 | 3 | 2 | 1 | 1 | 2 | 2 | 2 | 3 | 4 | 4 | 4 | 4 | 2 | HIGH |
| E07 | GPU-буферы и отправка команд | GPU frustum culling и compaction команд | 5 | 4 | 2 | 0 | 0 | 2 | 0 | 3 | 4 | 4 | 4 | 4 | 4 | 0 | MEDIUM |
| E08 | GPU-буферы и отправка команд | Точные барьеры вместо глобального wait idle | 4 | 2 | 3 | 0 | 0 | 2 | 4 | 2 | 4 | 4 | 4 | 4 | 4 | 3 | HIGH |
| E09 | GPU-буферы и отправка команд | Многопоточная запись command buffers | 4 | 3 | 0 | 0 | 0 | 0 | 2 | 3 | 4 | 3 | 3 | 3 | 3 | 0 | MEDIUM |
| E10 | GPU-буферы и отправка команд | Кэш pipelines и прогрев shader variants | 1 | 0 | 0 | 0 | 0 | 0 | 4 | 2 | 2 | 4 | 4 | 4 | 4 | 3 | HIGH |
| E11 | GPU-буферы и отправка команд | Bindless / descriptor indexing по необходимости | 4 | 3 | 1 | 0 | 0 | 1 | 0 | 3 | 4 | 3 | 4 | 4 | 3 | 0 | MEDIUM |
| E12 | GPU-буферы и отправка команд | Meshlets + mesh/task shaders | 7 | 2 | 3 | 0 | 0 | 2 | 0 | 5 | 5 | 2 | 4 | 4 | 4 | 0 | MEDIUM |
| E13 | GPU-буферы и отправка команд | GPU generation/meshing без round-trip на CPU | 7 | 4 | 0 | 0 | 0 | 4 | 4 | 5 | 5 | 4 | 3 | 3 | 4 | 0 | MEDIUM |
| E14 | GPU-буферы и отправка команд | Загружать только изменившиеся диапазоны | 4 | 3 | 0 | 0 | 0 | 4 | 3 | 3 | 4 | 4 | 3 | 3 | 3 | 2 | MEDIUM |
| E15 | GPU и отправка | Thread-local transient arenas и устранение false sharing | 2 | 3 | 0 | 2 | 0 | 0 | 3 | 2 | 3 | 4 | 4 | 3 | 4 | 2 | HIGH |
| E16 | GPU и отправка | Разный upload path для UMA и discrete GPU | 4 | 2 | 2 | 0 | 0 | 3 | 3 | 3 | 4 | 4 | 4 | 4 | 4 | 2 | MEDIUM |
| E17 | GPU и отправка | GPU-декодирование meshlet/cluster payloads | 7 | 0 | 0 | 3 | 4 | 4 | 3 | 5 | 5 | 1 | 4 | 4 | 4 | 0 | MEDIUM |
| E18 | GPU и отправка | Prefix scan / subgroup ballot для compact visible lists | 5 | 0 | 2 | 0 | 0 | 1 | 0 | 3 | 4 | 3 | 4 | 4 | 4 | 0 | HIGH |
| F01 | Видимость и борьба с overdraw | Frustum culling по AABB секций | 1 | 3 | 4 | 0 | 0 | 3 | 3 | 1 | 1 | 4 | 4 | 4 | 4 | 4 | HIGH |
| F02 | Видимость и борьба с overdraw | Иерархический culling и plane masks | 5 | 4 | 3 | 0 | 0 | 3 | 3 | 2 | 2 | 4 | 4 | 4 | 4 | 3 | HIGH |
| F03 | Видимость и борьба с overdraw | Аппаратный back-face culling | 1 | 0 | 3 | 0 | 0 | 1 | 0 | 1 | 1 | 4 | 4 | 4 | 4 | 4 | HIGH |
| F04 | Видимость и борьба с overdraw | Шесть directional face buckets | 5 | 1 | 3 | 0 | 0 | 2 | 2 | 2 | 2 | 4 | 4 | 4 | 4 | 3 | MEDIUM |
| F05 | Видимость и борьба с overdraw | Opaque front-to-back и early depth | 1 | 0 | 3 | 0 | 0 | 2 | 0 | 1 | 2 | 4 | 4 | 4 | 4 | 3 | HIGH |
| F06 | Видимость и борьба с overdraw | Пещерный portal/connectivity culling | 5 | 4 | 4 | 0 | 0 | 3 | 3 | 3 | 4 | 3 | 3 | 4 | 3 | 2 | HIGH |
| F07 | Видимость и борьба с overdraw | Depth prepass только при тяжёлом shading | 5 | 0 | 3 | 0 | 0 | 1 | 0 | 2 | 3 | 3 | 3 | 3 | 3 | 2 | MEDIUM |
| F08 | Видимость и борьба с overdraw | Hi-Z occlusion с консервативными bounds | 5 | 1 | 4 | 0 | 0 | 3 | 2 | 4 | 5 | 3 | 3 | 4 | 4 | 1 | MEDIUM |
| F09 | Видимость и борьба с overdraw | Безопасная временная когерентность видимости | 5 | 2 | 3 | 0 | 0 | 3 | 2 | 4 | 5 | 3 | 3 | 4 | 4 | 1 | MEDIUM |
| F10 | Видимость и борьба с overdraw | Асинхронные hardware occlusion queries | 5 | 2 | 3 | 0 | 0 | 2 | 2 | 3 | 4 | 2 | 3 | 3 | 2 | 0 | MEDIUM |
| F11 | Видимость и борьба с overdraw | Masked software occlusion на CPU | 5 | 1 | 4 | 0 | 0 | 2 | 0 | 4 | 4 | 2 | 3 | 4 | 3 | 0 | MEDIUM |
| F12 | Видимость и борьба с overdraw | Отдельные any-occupied и all-opaque сводки | 2 | 3 | 2 | 3 | 3 | 3 | 3 | 2 | 2 | 4 | 4 | 4 | 4 | 3 | HIGH |
| F13 | Видимость и борьба с overdraw | Bounds для shader deformation и отдельных проходов | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 2 | 3 | 4 | 4 | 4 | 4 | 4 | HIGH |
| F14 | Видимость | Двухпроходная окклюзия с текущей depth для повторной проверки | 5 | 1 | 3 | 0 | 0 | 2 | 2 | 4 | 5 | 3 | 4 | 4 | 4 | 0 | MEDIUM |
| F15 | Видимость | Precomputed visibility sets для статичных закрытых областей | 7 | 4 | 3 | 0 | 0 | 2 | 2 | 4 | 5 | 0 | 4 | 4 | 2 | 0 | MEDIUM |
| G01 | LOD: данные, выбор уровня и переходы | LOD данных, а не только упрощение готового меша | 6 | 4 | 3 | 4 | 4 | 4 | 4 | 3 | 4 | 4 | 4 | 4 | 4 | 2 | HIGH |
| G02 | LOD: данные, выбор уровня и переходы | LOD по экранной ошибке, не только радиусу | 6 | 3 | 3 | 0 | 0 | 3 | 3 | 2 | 3 | 4 | 4 | 4 | 4 | 3 | HIGH |
| G03 | LOD: данные, выбор уровня и переходы | Distance bands — простой первый LOD | 6 | 2 | 2 | 0 | 0 | 2 | 2 | 1 | 1 | 4 | 4 | 4 | 4 | 4 | HIGH |
| G04 | LOD: данные, выбор уровня и переходы | Hysteresis и задержка переключения | 6 | 3 | 0 | 0 | 0 | 3 | 4 | 1 | 2 | 4 | 4 | 4 | 4 | 4 | HIGH |
| G05 | LOD: данные, выбор уровня и переходы | Родитель остаётся до готовности покрытия детьми | 6 | 0 | 0 | 0 | 0 | 0 | 4 | 3 | 4 | 4 | 4 | 4 | 4 | 3 | HIGH |
| G06 | LOD: данные, выбор уровня и переходы | Единый coverage cut: не рисовать parent и children дважды | 6 | 2 | 3 | 0 | 0 | 3 | 2 | 3 | 4 | 4 | 4 | 4 | 4 | 3 | HIGH |
| G07 | LOD: данные, выбор уровня и переходы | Пирамида 2×2×2 и инкрементальные dirty ancestors | 6 | 4 | 3 | 3 | 3 | 3 | 3 | 2 | 4 | 4 | 4 | 4 | 4 | 2 | HIGH |
| G08 | LOD: данные, выбор уровня и переходы | Материалы LOD — категориальные данные | 6 | 0 | 0 | 0 | 0 | 0 | 0 | 2 | 4 | 4 | 4 | 4 | 4 | 3 | HIGH |
| G09 | LOD: данные, выбор уровня и переходы | Сохранение важных тонких объектов отдельно | 6 | 0 | 0 | 0 | 0 | 0 | 0 | 3 | 4 | 3 | 4 | 4 | 4 | 2 | MEDIUM |
| G10 | LOD: данные, выбор уровня и переходы | Разделение геометрической и световой LOD-ошибки | 6 | 2 | 3 | 0 | 0 | 3 | 3 | 3 | 4 | 4 | 4 | 4 | 4 | 2 | MEDIUM |
| G11 | LOD: данные, выбор уровня и переходы | Баланс соседних уровней 2:1 | 6 | 0 | 0 | 0 | 0 | 0 | 1 | 3 | 4 | 4 | 4 | 4 | 4 | 2 | HIGH |
| G12 | LOD: данные, выбор уровня и переходы | Transvoxel для scalar iso-surfaces | 6 | 0 | 0 | 0 | 0 | 0 | 1 | 4 | 4 | 3 | 4 | 4 | 4 | 2 | HIGH |
| G13 | LOD: данные, выбор уровня и переходы | Сшивка blocky LOD через согласованные границы | 6 | 0 | 0 | 0 | 0 | 0 | 1 | 4 | 5 | 4 | 4 | 4 | 4 | 3 | MEDIUM |
| G14 | LOD: данные, выбор уровня и переходы | Skirts как ограниченный визуальный компромисс | 6 | 1 | 0 | 0 | 0 | 0 | 1 | 2 | 2 | 3 | 4 | 4 | 4 | 3 | MEDIUM |
| G15 | LOD: данные, выбор уровня и переходы | Geomorph / dither cross-fade переходов | 6 | 0 | 0 | 0 | 0 | 0 | 2 | 3 | 4 | 3 | 4 | 4 | 4 | 2 | MEDIUM |
| G16 | LOD: данные, выбор уровня и переходы | Geometry clipmaps для heightfield | 6 | 4 | 3 | 4 | 4 | 4 | 4 | 3 | 4 | 2 | 4 | 4 | 4 | 2 | HIGH |
| G17 | LOD: данные, выбор уровня и переходы | 3D clipmap bricks и инкрементальные entering slabs | 6 | 4 | 3 | 3 | 4 | 4 | 3 | 4 | 5 | 3 | 4 | 4 | 4 | 0 | MEDIUM |
| G18 | LOD: данные, выбор уровня и переходы | Гибрид: полные 3D вблизи, упрощённая даль | 6 | 4 | 4 | 4 | 4 | 4 | 4 | 3 | 5 | 2 | 4 | 4 | 4 | 2 | HIGH |
| G19 | LOD: данные, выбор уровня и переходы | QEM / attribute-aware simplification готовых мешей | 6 | 1 | 3 | 4 | 4 | 4 | 1 | 3 | 3 | 2 | 4 | 4 | 3 | 2 | HIGH |
| G20 | LOD: данные, выбор уровня и переходы | Не строить fine-world ради одного дальнего LOD | 6 | 4 | 0 | 4 | 4 | 3 | 4 | 3 | 3 | 3 | 4 | 4 | 4 | 3 | HIGH |
| G21 | LOD: данные, выбор уровня и переходы | LOD материалов, света, теней и simulation отдельно | 6 | 3 | 4 | 4 | 4 | 4 | 4 | 2 | 3 | 4 | 4 | 4 | 4 | 3 | HIGH |
| G22 | LOD: данные, выбор уровня и переходы | Адаптивный LOD по памяти и throughput | 6 | 3 | 3 | 4 | 4 | 3 | 4 | 3 | 4 | 4 | 4 | 4 | 4 | 2 | HIGH |
| G23 | LOD: данные, выбор уровня и переходы | Предвычисление LOD и кэш переходов стабильных областей | 6 | 3 | 0 | 0 | 0 | 2 | 3 | 3 | 4 | 2 | 4 | 4 | 4 | 1 | MEDIUM |
| G24 | LOD: данные, выбор уровня и переходы | Морфологическая фильтрация объёма — исследовательский вариант | 7 | 1 | 2 | 3 | 3 | 3 | 1 | 5 | 5 | 1 | 4 | 4 | 2 | 0 | LOW |
| G25 | LOD и дальний мир | Независимые LOD меши фиксированного footprint каждого чанка | 6 | 0 | 3 | 3 | 3 | 3 | 2 | 3 | 4 | 3 | 4 | 4 | 3 | 3 | HIGH |
| G26 | LOD и дальний мир | Иерархия укрупняющихся chunks/bricks, не pointer на каждый voxel | 6 | 4 | 4 | 4 | 4 | 4 | 4 | 4 | 5 | 3 | 4 | 4 | 4 | 1 | HIGH |
| G27 | LOD и дальний мир | LOD-aware procedural generation + sparse overlay правок | 6 | 4 | 0 | 4 | 4 | 4 | 4 | 4 | 5 | 3 | 4 | 4 | 4 | 2 | MEDIUM |
| G28 | LOD и дальний мир | Far-field impostors / baked appearance вместо дальней геометрии | 7 | 0 | 3 | 4 | 4 | 4 | 3 | 4 | 5 | 1 | 4 | 4 | 3 | 0 | MEDIUM |
| G29 | LOD и дальний мир | Виртуальная геометрия: page table и demand residency | 7 | 2 | 2 | 3 | 4 | 4 | 3 | 5 | 5 | 2 | 4 | 4 | 4 | 0 | MEDIUM |
| G30 | LOD и дальний мир | Транзакционная публикация LOD cut и совместимых seams | 6 | 0 | 0 | 0 | 0 | 0 | 4 | 4 | 5 | 4 | 4 | 4 | 4 | 2 | HIGH |
| G31 | LOD и дальний мир | Согласованный downsampling scalar field и boundary samples | 6 | 0 | 0 | 0 | 0 | 0 | 1 | 4 | 5 | 3 | 4 | 4 | 4 | 2 | MEDIUM |
| G32 | LOD и дальний мир | Монотонные bounds ошибки по иерархии | 6 | 3 | 3 | 0 | 0 | 2 | 2 | 3 | 4 | 3 | 4 | 4 | 4 | 2 | MEDIUM |
| H01 | Материалы, освещение и прозрачность | Texture arrays для повторяющихся block textures | 1 | 3 | 2 | 0 | 0 | 1 | 0 | 2 | 2 | 4 | 4 | 4 | 4 | 3 | HIGH |
| H02 | Материалы, освещение и прозрачность | Atlas с per-tile mipmaps, gutters и верными gradients | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 3 | 3 | 4 | 4 | 4 | 4 | 3 | HIGH |
| H03 | Материалы, освещение и прозрачность | Разделить opaque, cutout и blended прозрачность | 1 | 3 | 3 | 0 | 0 | 1 | 2 | 1 | 2 | 4 | 4 | 4 | 4 | 4 | HIGH |
| H04 | Материалы, освещение и прозрачность | Локальный voxel AO через малый stencil/LUT | 3 | 2 | 0 | 0 | 0 | 1 | 2 | 1 | 2 | 4 | 3 | 3 | 4 | 3 | HIGH |
| H05 | Материалы, освещение и прозрачность | Отдельные sky/block light и смена времени в shader | 1 | 4 | 0 | 0 | 0 | 4 | 4 | 2 | 2 | 4 | 4 | 4 | 4 | 3 | HIGH |
| H06 | Материалы, освещение и прозрачность | Инкрементальная очередь распространения света | 3 | 4 | 0 | 0 | 0 | 2 | 4 | 3 | 4 | 4 | 2 | 4 | 4 | 3 | HIGH |
| H07 | Материалы, освещение и прозрачность | Packed light channels и word-level операции | 3 | 3 | 0 | 0 | 0 | 2 | 3 | 3 | 3 | 4 | 2 | 4 | 3 | 2 | HIGH |
| H08 | Материалы, освещение и прозрачность | Свет отдельно от геометрии в shader-accessible field | 3 | 4 | 0 | 0 | 0 | 3 | 4 | 4 | 4 | 4 | 3 | 4 | 4 | 2 | MEDIUM |
| H09 | Материалы, освещение и прозрачность | Дистанция и разрешение теней отдельно от view distance | 1 | 3 | 3 | 0 | 0 | 3 | 4 | 2 | 3 | 4 | 4 | 4 | 4 | 3 | HIGH |
| H10 | Материалы, освещение и прозрачность | Кэш статичных теней с dirty invalidation | 5 | 4 | 3 | 0 | 0 | 3 | 4 | 4 | 4 | 2 | 4 | 4 | 3 | 2 | HIGH |
| H11 | Материалы, освещение и прозрачность | Сортировка прозрачности по нужной гранулярности | 4 | 2 | 0 | 0 | 0 | 1 | 1 | 3 | 4 | 3 | 3 | 3 | 3 | 3 | MEDIUM |
| H12 | Материалы, освещение и прозрачность | Weighted blended OIT как компромисс | 4 | 3 | 0 | 0 | 0 | 1 | 2 | 3 | 3 | 3 | 3 | 3 | 3 | 2 | MEDIUM |
| H13 | Материалы и свет | GPU-native texture block compression и корректные mip levels | 1 | 0 | 2 | 0 | 4 | 4 | 3 | 2 | 3 | 3 | 4 | 4 | 4 | 3 | HIGH |
| I01 | Генерация и предвычисления | Кэш 2D noise/биомов вне вертикального цикла | 1 | 4 | 0 | 0 | 0 | 0 | 2 | 1 | 1 | 4 | 4 | 4 | 4 | 4 | HIGH |
| I02 | Генерация и предвычисления | Предвычисленные strides, координатные bases и LUT | 2 | 3 | 0 | 0 | 0 | 0 | 2 | 1 | 1 | 4 | 4 | 4 | 4 | 4 | HIGH |
| I03 | Генерация и предвычисления | Interval/range analysis для пропуска пустых блоков | 2 | 4 | 0 | 4 | 0 | 3 | 3 | 3 | 3 | 3 | 4 | 4 | 4 | 3 | HIGH |
| I04 | Генерация и предвычисления | Пакетная evaluation графа и SIMD | 3 | 4 | 0 | 0 | 0 | 3 | 3 | 3 | 3 | 3 | 4 | 4 | 4 | 2 | HIGH |
| I05 | Генерация и предвычисления | Partial evaluation и устранение неактивных ветвей | 3 | 4 | 0 | 0 | 0 | 2 | 3 | 3 | 3 | 3 | 4 | 4 | 4 | 2 | HIGH |
| I06 | Генерация и предвычисления | Reuse временных массивов по времени жизни | 2 | 3 | 0 | 2 | 0 | 0 | 2 | 2 | 2 | 3 | 4 | 4 | 4 | 3 | HIGH |
| I07 | Генерация и предвычисления | Предвычислять только при окупаемости и дешёвой invalidation | 2 | 3 | 0 | 0 | 0 | 0 | 2 | 1 | 2 | 3 | 4 | 4 | 4 | 3 | HIGH |
| I08 | Генерация и преподсчёт | Аналитический sign/range bound по Lipschitz для пропуска блоков | 3 | 4 | 0 | 3 | 0 | 3 | 3 | 3 | 4 | 3 | 4 | 4 | 4 | 2 | MEDIUM |
| J01 | Специальные альтернативы и границы применимости | SVO ray casting вместо обычного mesh rasterization | 7 | 1 | 3 | 4 | 4 | 3 | 3 | 5 | 5 | 1 | 4 | 4 | 3 | 0 | HIGH |
| J02 | Специальные альтернативы и границы применимости | SVDAG / слияние одинаковых поддеревьев | 7 | 0 | 0 | 4 | 4 | 3 | 2 | 5 | 5 | 1 | 4 | 4 | 4 | 0 | HIGH |
| J03 | Специальные альтернативы и границы применимости | Instancing повторяемых неполных моделей | 3 | 3 | 3 | 3 | 3 | 3 | 2 | 2 | 2 | 4 | 4 | 4 | 4 | 3 | HIGH |
| J04 | Специальные альтернативы и границы применимости | Cluster/HLOD proxies для крупных построек | 6 | 3 | 3 | 4 | 4 | 3 | 2 | 4 | 4 | 1 | 4 | 4 | 4 | 0 | MEDIUM |
| J05 | Специальные альтернативы и границы применимости | World-relative precision: camera-relative + reversed-Z | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 2 | 3 | 4 | 4 | 4 | 4 | 3 | HIGH |
| J06 | Специальные альтернативы и границы применимости | Не заменять raster baseline модной технологией без профиля | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 1 | 4 | 4 | 4 | 4 | 4 | HIGH |
| J07 | Специальные архитектуры | Nanite-подобный hybrid compute/hardware raster для микротреугольников | 7 | 3 | 3 | 4 | 4 | 3 | 2 | 5 | 5 | 1 | 4 | 4 | 4 | 0 | MEDIUM |
| J08 | Специальные архитектуры | Brick / macrocell DDA ray traversal вместо polygon mesh | 7 | 4 | 3 | 3 | 4 | 3 | 3 | 4 | 5 | 4 | 3 | 3 | 3 | 0 | MEDIUM |
| J09 | Специальные архитектуры | Multi-view selection и общий residency working set | 5 | 2 | 2 | 2 | 2 | 2 | 3 | 3 | 4 | 4 | 4 | 4 | 4 | 2 | HIGH |


## Приложение J. Полные карточки решений

В карточках — механизмы, costs, scope, риски, отрицательные эффекты, зависимости и источники. Source IDs ведут к единому реестру в конце.



<a id="t-A01"></a>

### A01 · Раздельные CPU/GPU таймеры и хвосты задержек

**Category:** Измерение и архитектура

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** БАЗОВЫЙ ИНВАРИАНТ / ИЗМЕРЕНИЕ · **Priority:** P0 · **Phase:** 0 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 0.0; не процент ускорения и не замена prerequisite.

**Механизм.** Разметить generation, meshing, upload, submission, GPU-проходы; считать p50/p95/p99 и edit→visible.

**Primary bottleneck.** Неизвестное узкое место.

**Механизм потенциального выигрыша.** Предотвращает оптимизацию не того этапа.

**Algorithmic cost / output / worst case.** O(events/frame) instrumentation; timestamps читаются позднее без GPU wait. Worst: сам profiler искажает timings.

**Memory overhead.** Небольшая metadata/instrumentation; lifetime separation не бесплатно.

**Когда внедрять.** До изменения архитектуры.

**Когда НЕ внедрять.** Не отключать совсем; уменьшать детализацию в production.

**Scale gate.** Любой масштаб; до выбора архитектуры.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.**  · Стабильная тестовая сцена.

**Синергии, Technique IDs.** A01 A02

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Инструментирование имеет overhead; GPU timestamps асинхронны.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Инструментирование имеет overhead; GPU timestamps асинхронны.

**Как измерить пользу.** Время кадра и задержка правки по этапам.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Tracy; измерительный/архитектурный синтез

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S39](#s39)



<a id="t-A02"></a>

### A02 · Воспроизводимые A/B-сцены и бюджет качества

**Category:** Измерение и архитектура

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** БАЗОВЫЙ ИНВАРИАНТ / ИЗМЕРЕНИЕ · **Priority:** P0 · **Phase:** 0 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 0.0; не процент ускорения и не замена prerequisite.

**Механизм.** Фиксировать seed, траекторию, разрешение, LOD, свет; отдельно cold/warm; менять одну технику.

**Primary bottleneck.** Ложные выводы из FPS.

**Механизм потенциального выигрыша.** Видны регрессии и реальная цена качества.

**Algorithmic cost / output / worst case.** O(number of controlled runs); сравнивать одинаковые pixels/FOV/content/seed и cold/warm states. Runtime gain напрямую 0.

**Memory overhead.** Небольшая metadata/instrumentation; lifetime separation не бесплатно.

**Когда внедрять.** При любом заявлении об ускорении.

**Когда НЕ внедрять.** Одного полёта по красивому миру недостаточно.

**Scale gate.** Любой масштаб; до выбора архитектуры.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A01 · A01.

**Синергии, Technique IDs.** A01 A02

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Синтетика не покрывает игру; нужен набор сцен.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Синтетика не покрывает игру; нужен набор сцен.

**Как измерить пользу.** p99, peak RAM/VRAM и одинаковое качество.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Tracy; измерительный/архитектурный синтез

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S38](#s38) [S39](#s39)



<a id="t-A03"></a>

### A03 · Разделение данных мира, render cache и LOD

**Category:** Измерение и архитектура

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 2 | 2 | 2 | 3 | 3 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 42.0; не процент ускорения и не замена prerequisite.

**Механизм.** Вокселы — источник истины; меши и LOD — версионируемые производные со своими бюджетами.

**Primary bottleneck.** Связанность и лишнее хранение.

**Механизм потенциального выигрыша.** Можно независимо выгружать и восстанавливать.

**Algorithmic cost / output / worst case.** Metadata O(resident sections + cache entries); разделение lifetime исключает повторную генерацию всего state.

**Memory overhead.** Небольшая metadata/instrumentation; lifetime separation не бесплатно.

**Когда внедрять.** Потоковый или редактируемый мир.

**Когда НЕ внедрять.** Мини-прототип с одним неизменным объёмом.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A01 · Явные владельцы ресурсов.

**Синергии, Technique IDs.** A05 D09 G01

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Больше состояний готовности и зависимостей.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Больше состояний готовности и зависимостей.

**Как измерить пользу.** Память каждого слоя; корректность восстановления.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Tracy; измерительный/архитектурный синтез

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S10](#s10) [S18](#s18)



<a id="t-A04"></a>

### A04 · Не обновлять невидимое и неизменившееся без причины

**Category:** Измерение и архитектура

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 2 | 2 | 2 | 3 | 4 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 2 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 66.1; не процент ускорения и не замена prerequisite.

**Механизм.** Dirty-флаги по каналам; требуемые результаты строить по спросу; не путать rendering и simulation.

**Primary bottleneck.** Бесполезные CPU-задачи.

**Механизм потенциального выигрыша.** Снижает объём работы раньше низкоуровневых трюков.

**Algorithmic cost / output / worst case.** Работа O(changed dependencies), а не O(all resident chunks); worst full-world edit всё равно обновляет всё.

**Memory overhead.** Небольшая metadata/instrumentation; lifetime separation не бесплатно.

**Когда внедрять.** Есть повторные rebuild без изменения входов.

**Когда НЕ внедрять.** Зависимость реально нужна видимой области.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A03 · Граф зависимостей.

**Синергии, Technique IDs.** D01 D02 D17

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Невидимые блоки могут влиять на свет, тени и соседние меши.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Невидимые блоки могут влиять на свет, тени и соседние меши.

**Как измерить пользу.** Число rebuild и задач с одинаковым входом.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Tracy; измерительный/архитектурный синтез

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S09](#s09) [S10](#s10)



<a id="t-A05"></a>

### A05 · Размеры хранения, meshing и draw-region отдельно

**Category:** Измерение и архитектура

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 2 | 3 | 3 | 3 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 3 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 47.2; не процент ускорения и не замена prerequisite.

**Механизм.** Малые редактируемые секции объединять в GPU-арены регионов, сохраняя отдельные bounds.

**Primary bottleneck.** Компромисс draw calls и обновлений.

**Механизм потенциального выигрыша.** Хороший culling без сотен мелких аллокаций.

**Algorithmic cost / output / worst case.** C≈V/N³ для объёма или A/N² для поверхности; полный rebuild O(N³), граница O(N²). Удвоение N не имеет универсального оптимума.

**Memory overhead.** Небольшая metadata/instrumentation; lifetime separation не бесплатно.

**Когда внедрять.** Частые локальные правки и много секций.

**Когда НЕ внедрять.** Сцена уже помещается в несколько draw calls.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A03 A02 · A03, GPU allocator.

**Синергии, Technique IDs.** C07 E01 E04 G26

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Дополнительная адресация; ни 16³, ни 32³ не универсальны.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Дополнительная адресация; ни 16³, ни 32³ не универсальны.

**Как измерить пользу.** p99 rebuild, draw CPU, overdraw при разных размерах.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Tracy; измерительный/архитектурный синтез

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S21](#s21) [S31](#s31)



<a id="t-A06"></a>

### A06 · Медленный эталон и проверки консервативности

**Category:** Измерение и архитектура

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** БАЗОВЫЙ ИНВАРИАНТ / ИЗМЕРЕНИЕ · **Priority:** P0 · **Phase:** 0 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 0.0; не процент ускорения и не замена prerequisite.

**Механизм.** Сравнивать с unit-face mesher и режимом без culling/LOD; проверять coverage, атрибуты, швы.

**Primary bottleneck.** Невидимые дефекты оптимизаций.

**Механизм потенциального выигрыша.** Ловит дыры, stale cache и неправильный свет.

**Algorithmic cost / output / worst case.** Эталон culled mesh O(N³); randomized compare проверяет множества oriented faces и отсутствие false cull.

**Memory overhead.** Небольшая metadata/instrumentation; lifetime separation не бесплатно.

**Когда внедрять.** Перед binary meshing, occlusion и LOD.

**Когда НЕ внедрять.** Не заменять этим тесты игрового поведения.

**Scale gate.** Любой масштаб; до выбора архитектуры.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A02 · Детерминированный рендер.

**Синергии, Technique IDs.** A01 A02

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Image diff требует допусков и масок TAA.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Image diff требует допусков и масок TAA.

**Как измерить пользу.** Ноль ложных скрытий и пропущенных зависимостей.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Tracy; измерительный/архитектурный синтез

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S01](#s01) [S15](#s15) [S44](#s44)



<a id="t-B01"></a>

### B01 · Разреженная карта плотных секций

**Category:** Хранение и доступ к вокселам

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 4 | 4 | 3 | 3 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P0 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 58.2; не процент ускорения и не замена prerequisite.

**Механизм.** Hash/map только на уровне секций; внутри плоский массив; пустые области не выделять.

**Primary bottleneck.** RAM и случайный доступ.

**Механизм потенциального выигрыша.** Быстрая последовательная итерация и простые правки.

**Algorithmic cost / output / worst case.** Expected O(1) hash lookup секции; O(N³) contiguous scan; O(R·N³) hot data вместо dense whole world. Hash worst-case не O(1).

**Memory overhead.** Metadata/decoded hot working set; компрессию учитывать отдельно от snapshots.

**Когда внедрять.** Minecraft-подобный редактируемый мир.

**Когда НЕ внедрять.** Исключительно статичный сверхразреженный ray-cast объём требует сравнения с SVO.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A03 · Координаты секций и менеджер жизни.

**Синергии, Technique IDs.** B02 B04 B05 G26

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Разреженные неоднородные секции могут тратить память.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Разреженные неоднородные секции могут тратить память.

**Как измерить пользу.** ns/voxel прохода, bytes/resident section.

**Геометрия и LOD.** Кубы и 3D LOD.

**Real-world implementation / grounding.** Voxy WorldSection; Voxel Tools buffers

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S10](#s10) [S16](#s16) [S19](#s19)



<a id="t-B02"></a>

### B02 · Однородные EMPTY / UNIFORM секции

**Category:** Хранение и доступ к вокселам

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 2 | 4 | 4 | 3 | 3 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 68.6; не процент ускорения и не замена prerequisite.

**Механизм.** Хранить sentinel и один material ID; разворачивать массив при первой неоднородной правке.

**Primary bottleneck.** RAM, обход пустоты.

**Механизм потенциального выигрыша.** Сильно экономит воздух и сплошные пласты.

**Algorithmic cost / output / worst case.** EMPTY/UNIFORM payload O(1); materialize O(N³) при первой несовместимой правке; наружные грани solid секции остаются.

**Memory overhead.** O(1) uniform descriptor вместо N³ payload; materialization peak при edit.

**Когда внедрять.** Мир содержит большие однородные области.

**Когда НЕ внедрять.** Почти все секции хаотически неоднородны.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B01 · B01.

**Синергии, Technique IDs.** B08 I03 F12

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Полная секция всё ещё имеет наружные открытые грани.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Полная секция всё ещё имеет наружные открытые грани.

**Как измерить пользу.** Число выделенных массивов и skipped sections.

**Геометрия и LOD.** Все уровни.

**Real-world implementation / grounding.** OpenVDB tiles; Voxel Tools uniform buffers

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S10](#s10) [S19](#s19) [S68](#s68)



<a id="t-B03"></a>

### B03 · Локальная палитра и bit-packed индексы

**Category:** Хранение и доступ к вокселам

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 4 | 4 | 3 | 2 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 31.7; не процент ускорения и не замена prerequisite.

**Механизм.** P типов → ceil(log2 P) бит/ячейку; палитру держать рядом; предусмотреть расширение.

**Primary bottleneck.** RAM и I/O.

**Механизм потенциального выигрыша.** Хорошее сжатие маломатериальных секций.

**Algorithmic cost / output / worst case.** N³·ceil(log2 K) bits + palette; index lookup O(1), palette growth/repack O(N³); random edits могут амортизацию испортить. Get по индексу O(1); поиск нового material→palette index может O(K) без обратной map, как в S68; padding/min bits меняют идеальный объём.

**Memory overhead.** Metadata/decoded hot working set; компрессию учитывать отдельно от snapshots.

**Когда внедрять.** Память или загрузка важнее минимального времени записи.

**Когда НЕ внедрять.** Горячий mesher упирается в декодирование.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B02 · B01, измерение распределения P.

**Синергии, Technique IDs.** B04 B15 B12

**Конфликты и убывающая отдача.** Если hot mesher уже декодирует snapshot (B04), bitpacking экономит residency, но почти не ускоряет meshing; frequent repack требует B15.

**Failure modes.** Bit extraction и смена разрядности удорожают частые записи.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Bit extraction и смена разрядности удорожают частые записи.

**Как измерить пользу.** Общие bytes + decode/repack ms.

**Геометрия и LOD.** Кубы; категориальные LOD.

**Real-world implementation / grounding.** Prismarine Chunk single/indirect/direct PaletteContainer

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S16](#s16) [S19](#s19) [S68](#s68)



<a id="t-B04"></a>

### B04 · Компактное хранение, распакованный hot snapshot

**Category:** Хранение и доступ к вокселам

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 2 | 4 | 3 | 2 | 3 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 46.0; не процент ускорения и не замена prerequisite.

**Механизм.** Перед работой один раз декодировать нужные каналы в scratch; не читать codec в каждом соседнем lookup.

**Primary bottleneck.** Meshing против памяти.

**Механизм потенциального выигрыша.** Сочетает компактный cache с быстрым ядром.

**Algorithmic cost / output / worst case.** Decode O(N³) на hot transition, затем быстрые scans; дополнительные raw snapshots O(active workers·(N+2h)³).

**Memory overhead.** Metadata/decoded hot working set; компрессию учитывать отдельно от snapshots.

**Когда внедрять.** Один snapshot обслуживает много обращений.

**Когда НЕ внедрять.** Задача читает лишь пару ячеек.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B03 D06 · B03, bounded jobs.

**Синергии, Technique IDs.** D06 C11

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Копия, пиковая память и стоимость декодирования.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Копия, пиковая память и стоимость декодирования.

**Как измерить пользу.** Decode + mesh total и peak scratch.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools / OpenVDB / Voxy (по источникам строки)

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S16](#s16)



<a id="t-B05"></a>

### B05 · Flat layout и порядок обхода по памяти

**Category:** Хранение и доступ к вокселам

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 0 | 0 | 2 | 0 | 1 | 1 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P0 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 21.3; не процент ускорения и не замена prerequisite.

**Механизм.** Выбрать ось contiguous; внутренний цикл вести по ней; смещения вынести из внутренних циклов.

**Primary bottleneck.** Cache misses и арифметика.

**Механизм потенциального выигрыша.** Просто, проверяемо, хорошо для prefetch.

**Algorithmic cost / output / worst case.** O(N³) операций с O(N³·b/cacheline) последовательных cache lines; не O(N³) независимых hash queries.

**Memory overhead.** Metadata/decoded hot working set; компрессию учитывать отдельно от snapshots.

**Когда внедрять.** Mesher или генератор делает полные проходы.

**Когда НЕ внедрять.** Обход уже bandwidth-bound и линейный.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B01 A02 · B01.

**Синергии, Technique IDs.** I02 B06 C11

**Конфликты и убывающая отдача.** Morton/B14 могут ухудшить уже последовательный scan; переписывать layout только после измерения.

**Failure modes.** Ускорение одного прохода может ухудшить другой.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Ускорение одного прохода может ухудшить другой.

**Как измерить пользу.** ns/voxel, cache misses, целый pipeline.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools / OpenVDB / Voxy (по источникам строки)

**Evidence type.** CODE / ENGINE / API; PUBLISHED BENCH (scope-limited)

**Числа и границы применимости.** Vercidium/VoxelTools implementation evidence; отдельный универсальный speedup для layout не заявлен.

**Sources:** [S05](#s05) [S06](#s06)



<a id="t-B06"></a>

### B06 · Разделение горячих каналов: ID, light, flags

**Category:** Хранение и доступ к вокселам

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 2 | 2 | 2 | 2 | 2 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 2 · **Confidence:** MEDIUM

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 29.3; не процент ускорения и не замена prerequisite.

**Механизм.** SoA или гибрид: mesher читает только нужное, редкие metadata отдельно.

**Primary bottleneck.** Лишняя память на чтение.

**Механизм потенциального выигрыша.** Меньше bandwidth и лучше SIMD.

**Algorithmic cost / output / worst case.** Прочитанные bytes/voxel=sum только нужных channels; SoA помогает потокам, но AoS может быть лучше при полном совместном чтении.

**Memory overhead.** Metadata/decoded hot working set; компрессию учитывать отдельно от snapshots.

**Когда внедрять.** Часто нужны не все поля ячейки.

**Когда НЕ внедрять.** Все поля почти всегда читаются вместе.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B05 · Профиль обращений.

**Синергии, Technique IDs.** B07 H08

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Больше потоков памяти; AoS лучше при совместном доступе.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Больше потоков памяти; AoS лучше при совместном доступе.

**Как измерить пользу.** Bytes/read pass и cache-miss rate.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools / OpenVDB / Voxy (по источникам строки)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S10](#s10) [S16](#s16)



<a id="t-B07"></a>

### B07 · Occupancy bitsets, popcount и ctz

**Category:** Хранение и доступ к вокселам

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 2 | 0 | 2 | 3 | 4 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 44.5; не процент ускорения и не замена prerequisite.

**Механизм.** Одна маска на полосу; побитовые операции находят кандидатов граней и непустые участки.

**Primary bottleneck.** Проверки воздуха и соседей.

**Механизм потенциального выигрыша.** Десятки occupancy-тестов одним словом.

**Algorithmic cost / output / worst case.** Occupancy N³/8 bytes; rebuild O(N³), масочные passes O(N³/W) word ops + output; edit O(1) masks при известных соседях.

**Memory overhead.** N³/8 bytes occupancy плюс face masks; six face masks временные/кэшируемые.

**Когда внедрять.** Кубические opaque блоки и много однотипных тестов.

**Когда НЕ внедрять.** Произвольные модели доминируют.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B01 A06 · Обновление масок при правке.

**Синергии, Technique IDs.** C04 F12 I03 J08

**Конфликты и убывающая отдача.** Если поддержание масок дороже редких запросов, B08/EMPTY достаточны; изменение света само по себе occupancy не меняет.

**Failure modes.** Материалы, освещение и вывод quads остаются; не обещает 64×.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Материалы, освещение и вывод quads остаются; не обещает 64×.

**Как измерить пользу.** Полное время mask update + meshing.

**Геометрия и LOD.** Кубы; occupancy LOD.

**Real-world implementation / grounding.** Binary Greedy Meshing v2

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S03](#s03)



<a id="t-B08"></a>

### B08 · Сводки min/max, count и bounds занятости

**Category:** Хранение и доступ к вокселам

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 2 | 3 | 3 | 3 | 3 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 62.8; не процент ускорения и не замена prerequisite.

**Механизм.** Считать nonempty count и границы полос/секций; начинать сканирование с занятых диапазонов.

**Primary bottleneck.** Обход заведомой пустоты.

**Механизм потенциального выигрыша.** Очень дёшево; полезно генератору и culling.

**Algorithmic cost / output / worst case.** Сводки O(1) или O(N²) на секцию; reject O(1); min/max shrink после удаления extreme может потребовать O(N³) scan.

**Memory overhead.** Metadata/decoded hot working set; компрессию учитывать отдельно от snapshots.

**Когда внедрять.** Поверхности, слои и пустые секции.

**Когда НЕ внедрять.** Данные равномерно заполняют весь объём.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B02 · B01.

**Синергии, Technique IDs.** F01 F02 I03 G07

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Удаление крайнего элемента может требовать пересканирования.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Удаление крайнего элемента может требовать пересканирования.

**Как измерить пользу.** Пропущенные ячейки минус цена поддержки.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools / OpenVDB / Voxy (по источникам строки)

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S04](#s04) [S05](#s05) [S10](#s10)



<a id="t-B09"></a>

### B09 · Halo/apron для соседних данных

**Category:** Хранение и доступ к вокселам

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 0 | 0 | 0 | 2 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 16.4; не процент ускорения и не замена prerequisite.

**Механизм.** Добавить r-ячеечную рамку snapshot; скопировать только используемые ID/light.

**Primary bottleneck.** Hash lookups, ветвления, locks.

**Механизм потенциального выигрыша.** Внутреннее ядро без поиска соседних чанков.

**Algorithmic cost / output / worst case.** Halo overhead ((N+2h)/N)³−1; h=1: N16≈42.4%, N32≈19.9%, N64≈9.7%. Снижает random neighbor lookups.

**Memory overhead.** h=1 halo: +42.4% для16³, +19.9% для32³, +9.7% для64³ к raw snapshot.

**Когда внедрять.** Mesher часто читает соседей и AO.

**Когда НЕ внедрять.** Работа редкая или копируется слишком много каналов.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B01 A06 · Правила border dependency.

**Синергии, Technique IDs.** D02 D06 C15

**Конфликты и убывающая отдача.** Snapshot+halo увеличивает копии; не делать его на каждую ожидающую задачу до D06.

**Failure modes.** Для маленьких секций заметная память; snapshot должен быть согласован.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Для маленьких секций заметная память; snapshot должен быть согласован.

**Как измерить пользу.** Copy + mesh total; тесты углов и границ.

**Геометрия и LOD.** Кубы и smooth; каждый LOD отдельно.

**Real-world implementation / grounding.** Binary Greedy Meshing halo; Voxel Tools neighbor access

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S03](#s03) [S06](#s06)



<a id="t-B10"></a>

### B10 · RLE / интервалы для слоистых колонок

**Category:** Хранение и доступ к вокселам

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 1 | 3 | 4 | 2 | 2 | 3 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 4 | 4 | 3 | 1 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 2 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 23.0; не процент ускорения и не замена prerequisite.

**Механизм.** Кодировать последовательности одинаковых значений, итерировать runs без разворачивания.

**Primary bottleneck.** RAM и проходы по длинным runs.

**Механизм потенциального выигрыша.** Сильное сжатие пластов и пустоты.

**Algorithmic cost / output / worst case.** Memory O(number of runs); range skip O(runs); alternating voxels worst O(N³) runs с metadata overhead.

**Memory overhead.** Metadata/decoded hot working set; компрессию учитывать отдельно от snapshots.

**Когда внедрять.** Вертикальные слои, дальние колонки, cold storage.

**Когда НЕ внедрять.** Активные хаотические разрушения и мелкие материалы.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B02 A02 · Профиль run lengths.

**Синергии, Technique IDs.** B02 B12 I01

**Конфликты и убывающая отдача.** Random noisy materials уничтожают runs; palette/bitpack часто стабильнее.

**Failure modes.** Шум и шахматка вырождаются; случайная запись сложнее.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Шум и шахматка вырождаются; случайная запись сложнее.

**Как измерить пользу.** Bytes + random edit + sequential scan.

**Геометрия и LOD.** Слоистый мир; не только heightfield.

**Real-world implementation / grounding.** Voxel Tools / OpenVDB / Voxy (по источникам строки)

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S16](#s16)



<a id="t-B11"></a>

### B11 · Morton/Z-order — измеряемая альтернатива

**Category:** Хранение и доступ к вокселам

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 2 | 0 | 1 | 2 | 0 | 3 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 3 | 3 | 3 | 1 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P3 · **Phase:** 2 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 12.2; не процент ускорения и не замена prerequisite.

**Механизм.** Сравнить с row-major для реального набора 3D соседних обращений; не перестраивать всё по моде.

**Primary bottleneck.** Пространственная локальность.

**Механизм потенциального выигрыша.** Может помогать смешанным пространственным запросам.

**Algorithmic cost / output / worst case.** O(1) fixed-width bit interleave, дополнительные инструкции адресации; locality улучшается для некоторых 3D-neighborhoods, не любого scan.

**Memory overhead.** Metadata/decoded hot working set; компрессию учитывать отдельно от snapshots.

**Когда внедрять.** Профиль показывает конфликт нескольких осей доступа.

**Когда НЕ внедрять.** Горячий цикл и так последовательно читает строки.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B05 A02 · B05 как baseline.

**Синергии, Technique IDs.** B14 J01

**Конфликты и убывающая отдача.** Если dominant workload — полный линейный проход B05, Morton часто не окупает decode/address cost.

**Failure modes.** Сложнее индексирование; линейный meshing может стать медленнее.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Сложнее индексирование; линейный meshing может стать медленнее.

**Как измерить пользу.** End-to-end cache misses и время, не красивый layout.

**Геометрия и LOD.** Объёмные запросы.

**Real-world implementation / grounding.** Voxel Tools / OpenVDB / Voxy (по источникам строки)

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S16](#s16) [S19](#s19) [S55](#s55)



<a id="t-B12"></a>

### B12 · Раздельное сжатие cold-данных и рабочей памяти

**Category:** Хранение и доступ к вокселам

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 2 | 4 | 4 | 2 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 32.4; не процент ускорения и не замена prerequisite.

**Механизм.** Архивировать выгруженные секции и LOD независимо; hot данные держать доступными; версионировать формат.

**Primary bottleneck.** I/O и RAM.

**Механизм потенциального выигрыша.** Не заставляет CPU постоянно распаковывать весь мир.

**Algorithmic cost / output / worst case.** Encode/decode O(bytes) для типичного streaming codec; ratio входозависим; incompressible output≈input+headers.

**Memory overhead.** Metadata/decoded hot working set; компрессию учитывать отдельно от snapshots.

**Когда внедрять.** Большой мир, возвраты и медленное хранилище.

**Когда НЕ внедрять.** Малый мир целиком resident, I/O незначимо.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B01 D09 · A03, бюджеты bytes.

**Синергии, Technique IDs.** D12 D15

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Дубли кэша, задержка первого доступа, миграции.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Дубли кэша, задержка первого доступа, миграции.

**Как измерить пользу.** Cold load latency, bytes/read, decode CPU.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools / OpenVDB / Voxy (по источникам строки)

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S18](#s18) [S38](#s38) [S59](#s59) [S60](#s60)



<a id="t-B13"></a>

### B13 · Линеаризованное pointerless sparse-дерево с плотными листьями

**Category:** Данные и локальность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 2 | 3 | 3 | 3 | 2 | 4 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 1 | 4 | 4 | 4 | 0 |

**Recommendation:** ТОЛЬКО ЦЕЛЕВОЙ PROTOTYPE · **Priority:** P3 · **Phase:** 7 · **Confidence:** MEDIUM

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 20.5; не процент ускорения и не замена prerequisite.

**Механизм.** Хранить узлы/листья в переносимом непрерывном буфере с индексами/смещениями вместо CPU pointers.

**Primary bottleneck.** GPU traversal и random pointer chasing.

**Механизм потенциального выигрыша.** Меньше pointer overhead; upload и GPU traversal становятся возможны.

**Algorithmic cost / output / worst case.** Node traversal O(depth) с индексами; память O(active tree nodes+leaf values); compaction/topology rebuild O(tree size).

**Memory overhead.** Metadata/decoded hot working set; компрессию учитывать отдельно от snapshots.

**Когда внедрять.** Большие преимущественно статичные sparse volumes и GPU queries.

**Когда НЕ внедрять.** Горячие плотные секции с частыми случайными правками.

**Scale gate.** Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B01 A02 · Стабильная схема дерева, allocator, версии.

**Синергии, Technique IDs.** J01 G29

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Компактация и topology edits дороги; плохая локальность лучей остаётся.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Компактация и topology edits дороги; плохая локальность лучей остаётся.

**Как измерить пользу.** Bytes/active voxel, traversal time, rebuild latency.

**Геометрия и LOD.** Подходит sparse fields и отдельному cold/far слою.

**Real-world implementation / grounding.** NanoVDB

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S19](#s19) [S48](#s48)



<a id="t-B14"></a>

### B14 · Микротайлы: линейный обход внутри небольших 3D-блоков

**Category:** Данные и локальность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 2 | 0 | 0 | 2 | 0 | 3 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 3 | 3 | 3 | 1 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 2 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 10.8; не процент ускорения и не замена prerequisite.

**Механизм.** Разделить секцию на компактные microtiles; внутри оставить простую линейную адресацию.

**Primary bottleneck.** Конфликт линейного прохода и 3D stencil locality.

**Механизм потенциального выигрыша.** Лучше локальность нескольких направлений; без полной сложности глобального Morton.

**Algorithmic cost / output / worst case.** O(N³) проход; boundaries O(N³/t) при microtile t; locality vs extra address/halo cost измерять.

**Memory overhead.** Metadata/decoded hot working set; компрессию учитывать отдельно от snapshots.

**Когда внедрять.** Один layout обслуживает много 3D stencil/generation passes.

**Когда НЕ внедрять.** Однопроходный mesher уже читает поток последовательно.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B05 B09 · Профиль cache misses; эталон row-major.

**Синергии, Technique IDs.** B09 I04

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Адресная арифметика и halo boundaries могут съесть выигрыш.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Адресная арифметика и halo boundaries могут съесть выигрыш.

**Как измерить пользу.** Cycles/voxel и LLC misses на одинаковых passes.

**Геометрия и LOD.** Независимо от LOD, плотный hot слой.

**Real-world implementation / grounding.** Voxel Tools / OpenVDB / Voxy (по источникам строки)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S55](#s55)



<a id="t-B15"></a>

### B15 · Гистерезис переключения EMPTY/palette/dense/compressed

**Category:** Данные и локальность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 2 | 0 | 0 | 2 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 3 | 3 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 2 · **Confidence:** MEDIUM

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 15.5; не процент ускорения и не замена prerequisite.

**Механизм.** Разные пороги расширения/сжатия; repack только после периода покоя или достаточной экономии.

**Primary bottleneck.** Переупаковки около границы числа материалов или температуры данных.

**Механизм потенциального выигрыша.** Стабильный edit p99; амортизация repack.

**Algorithmic cost / output / worst case.** Стоимость repack O(N³) амортизируется между достаточным числом изменений; не гарантия для adversarial редактирования.

**Memory overhead.** Metadata/decoded hot working set; компрессию учитывать отдельно от snapshots.

**Когда внедрять.** Частые правки меняют palette size; рабочий набор гуляет около лимита.

**Когда НЕ внедрять.** Immutable chunks один раз кодируются.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B03 D10 · B02 B03 B04; byte accounting.

**Синергии, Technique IDs.** D14 D10

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Временно больше RAM; дополнительное состояние.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Временно больше RAM; дополнительное состояние.

**Как измерить пользу.** Repack count, bytes copied, p99 edit latency.

**Геометрия и LOD.** Особенно hot near / cold far.

**Real-world implementation / grounding.** Voxel Tools / OpenVDB / Voxy (по источникам строки)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S19](#s19) [S68](#s68)



<a id="t-C01"></a>

### C01 · Удаление внутренних граней

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 | 4 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 89.3; не процент ускорения и не замена prerequisite.

**Механизм.** Выдавать грань только при незакрытом соседнем покрытии; разделять opaque и специальные модели.

**Primary bottleneck.** Геометрия, meshing, VRAM.

**Механизм потенциального выигрыша.** Обычно первый крупнейший выигрыш против отдельных кубов.

**Algorithmic cost / output / worst case.** 6N³ neighbor tests reference; full solid N³: F=6N², checkerboard occupancy: F=3N³ при чётном N и воздухе снаружи.

**Memory overhead.** Scratch masks + output; worst-case заранее ограничить.

**Когда внедрять.** Любой blocky renderer.

**Когда НЕ внедрять.** Не применять opaque-правило ко всем материалам.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B01 A06 · Таблица свойств материалов.

**Синергии, Technique IDs.** B07 C02 C03

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Air/solid недостаточно для воды, стекла и неполных блоков.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Air/solid недостаточно для воды, стекла и неполных блоков.

**Как измерить пользу.** Число граней; сравнение с эталоном coverage.

**Геометрия и LOD.** Кубы; coarse voxel meshes.

**Real-world implementation / grounding.** 0fps reference algorithms; Sector’s Edge; Binary Greedy Meshing

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S01](#s01) [S07](#s07)



<a id="t-C02"></a>

### C02 · Greedy meshing прямоугольников

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 4 | 3 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 59.1; не процент ускорения и не замена prerequisite.

**Механизм.** На каждой плоскости объединять совместимые видимые клетки в прямоугольники.

**Primary bottleneck.** Число quads и bandwidth.

**Механизм потенциального выигрыша.** Отличен на стенах, пластах и ровных поверхностях.

**Algorithmic cost / output / worst case.** Для обычной mask-clearing реализации O(N³+output); solid same-material cube Q=6; worst Q=F=Θ(N³). Не глобально минимальная rect cover.

**Memory overhead.** Scratch masks + output; worst-case заранее ограничить.

**Когда внедрять.** Геометрия живёт долго или vertex-bound.

**Когда НЕ внедрять.** Частые правки и почти нет сливаемых участков.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C01 C05 · C01, merge contract.

**Синергии, Technique IDs.** C05 C08 C09

**Конфликты и убывающая отдача.** C03 предпочтительнее по rebuild latency; при C09 и fragment-bound shading дальнейшее сокращение quad count менее ценно.

**Failure modes.** Не глобальный минимум; мало помогает шахматке; build может дороже.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Не глобальный минимум; мало помогает шахматке; build может дороже.

**Как измерить пользу.** Mesh bytes + build ms + GPU ms вместе.

**Геометрия и LOD.** Кубы; применим на каждом voxel LOD.

**Real-world implementation / grounding.** 0fps reference greedy implementation

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S01](#s01) [S02](#s02)



<a id="t-C03"></a>

### C03 · Run-based / strip meshing

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 3 | 3 | 3 | 3 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 3 | 3 | 3 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 53.6; не процент ускорения и не замена prerequisite.

**Механизм.** Сливать вдоль одной оси/полосы, избегая дорогого поиска крупных прямоугольников.

**Primary bottleneck.** Задержка перестройки.

**Механизм потенциального выигрыша.** Часто удобнее для массовых разрушений.

**Algorithmic cost / output / worst case.** O(N³+Q); объединение только одной оси уменьшает search cost; при плоской поверхности обычно больше Q, чем rectangles.

**Memory overhead.** Scratch masks + output; worst-case заранее ограничить.

**Когда внедрять.** Важнее быстро показать правку, чем минимальный меш.

**Когда НЕ внедрять.** Статичный vertex-bound мир.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C01 C05 · C01, сравнение с C02.

**Синергии, Technique IDs.** D14 C07

**Конфликты и убывающая отдача.** На стабильных больших плоскостях C02 выдаёт более компактный меш; не считать run оптимальным на все времена.

**Failure modes.** Больше quads, чем у хорошего 2D greedy.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Больше quads, чем у хорошего 2D greedy.

**Как измерить пользу.** p99 edit→visible и размер выходного меша.

**Геометрия и LOD.** Кубы.

**Real-world implementation / grounding.** Sector’s Edge

**Evidence type.** CODE / ENGINE / API; PUBLISHED BENCH (scope-limited)

**Числа и границы применимости.** Sector’s Edge: 807 chunks, single-threaded three runs, total4158→722ms; 5.15→0.89ms avg; historical end-to-mesh implementation-specific.

**Sources:** [S04](#s04) [S05](#s05)



<a id="t-C04"></a>

### C04 · Binary greedy meshing

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 2 | 0 | 2 | 2 | 3 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 3 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 30.4; не процент ускорения и не замена prerequisite.

**Механизм.** Генерировать face masks битовыми сдвигами; объединять оставшиеся runs/rectangles.

**Primary bottleneck.** CPU face discovery и meshing.

**Механизм потенциального выигрыша.** Очень компактное и быстрое occupancy-ядро.

**Algorithmic cost / output / worst case.** Masks O(N³/W)+material lookups/output; worst Θ(N³) quads; word-parallel speedup не относится ко всему pipeline.

**Memory overhead.** Scratch masks + output; worst-case заранее ограничить.

**Когда внедрять.** Профиль показывает meshing bottleneck на кубах.

**Когда НЕ внедрять.** Основная цена — свет, генерация или upload.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B07 C01 C05 C11 · B07, C02, эталон C01.

**Синергии, Technique IDs.** B07 C09 C11

**Конфликты и убывающая отдача.** Не заменяет C05; occupancy не кодирует arbitrary models/AO/прозрачность. Подготовку B07 учитывать отдельно.

**Failure modes.** Границы слова, carry, материалы/AO усложняют; подготовка масок не бесплатна. Опубликованные 50–200 μs не включают подготовку occupancy внутри основной функции; max 64³ включает halo, drawable interior 62³ в этой реализации.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Границы слова, carry, материалы/AO усложняют; подготовка масок не бесплатна. Опубликованные 50–200 μs не включают подготовку occupancy внутри основной функции; max 64³ включает halo, drawable interior 62³ в этой реализации.

**Как измерить пользу.** Mask maintenance + snapshot + meshing + output allocation + upload вместе; dense/noisy/material/AO scenes отдельно.

**Геометрия и LOD.** Кубы, не универсальные block models.

**Real-world implementation / grounding.** Binary Greedy Meshing v2

**Evidence type.** CODE / ENGINE / API; PUBLISHED BENCH (scope-limited)

**Числа и границы применимости.** README Ryzen3800X: typical50–200μs, screenshot avg74μs single-thread/108μs pool; occupancy stage outside main function; not comparable to C03 absolute times.

**Sources:** [S03](#s03)



<a id="t-C05"></a>

### C05 · Ключ слияния и совместимость интерполяции

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** БАЗОВЫЙ ИНВАРИАНТ / ИЗМЕРЕНИЕ · **Priority:** P0 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 0.0; не процент ускорения и не замена prerequisite.

**Механизм.** Учитывать направление, материал, UV, render layer, AO/light; проверять поле после удаления внутренних вершин.

**Primary bottleneck.** Корректность greedy.

**Механизм потенциального выигрыша.** Не ломает свет, текстуры и прозрачность.

**Algorithmic cost / output / worst case.** Merge key сравнение O(1) при packed attrs; constraints могут дать Q=F; неверная interpolation меняет lighting несмотря на равные materials.

**Memory overhead.** Scratch masks + output; worst-case заранее ограничить.

**Когда внедрять.** Любое слияние граней с атрибутами.

**Когда НЕ внедрять.** Не убирать проверки ради красивого quad count.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C01 A06 · Описанная модель shader interpolation.

**Синергии, Technique IDs.** H04 H08 C15

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Ограничивает слияние; одной равной пары corner tuples недостаточно в общем случае.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Ограничивает слияние; одной равной пары corner tuples недостаточно в общем случае.

**Как измерить пользу.** Image diff на градиентах света и AO.

**Геометрия и LOD.** Кубы; LOD с атрибутами.

**Real-world implementation / grounding.** 0fps reference algorithms; Sector’s Edge; Binary Greedy Meshing

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S02](#s02) [S40](#s40) [S41](#s41)



<a id="t-C06"></a>

### C06 · Быстрый меш сейчас, качественный после паузы

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 2 | 2 | 2 | 2 | 4 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 3 | 4 | 3 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 3 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 20.3; не процент ускорения и не замена prerequisite.

**Механизм.** Срочно culled/run mesh; затем greedy для стабилизировавшейся секции с низким приоритетом.

**Primary bottleneck.** Первая видимость и интерактивность.

**Механизм потенциального выигрыша.** Снижает latency, сохраняя хороший steady state.

**Algorithmic cost / output / worst case.** Cfast+Cquality вместо одного meshing; p99 initial latency ниже, CPU sum выше; отменять второй pass при load.

**Memory overhead.** Scratch masks + output; worst-case заранее ограничить.

**Когда внедрять.** Потоковые bursts и последующая длительная видимость.

**Когда НЕ внедрять.** Секция меняется непрерывно или система уже перегружена.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C02 C03 D03 D04 · Versioning, backpressure.

**Синергии, Technique IDs.** D03 D14

**Конфликты и убывающая отдача.** Повторный meshing повышает суммарный CPU; при backlog D04 сначала запретить quality pass.

**Failure modes.** Двойные CPU/upload затраты и риск вечной очереди.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Двойные CPU/upload затраты и риск вечной очереди.

**Как измерить пользу.** First-visible latency + суммарная работа.

**Геометрия и LOD.** Кубы; coarse→fine аналог отдельно.

**Real-world implementation / grounding.** 0fps reference algorithms; Sector’s Edge; Binary Greedy Meshing

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S01](#s01) [S06](#s06)



<a id="t-C07"></a>

### C07 · Dirty subchunks / независимые mesh tiles

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 0 | 0 | 2 | 4 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 2 | 2 | 3 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 3 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 18.8; не процент ускорения и не замена prerequisite.

**Механизм.** Разбить большую секцию на небольшие независимые области; пересобирать задетые с halo.

**Primary bottleneck.** Цена локального remesh.

**Механизм потенциального выигрыша.** Локальные правки не трогают весь меш.

**Algorithmic cost / output / worst case.** Rebuild O(k·t³) tiles вместо N³, плюс boundary dependencies; worst k=(N/t)³ и дополнительные quads на tile edges.

**Memory overhead.** Scratch masks + output; worst-case заранее ограничить.

**Когда внедрять.** Много одиночных правок в больших секциях.

**Когда НЕ внедрять.** Большие массовые изменения или submission-bound.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C01 A05 D02 · B09, GPU arena.

**Синергии, Technique IDs.** A05 D02 E14

**Конфликты и убывающая отдача.** Теряются merges между tiles; C02 качество снижается, E14 сложнее из-за variable-sized outputs.

**Failure modes.** Больше границ, хуже greedy, больше metadata/draw ranges.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Больше границ, хуже greedy, больше metadata/draw ranges.

**Как измерить пользу.** Edit cost против роста quads и draw CPU.

**Геометрия и LOD.** Кубы и smooth.

**Real-world implementation / grounding.** 0fps reference algorithms; Sector’s Edge; Binary Greedy Meshing

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S01](#s01) [S06](#s06)



<a id="t-C08"></a>

### C08 · Локальные целочисленные координаты и quantization

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 2 | 4 | 4 | 3 | 2 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 41.0; не процент ускорения и не замена prerequisite.

**Механизм.** Хранить координаты внутри секции компактно; origin и scale задавать отдельно.

**Primary bottleneck.** Vertex bandwidth и VRAM.

**Механизм потенциального выигрыша.** Меньше байт; кубические вершины часто точны целочисленно.

**Algorithmic cost / output / worst case.** Position bits≈3ceil(log2(N+1)); normal axis/sign часто выводятся из face type. Range/overflow tests обязательны.

**Memory overhead.** Scratch masks + output; worst-case заранее ограничить.

**Когда внедрять.** Большие voxel meshes.

**Когда НЕ внедрять.** Атрибуты требуют точности, не помещающейся в формат.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A06 · Описанный vertex format.

**Синергии, Technique IDs.** J05 C09

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Разрядность, смещения и смоделированные выступы требуют контракта.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Разрядность, смещения и смоделированные выступы требуют контракта.

**Как измерить пользу.** Bytes/vertex; ошибки на границах диапазона.

**Геометрия и LOD.** Кубы и quantized smooth.

**Real-world implementation / grounding.** Sector’s Edge packed uint vertex

**Evidence type.** CODE / ENGINE / API; PUBLISHED BENCH (scope-limited)

**Числа и границы применимости.** Sector’s Edge uses packed uint; Vercidium later0.89→0.48ms includes several changes, not just vertex format.

**Sources:** [S03](#s03) [S38](#s38)



<a id="t-C09"></a>

### C09 · Упакованные quad records и vertex pulling

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 4 | 4 | 3 | 2 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 4 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 29.7; не процент ускорения и не замена prerequisite.

**Механизм.** Хранить origin, extent, orientation, material; вершины восстанавливать по vertex ID в shader.

**Primary bottleneck.** Upload/VRAM и формат геометрии.

**Механизм потенциального выигрыша.** Убирает дублируемые vertex данные.

**Algorithmic cost / output / worst case.** Quad storage q bytes: Qq+side data вместо 4QV+indices; shader invocation/vertex reuse зависит от indexed draw, не только pulling.

**Memory overhead.** 8 B/quad в конкретном Binary Greedy формате плюс chunk/material/light tables.

**Когда внедрять.** Геометрия/передача ограничивают производительность.

**Когда НЕ внедрять.** Shader-bound или сложные атрибуты на каждой вершине.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C08 C05 E01 · C08, собственный shader pipeline.

**Синергии, Technique IDs.** E01 E04 C10

**Конфликты и убывающая отдача.** Противопоставлять pulling и indexing неправильно: C10 сохраняет reuse; C16/E17 могут мало добавить к уже 8-byte quad.

**Failure modes.** Shader decode и buffer loads могут проиграть vertex fetch; не все quads влезут в 8 байт. Vertex pulling совместим с indexed drawing. Non-indexed вывод может потерять vertex reuse; 8 bytes/quad не включают все side tables/materials.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Shader decode и buffer loads могут проиграть vertex fetch; не все quads влезут в 8 байт. Vertex pulling совместим с indexed drawing. Non-indexed вывод может потерять vertex reuse; 8 bytes/quad не включают все side tables/materials.

**Как измерить пользу.** Total GPU ms и upload bytes против обычного VBO.

**Геометрия и LOD.** Greedy cube quads.

**Real-world implementation / grounding.** Binary Greedy Meshing; Kitware VTK indexed-pulling prototype

**Evidence type.** CODE / ENGINE / API; PUBLISHED BENCH (scope-limited)

**Числа и границы применимости.** Kitware2026 A5000: nonindexed pulling0.31ms, indexed0.18ms, VBO/IBO0.19ms; shared-mesh prototype, not general voxel uplift.

**Sources:** [S03](#s03) [S47](#s47)



<a id="t-C10"></a>

### C10 · Общий индексный шаблон и 16-bit индексы

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 2 | 2 | 3 | 3 | 2 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 3 · **Confidence:** MEDIUM

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 31.9; не процент ускорения и не замена prerequisite.

**Механизм.** Для регулярных quads использовать повторяемый шаблон; baseVertex и порции в пределах индекса.

**Primary bottleneck.** Index memory и генерация.

**Механизм потенциального выигрыша.** Просто уменьшает повторную работу и память.

**Algorithmic cost / output / worst case.** Nonindexed 6QV; indexed 4QV+6QI; экономия только 2V>6I без shared template. 16-bit local indices ограничены 65536 адресуемыми вершинами.

**Memory overhead.** Scratch masks + output; worst-case заранее ограничить.

**Когда внедрять.** Обычный indexed quad mesh.

**Когда НЕ внедрять.** Получается слишком много порций или уже pulling.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C08 A02 · Выбранный vertex layout.

**Синергии, Technique IDs.** C09 E04

**Конфликты и убывающая отдача.** При 4-byte vertex private uint16 indices могут увеличить объём; shared template меняет tradeoff.

**Failure modes.** 16-bit ограничивает диапазон; pulling может обойтись иначе. Indexing не всегда экономит RAM: при 4-byte vertex 6V=24 B, а 4V+6×uint16=28 B на quad; shared template меняет этот расчёт.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: 16-bit ограничивает диапазон; pulling может обойтись иначе. Indexing не всегда экономит RAM: при 4-byte vertex 6V=24 B, а 4V+6×uint16=28 B на quad; shared template меняет этот расчёт.

**Как измерить пользу.** Общие index bytes и число subdraws.

**Геометрия и LOD.** Кубы.

**Real-world implementation / grounding.** 0fps reference algorithms; Sector’s Edge; Binary Greedy Meshing

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S03](#s03) [S21](#s21) [S38](#s38)



<a id="t-C11"></a>

### C11 · Переиспользование scratch и предвыделение вывода

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 3 | 0 | 0 | 3 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 3 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P0 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 36.0; не процент ускорения и не замена prerequisite.

**Механизм.** Per-worker scratch; capacity по прошлому размеру или безопасной оценке; ограничить oversized pools.

**Primary bottleneck.** Аллокации и GC в meshing.

**Механизм потенциального выигрыша.** Ровнее latency, меньше allocator contention.

**Algorithmic cost / output / worst case.** Scratch allocation amortized O(1); capacity растёт геометрически; retained peak memory может превысить live work.

**Memory overhead.** На worker retained scratch capacity; peak можно ограничить отдельным budget.

**Когда внедрять.** Много rebuild/секунду.

**Когда НЕ внедрять.** Меши строятся один раз и аллокации не видны.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D07 · Чёткий владелец scratch.

**Синергии, Technique IDs.** D06 E15

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Удержание гигантских буферов после worst-case сцены.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Удержание гигантских буферов после worst-case сцены.

**Как измерить пользу.** Allocations/job и peak retained capacity.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** 0fps reference algorithms; Sector’s Edge; Binary Greedy Meshing

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S04](#s04) [S06](#s06)



<a id="t-C12"></a>

### C12 · Предвычисленные модели, face coverage и lookup tables

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 3 | 3 | 3 | 3 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 3 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 49.3; не процент ускорения и не замена prerequisite.

**Механизм.** Подготовить шаблоны моделей, rotated faces, opaque coverage и small-state LUT при загрузке ресурсов.

**Primary bottleneck.** Повторная геометрическая логика.

**Механизм потенциального выигрыша.** Убирает повторные вычисления на миллионах блоков.

**Algorithmic cost / output / worst case.** Coverage table query O(1); table O(model pairs·faces) при попарном хранении, factorized masks уменьшают размер.

**Memory overhead.** Scratch masks + output; worst-case заранее ограничить.

**Когда внедрять.** Набор типов ограничен и многократно повторяется.

**Когда НЕ внедрять.** Почти каждый блок уникален или сильно деформируется.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C01 A06 H03 · Версия registry/models.

**Синергии, Technique IDs.** H03 J03

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Resource-pack смена инвалидирует; огромный LUT может вредить кэшу.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Resource-pack смена инвалидирует; огромный LUT может вредить кэшу.

**Как измерить пользу.** Mesh CPU + размер таблиц и invalidate cost.

**Геометрия и LOD.** Кубы и неполные модели.

**Real-world implementation / grounding.** 0fps reference algorithms; Sector’s Edge; Binary Greedy Meshing

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S07](#s07) [S40](#s40) [S43](#s43)



<a id="t-C13"></a>

### C13 · Monotone meshing как сравнительный кандидат

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 2 | 2 | 2 | 2 | 0 | 3 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 3 | 3 | 3 | 1 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P3 · **Phase:** 3 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 14.3; не процент ускорения и не замена prerequisite.

**Механизм.** Разбивать поверхности на monotone polygons и triangulate.

**Primary bottleneck.** Vertex count в отдельных поверхностях.

**Механизм потенциального выигрыша.** Иногда меньше вершин, чем у greedy quads.

**Algorithmic cost / output / worst case.** Scan-based decomposition + triangulation O(N³+output) при соответствующей реализации; topology/material splits ухудшают mesh.

**Memory overhead.** Scratch masks + output; worst-case заранее ограничить.

**Когда внедрять.** Есть доказанный vertex bottleneck и время на сравнение.

**Когда НЕ внедрять.** Нужен самый простой быстрый editable mesher.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C01 C05 A02 · C02 baseline.

**Синергии, Technique IDs.** C14 C05

**Конфликты и убывающая отдача.** Нет общего доказательства превосходства greedy; меньший vertex count не компенсирует автоматически CPU cost.

**Failure modes.** Больше логики; выигрыш зависит от сцены и vertex shader.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Больше логики; выигрыш зависит от сцены и vertex shader.

**Как измерить пользу.** Build + vertex invocations + GPU ms.

**Геометрия и LOD.** Кубы.

**Real-world implementation / grounding.** 0fps greedy-vs-monotone comparison

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S02](#s02)



<a id="t-C14"></a>

### C14 · Index/vertex locality после meshing

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 2 | 2 | 2 | 2 | 2 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 4 | 4 | 3 | 1 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 29.1; не процент ускорения и не замена prerequisite.

**Механизм.** Переупорядочить индексы и vertex data; оценить overdraw ordering отдельно.

**Primary bottleneck.** Vertex cache и fetch.

**Механизм потенциального выигрыша.** Полезно для нерегулярных и smooth meshes.

**Algorithmic cost / output / worst case.** Обычно linear-ish reorder по triangles; оптимизирует reuse/cache fetch, но runtime benefit зависит от GPU и topology.

**Memory overhead.** Scratch masks + output; worst-case заранее ограничить.

**Когда внедрять.** Меш живёт долго и GPU-геометрия дорога.

**Когда НЕ внедрять.** Частые rebuild небольших независимых quads.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C08 A02 · Измерение reuse/cache.

**Синергии, Technique IDs.** C16 G19

**Конфликты и убывающая отдача.** После C09 procedural quads оптимизировать обычный vertex cache почти нечего; цена сортировки плохо окупается на dynamic chunks.

**Failure modes.** Дополнительная postprocess CPU; quads уже могут иметь хорошую локальность.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Дополнительная postprocess CPU; quads уже могут иметь хорошую локальность.

**Как измерить пользу.** Total build cost против GPU экономии.

**Геометрия и LOD.** Особенно smooth/static LOD.

**Real-world implementation / grounding.** meshoptimizer

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S38](#s38)



<a id="t-C15"></a>

### C15 · Детерминированные границы и T-junction tests

**Category:** Построение и формат мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 1 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** БАЗОВЫЙ ИНВАРИАНТ / ИЗМЕРЕНИЕ · **Priority:** P0 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 3.7; не процент ускорения и не замена prerequisite.

**Механизм.** Единая integer lattice и преобразования соседей; стресс-тест больших координат; при нужде разбивать совпадающие edges.

**Primary bottleneck.** Трещины и мерцание.

**Механизм потенциального выигрыша.** Убирает класс трудноуловимых дефектов.

**Algorithmic cost / output / worst case.** Boundary coordinates deterministic O(1)/vertex; T-junction не обязательно topology crack, но precision/raster precision могут дать gaps.

**Memory overhead.** Scratch masks + output; worst-case заранее ограничить.

**Когда внедрять.** Greedy, соседние чанки и LOD.

**Когда НЕ внедрять.** Не считать «на моём GPU не видно» доказательством.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B09 A06 J05 · C08, camera-relative.

**Синергии, Technique IDs.** B09 J05 G13

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Edge splitting увеличивает mesh; раздувание quads может создавать overlap.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Edge splitting увеличивает mesh; раздувание quads может создавать overlap.

**Как измерить пользу.** Щели на grazing angles, швы, несколько GPU.

**Геометрия и LOD.** Кубы и mixed LOD.

**Real-world implementation / grounding.** 0fps reference algorithms; Sector’s Edge; Binary Greedy Meshing

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S02](#s02) [S03](#s03) [S34](#s34)



<a id="t-C16"></a>

### C16 · Lossless mesh codec для диска/сети, не hot vertex fetch

**Category:** Построение мешей

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 3 | 3 | 4 | 2 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 4 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 32.4; не процент ускорения и не замена prerequisite.

**Механизм.** Кодировать index/vertex streams для загрузки; декодировать в подходящий GPU resident формат.

**Primary bottleneck.** IO и хранение готовых мешей.

**Механизм потенциального выигрыша.** Меньше сетевых/дисковых байтов; готовые production codecs.

**Algorithmic cost / output / worst case.** Decode линейно stream size; compressed IO + decoded/staging/GPU копии создают peak выше file size.

**Memory overhead.** Scratch masks + output; worst-case заранее ограничить.

**Когда внедрять.** Меши повторно стримятся и IO дороже decode.

**Когда НЕ внедрять.** Меш живёт один кадр; CPU generation и так bottleneck.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C08 D09 · D09 D12; quantized format.

**Синергии, Technique IDs.** D12 D15 C08

**Конфликты и убывающая отдача.** После B12 нельзя дважды ожидать одинаковый codec gain; GPU-hot формат и disk codec решают разные задачи.

**Failure modes.** Decode CPU, staging peak, несовместимость кэша после смены формата.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Decode CPU, staging peak, несовместимость кэша после смены формата.

**Как измерить пользу.** IO+decode+upload end-to-end, не только ratio.

**Геометрия и LOD.** Static/far LOD caches; динамику кодировать после покоя.

**Real-world implementation / grounding.** meshoptimizer codecs

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S38](#s38)



<a id="t-D01"></a>

### D01 · Пакетные правки и dedup dirty-задач

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 0 | 0 | 2 | 4 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 2 | 2 | 4 | 4 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 43.0; не процент ускорения и не замена prerequisite.

**Механизм.** Собрать правки за транзакцию/кадр; каждой зависимости поставить dirty один раз.

**Primary bottleneck.** Повторный remesh и locks.

**Механизм потенциального выигрыша.** Особенно полезно взрывам, кистям и worldgen.

**Algorithmic cost / output / worst case.** k edits в одной секции → один scheduled rebuild вместо k; worst edits во всех разных секциях не coalesce.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** Несколько изменений задевают одни секции.

**Когда НЕ внедрять.** Правки действительно независимы и редки.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A04 · Dirty registry.

**Синергии, Technique IDs.** D02 D17

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Не откладывать интерактивную правку безлимитно.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Не откладывать интерактивную правку безлимитно.

**Как измерить пользу.** Rebuild/edit batch и edit→visible.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools; Cesium Native (общие streaming принципы)

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S10](#s10)



<a id="t-D02"></a>

### D02 · Граф зависимостей и точная dirty-область

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 0 | 0 | 2 | 4 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 2 | 3 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 31.7; не процент ускорения и не замена prerequisite.

**Механизм.** Для stencil r расширить edit AABB на r; обновить зависимые mesh/light/LOD, а не весь мир.

**Primary bottleneck.** Лишние или пропущенные rebuild.

**Механизм потенциального выигрыша.** Минимум работы при явной корректности.

**Algorithmic cost / output / worst case.** Dirty stencil radius h; interior edit обычно 1 секция, near corner до 8 для h=1 при N>2; свет/LOD имеют отдельные радиусы.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** AO, соседние грани, smooth filter, LOD.

**Когда НЕ внедрять.** Нельзя всегда ограничить освещение одним halo.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A03 B09 · Модель зависимостей.

**Синергии, Technique IDs.** B09 G07 H06

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Свет может распространяться далеко; stencil не описывает всё.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Свет может распространяться далеко; stencil не описывает всё.

**Как измерить пользу.** Обновления на face/edge/corner правках.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools; Cesium Native (общие streaming принципы)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S40](#s40) [S42](#s42)



<a id="t-D03"></a>

### D03 · Версии задач и отбрасывание stale результатов

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 0 | 0 | 2 | 3 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 3 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 25.0; не процент ускорения и не замена prerequisite.

**Механизм.** Job хранит версии центра и зависимостей; перед публикацией проверить их; obsolete result не показывать.

**Primary bottleneck.** Гонки и возврат старой геометрии.

**Механизм потенциального выигрыша.** Простой способ не откатить мир после async edit.

**Algorithmic cost / output / worst case.** Version check O(1) до publish; не возвращает CPU уже завершённого meshing. ABA предотвращать monotonic generation.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** Параллельный meshing и streaming.

**Когда НЕ внедрять.** Только строго последовательный неизменный мир.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A03 · A03, стабильные revision counters.

**Синергии, Technique IDs.** D17 D08 G30

**Конфликты и убывающая отдача.** Отбрасывание готового результата не возвращает уже потраченный CPU; нужен D17 при высокой stale fraction.

**Failure modes.** Частые отмены тратят CPU; starvation требует политики.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Частые отмены тратят CPU; starvation требует политики.

**Как измерить пользу.** Число stale jobs; отсутствие старых блоков.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Versioned publication — инженерный синтез; Voxel Tools async precedent

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S10](#s10)



<a id="t-D04"></a>

### D04 · Приоритетная ограниченная очередь и backpressure

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 2 | 3 | 2 | 3 | 4 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 47.8; не процент ускорения и не замена prerequisite.

**Механизм.** Ранжировать по видимости/ошибке/дистанции/возрасту; ограничить inflight jobs и bytes.

**Primary bottleneck.** Фризы, backlog и OOM.

**Механизм потенциального выигрыша.** Удерживает latency и память при движении.

**Algorithmic cost / output / worst case.** Heap O(log Q) на enqueue; bounded Q даёт O(Q) metadata. λ≥μ требует снижения demand, не только сортировки.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** Бесконечный мир, телепорт, быстрый полёт.

**Когда НЕ внедрять.** Не заменяет устранение постоянно медленного генератора.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A03 A01 · A01, A03.

**Синергии, Technique IDs.** D05 D06 D13

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** При постоянном спросе выше мощности качество придётся снижать.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: При постоянном спросе выше мощности качество придётся снижать.

**Как измерить пользу.** Возраст очереди, bytes inflight, p99.

**Геометрия и LOD.** Все и особенно LOD.

**Real-world implementation / grounding.** Voxel Tools; Cesium Native (общие streaming принципы)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S18](#s18)



<a id="t-D05"></a>

### D05 · Бюджеты upload, publish и уничтожения за кадр

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 4 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 14.6; не процент ускорения и не замена prerequisite.

**Механизм.** Ограничить объём/время операций; маленький near-edit budget отдельно; не делать весь backlog за кадр.

**Primary bottleneck.** Main-thread spikes.

**Механизм потенциального выигрыша.** Стабилизирует frame pacing.

**Algorithmic cost / output / worst case.** Работа кадра ≤soft budget при малых indivisible tasks; одна долгая задача всё равно может пробить бюджет.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** Появление или выгрузка множества чанков.

**Когда НЕ внедрять.** Жёстко фиксированный маленький набор ресурсов.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D04 · D04, GPU fences.

**Синергии, Technique IDs.** E03 D18

**Конфликты и убывающая отдача.** Бюджет уменьшает spikes, но может повысить edit→visible latency; при λ≥μ без G22 очередь не стабилизируется.

**Failure modes.** Увеличивает время догрузки; budget не должен голодать.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Увеличивает время догрузки; budget не должен голодать.

**Как измерить пользу.** p99 frame и задержка видимости.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools; Cesium Native (общие streaming принципы)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S29](#s29)



<a id="t-D06"></a>

### D06 · Snapshot при исполнении, не на всё будущее

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 4 | 0 | 0 | 4 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 3 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P1 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 32.3; не процент ускорения и не замена prerequisite.

**Механизм.** В очереди хранить компактное описание; данные копировать, когда worker готов, под короткой защитой.

**Primary bottleneck.** Пиковая RAM queued jobs.

**Механизм потенциального выигрыша.** Не размножает большие снимки для устаревших задач.

**Algorithmic cost / output / worst case.** Snapshot memory O(workers·snapshot size) вместо O(queue length·snapshot size); lock duration важнее количества jobs.

**Memory overhead.** Snapshots только running jobs; queued jobs metadata-only.

**Когда внедрять.** Очередь содержит сотни ещё не начатых задач.

**Когда НЕ внедрять.** Требуется исторический snapshot конкретной транзакции.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D04 B01 · D03, D04.

**Синергии, Technique IDs.** B04 C11

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Нужны согласованность и контроль времени блокировки.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Нужны согласованность и контроль времени блокировки.

**Как измерить пользу.** Peak RAM и время locks.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools; Cesium Native (общие streaming принципы)

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06)



<a id="t-D07"></a>

### D07 · Пулы workers без oversubscription

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 0 | 0 | 0 | 3 | 1 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P0 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 28.4; не процент ускорения и не замена prerequisite.

**Механизм.** Оставлять ресурс main/render/I/O; настраивать concurrency, разные классы задач ограничивать.

**Primary bottleneck.** Contention и frame stalls.

**Механизм потенциального выигрыша.** Часто проще и лучше «все ядра всегда».

**Algorithmic cost / output / worst case.** T≈serial+parallel/P+overhead, предел по memory bandwidth; worker count не равен hardware thread count автоматически.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** Meshing грузит CPU во время игры.

**Когда НЕ внедрять.** Не фиксировать универсально threads=cores−1.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D04 A01 · A01.

**Синергии, Technique IDs.** E15 D04

**Конфликты и убывающая отдача.** После saturation памяти больше потоков ухудшают p99; E15 не лечит лимит RAM bandwidth.

**Failure modes.** Оптимум зависит от CPU, SMT и memory bandwidth.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Оптимум зависит от CPU, SMT и memory bandwidth.

**Как измерить пользу.** p99 кадра и jobs/s при разных pool sizes.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools; Cesium Native (общие streaming принципы)

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06)



<a id="t-D08"></a>

### D08 · Старый меш до готовности нового + безопасный swap

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 4 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 14.6; не процент ускорения и не замена prerequisite.

**Механизм.** Новый меш публиковать после upload; старый освободить после GPU fence.

**Primary bottleneck.** Дыры и синхронное ожидание.

**Механизм потенциального выигрыша.** Не блокирует кадр на rebuild.

**Algorithmic cost / output / worst case.** Swap handles O(1), dual residency old+new временно; free после последнего GPU use и consumer epoch.

**Memory overhead.** Old+new meshes и GPU retirement window одновременно.

**Когда внедрять.** Async rebuild и streaming.

**Когда НЕ внедрять.** Правила gameplay требуют немедленного точного визуального ответа.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D03 · D03, GPU lifetime.

**Синергии, Technique IDs.** G05 G30 E03

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Временно старая геометрия; её нельзя считать актуальным окклюдером после разрушения.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Временно старая геометрия; её нельзя считать актуальным окклюдером после разрушения.

**Как измерить пользу.** Длительность stale view и отсутствие use-after-free.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools; Cesium Native (общие streaming принципы)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S10](#s10) [S23](#s23) [S29](#s29)



<a id="t-D09"></a>

### D09 · Ключ кэша включает версии всех влияющих входов

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 2 | 2 | 2 | 2 | 3 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 39.6; не процент ускорения и не замена prerequisite.

**Механизм.** Coord/world/LOD + revisions соседей + mesher/filter/model/light schema; content hash только если окупается.

**Primary bottleneck.** Устаревшие cached meshes/LOD.

**Механизм потенциального выигрыша.** Правильная повторная загрузка и обновление ресурсов.

**Algorithmic cost / output / worst case.** Key lookup expected O(1); key включает source/neighbor/generator/material/mesher/light versions по реальным зависимостям.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** RAM/disk mesh cache или пересборки в фоне.

**Когда НЕ внедрять.** Не использовать только координату чанка.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A03 · D02, D03.

**Синергии, Technique IDs.** G07 G23 D12

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Полный hash может стоить дороже пересборки; ключи надо документировать.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Полный hash может стоить дороже пересборки; ключи надо документировать.

**Как измерить пользу.** Cache hit после смены ресурсов не должен быть ложным.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Dependency-complete cache keys — инженерный синтез

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S10](#s10) [S38](#s38)



<a id="t-D10"></a>

### D10 · Кэш ограничивать байтами, не числом чанков

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 4 | 4 | 3 | 4 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 52.9; не процент ускорения и не замена prerequisite.

**Механизм.** Отдельные лимиты voxels, CPU meshes, GPU meshes, LOD, scratch, pending free.

**Primary bottleneck.** Непредсказуемые RAM/VRAM peaks.

**Механизм потенциального выигрыша.** Одна шахматная секция не ломает «лимит 1000 чанков».

**Algorithmic cost / output / worst case.** O(1) accounting при allocate/free; peak=live+in-flight+scratch+retired+cache, не только visible bytes.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** Большой или неоднородный мир.

**Когда НЕ внедрять.** Почти никогда не достаточно счётчика чанков.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A03 A01 · A03, allocator telemetry.

**Синергии, Technique IDs.** D11 G22

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Нужен точный учёт shared и deferred allocations.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Нужен точный учёт shared и deferred allocations.

**Как измерить пользу.** Peak и steady bytes каждого пула.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools; Cesium Native (общие streaming принципы)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S18](#s18) [S31](#s31)



<a id="t-D11"></a>

### D11 · LRU + pinning нужных родителей и приоритет воссоздания

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 2 | 3 | 3 | 2 | 4 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 2 · **Confidence:** MEDIUM

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 33.4; не процент ускорения и не замена prerequisite.

**Механизм.** Начать с byte-LRU; защитить активное покрытие; cost-aware eviction только по измерениям.

**Primary bottleneck.** Повторная генерация и дыры LOD.

**Механизм потенциального выигрыша.** Меньше cache thrash при возврате.

**Algorithmic cost / output / worst case.** LRU O(1) при list+hash; weighted eviction сложнее. Parent pinning может превысить бюджет при отсутствии admission policy.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** Повторные маршруты и LOD fallback.

**Когда НЕ внедрять.** Малый cache и однонаправленное движение без возвратов.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D09 D10 · D10, корректный coverage cut.

**Синергии, Technique IDs.** G05 D12 D13

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Сложный score может удержать бесполезные дорогие объекты.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Сложный score может удержать бесполезные дорогие объекты.

**Как измерить пользу.** Hit rate, reload ms, pinned bytes.

**Геометрия и LOD.** Все, особенно LOD.

**Real-world implementation / grounding.** Voxel Tools; Cesium Native (общие streaming принципы)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S10](#s10) [S18](#s18)



<a id="t-D12"></a>

### D12 · Дисковый кэш производных мешей/LOD

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 3 | 0 | 0 | 2 | 3 | 3 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 4 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 23.5; не процент ускорения и не замена prerequisite.

**Механизм.** Сохранять portable engine-format с version/checksum; canonical voxels хранить независимо.

**Primary bottleneck.** Повторный world load.

**Механизм потенциального выигрыша.** Повторный вход быстрее без нового meshing.

**Algorithmic cost / output / worst case.** Hit: IO+decode+upload; miss: generate+mesh+write; break-even зависит от повторений и invalidation probability.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** Часто возвращаются в дорогие стабильные области.

**Когда НЕ внедрять.** Процедура дешевле I/O или мир постоянно меняется.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D09 D10 B12 · D09, D10.

**Синергии, Technique IDs.** C16 B12 G20

**Конфликты и убывающая отдача.** Если direct regeneration I03/G27 дешевле IO+decode, derived cache невыгоден.

**Failure modes.** Диск, миграции, invalidation; shader/format changes могут обнулить пользу.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Диск, миграции, invalidation; shader/format changes могут обнулить пользу.

**Как измерить пользу.** Warm load speed с учётом read/decode.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools; Cesium Native (общие streaming принципы)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S18](#s18) [S38](#s38)



<a id="t-D13"></a>

### D13 · Предзагрузка по движению и отмена obsolete работ

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 2 | 1 | 2 | 2 | 3 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 4 · **Confidence:** MEDIUM

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 28.1; не процент ускорения и не замена prerequisite.

**Механизм.** Узкий bounded prefetch впереди; возраст не даёт голодать бокам; телепорт меняет приоритеты.

**Primary bottleneck.** Pop-in и впустую сделанная работа.

**Механизм потенциального выигрыша.** Лучше видимость при том же throughput.

**Algorithmic cost / output / worst case.** Lookahead distance≈velocity·pipeline latency+margin; teleport invalidates prediction; requests всё равно bounded.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** Быстрый полёт и устойчивые траектории.

**Когда НЕ внедрять.** Хаотичная камера и маленький бюджет.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D04 D10 D17 · D04, D10.

**Синергии, Technique IDs.** D17 G22

**Конфликты и убывающая отдача.** Резкие повороты/телепорты превращают prefetch в cache pollution; D17 обязателен при больших requests.

**Failure modes.** Ошибочный прогноз нагружает память и I/O.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Ошибочный прогноз нагружает память и I/O.

**Как измерить пользу.** Useful prefetched bytes и first-visible latency.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools; Cesium Native (общие streaming принципы)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S18](#s18)



<a id="t-D14"></a>

### D14 · Разные политики для hot-edit и static регионов

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 2 | 2 | 2 | 4 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 3 · **Confidence:** MEDIUM

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 34.7; не процент ускорения и не замена prerequisite.

**Механизм.** Часто меняющееся — быстрый mesher/мелкие tiles; стабильное — компактный mesh/cache.

**Primary bottleneck.** Универсальная дорогая стратегия.

**Механизм потенциального выигрыша.** Настраивает tradeoff под срок жизни результата.

**Algorithmic cost / output / worst case.** Policy state O(chunks); quality passes только после stable age; многократная смена hot/cold требует hysteresis.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** Мир сочетает стройку и стабильный ландшафт.

**Когда НЕ внедрять.** Нагрузка почти однородна.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D03 D04 · A01, D03.

**Синергии, Technique IDs.** C06 B15

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Смена режима, метаданные и риск колебаний.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Смена режима, метаданные и риск колебаний.

**Как измерить пользу.** Средняя жизнь меша и amortized CPU+GPU cost.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools; Cesium Native (общие streaming принципы)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S01](#s01) [S04](#s04)



<a id="t-D15"></a>

### D15 · Пакетирование I/O и независимые decode задачи

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 0 | 0 | 4 | 3 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 29.8; не процент ускорения и не замена prerequisite.

**Механизм.** Читать близкие запросы порциями, распаковывать вне кадра; отменённые запросы не держат main thread.

**Primary bottleneck.** Мелкие чтения и storage stalls.

**Механизм потенциального выигрыша.** Снижает overhead streaming.

**Algorithmic cost / output / worst case.** m small IO → batch read/decode; лишние bytes соседей ограничивать; queue depth vs latency зависит от storage.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** Много мелких disk/network chunks.

**Когда НЕ внедрять.** Вся сцена resident или декодирование слишком дешёвое.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D04 D09 · Приоритеты и inflight bytes.

**Синергии, Technique IDs.** C16 B12

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Крупный batch может задержать срочную секцию.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Крупный batch может задержать срочную секцию.

**Как измерить пользу.** p95 read→ready, throughput и wasted bytes.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools; Cesium Native (общие streaming принципы)

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S18](#s18) [S38](#s38)



<a id="t-D16"></a>

### D16 · Контентное переиспользование только при высокой повторяемости

**Category:** Задачи, кэши и стриминг

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 1 | 3 | 3 | 3 | 1 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 1 | 4 | 4 | 2 | 0 |

**Recommendation:** ТОЛЬКО ЦЕЛЕВОЙ PROTOTYPE · **Priority:** P3 · **Phase:** 7 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 17.7; не процент ускорения и не замена prerequisite.

**Механизм.** Intern одинаковые immutable blocks/sections; учитывать world-relative свет и границы при mesh sharing.

**Primary bottleneck.** Дубли данных и мешей.

**Механизм потенциального выигрыша.** Экономит повторяющиеся структуры.

**Algorithmic cost / output / worst case.** Hash O(payload bytes); unique table memory O(unique payloads); random content даёт почти нулевой dedup gain.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** Много повторяемых prefab или статичных областей.

**Когда НЕ внедрять.** Шумовой мир и постоянные индивидуальные правки.

**Scale gate.** Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D09 B12 · D09, явная immutable фаза.

**Синергии, Technique IDs.** J02 D09

**Конфликты и убывающая отдача.** Random materials/light разрушают повторяемость; refcount/copy-on-write дорожают при edits.

**Failure modes.** Hashing, lifetime, copy-on-write; одинаковые ID не означают одинаковый свет.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Hashing, lifetime, copy-on-write; одинаковые ID не означают одинаковый свет.

**Как измерить пользу.** Dedup saved bytes минус hash CPU и metadata.

**Геометрия и LOD.** Static/повторы; DAG — отдельная техника.

**Real-world implementation / grounding.** Voxel Tools; Cesium Native (общие streaming принципы)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S19](#s19) [S46](#s46)



<a id="t-D17"></a>

### D17 · Кооперативная отмена устаревших jobs до завершения

**Category:** Обновления и кэш

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 0 | 0 | 3 | 4 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 3 | 3 | 4 | 2 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P1 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 34.1; не процент ускорения и не замена prerequisite.

**Механизм.** Проверять generation token между крупными стадиями/tiles; остановить отменённую задачу и вернуть scratch.

**Primary bottleneck.** CPU тратится на результат, который будет выброшен.

**Механизм потенциального выигрыша.** Экономит CPU/копии до D03; улучшает приоритет близких задач.

**Algorithmic cost / output / worst case.** O(number of coarse cancellation points); saves remaining stages, not completed stage; ownership cleanup обязан быть bounded.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** Быстрый полёт, телепорт, повторные правки.

**Когда НЕ внедрять.** Очень короткие jobs без заметной доли obsolete work.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D03 D04 · D03 D04; cancel-safe ownership.

**Синергии, Technique IDs.** D03 D04

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Слишком частые проверки мешают SIMD; нельзя публиковать полурезультат.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Слишком частые проверки мешают SIMD; нельзя публиковать полурезультат.

**Как измерить пользу.** Cancelled work before/after, wasted CPU-ms.

**Геометрия и LOD.** Сильно полезно streaming LOD.

**Real-world implementation / grounding.** Cancellation policy — синтез по Voxel Tools/Cesium queues

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S53](#s53)



<a id="t-D18"></a>

### D18 · Отдельные бюджеты render/light/collision и QoS очередей

**Category:** Обновления и кэш

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 0 | 0 | 0 | 4 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 3 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P1 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 18.8; не процент ускорения и не замена prerequisite.

**Механизм.** Независимые dependency graphs и квоты; physics нужен локально, дальние меши не требуют дальних colliders.

**Primary bottleneck.** Collider/light задачи блокируют визуальную готовность и main thread.

**Механизм потенциального выигрыша.** Уменьшает stutter и ускоряет visible-ready.

**Algorithmic cost / output / worst case.** Несколько очередей с quota/priority; latency bound невозможен без service capacity; physics safety не равна render readiness.

**Memory overhead.** Queue/state/cache entries; byte budget включает in-flight и retired.

**Когда внедрять.** Engine показывает spikes collider construction или lighting propagation.

**Когда НЕ внедрять.** Очень маленький мир, общий дешёвый pipeline.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D04 D05 · A03 D04 D05; отдельный статус готовности.

**Синергии, Technique IDs.** H09 G21

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Временное несовпадение physics/render; gameplay safety policy обязательна.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Временное несовпадение physics/render; gameplay safety policy обязательна.

**Как измерить пользу.** p99 main-thread time и player safety при delayed collider.

**Геометрия и LOD.** Полезно особенно near physics + far render.

**Real-world implementation / grounding.** Voxel Tools collider/main-thread costs; Cesium staged loading

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S53](#s53)



<a id="t-E01"></a>

### E01 · Общие GPU-арены с suballocation

**Category:** GPU-буферы и отправка команд

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 2 | 3 | 3 | 2 | 2 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 4 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 40.2; не процент ускорения и не замена prerequisite.

**Механизм.** Крупные vertex/index/quad buffers; mesh хранит offset/length; bounds и draw ranges остаются отдельными.

**Primary bottleneck.** Аллокации, bindings, fragmentation.

**Механизм потенциального выигрыша.** Меньше объектов; база для batching и MDI.

**Algorithmic cost / output / worst case.** Allocator lookup зависит от scheme; resource count O(regions) вместо O(meshes), metadata O(meshes); GPU range refs still per mesh.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Тысячи mesh chunks и заметный driver CPU.

**Когда НЕ внедрять.** Несколько маленьких статичных мешей.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A03 D08 · Lifetime/fences, byte accounting.

**Синергии, Technique IDs.** C08 E04 E03

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Fragmentation, рост арен и перенос диапазонов.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Fragmentation, рост арен и перенос диапазонов.

**Как измерить пользу.** CPU resource cost, fragmentation, draw overhead.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** VulkanMemoryAllocator; Vulkan renderer practice

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S22](#s22) [S31](#s31)



<a id="t-E02"></a>

### E02 · Ring staging / persistent mapping с fences

**Category:** GPU-буферы и отправка команд

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 0 | 0 | 4 | 4 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 4 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 26.5; не процент ускорения и не замена prerequisite.

**Механизм.** Последовательно писать в свободные диапазоны staging ring; ждать только повторно используемый диапазон.

**Primary bottleneck.** Upload overhead и stalls.

**Механизм потенциального выигрыша.** Предсказуемый upload без map/unmap на каждый меш.

**Algorithmic cost / output / worst case.** Ring bytes≥in-flight transfer payload+alignment; overwrite только после fence/timeline completion; flush для noncoherent ranges.

**Memory overhead.** Staging capacity × in-flight work; не обязательно ровно frames-in-flight×max chunk.

**Когда внедрять.** Частые uploads средних объёмов.

**Когда НЕ внедрять.** Загрузки редки или драйвер уже эффективно orphaning.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** OpenGL buffer_storage persistent mapping или Vulkan mapped host-visible memory; noncoherent rules

**Dependencies.** E01 E08 D05 · E01, D05.

**Синергии, Technique IDs.** D05 E08 E16

**Конфликты и убывающая отдача.** Persistent map убирает map/unmap, а не fences; coherent не значит можно overwrite in-flight.

**Failure modes.** Ошибки visibility/coherency и overwrite in-flight; shared memory платформы отличаются.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Ошибки visibility/coherency и overwrite in-flight; shared memory платформы отличаются.

**Как измерить пользу.** Upload CPU, GPU idle и stalls ring wrap.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Khronos samples; VMA; vendor API guidance

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S23](#s23) [S29](#s29)



<a id="t-E03"></a>

### E03 · Deferred free и управляемая дефрагментация

**Category:** GPU-буферы и отправка команд

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 0 | 3 | 3 | 0 | 4 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 4 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 26.5; не процент ускорения и не замена prerequisite.

**Механизм.** Освобождать после fence; переносить малыми порциями; обновлять handles атомарно.

**Primary bottleneck.** Фризы выгрузки и память.

**Механизм потенциального выигрыша.** Нет use-after-free и массового free в кадре.

**Algorithmic cost / output / worst case.** Retired list O(in-flight allocations); compaction copies live bytes и обновляет offsets; нужен temporary spare capacity.

**Memory overhead.** Retired allocations+spare copy destination при defrag.

**Когда внедрять.** Постоянно меняющийся resident set.

**Когда НЕ внедрять.** Арена не фрагментируется и мир статичен.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** E01 E08 D05 · E01, D10.

**Синергии, Technique IDs.** D05 D08 E01

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Временно двойная память и таблица relocation.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Временно двойная память и таблица relocation.

**Как измерить пользу.** p99 free/compact и peak VRAM.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Khronos samples; VMA; vendor API guidance

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S31](#s31) [S51](#s51)



<a id="t-E04"></a>

### E04 · Multi Draw Indirect для видимых диапазонов

**Category:** GPU-буферы и отправка команд

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 1 | 0 | 0 | 0 | 0 | 3 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 4 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 12.9; не процент ускорения и не замена prerequisite.

**Механизм.** Пакетировать subdraw commands совместимых pipeline/буферов в MultiDrawIndirect. Это один API call на batch, не устранение GPU subdraws.

**Primary bottleneck.** CPU draw submission.

**Механизм потенциального выигрыша.** Меньше CPU API overhead при сохранении culling.

**Algorithmic cost / output / worst case.** API submissions O(pipeline batches) вместо O(visible meshes); command data и GPU subdraws остаются O(visible meshes).

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Тысячи draw ranges, CPU submit ограничивает FPS.

**Когда НЕ внедрять.** Fragment-bound сцена с десятком draws.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** GL4.3/ARB_multi_draw_indirect или Vulkan multiDrawIndirect; feature limits проверять

**Dependencies.** E01 E05 · E01, совместимые pipeline/material.

**Синергии, Technique IDs.** E01 E05 E07

**Конфликты и убывающая отдача.** При E07 список уже строится GPU, MDI остаётся транспортом; при одном дешёвом draw per frame ценность мала.

**Failure modes.** Feature limits, command generation и пустые команды.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Feature limits, command generation и пустые команды.

**Как измерить пользу.** Draw CPU ms; число реально исполняемых команд.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Khronos MultiDrawIndirect sample; Binary Greedy renderer

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S21](#s21)



<a id="t-E05"></a>

### E05 · Группировка по pipeline и материалам

**Category:** GPU-буферы и отправка команд

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 0 | 0 | 1 | 0 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P0 · **Phase:** 4 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 28.1; не процент ускорения и не замена prerequisite.

**Механизм.** Разделить opaque/cutout/transparent; внутри непрозрачного группировать с балансом front-to-back.

**Primary bottleneck.** State changes и descriptors.

**Механизм потенциального выигрыша.** Просто уменьшает driver/state overhead.

**Algorithmic cost / output / worst case.** O(C log C) sort или O(C) bins; меньше state changes, но global material order может ухудшить front-to-back.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Много состояний и материалов.

**Когда НЕ внедрять.** Один материал и безразличный submission.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** H03 A03 · Явный render-layer contract.

**Синергии, Technique IDs.** H01 E11

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Идеальная material sort может увеличить overdraw.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Идеальная material sort может увеличить overdraw.

**Как измерить пользу.** Pipeline binds, CPU ms, fragment invocations.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Khronos samples; VMA; vendor API guidance

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S22](#s22) [S28](#s28)



<a id="t-E06"></a>

### E06 · Общие таблицы данных секций и descriptor cache

**Category:** GPU-буферы и отправка команд

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 2 | 1 | 1 | 2 | 2 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 4 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 31.7; не процент ускорения и не замена prerequisite.

**Механизм.** Origin/LOD/material refs хранить в массиве с индексом; переиспользовать descriptor sets.

**Primary bottleneck.** Мелкие UBO/descriptors.

**Механизм потенциального выигрыша.** Меньше allocations/updates на секцию.

**Algorithmic cost / output / worst case.** Metadata O(resident sections/materials); частота descriptor update по lifetime change, не per draw/frame.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Много объектов с похожим набором ресурсов.

**Когда НЕ внедрять.** Данные реально уникальны и постоянно меняют layout.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** E01 E05 · E05, stable handles.

**Синергии, Technique IDs.** E04 E11

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Alignment, dynamic offsets и frames-in-flight требуют дисциплины.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Alignment, dynamic offsets и frames-in-flight требуют дисциплины.

**Как измерить пользу.** Descriptor CPU и bytes per frame.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Khronos samples; VMA; vendor API guidance

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S27](#s27) [S28](#s28)



<a id="t-E07"></a>

### E07 · GPU frustum culling и compaction команд

**Category:** GPU-буферы и отправка команд

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 2 | 0 | 0 | 2 | 0 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 0 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 5 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 13.7; не процент ускорения и не замена prerequisite.

**Механизм.** Compute проверяет bounds и пишет dense visible list/indirect count; барьеры между стадиями.

**Primary bottleneck.** CPU traversal и submit.

**Механизм потенциального выигрыша.** Видимость остаётся на GPU без readback.

**Algorithmic cost / output / worst case.** Cull O(C), compact O(C) work, draw O(V); нужны shader-write→indirect/vertex-read dependencies, zero CPU readback ideal.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Очень много resident mesh ranges.

**Когда НЕ внедрять.** CPU frustum уже дешёвый; задач мало.

**Scale gate.** Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб.

**Hardware / compatibility.** Compute + indirect draw; indirect-count требует feature/extension или fixed count fallback

**Dependencies.** E04 F01 F13 · E04, conservative bounds.

**Синергии, Technique IDs.** F08 E18 G26

**Конфликты и убывающая отдача.** После E04 submission может стать дешёвым; compute+barrier+compaction добавляют GPU time.

**Failure modes.** Atomic contention, prefix-sum passes, cost всех кандидатов.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Atomic contention, prefix-sum passes, cost всех кандидатов.

**Как измерить пользу.** Cull+draw GPU total и снятая CPU нагрузка.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** vkguide GPU-driven renderer

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S21](#s21) [S37](#s37)



<a id="t-E08"></a>

### E08 · Точные барьеры вместо глобального wait idle

**Category:** GPU-буферы и отправка команд

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 3 | 0 | 0 | 2 | 4 | 2 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P0 · **Phase:** 4 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 32.2; не процент ускорения и не замена prerequisite.

**Механизм.** Описать реальные producer→consumer hazards; использовать fences/events и stage masks.

**Primary bottleneck.** Потеря CPU/GPU overlap.

**Механизм потенциального выигрыша.** Убирает искусственные паузы pipeline.

**Algorithmic cost / output / worst case.** Dependency scopes точные по stage/access/range; queue overlap увеличивается, но missing barrier = undefined behavior.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Frame capture показывает bubbles и coarse waits.

**Когда НЕ внедрять.** Нельзя удалять синхронизацию без доказательства безопасности.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A01 A06 · API validation, lifetime graph.

**Синергии, Technique IDs.** E02 F14

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Недостающий barrier даёт редкие corruption; больше overlap не всегда полезно.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Недостающий barrier даёт редкие corruption; больше overlap не всегда полезно.

**Как измерить пользу.** GPU idle, frame latency, validation errors.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Khronos samples; VMA; vendor API guidance

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S26](#s26) [S29](#s29)



<a id="t-E09"></a>

### E09 · Многопоточная запись command buffers

**Category:** GPU-буферы и отправка команд

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 0 | 0 | 0 | 2 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 3 | 3 | 3 | 0 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P3 · **Phase:** 4 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 9.8; не процент ускорения и не замена prerequisite.

**Механизм.** Per-thread pools; достаточно крупные независимые порции, минимум лишних secondary buffers.

**Primary bottleneck.** CPU command recording.

**Механизм потенциального выигрыша.** Масштабирует оставшуюся CPU запись.

**Algorithmic cost / output / worst case.** Serial submission + parallel record; command buffers/pools O(workers·frames), tiny buffers дают overhead.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Submit/record всё ещё bottleneck после batching.

**Когда НЕ внедрять.** Немного команд или worker CPU занят meshing.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** API с безопасной parallel recording моделью (например Vulkan); per-thread command pools

**Dependencies.** E04 D07 · E04/E05 baseline.

**Синергии, Technique IDs.** E15 E04

**Конфликты и убывающая отдача.** После E04/E07 CPU command recording уже мал; multithreading может добавить больше overhead, чем убрать.

**Failure modes.** Scheduling overhead; может не окупиться после MDI.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Scheduling overhead; может не окупиться после MDI.

**Как измерить пользу.** Record ms и full-frame p99.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Khronos samples; VMA; vendor API guidance

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S30](#s30)



<a id="t-E10"></a>

### E10 · Кэш pipelines и прогрев shader variants

**Category:** GPU-буферы и отправка команд

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 4 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P1 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 15.9; не процент ускорения и не замена prerequisite.

**Механизм.** Создавать нужные pipeline variants до первого показа; сохранять допустимый API pipeline cache.

**Primary bottleneck.** First-use stutter.

**Механизм потенциального выигрыша.** Меньше компиляционных пауз во время полёта.

**Algorithmic cost / output / worst case.** Warmup O(number of used pipeline variants); disk pipeline cache не гарантирует portability между driver/device versions.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Новые материалы/проходы появляются в игре.

**Когда НЕ внедрять.** Набор shader/pipeline очень мал и уже прогрет.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** E05 · Реестр вариантов и версия cache.

**Синергии, Technique IDs.** E05 H03

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Startup cost, invalidation driver/device, число вариантов.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Startup cost, invalidation driver/device, число вариантов.

**Как измерить пользу.** Cold-first-use p99 и startup time.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Khronos samples; VMA; vendor API guidance

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S22](#s22) [S24](#s24)



<a id="t-E11"></a>

### E11 · Bindless / descriptor indexing по необходимости

**Category:** GPU-буферы и отправка команд

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 1 | 0 | 0 | 1 | 0 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 3 | 0 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P3 · **Phase:** 4 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 8.7; не процент ускорения и не замена prerequisite.

**Механизм.** Индексировать большой resident material table из shader; обеспечить валидность descriptors.

**Primary bottleneck.** Частые resource binds.

**Механизм потенциального выигрыша.** Хорошо сочетается с GPU-driven batching.

**Algorithmic cost / output / worst case.** Descriptor table O(resident resources); dynamic indexing убирает binds, но не cache misses и divergent texture accesses.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Очень много текстур и CPU binds после arrays.

**Когда НЕ внедрять.** Texture arrays покрывают задачу проще.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** Descriptor indexing/bindless capabilities; residency/lifetime support

**Dependencies.** E06 A02 · E06, platform feature checks.

**Синергии, Technique IDs.** E05 E07

**Конфликты и убывающая отдача.** Если H01 массивы покрывают материалы, bindless приносит меньше; descriptors всё равно требуют lifetime management.

**Failure modes.** Hardware/features, residency, divergent access, debugging.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Hardware/features, residency, divergent access, debugging.

**Как измерить пользу.** CPU savings против GPU fetch/descriptor cost.

**Геометрия и LOD.** Много материалов.

**Real-world implementation / grounding.** Khronos descriptor indexing / vendor descriptor practice

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S32](#s32)



<a id="t-E12"></a>

### E12 · Meshlets + mesh/task shaders

**Category:** GPU-буферы и отправка команд

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 3 | 0 | 0 | 2 | 0 | 5 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 4 | 4 | 4 | 0 |

**Recommendation:** ТОЛЬКО ЦЕЛЕВОЙ PROTOTYPE · **Priority:** SPEC · **Phase:** 7 · **Confidence:** MEDIUM

**Code scope:** XL: архитектура/backend. **Screening score по исходным весам:** 8.8; не процент ускорения и не замена prerequisite.

**Механизм.** Разбить геометрию на meshlets; culled clusters не выпускать; подобрать размеры под GPU.

**Primary bottleneck.** Geometry throughput и fine culling.

**Механизм потенциального выигрыша.** Гибкое GPU expansion и cluster culling.

**Algorithmic cost / output / worst case.** Work по meshlets; task amplification/cull overhead до raster, limits on vertices/primitives/vendor vary.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Геометрия реально ограничивает мощные целевые GPU.

**Когда НЕ внедрять.** Нужна простота, широкий OpenGL/mobile охват или fragment-bound.

**Scale gate.** Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype.

**Hardware / compatibility.** Mesh/task shader support и limits; обязательный conventional fallback для широкого охвата

**Dependencies.** E07 A02 · E07, зрелый baseline.

**Синергии, Technique IDs.** E07 G29 E17

**Конфликты и убывающая отдача.** C09 direct quad expansion проще для blocky meshes; meshlet preprocessing и task stage не бесплатны.

**Failure modes.** Высокая сложность, platform coverage, occupancy; не бесплатная замена mesher.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Высокая сложность, platform coverage, occupancy; не бесплатная замена mesher.

**Как измерить пользу.** End-to-end GPU и memory на нескольких GPU.

**Геометрия и LOD.** Static/smooth; кубы требуют отдельного дизайна.

**Real-world implementation / grounding.** AMD/GPUOpen mesh shader samples

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S25](#s25) [S38](#s38)



<a id="t-E13"></a>

### E13 · GPU generation/meshing без round-trip на CPU

**Category:** GPU-буферы и отправка команд

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 0 | 0 | 4 | 4 | 5 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 3 | 3 | 4 | 0 |

**Recommendation:** ТОЛЬКО ЦЕЛЕВОЙ PROTOTYPE · **Priority:** SPEC · **Phase:** 7 · **Confidence:** MEDIUM

**Code scope:** XL: архитектура/backend. **Screening score по исходным весам:** 16.0; не процент ускорения и не замена prerequisite.

**Механизм.** Compute строит buffers/commands; gameplay truth хранить с явным договором; избегать readback каждого меша.

**Primary bottleneck.** CPU meshing при GPU headroom.

**Механизм потенциального выигрыша.** Можно оставить большой объём работы на GPU.

**Algorithmic cost / output / worst case.** GPU meshing O(N³/W+Q), output count/allocator/overflow; readback добавляет critical synchronization и PCIe bytes.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Процедурный мир, CPU перегружен, GPU свободен.

**Когда НЕ внедрять.** GPU уже bottleneck или CPU постоянно нужен результат.

**Scale gate.** Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype.

**Hardware / compatibility.** Compute shaders и GPU output allocator/indirect pipeline

**Dependencies.** E07 B07 D03 · E07, capacity/overflow fallback.

**Синергии, Technique IDs.** B07 I04 E07

**Конфликты и убывающая отдача.** Если CPU gameplay всё равно требует updated voxels, readback уничтожает часть выгоды; конкурирует с raster за GPU.

**Failure modes.** Выходной variable size, синхронизация, bounds, edit access и GPU конкуренция.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Выходной variable size, синхронизация, bounds, edit access и GPU конкуренция.

**Как измерить пользу.** Generate+mesh+draw total, stalls/readback.

**Геометрия и LOD.** Особенно scalar density; cube pipeline отдельно.

**Real-world implementation / grounding.** Khronos samples; VMA; vendor API guidance

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S21](#s21) [S43](#s43)



<a id="t-E14"></a>

### E14 · Загружать только изменившиеся диапазоны

**Category:** GPU-буферы и отправка команд

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 0 | 0 | 4 | 3 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 3 | 3 | 3 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 4 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 17.7; не процент ускорения и не замена prerequisite.

**Механизм.** Использовать независимые mesh tiles или стабильные slots; coalesce dirty ranges.

**Primary bottleneck.** Upload bytes.

**Механизм потенциального выигрыша.** Уменьшает передачу при маленьких локальных правках.

**Algorithmic cost / output / worst case.** Upload O(changed payload ranges); variable-length meshing может сдвинуть весь chunk, тогда E01 relocate+swap проще.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Стабильная топология или C07.

**Когда НЕ внедрять.** Полный greedy mesh сильно меняется от одной правки.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** E01 C07 D03 · C07, allocator handles.

**Синергии, Technique IDs.** C07 D02

**Конфликты и убывающая отдача.** Greedy output меняет offsets; локальная voxel edit не означает локальный фиксированный byte range.

**Failure modes.** Greedy меняет размеры/порядок; сложный patching может дороже rebuild.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Greedy меняет размеры/порядок; сложный patching может дороже rebuild.

**Как измерить пользу.** Patch CPU + bytes против full replacement.

**Геометрия и LOD.** Особо editable.

**Real-world implementation / grounding.** Khronos samples; VMA; vendor API guidance

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S23](#s23) [S31](#s31)



<a id="t-E15"></a>

### E15 · Thread-local transient arenas и устранение false sharing

**Category:** GPU и отправка

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 2 | 0 | 0 | 3 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 3 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 24.4; не процент ускорения и не замена prerequisite.

**Механизм.** Каждому worker свой scratch/command pool; aggregate результаты пакетно, разделять часто записываемые счётчики.

**Primary bottleneck.** Allocator contention и cache-line ping-pong между workers.

**Механизм потенциального выигрыша.** Меньше locks/atomics и malloc; масштабирование jobs.

**Algorithmic cost / output / worst case.** Allocator contention≈0 между independent arenas; memory O(P·peak scratch); false sharing зависит от cache-line layout.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Много workers одновременно строят меши/команды.

**Когда НЕ внедрять.** Один поток или очень редкие allocations.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D07 C11 · D07; профиль contention.

**Синергии, Technique IDs.** D07 C11

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Память пропорциональна числу workers; padding не лечит bandwidth saturation.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Память пропорциональна числу workers; padding не лечит bandwidth saturation.

**Как измерить пользу.** Scaling 1/2/4/... workers, allocated peak, contention samples.

**Геометрия и LOD.** Полезно все meshing/LOD worker stages.

**Real-world implementation / grounding.** Khronos samples; VMA; vendor API guidance

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S24](#s24) [S30](#s30)



<a id="t-E16"></a>

### E16 · Разный upload path для UMA и discrete GPU

**Category:** GPU и отправка

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 2 | 0 | 0 | 3 | 3 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 4 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 18.1; не процент ускорения и не замена prerequisite.

**Механизм.** Выбирать memory type по фактической топологии: direct host-visible при выгоде, staging→device-local иначе.

**Primary bottleneck.** Лишняя копия на UMA либо медленное чтение host memory на discrete.

**Механизм потенциального выигрыша.** Сокращает копии/PCIe traffic; лучше распределяет heap budget.

**Algorithmic cost / output / worst case.** Discrete: host write+copy+GPU fetch; UMA может убрать copy, но CPU/GPU делят bandwidth. Memory flags проверять runtime.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Кроссплатформенный движок; upload bandwidth заметен.

**Когда НЕ внедрять.** Топология фиксирована, текущий path уже измеренно оптимален.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** Runtime memory heaps/types; UMA/dGPU-specific measurement

**Dependencies.** E02 A02 · E01 E02 E08 и capability detection.

**Синергии, Technique IDs.** E02 E08

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Resizable BAR не равен бесплатной системной памяти; noncoherent flush/alignment.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Resizable BAR не равен бесплатной системной памяти; noncoherent flush/alignment.

**Как измерить пользу.** GPU fetch time + CPU memcpy + transfer queue + total latency.

**Геометрия и LOD.** Streaming large LOD buffers.

**Real-world implementation / grounding.** Khronos samples; VMA; vendor API guidance

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S23](#s23) [S50](#s50)



<a id="t-E17"></a>

### E17 · GPU-декодирование meshlet/cluster payloads

**Category:** GPU и отправка

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 3 | 4 | 4 | 3 | 5 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 1 | 4 | 4 | 4 | 0 |

**Recommendation:** ТОЛЬКО ЦЕЛЕВОЙ PROTOTYPE · **Priority:** SPEC · **Phase:** 7 · **Confidence:** MEDIUM

**Code scope:** XL: архитектура/backend. **Screening score по исходным весам:** 15.6; не процент ускорения и не замена prerequisite.

**Механизм.** Держать сжатые локальные блоки и распаковывать в shader/register/shared memory непосредственно при consumption.

**Primary bottleneck.** GPU geometry bandwidth при больших resident/streamed datasets.

**Механизм потенциального выигрыша.** Меньше VRAM/bandwidth; может исключить CPU decode/staging copy.

**Algorithmic cost / output / worst case.** Compression ratio vs ALU/register/LDS; decode work O(payload/meshlet), repeated fetch может повторно декодировать тот же блок.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Static large meshes, измеренный bandwidth limit, meshlet infrastructure.

**Когда НЕ внедрять.** 8-byte blocky quads уже компактны; короткоживущие dirty меши.

**Scale gate.** Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype.

**Hardware / compatibility.** Compute/mesh shader/vertex pulling decode path; registers/LDS constraints

**Dependencies.** E12 C16 · E12/C09; codec compatible with GPU.

**Синергии, Technique IDs.** E12 G29

**Конфликты и убывающая отдача.** После C09 geometry payload очень мал; декодирование может стать ALU/register bottleneck.

**Failure modes.** ALU/register/LDS pressure, random access amplification, vendor sensitivity.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: ALU/register/LDS pressure, random access amplification, vendor sensitivity.

**Как измерить пользу.** Bytes/visible primitive, shader occupancy, full GPU pass.

**Геометрия и LOD.** Extreme static/far LOD.

**Real-world implementation / grounding.** Practical Meshlet Compression research; GPUOpen pipeline

**Evidence type.** CODE / ENGINE / API; PAPER / RESEARCH; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S25](#s25) [S38](#s38) [S62](#s62)



<a id="t-E18"></a>

### E18 · Prefix scan / subgroup ballot для compact visible lists

**Category:** GPU и отправка

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 2 | 0 | 0 | 1 | 0 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 0 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P3 · **Phase:** 5 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 6.8; не процент ускорения и не замена prerequisite.

**Механизм.** Получить локальные prefix offsets; один reservation на subgroup/workgroup; записать плотный список.

**Primary bottleneck.** Глобальный atomic на каждый candidate.

**Механизм потенциального выигрыша.** Снижает contention, строит compact indirect/meshlet lists.

**Algorithmic cost / output / worst case.** Work-efficient scan O(C) work, O(log C) span теоретически; subgroup compaction ≈1 atomic per nonempty group vs per element.

**Memory overhead.** Allocator/command metadata, alignment и in-flight copies.

**Когда внедрять.** Большие GPU culling/meshing lists, profiler показывает atomic bottleneck.

**Когда НЕ внедрять.** Немного секций либо скрытые элементы уже дешёво оставляются с count=0.

**Scale gate.** Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб.

**Hardware / compatibility.** Subgroup features variable; fallback workgroup scan

**Dependencies.** E07 · E07; S52 capability checks.

**Синергии, Technique IDs.** E07 E13

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** На малых списках scan дороже простого atomic; subgroup size variable.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: На малых списках scan дороже простого atomic; subgroup size variable.

**Как измерить пользу.** Atomic stall, occupancy, compaction+draw вместе.

**Геометрия и LOD.** Полезно GPU-driven LOD.

**Real-world implementation / grounding.** Khronos samples; VMA; vendor API guidance

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S52](#s52) [S56](#s56)



<a id="t-F01"></a>

### F01 · Frustum culling по AABB секций

**Category:** Видимость и борьба с overdraw

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 4 | 0 | 0 | 3 | 3 | 1 | 1 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 60.2; не процент ускорения и не замена prerequisite.

**Механизм.** 6 plane–AABB тестов; cull regions сначала, children потом; bounds включают выступы.

**Primary bottleneck.** Заведомо невидимые draws.

**Механизм потенциального выигрыша.** Дёшево и почти всегда полезно.

**Algorithmic cost / output / worst case.** ≤6 plane-AABB tests/section, O(C); reject сразу прекращает downstream meshing requests/render work только согласно residency policy.

**Memory overhead.** Bounds/visibility lists; дополнительные depth structures только выбранным методам.

**Когда внедрять.** Любой большой 3D мир.

**Когда НЕ внедрять.** Только если сцена целиком постоянно в кадре и тест дороже.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B08 F13 · Корректные bounds.

**Синергии, Technique IDs.** B08 F02

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Плохие bounds скрывают выступы; для теней другая камера.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Плохие bounds скрывают выступы; для теней другая камера.

**Как измерить пользу.** Cull CPU против avoided draws, no false negatives.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Sodium / Khronos-NVIDIA samples (см. конкретную строку)

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S09](#s09) [S44](#s44)



<a id="t-F02"></a>

### F02 · Иерархический culling и plane masks

**Category:** Видимость и борьба с overdraw

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 3 | 0 | 0 | 3 | 3 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 5 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 43.0; не процент ускорения и не замена prerequisite.

**Механизм.** Полностью принятые planes у parent не проверять у вложенных children; rejected subtree пропускать.

**Primary bottleneck.** CPU тесты большого числа секций.

**Механизм потенциального выигрыша.** Экономит проход по большим регионам.

**Algorithmic cost / output / worst case.** O(visited nodes), worst O(C); fully-inside plane bits наследуются детям, eliminating repeated tests.

**Memory overhead.** Bounds/visibility lists; дополнительные depth structures только выбранным методам.

**Когда внедрять.** Большой view distance и spatial hierarchy.

**Когда НЕ внедрять.** Мир маленький или bounds плохо сгруппированы.

**Scale gate.** Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** F01 B08 · F01, пространственная иерархия.

**Синергии, Technique IDs.** G26 G32

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Bounds должны действительно содержать детей.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Bounds должны действительно содержать детей.

**Как измерить пользу.** Число plane tests и traversal ms.

**Геометрия и LOD.** Все LOD.

**Real-world implementation / grounding.** Sodium / Khronos-NVIDIA samples (см. конкретную строку)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S18](#s18) [S35](#s35)



<a id="t-F03"></a>

### F03 · Аппаратный back-face culling

**Category:** Видимость и борьба с overdraw

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 3 | 0 | 0 | 1 | 0 | 1 | 1 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 17.6; не процент ускорения и не замена prerequisite.

**Механизм.** Включить для односторонней закрытой геометрии с правильным winding.

**Primary bottleneck.** Rasterization задних граней.

**Механизм потенциального выигрыша.** Почти бесплатная базовая настройка.

**Algorithmic cost / output / worst case.** Убирает back-facing raster fragments; не отменяет все vertex processing и CPU submission.

**Memory overhead.** Bounds/visibility lists; дополнительные depth structures только выбранным методам.

**Когда внедрять.** Opaque cube terrain.

**Когда НЕ внедрять.** Материал действительно должен быть виден с обеих сторон.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C01 H03 · Winding contract.

**Синергии, Technique IDs.** F04 H03

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Не устраняет vertex work; листья/тонкие модели могут быть двусторонними.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Не устраняет vertex work; листья/тонкие модели могут быть двусторонними.

**Как измерить пользу.** GPU raster cost и отсутствие пропавших сторон.

**Геометрия и LOD.** Кубы и smooth.

**Real-world implementation / grounding.** Sodium / Khronos-NVIDIA samples (см. конкретную строку)

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S01](#s01) [S07](#s07)



<a id="t-F04"></a>

### F04 · Шесть directional face buckets

**Category:** Видимость и борьба с overdraw

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 3 | 0 | 0 | 2 | 2 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 5 · **Confidence:** MEDIUM

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 19.8; не процент ускорения и не замена prerequisite.

**Механизм.** Группировать axis-aligned quads по нормали; whole bucket отбрасывать только когда bounds гарантируют back-facing.

**Primary bottleneck.** Vertex work задних направлений.

**Механизм потенциального выигрыша.** Можно не отправлять часть геометрии вообще.

**Algorithmic cost / output / worst case.** До 6 direction groups/section; AABB half-space reject может снять весь group до VS; дополнительные command ranges.

**Memory overhead.** Bounds/visibility lists; дополнительные depth structures только выбранным методам.

**Когда внедрять.** Много кубических quads, vertex-bound.

**Когда НЕ внедрять.** Camera внутри нужного диапазона или arbitrary normals.

**Scale gate.** Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** F03 E04 A02 · C09 или раздельные ranges.

**Синергии, Technique IDs.** C09 E04

**Конфликты и убывающая отдача.** Hardware backface F03 уже убирает fragments, но не VS; F04 выгоден только если раннее section-direction rejection дешевле.

**Failure modes.** Больше ranges; нельзя всегда слепо выкинуть три направления.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Больше ranges; нельзя всегда слепо выкинуть три направления.

**Как измерить пользу.** Дополнительный submit против vertex savings.

**Геометрия и LOD.** Кубы; cube LOD.

**Real-world implementation / grounding.** Sodium / Khronos-NVIDIA samples (см. конкретную строку)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S03](#s03) [S09](#s09)



<a id="t-F05"></a>

### F05 · Opaque front-to-back и early depth

**Category:** Видимость и борьба с overdraw

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 3 | 0 | 0 | 2 | 0 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 19.0; не процент ускорения и не замена prerequisite.

**Механизм.** Приближённо сортировать секции по близости; сохранять дешёвый depth test; балансировать state grouping.

**Primary bottleneck.** Fragment overdraw.

**Механизм потенциального выигрыша.** Часто дешевле отдельного occlusion pipeline.

**Algorithmic cost / output / worst case.** Early-Z снижает fragment invocations, не обязательно triangle/vertex count; sort cost O(C log C) либо bins.

**Memory overhead.** Bounds/visibility lists; дополнительные depth structures только выбранным методам.

**Когда внедрять.** Большие непрозрачные закрывающие поверхности.

**Когда НЕ внедрять.** Всё прозрачно или vertex-bound.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** H03 F01 · E05, F01.

**Синергии, Technique IDs.** F03 F07 F08

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Sort CPU, shader discard/depth writes и alpha могут мешать.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Sort CPU, shader discard/depth writes и alpha могут мешать.

**Как измерить пользу.** Fragment invocations, draw+sort total.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Sodium / Khronos-NVIDIA samples (см. конкретную строку)

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S35](#s35) [S36](#s36)



<a id="t-F06"></a>

### F06 · Пещерный portal/connectivity culling

**Category:** Видимость и борьба с overdraw

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 4 | 0 | 0 | 3 | 3 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 3 | 4 | 3 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 5 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 33.8; не процент ускорения и не замена prerequisite.

**Механизм.** Flood fill воздуха; сводка достижимости сторон секции; обход от камеры через открытые связи.

**Primary bottleneck.** Скрытые за стенами секции.

**Механизм потенциального выигрыша.** Сильный CPU-friendly вариант для закрытых пещер.

**Algorithmic cost / output / worst case.** Floodfill empty components O(N³) при rebuild; section graph runtime O(V+E) visited. Open sections почти всё связывают.

**Memory overhead.** Bounds/visibility lists; дополнительные depth structures только выбранным методам.

**Когда внедрять.** Много непрозрачных стен и подземных объёмов.

**Когда НЕ внедрять.** Открытое небо/ландшафт почти без окклюзии.

**Scale gate.** Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B07 D02 F01 · D02/D03, fail-open policy.

**Синергии, Technique IDs.** B07 D02

**Конфликты и убывающая отдача.** Открытые поверхности имеют полную connectivity, traversal мало отбрасывает; правки порталов требуют обновления.

**Failure modes.** Граф переоценивает видимость; динамика, неполные блоки и неизвестные секции сложны.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Граф переоценивает видимость; динамика, неполные блоки и неизвестные секции сложны.

**Как измерить пользу.** Rebuild connectivity + culled mesh cost.

**Геометрия и LOD.** Кубы и caves; coarse connectivity осторожно.

**Real-world implementation / grounding.** Sodium OcclusionCuller

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S09](#s09)



<a id="t-F07"></a>

### F07 · Depth prepass только при тяжёлом shading

**Category:** Видимость и борьба с overdraw

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 3 | 0 | 0 | 1 | 0 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 3 | 3 | 3 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 5 · **Confidence:** MEDIUM

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 8.7; не процент ускорения и не замена prerequisite.

**Механизм.** Сначала depth основных opaque occluders, затем expensive shading; cutout отдельно оценить.

**Primary bottleneck.** Дорогой fragment overdraw.

**Механизм потенциального выигрыша.** Даёт depth для Hi-Z и экономит сложные pixels.

**Algorithmic cost / output / worst case.** Depth geometry drawn twice unless reused; окупаемость когда saved expensive shading > prepass cost + bandwidth.

**Memory overhead.** Bounds/visibility lists; дополнительные depth structures только выбранным методам.

**Когда внедрять.** Тяжёлые shaders и высокое перекрытие.

**Когда НЕ внедрять.** Простой shader, маленькие треугольники и vertex-bound.

**Scale gate.** Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** F05 A02 · F05 baseline.

**Синергии, Technique IDs.** F08 H03

**Конфликты и убывающая отдача.** На дешёвых opaque shaders и особенно tile-based GPU лишний prepass может проиграть; измерять обе конфигурации.

**Failure modes.** Повторяет geometry/vertex работу; bandwidth, tile GPU tradeoff.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Повторяет geometry/vertex работу; bandwidth, tile GPU tradeoff.

**Как измерить пользу.** Prepass + shading GPU против одного прохода.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Sodium / Khronos-NVIDIA samples (см. конкретную строку)

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S35](#s35) [S37](#s37)



<a id="t-F08"></a>

### F08 · Hi-Z occlusion с консервативными bounds

**Category:** Видимость и борьба с overdraw

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 4 | 0 | 0 | 3 | 2 | 4 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 3 | 4 | 4 | 1 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 5 · **Confidence:** MEDIUM

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 14.7; не процент ускорения и не замена prerequisite.

**Механизм.** Построить depth pyramid; проецировать полные bounds и проверять весь покрываемый footprint.

**Primary bottleneck.** Скрытые meshes на GPU.

**Механизм потенциального выигрыша.** Хорошо для dense occluded scenes и GPU-driven.

**Algorithmic cost / output / worst case.** Depth mip chain≈4/3 base texels 2D; build O(pixels); C projected-box tests+compact; wrong Z reduction causes false hidden.

**Memory overhead.** 2D mip pyramid≈4/3 base depth texels; cull lists и indirect output.

**Когда внедрять.** Много закрытой геометрии после frustum.

**Когда НЕ внедрять.** Открытые виды и слабый GPU без большого overdraw.

**Scale gate.** Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб.

**Hardware / compatibility.** Depth sampling + compute/pyramid либо raster equivalent; API barriers

**Dependencies.** E07 F12 F13 · E07, F07 или иная текущая depth база.

**Синергии, Technique IDs.** E07 F12 F13 F14

**Конфликты и убывающая отдача.** Если F06 и frustum уже убрали почти всё, Hi-Z overhead доминирует; не ждать CPU readback текущего кадра.

**Failure modes.** Pyramid/test overhead; near plane, min/max и прозрачность часто ломают корректность.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Pyramid/test overhead; near plane, min/max и прозрачность часто ломают корректность.

**Как измерить пользу.** Cull+pyramid+draw total и false-occlusion tests.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** vkguide compute culling + GPU Gems occlusion principles

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S35](#s35) [S37](#s37)



<a id="t-F09"></a>

### F09 · Безопасная временная когерентность видимости

**Category:** Видимость и борьба с overdraw

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 3 | 0 | 0 | 3 | 2 | 4 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 3 | 4 | 4 | 1 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 5 · **Confidence:** MEDIUM

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 14.7; не процент ускорения и не замена prerequisite.

**Механизм.** Сначала нарисовать ожидаемо видимое с текущими transforms; построить depth; перепроверить остаток либо fail open.

**Primary bottleneck.** Повторные culling tests.

**Механизм потенциального выигрыша.** Использует прошлый кадр без жёсткой веры в старую depth.

**Algorithmic cost / output / worst case.** Reuse shortlist O(previous visible+new candidates); worst full visibility reset; history predicts, not proves current occlusion.

**Memory overhead.** Bounds/visibility lists; дополнительные depth structures только выбранным методам.

**Когда внедрять.** Hi-Z/query pipeline со связной камерой.

**Когда НЕ внедрять.** Прямо выкидывать ранее невидимое после телепорта нельзя.

**Scale gate.** Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** F08 D03 · F08, versioned geometry.

**Синергии, Technique IDs.** F14 G04

**Конфликты и убывающая отдача.** History нельзя использовать как безусловное доказательство при camera cut/edits; F14 снижает этот риск.

**Failure modes.** Второй этап, moving geometry и разрушения требуют invalidation.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Второй этап, moving geometry и разрушения требуют invalidation.

**Как измерить пользу.** Тест быстрого поворота, удаления стены, disocclusion.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Sodium / Khronos-NVIDIA samples (см. конкретную строку)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S35](#s35) [S37](#s37) [S44](#s44)



<a id="t-F10"></a>

### F10 · Асинхронные hardware occlusion queries

**Category:** Видимость и борьба с overdraw

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 3 | 0 | 0 | 2 | 2 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 3 | 3 | 2 | 0 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P3 · **Phase:** 5 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 16.3; не процент ускорения и не замена prerequisite.

**Механизм.** Запрашивать крупные группы; не ждать результат немедленно; полезная работа между query и read.

**Primary bottleneck.** CPU-side visibility без compute.

**Механизм потенциального выигрыша.** Может работать на более старом API.

**Algorithmic cost / output / worst case.** O(query count) API/GPU operations; delayed result avoids stall but weakens decisions; never block current frame for uncertain query.

**Memory overhead.** Bounds/visibility lists; дополнительные depth structures только выбранным методам.

**Когда внедрять.** Мало дорогих потенциально скрытых групп.

**Когда НЕ внедрять.** По одному query на каждую мелкую секцию, открытый мир.

**Scale gate.** Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** F01 A02 · Иерархия и temporal policy.

**Синергии, Technique IDs.** F05 D04

**Конфликты и убывающая отдача.** Синхронный query result ломает pipeline; GPU-driven Hi-Z часто снимает потребность в тысячах hardware queries.

**Failure modes.** Query overhead и readback stalls; множество запросов вредно.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Query overhead и readback stalls; множество запросов вредно.

**Как измерить пользу.** Query CPU/GPU overhead и net frame savings.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Sodium / Khronos-NVIDIA samples (см. конкретную строку)

**Evidence type.** CODE / ENGINE / API; SPECIALIZED

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S35](#s35)



<a id="t-F11"></a>

### F11 · Masked software occlusion на CPU

**Category:** Видимость и борьба с overdraw

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 4 | 0 | 0 | 2 | 0 | 4 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 3 | 4 | 3 | 0 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** SPEC · **Phase:** 5 · **Confidence:** MEDIUM

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 10.4; не процент ускорения и не замена prerequisite.

**Механизм.** SIMD rasterization простых консервативных occluders; тест bounds до submit.

**Primary bottleneck.** GPU work при свободном CPU.

**Механизм потенциального выигрыша.** Результат CPU без GPU readback.

**Algorithmic cost / output / worst case.** CPU raster pixels/tiles+SIMD; saved GPU work must exceed CPU cost on critical path; thread count competes with meshing.

**Memory overhead.** Bounds/visibility lists; дополнительные depth structures только выбранным методам.

**Когда внедрять.** GPU слабее CPU, сцена плотно закрыта.

**Когда НЕ внедрять.** CPU уже занят генерацией/meshing.

**Scale gate.** Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб.

**Hardware / compatibility.** SIMD x86 SSE/AVX в Intel implementation; port для других ISA отдельный

**Dependencies.** F01 A02 · Conservative occluders, profiling.

**Синергии, Technique IDs.** F02 F05

**Конфликты и убывающая отдача.** CPU rasterizer конкурирует с CPU meshing; при GPU spare проще current depth; библиотека Intel архивирована.

**Failure modes.** Дополнительный CPU/cache bandwidth, сложность occluder mesh. Репозиторий Intel MaskedOcclusionCulling архивирован 7 сентября 2026; это риск сопровождения, не опровержение алгоритма.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Дополнительный CPU/cache bandwidth, сложность occluder mesh. Репозиторий Intel MaskedOcclusionCulling архивирован 7 сентября 2026; это риск сопровождения, не опровержение алгоритма.

**Как измерить пользу.** CPU+GPU bottleneck shift и false negatives.

**Геометрия и LOD.** Все opaque.

**Real-world implementation / grounding.** Intel MaskedOcclusionCulling (archived 2026-09-07)

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S36](#s36)



<a id="t-F12"></a>

### F12 · Отдельные any-occupied и all-opaque сводки

**Category:** Видимость и борьба с overdraw

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 2 | 3 | 3 | 3 | 3 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 50.3; не процент ускорения и не замена prerequisite.

**Механизм.** OR детей означает «что-то есть»; AND непрозрачного покрытия — «всё гарантированно закрыто».

**Primary bottleneck.** Skip пустоты и безопасная окклюзия.

**Механизм потенциального выигрыша.** Простая алгебра с правильным смыслом консервативности.

**Algorithmic cost / output / worst case.** Parent any=OR(children), all=AND(children opaque/full); O(8) per dirty ancestor, different proof obligations.

**Memory overhead.** Bounds/visibility lists; дополнительные depth structures только выбранным методам.

**Когда внедрять.** LOD, occupancy hierarchy, coarse occluders.

**Когда НЕ внедрять.** OR нельзя выдавать за гарантированно сплошной окклюдер.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B08 B07 · B07, строгая семантика occupancy.

**Синергии, Technique IDs.** B08 F08

**Конфликты и убывающая отдача.** OR достаточен для any-content, НЕ для solid occluder; geometry proxies и occlusion proxies имеют разные bounds.

**Failure modes.** Полный coarse cell не всегда достаточно точно описывает material/coverage.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Полный coarse cell не всегда достаточно точно описывает material/coverage.

**Как измерить пользу.** Ноль ложных occlusion на дверях и тонких стенах.

**Геометрия и LOD.** Кубы; LOD.

**Real-world implementation / grounding.** Sodium / Khronos-NVIDIA samples (см. конкретную строку)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S11](#s11) [S15](#s15) [S35](#s35)



<a id="t-F13"></a>

### F13 · Bounds для shader deformation и отдельных проходов

**Category:** Видимость и борьба с overdraw

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** БАЗОВЫЙ ИНВАРИАНТ / ИЗМЕРЕНИЕ · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 0.0; не процент ускорения и не замена prerequisite.

**Механизм.** Расширять AABB на гарантированное displacement; shadow/reflection cull из своего view.

**Primary bottleneck.** Ложное скрытие и дырки.

**Механизм потенциального выигрыша.** Исправляет класс production-багов.

**Algorithmic cost / output / worst case.** O(1) bound expansion given known deformation max; loose bounds increase false visible, tight incorrect bounds create missing geometry.

**Memory overhead.** Bounds/visibility lists; дополнительные depth structures только выбранным методам.

**Когда внедрять.** Ветер, волны, curved-world shaders, shadow passes.

**Когда НЕ внедрять.** Не заменять точную границу огромным бесконечным box.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A06 · Контракт максимального смещения.

**Синергии, Technique IDs.** J09 G13

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Более свободные bounds уменьшают culling.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Более свободные bounds уменьшают culling.

**Как измерить пользу.** Тест экстремального displacement и off-camera shadows.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Sodium / Khronos-NVIDIA samples (см. конкретную строку)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S09](#s09) [S44](#s44)



<a id="t-F14"></a>

### F14 · Двухпроходная окклюзия с текущей depth для повторной проверки

**Category:** Видимость

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 3 | 0 | 0 | 2 | 2 | 4 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 0 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P3 · **Phase:** 5 · **Confidence:** MEDIUM

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 12.0; не процент ускорения и не замена prerequisite.

**Механизм.** Сначала отрисовать вероятно видимых; построить current-frame Hi-Z; перепроверить отложенных и дорисовать прошедших.

**Primary bottleneck.** Unsafe history occlusion или слишком слабый conservative fallback.

**Механизм потенциального выигрыша.** История задаёт порядок, не ложное доказательство; меньше holes после движения.

**Algorithmic cost / output / worst case.** Two visibility/raster stages + current Hi-Z; first-stage occluders subset safe → more false positives, not false negatives if tests conservative.

**Memory overhead.** Bounds/visibility lists; дополнительные depth structures только выбранным методам.

**Когда внедрять.** Много скрытой геометрии и сложные движения; GPU-driven renderer.

**Когда НЕ внедрять.** Open terrain без окклюзии; prepass already dominates.

**Scale gate.** Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб.

**Hardware / compatibility.** Hi-Z/compute/indirect желательно; двухпроходные dependencies

**Dependencies.** F08 F09 E08 · F08 F09 E07 E08; occluders не приближать наружу.

**Синергии, Technique IDs.** E07 F08 F09

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Второй pass, dependencies, неполная первая depth даёт false visible, не должна давать false hidden.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Второй pass, dependencies, неполная первая depth даёт false visible, не должна давать false hidden.

**Как измерить пользу.** Teleport/edit/camera-cut reference diff и суммарный GPU time.

**Геометрия и LOD.** Huge chunk hierarchy при строгой корректности bounds/depth.

**Real-world implementation / grounding.** Engineering two-pass construction; Nanite production pipeline precedent only

**Evidence type.** SYNTHESIS (supported components); HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S35](#s35) [S37](#s37) [S63](#s63)



<a id="t-F15"></a>

### F15 · Precomputed visibility sets для статичных закрытых областей

**Category:** Видимость

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 3 | 0 | 0 | 2 | 2 | 4 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 0 | 4 | 4 | 2 | 0 |

**Recommendation:** ТОЛЬКО ЦЕЛЕВОЙ PROTOTYPE · **Priority:** SPEC · **Phase:** 7 · **Confidence:** MEDIUM

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 16.5; не процент ускорения и не замена prerequisite.

**Механизм.** Заранее сохранить потенциально видимые секции/порталы для пространственных ячеек; runtime intersection c frustum.

**Primary bottleneck.** Повторный visibility traversal в фиксированном пространстве.

**Механизм потенциального выигрыша.** Очень дешёвый lookup; перенос CPU работы в offline.

**Algorithmic cost / output / worst case.** PVS worst O(C²) bits; runtime bitset AND O(C/W); arbitrary opening edits invalidate precomputed occlusion.

**Memory overhead.** Worst O(C²) бит PVS; sparse compressed rows лишь при реальной sparse visibility.

**Когда внедрять.** Небольшие immutable подземелья/постройки с сильной окклюзией.

**Когда НЕ внедрять.** Произвольно редактируемый бесконечный мир; open terrain.

**Scale gate.** Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** F06 D09 · F06; консервативная offline visibility.

**Синергии, Technique IDs.** F06 D09

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** PVS size может O(C²); любая открывающая правка инвалидирует безопасность.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: PVS size может O(C²); любая открывающая правка инвалидирует безопасность.

**Как измерить пользу.** PVS bytes, bake cost, edit fallback correctness.

**Геометрия и LOD.** Только static islands, отдельно от dynamic overlay.

**Real-world implementation / grounding.** Quake III Arena BSP PVS; dynamic voxel adaptation — специализированный синтез

**Evidence type.** SYNTHESIS (supported components); SPECIALIZED

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S09](#s09) [S35](#s35) [S66](#s66)



<a id="t-G01"></a>

### G01 · LOD данных, а не только упрощение готового меша

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 3 | 4 | 4 | 4 | 4 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P1 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 49.7; не процент ускорения и не замена prerequisite.

**Механизм.** Держать отдельные coarse voxel summaries/meshes; даль не требует всех fine voxels одновременно.

**Primary bottleneck.** Дальность, RAM и generation cost.

**Механизм потенциального выигрыша.** Масштабирует и storage, и геометрию.

**Algorithmic cost / output / worst case.** Same-footprint dense 3D mips sum≤8/7 finest voxels; это НЕ memory всех mesh variants/clipmap windows/streaming duplicates.

**Memory overhead.** 8/7 только для полной nested dense 3D mip-chain одного footprint; meshes/clipmap окна отдельно.

**Когда внедрять.** Большой view distance и свободный полёт.

**Когда НЕ внедрять.** Маленький мир, где все fine данные уже дёшевы.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A03 D09 · A03, D10.

**Синергии, Technique IDs.** G07 G20 G26

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Нужны фильтр, invalidation и согласованность уровней.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Нужны фильтр, invalidation и согласованность уровней.

**Как измерить пользу.** Bytes и jobs на росте дальности.

**Геометрия и LOD.** Blocky 3D; smooth отдельно.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S10](#s10) [S11](#s11) [S17](#s17)



<a id="t-G02"></a>

### G02 · LOD по экранной ошибке, не только радиусу

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 0 | 0 | 3 | 3 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P1 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 36.5; не процент ускорения и не замена prerequisite.

**Механизм.** Ошибку в мире проецировать в pixels с FOV, viewport и безопасной depth; refine при превышении.

**Primary bottleneck.** Избыточная дальняя детализация.

**Механизм потенциального выигрыша.** Настраиваемое качество между разрешениями экрана.

**Algorithmic cost / output / worst case.** e_px≈εH/[2tan(FOVy/2)z]; near/inside bound treat conservatively; per-view max, separate geometric/material/topology error.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Широкий диапазон FOV/дальности/масштаба.

**Когда НЕ внедрять.** Нет достоверной оценки ошибки: начать с distance bands.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G01 F13 · Bounds и ошибка уровня.

**Синергии, Technique IDs.** G32 G04 G22

**Конфликты и убывающая отдача.** Размер voxel как ε — эвристика, не доказанный bound для уничтоженного тонкого объекта; G09/G32 отдельно.

**Failure modes.** Геометрическая ошибка не гарантирует сохранность тонких объектов и материалов.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Геометрическая ошибка не гарантирует сохранность тонких объектов и материалов.

**Как измерить пользу.** Screen error, GPU ms, silhouette diff.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S18](#s18) [S38](#s38)



<a id="t-G03"></a>

### G03 · Distance bands — простой первый LOD

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 2 | 0 | 0 | 2 | 2 | 1 | 1 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P1 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 37.0; не процент ускорения и не замена prerequisite.

**Механизм.** Несколько вложенных зон с удвоением voxel size; далее перейти к SSE.

**Primary bottleneck.** Сложность первого внедрения.

**Механизм потенциального выигрыша.** Легко проверить и отладить.

**Algorithmic cost / output / worst case.** O(1) distance test/section; quantized bands may over-refine huge flat areas relative to true error.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Нужен быстрый рабочий baseline LOD.

**Когда НЕ внедрять.** Требуется строгий error budget на сложной сцене.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G01 · G01, переходы.

**Синергии, Technique IDs.** G04 G25

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Разные FOV/рельеф дают разную видимую ошибку.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Разные FOV/рельеф дают разную видимую ошибку.

**Как измерить пользу.** Качество на границах bands и frame cost.

**Геометрия и LOD.** Кубы и smooth.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S13](#s13) [S17](#s17)



<a id="t-G04"></a>

### G04 · Hysteresis и задержка переключения

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 0 | 0 | 3 | 4 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P1 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 42.2; не процент ускорения и не замена prerequisite.

**Механизм.** Порог refine выше порога coarsen по error; ограничить частоту смены уровня.

**Primary bottleneck.** LOD thrash, rebuild и pop.

**Механизм потенциального выигрыша.** Очень простой способ убрать дрожание решений.

**Algorithmic cost / output / worst case.** refine at e>τhigh, coarsen at e<τlow; τlow<τhigh; cuts repeated toggles without changing asymptotic worst case.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Камера колеблется у порога.

**Когда НЕ внедрять.** Нельзя задерживать обязательную near-detail загрузку бесконечно.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G03 · G02 или G03.

**Синергии, Technique IDs.** G22 D13

**Конфликты и убывающая отдача.** Не заменяет G05 readiness; уменьшает thrash, но удерживает избыточную детализацию/память.

**Failure modes.** Временно больше detail/residency; задержка адаптации.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Временно больше detail/residency; задержка адаптации.

**Как измерить пользу.** LOD changes/s и повторные jobs на границе.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S14](#s14) [S18](#s18)



<a id="t-G05"></a>

### G05 · Родитель остаётся до готовности покрытия детьми

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 4 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P0 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 11.6; не процент ускорения и не замена prerequisite.

**Механизм.** Сохранять последнее корректное покрытие (родитель или уже готовые descendants), пока выбранная замена и нужные seams не renderable. Не требовать всех невидимых детей и всех промежуточных payloads.

**Primary bottleneck.** Дыры при streaming.

**Механизм потенциального выигрыша.** Полный кадр даже при медленном диске.

**Algorithmic cost / output / worst case.** Fallback residency adds old/new coverage, not necessarily all siblings. Root/cover availability controls teleported view holes.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Любой асинхронный LOD.

**Когда НЕ внедрять.** Нельзя просто скрыть parent при начале загрузки.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D08 D10 G01 · D03, D08, D11.

**Синергии, Technique IDs.** G30 D08 D11

**Конфликты и убывающая отдача.** Требовать все children и каждый intermediate payload излишне: Cesium S53 — контрпример. Сохранять корректную выбранную coverage.

**Failure modes.** Лишняя память на fallback; без resident root/coverage policy новая область при телепорте может отсутствовать. Blanket all-children loading создаёт лишний IO.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Лишняя память на fallback; без resident root/coverage policy новая область при телепорте может отсутствовать. Blanket all-children loading создаёт лишний IO.

**Как измерить пользу.** Ни одного непокрытого участка при throttled streaming.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Cesium Native ancestorMeetsSse/kicking

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S17](#s17) [S53](#s53)



<a id="t-G06"></a>

### G06 · Единый coverage cut: не рисовать parent и children дважды

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 3 | 0 | 0 | 3 | 2 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P0 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 23.6; не процент ускорения и не замена prerequisite.

**Механизм.** Выбрать неперекрывающееся покрытие дерева; fade только по явно управляемому overlap.

**Primary bottleneck.** Z-fighting и лишний overdraw.

**Механизм потенциального выигрыша.** Чистые границы и предсказуемая стоимость.

**Algorithmic cost / output / worst case.** A valid hierarchy cut picks covering nonoverlapping nodes; parent+child double draw otherwise increases fill and z-fighting.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Иерархическое refinement.

**Когда НЕ внедрять.** Нельзя оставлять случайные перекрывающиеся уровни.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G01 F13 · G05.

**Синергии, Technique IDs.** G30 F02

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Нужен контракт частично готовых children.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Нужен контракт частично готовых children.

**Как измерить пользу.** Coverage mask и overdraw на переходах.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S13](#s13) [S18](#s18)



<a id="t-G07"></a>

### G07 · Пирамида 2×2×2 и инкрементальные dirty ancestors

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 3 | 3 | 3 | 3 | 3 | 2 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P1 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 48.6; не процент ускорения и не замена prerequisite.

**Механизм.** Один parent из восьми children; правка инвалидирует нужную цепочку/окрестность фильтра, не все уровни мира.

**Primary bottleneck.** Стоимость создания LOD.

**Механизм потенциального выигрыша.** Естественная locality и быстрые агрегаты.

**Algorithmic cost / output / worst case.** One changed child aggregate O(8L); full ancestor mesh rebuild O(LN³) worst; changed summaries can early-out before root.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Регулярная voxel LOD-иерархия.

**Когда НЕ внедрять.** Не считать её автоматически корректной downsampling-схемой.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G01 D02 D09 · D02, G01.

**Синергии, Technique IDs.** D02 D09 G32

**Конфликты и убывающая отдача.** O(L) dirty reducers не означает O(L) remeshing; крупные ancestors могут пересобираться целиком.

**Failure modes.** Фильтр и halo расширяют влияние; sparse overhead не равен 8/7. O(L) относится к reducer paths; remeshing L ancestors может стоить O(L·N³), а не O(L).

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Фильтр и halo расширяют влияние; sparse overhead не равен 8/7. O(L) относится к reducer paths; remeshing L ancestors может стоить O(L·N³), а не O(L).

**Как измерить пользу.** Родительских updates/edit; bytes всех уровней.

**Геометрия и LOD.** 3D voxel LOD.

**Real-world implementation / grounding.** Voxy Mipper / WorldSection

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S10](#s10) [S11](#s11)



<a id="t-G08"></a>

### G08 · Материалы LOD — категориальные данные

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 2 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** БАЗОВЫЙ ИНВАРИАНТ / ИЗМЕРЕНИЕ · **Priority:** P0 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 0.0; не процент ускорения и не замена prerequisite.

**Механизм.** Задать representative/coverage/material policy; ID не усреднять; свет и цвет фильтровать отдельно по смыслу.

**Primary bottleneck.** Неверные coarse блоки.

**Механизм потенциального выигрыша.** Исключает бессмысленные «средние ID».

**Algorithmic cost / output / worst case.** Mode/priority/coverage reducer O(8) if bounded keys; material IDs are categories, average(id) meaningless.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Любой blocky downsampling.

**Когда НЕ внедрять.** Один универсальный фильтр без проверки сцен.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G07 A06 · G07, material semantics.

**Синергии, Technique IDs.** G09 G10

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Majority убирает тонкости; opacity priority меняет внешний вид.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Majority убирает тонкости; opacity priority меняет внешний вид.

**Как измерить пользу.** Тонкие стены, руда, вода, смешанные материалы.

**Геометрия и LOD.** Blocky LOD.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S11](#s11) [S15](#s15)



<a id="t-G09"></a>

### G09 · Сохранение важных тонких объектов отдельно

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P2 · **Phase:** 6 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 0.0; не процент ускорения и не замена prerequisite.

**Механизм.** Метка feature importance/error; уточнять локально или держать отдельный distant proxy.

**Primary bottleneck.** Исчезающие столбы, двери, мосты.

**Механизм потенциального выигрыша.** Можно сохранить силуэт без fine LOD везде.

**Algorithmic cost / output / worst case.** Additional feature masks/error bounds O(metadata per node); geometry to preserve thin features can eliminate nominal LOD savings.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Тонкие landmarks важны с большого расстояния.

**Когда НЕ внедрять.** Потеря мелочей допустима и мало заметна.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G08 G02 · G02, отдельные feature bounds.

**Синергии, Technique IDs.** G08 G32

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Heuristic list, лишние draws и смысловая неоднородность.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Heuristic list, лишние draws и смысловая неоднородность.

**Как измерить пользу.** Recall важных силуэтов при том же budget.

**Геометрия и LOD.** Blocky/smooth; artificial structures.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S15](#s15) [S38](#s38)



<a id="t-G10"></a>

### G10 · Разделение геометрической и световой LOD-ошибки

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 3 | 0 | 0 | 3 | 3 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P2 · **Phase:** 6 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 19.9; не процент ускорения и не замена prerequisite.

**Механизм.** Проверять/ограничивать не только position error, но material, AO/light и alpha coverage.

**Primary bottleneck.** Правильный силуэт, но неверный вид.

**Механизм потенциального выигрыша.** Предотвращает «серые пятна» и свечение дальних стен.

**Algorithmic cost / output / worst case.** Multiple error channels; selection as max/quality policy; geometry may stay while lighting/material representation updates.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Много текстурных/световых деталей в дали.

**Когда НЕ внедрять.** Строго одноцветная геометрия без lighting.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G02 G08 · G02, G08.

**Синергии, Technique IDs.** H08 G21

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Более дорогие метрики; оценка appearance зависит от shader.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Более дорогие метрики; оценка appearance зависит от shader.

**Как измерить пользу.** Screen diff при одинаковой геометрии.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S11](#s11) [S38](#s38) [S40](#s40)



<a id="t-G11"></a>

### G11 · Баланс соседних уровней 2:1

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 1 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P1 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 2.9; не процент ускорения и не замена prerequisite.

**Механизм.** Не допускать произвольного перепада resolution у соседей; дотягивать соседнее refinement.

**Primary bottleneck.** Сложность seam cases.

**Механизм потенциального выигрыша.** Конечный и управляемый набор переходов.

**Algorithmic cost / output / worst case.** Neighbor level difference≤1 reduces transition cases; balance propagation can force many extra nodes near detail frontier.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Переходный mesher рассчитан на 2:1.

**Когда НЕ внедрять.** Алгоритм действительно поддерживает произвольные перепады.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G01 G03 · LOD adjacency graph.

**Синергии, Technique IDs.** G12 G13

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Дополнительная fine геометрия; сам по себе не зашивает щели.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Дополнительная fine геометрия; сам по себе не зашивает щели.

**Как измерить пользу.** Max neighbor ratio, число transition jobs.

**Геометрия и LOD.** Особенно smooth; полезен и blocky.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S12](#s12) [S17](#s17)



<a id="t-G12"></a>

### G12 · Transvoxel для scalar iso-surfaces

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 1 | 4 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** SPEC · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 2.5; не процент ускорения и не замена prerequisite.

**Механизм.** Использовать таблицы transition cells между совместимыми разрешениями 2:1.

**Primary bottleneck.** Трещины smooth LOD.

**Механизм потенциального выигрыша.** Проверенный конкретный алгоритм переходов.

**Algorithmic cost / output / worst case.** Local transition cells at 2:1 smooth scalar grids; boundary work O(N²); 512 raw cases/73 classes in source, not generic blocky seams.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Marching-cubes-подобный smooth terrain.

**Когда НЕ внедрять.** Minecraft-cubes, heightfields или несовместимая extraction схема.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G11 A06 · G11, scalar field contract.

**Синергии, Technique IDs.** G31 G11

**Конфликты и убывающая отдача.** Не подходит categorical blocky mesh G13, не исправляет произвольный downsampling и несовместимые samples.

**Failure modes.** Не исправляет плохую фильтрацию; не подходит прямо к greedy кубам.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Не исправляет плохую фильтрацию; не подходит прямо к greedy кубам.

**Как измерить пользу.** Watertight seams на всех ориентациях и правках.

**Геометрия и LOD.** Smooth 3D.

**Real-world implementation / grounding.** Transvoxel tables; Voxel Tools smooth terrain

**Evidence type.** CODE / ENGINE / API; PAPER / RESEARCH

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S12](#s12) [S17](#s17)



<a id="t-G13"></a>

### G13 · Сшивка blocky LOD через согласованные границы

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 1 | 4 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P1 · **Phase:** 6 · **Confidence:** MEDIUM

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 1.8; не процент ускорения и не замена prerequisite.

**Механизм.** На стыке сопоставлять покрытие coarse/fine граней; генерировать недостающие faces либо boundary strip; общий integer origin.

**Primary bottleneck.** Дыры между кубическими уровнями.

**Механизм потенциального выигрыша.** Сохраняет кубический стиль.

**Algorithmic cost / output / worst case.** Boundary slabs O(N²) for fixed N and neighbor states; eight LOD corner/version combinations require explicit ownership/cases.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Настоящий 3D blocky LOD.

**Когда НЕ внедрять.** Не переносить Transvoxel как готовое решение.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G11 C15 G08 · G08, G11, C15.

**Синергии, Technique IDs.** C15 G11 G30

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Нет универсальной короткой формулы для любых моделей/материалов.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Нет универсальной короткой формулы для любых моделей/материалов.

**Как измерить пользу.** Exhaustive boundary occupancy + material tests.

**Геометрия и LOD.** Blocky LOD.

**Real-world implementation / grounding.** Blocky seam design; Voxel Tools blocky skirts — не доказательство произвольной perfect stitch

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S01](#s01) [S11](#s11) [S12](#s12) [S67](#s67)



<a id="t-G14"></a>

### G14 · Skirts как ограниченный визуальный компромисс

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 0 | 0 | 0 | 0 | 1 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 3 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P2 · **Phase:** 6 · **Confidence:** MEDIUM

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 5.5; не процент ускорения и не замена prerequisite.

**Механизм.** Дополнительная полоска закрывает стык в допустимую сторону; применять только при понятной геометрии.

**Primary bottleneck.** Видимые мелкие трещины.

**Механизм потенциального выигрыша.** Быстрый pragmatic fix для terrain.

**Algorithmic cost / output / worst case.** Extra strip geometry O(boundary edges); does not ensure true topology/visibility through caves.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Heightfield и контролируемые дальние переходы.

**Когда НЕ внедрять.** Свободно обозримые пещеры и точная топология.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G03 C15 · Проверка ракурсов и shadow/occluder policy.

**Синергии, Technique IDs.** G03 J05

**Конфликты и убывающая отдача.** Скрывает щель, но не восстанавливает форму; может закрыть cave mouth, давать тени/пересечения.

**Failure modes.** Может стать ложной стеной, испортить силуэт, воду и окклюзию.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Может стать ложной стеной, испортить силуэт, воду и окклюзию.

**Как измерить пользу.** Нет утечек/ложных стен с обратной стороны.

**Геометрия и LOD.** Прежде всего 2.5D.

**Real-world implementation / grounding.** Voxel Tools VoxelBlockyModel skirts (S67)

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S13](#s13) [S15](#s15) [S67](#s67)



<a id="t-G15"></a>

### G15 · Geomorph / dither cross-fade переходов

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 2 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P2 · **Phase:** 6 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 4.3; не процент ускорения и не замена prerequisite.

**Механизм.** Morph совместимых вершин либо управляемый dither fade; не заменяет watertight topology.

**Primary bottleneck.** LOD popping.

**Механизм потенциального выигрыша.** Плавнее визуальная смена уровня.

**Algorithmic cost / output / worst case.** Geomorph O(vertices) shader math with correspondence; dither during blend ~two mesh representations and extra fragments.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Переходы заметны при плавном движении.

**Когда НЕ внедрять.** Нужен строго неподвижный voxel стиль или tight GPU budget.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G04 G05 · G06, G13/G12.

**Синергии, Technique IDs.** G04 G05

**Конфликты и убывающая отдача.** Dither требует два представления на переходе, а geomorph требует соответствия; temporal filters не гарантируют исчезновение popping.

**Failure modes.** Двойная работа, шум/TAA trails; кубы могут «плыть».

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Двойная работа, шум/TAA trails; кубы могут «плыть».

**Как измерить пользу.** Temporal diff, GPU overlap и ghosting.

**Геометрия и LOD.** Smooth/heightfield; blocky осторожно.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S13](#s13) [S17](#s17)



<a id="t-G16"></a>

### G16 · Geometry clipmaps для heightfield

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 3 | 4 | 4 | 4 | 4 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 4 | 4 | 4 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** SPEC · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 49.7; не процент ускорения и не замена prerequisite.

**Механизм.** Вложенные регулярные сетки, toroidal height textures и повторяемые grid footprints.

**Primary bottleneck.** Очень дальний ландшафт.

**Механизм потенциального выигрыша.** Сильный и красивый terrain pipeline.

**Algorithmic cost / output / worst case.** L levels of n² grid: O(Ln²) samples/geometry; move one cell typically O(n) entering texels per active level, teleport O(Ln²).

**Memory overhead.** O(Ln²) height/normal grids плюс static geometry templates.

**Когда внедрять.** Основная даль — земля как функция x,z.

**Когда НЕ внедрять.** Нужна полноценная произвольная 3D топология везде.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G03 G04 G05 · Отдельный distant representation.

**Синергии, Technique IDs.** G20 G18

**Конфликты и убывающая отдача.** Невозможно выразить несколько поверхностей по высоте; для caves нужен near3D/hybrid G18.

**Failure modes.** Heightfield не кодирует произвольные пещеры и навесы.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Heightfield не кодирует произвольные пещеры и навесы.

**Как измерить пользу.** Update cost, silhouette и overlap с ближним миром.

**Геометрия и LOD.** 2.5D.

**Real-world implementation / grounding.** Geometry Clipmaps: Losasso/Hoppe; GPU Gems implementation

**Evidence type.** CODE / ENGINE / API; PAPER / RESEARCH

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S13](#s13) [S14](#s14)



<a id="t-G17"></a>

### G17 · 3D clipmap bricks и инкрементальные entering slabs

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 3 | 3 | 4 | 4 | 3 | 4 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 0 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P2 · **Phase:** 6 · **Confidence:** MEDIUM

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 28.0; не процент ускорения и не замена prerequisite.

**Механизм.** При малом сдвиге окна обновлять вошедшие слои, переиспользовать ring slots с поколениями.

**Primary bottleneck.** Переобновление всего LOD-объёма.

**Механизм потенциального выигрыша.** Работа по новым данным, не по всему кубу.

**Algorithmic cost / output / worst case.** L n³ windows: O(Ln³) storage; shift adds n³−(n−dx)(n−dy)(n−dz) cells if deltas<n; teleport full refill.

**Memory overhead.** O(Ln³) voxel windows; sparse bricks могут снизить фактическую occupancy.

**Когда внедрять.** Камера двигается плавно в большом 3D мире.

**Когда НЕ внедрять.** Частые телепорты и почти нет пространственной когерентности.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G03 D09 D10 G05 · G01, D03, D13.

**Синергии, Technique IDs.** G20 G27

**Конфликты и убывающая отдача.** 3D clipmap memory O(LN³), не O(LN²); teleport full refill; dense level windows хранят пустоту без дополнительных sparse bricks.

**Failure modes.** 3D объём дороже 2D; wrap, teleports и seam dependencies.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: 3D объём дороже 2D; wrap, teleports и seam dependencies.

**Как измерить пользу.** New cells/step и total mesh work отдельно.

**Геометрия и LOD.** Полный 3D; перенос идеи clipmaps.

**Real-world implementation / grounding.** Clipmap reuse generalized to 3D — архитектурный синтез

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S10](#s10) [S13](#s13)



<a id="t-G18"></a>

### G18 · Гибрид: полные 3D вблизи, упрощённая даль

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 | 4 | 3 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 4 | 4 | 4 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P1 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 49.0; не процент ускорения и не замена prerequisite.

**Механизм.** Выбрать far heightfield/колонки/proxy только там, где допустима потеря внутренних структур.

**Primary bottleneck.** Цена полного 3D на горизонте.

**Механизм потенциального выигрыша.** Большой эффект без глобальной смены движка.

**Algorithmic cost / output / worst case.** Near 3D + far 2D/cluster cost additive; benefit depends on acceptable loss of outer caves/overhangs/material detail.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Игровая камера обычно видит дальний внешний рельеф.

**Когда НЕ внедрять.** Игрок свободно изучает дальние 3D конструкции.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G01 G05 G21 · Явная область допустимой аппроксимации.

**Синергии, Technique IDs.** G21 H09

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Дальний fly-through может обнаружить потерянные навесы/пещеры.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Дальний fly-through может обнаружить потерянные навесы/пещеры.

**Как измерить пользу.** Camera stress + peak residency.

**Геометрия и LOD.** Гибрид.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S10](#s10) [S13](#s13) [S15](#s15)



<a id="t-G19"></a>

### G19 · QEM / attribute-aware simplification готовых мешей

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 3 | 4 | 4 | 4 | 1 | 3 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 4 | 4 | 3 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P2 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 36.0; не процент ускорения и не замена prerequisite.

**Механизм.** Simplify с error budget, защищать границы/material seams; compact vertex buffers после.

**Primary bottleneck.** Static LOD triangles.

**Механизм потенциального выигрыша.** Хорошо для irregular/smooth/static geometry.

**Algorithmic cost / output / worst case.** QEM edge-collapse often O(T log T) priority queue with implementation variants; preserves a local quadratic surrogate, not all topology/attributes.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Стабильные меши и нерегулярная поверхность.

**Когда НЕ внедрять.** Быстрые voxel edits и дешёвый coarse-volume mesher.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C14 G01 · C14, G02, boundary locks.

**Синергии, Technique IDs.** C14 C16 G32

**Конфликты и убывающая отдача.** Не заменяет data LOD G01/G20; QEM может уничтожить тонкие детали и не даёт автоматически строгий SSE.

**Failure modes.** Block faces/material seams могут заблокировать упрощение; CPU cost.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Block faces/material seams могут заблокировать упрощение; CPU cost.

**Как измерить пользу.** Build amortization и appearance error.

**Геометрия и LOD.** Особенно smooth/static.

**Real-world implementation / grounding.** Garland-Heckbert QEM; meshoptimizer simplification

**Evidence type.** CODE / ENGINE / API; PAPER / RESEARCH

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S38](#s38) [S54](#s54)



<a id="t-G20"></a>

### G20 · Не строить fine-world ради одного дальнего LOD

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 4 | 4 | 3 | 4 | 3 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 3 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P1 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 43.2; не процент ускорения и не замена prerequisite.

**Механизм.** Хранить summaries при посещении или иметь согласованный coarse generator; fine corrections учитывать отдельно.

**Primary bottleneck.** Генерация и RAM.

**Механизм потенциального выигрыша.** Убирает скрытую цену «дёшево рисуем дорого созданное».

**Algorithmic cost / output / worst case.** Direct coarse work O(N³) at target level vs generating O((2^l N)³) fine cells before downsample; edits/quality need extra hierarchy.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Дальность намного больше simulation radius.

**Когда НЕ внедрять.** Нельзя терять пользовательские постройки и persisted edits.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G01 D09 · Canonical edits + LOD invalidation.

**Синергии, Technique IDs.** G27 I03 D12

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Coarse generation может не совпасть с fine noise/игровыми правками.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Coarse generation может не совпасть с fine noise/игровыми правками.

**Как измерить пользу.** Fine cells generated/far tile и load latency.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S10](#s10) [S18](#s18) [S43](#s43)



<a id="t-G21"></a>

### G21 · LOD материалов, света, теней и simulation отдельно

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 4 | 4 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P1 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 62.7; не процент ускорения и не замена prerequisite.

**Механизм.** Даль — проще shading/тени; нет colliders/ticking без gameplay причины; geometry LOD не решает всё.

**Primary bottleneck.** Fragment и non-render CPU.

**Механизм потенциального выигрыша.** Экономит разные бюджеты, не только triangles.

**Algorithmic cost / output / worst case.** Reduce independent pass work: shadow pixels/triangles, texture mips, lighting samples; visual budget determines acceptable error.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Очень дальний мир с дорогими shader/physics.

**Когда НЕ внедрять.** Дальний объект действительно влияет на gameplay.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G01 H03 · Раздельные budgets и quality contract.

**Синергии, Technique IDs.** H09 H13 D18

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Визуальные переходы; simulation нельзя отключать по видимости без правил.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Визуальные переходы; simulation нельзя отключать по видимости без правил.

**Как измерить пользу.** CPU/GPU cost каждого дальнего subsystem.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S13](#s13) [S18](#s18) [S43](#s43)



<a id="t-G22"></a>

### G22 · Адаптивный LOD по памяти и throughput

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 4 | 4 | 3 | 4 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P2 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 45.3; не процент ускорения и не замена prerequisite.

**Механизм.** При нехватке бюджета плавно поднять допустимую error/снизить radius; с hysteresis и минимальным near-quality.

**Primary bottleneck.** Перегрузка и OOM.

**Механизм потенциального выигрыша.** Деградация качества вместо фризов.

**Algorithmic cost / output / worst case.** Feedback changes quality/admission to keep demand≤service; hysteresis/smoothing avoids oscillation; no free bandwidth created.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Разные GPU/RAM и bursts streaming.

**Когда НЕ внедрять.** Для точных benchmark сначала фиксировать quality.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G04 D04 D10 · D04, D10, G04.

**Синергии, Technique IDs.** D10 D04 G04

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** «Дыхание» детализации и сложность воспроизводимости.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: «Дыхание» детализации и сложность воспроизводимости.

**Как измерить пользу.** Budget violations, p99 и quality floor.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S18](#s18)



<a id="t-G23"></a>

### G23 · Предвычисление LOD и кэш переходов стабильных областей

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 0 | 0 | 2 | 3 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 4 | 4 | 4 | 1 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P2 · **Phase:** 6 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 14.8; не процент ускорения и не замена prerequisite.

**Механизм.** Фоновые low-priority jobs только для нужных уровней; ключ включает соседний LOD и border revision.

**Primary bottleneck.** Повторные transition builds.

**Механизм потенциального выигрыша.** Меньше повторной работы на границах зон.

**Algorithmic cost / output / worst case.** Finite topology case LUT O(cases); full instance cache depends on data versions; hit removes build but uses memory/IO.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Камера часто возвращается в стабильные области.

**Когда НЕ внедрять.** Чанки постоянно меняются и швы одноразовы.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D09 G11 · D09, G05, D11.

**Синергии, Technique IDs.** D09 D12

**Конфликты и убывающая отдача.** Invalidation/versioning D09 часто дороже table lookup; редкие transitions выгоднее строить по запросу.

**Failure modes.** Комбинаторный рост cache, eviction и stale seams.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Комбинаторный рост cache, eviction и stale seams.

**Как измерить пользу.** Seam cache hit, bytes и avoided build ms.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxy; Voxel Tools; Cesium; geometry clipmap implementations

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S10](#s10) [S12](#s12) [S18](#s18)



<a id="t-G24"></a>

### G24 · Морфологическая фильтрация объёма — исследовательский вариант

**Category:** LOD: данные, выбор уровня и переходы

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 2 | 3 | 3 | 3 | 1 | 5 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 1 | 4 | 4 | 2 | 0 |

**Recommendation:** ТОЛЬКО ЦЕЛЕВОЙ PROTOTYPE · **Priority:** SPEC · **Phase:** 7 · **Confidence:** LOW

**Code scope:** XL: архитектура/backend. **Screening score по исходным весам:** 9.6; не процент ускорения и не замена prerequisite.

**Механизм.** Сравнивать opening/closing с nearest/linear на контролируемом scalar field.

**Primary bottleneck.** Топология coarse iso-surfaces.

**Механизм потенциального выигрыша.** Интересная форма анализа тонких структур.

**Algorithmic cost / output / worst case.** Morphological filter kernel costs per sample; dilation/erosion changes occupancy and topology, cannot assume correct occluders.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Исследовательская задача с тестами качества.

**Когда НЕ внедрять.** Исследовательский/специализированный фильтр: morphology меняет топологию и толщину. Не default для block materials и не универсальный crack fix.

**Scale gate.** Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G07 A06 · Эталон фильтрации и extraction.

**Синергии, Technique IDs.** G31 G09

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Не универсальное proven solution; может менять топологию и стоит несколько проходов.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Не универсальное proven solution; может менять топологию и стоит несколько проходов.

**Как измерить пользу.** Топология, silhouette error и стоимость.

**Геометрия и LOD.** Smooth volumes.

**Real-world implementation / grounding.** 0fps isosurface filtering experiments

**Evidence type.** CODE / ENGINE / API; PAPER / RESEARCH; SPECIALIZED

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S15](#s15)



<a id="t-G25"></a>

### G25 · Независимые LOD меши фиксированного footprint каждого чанка

**Category:** LOD и дальний мир

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 3 | 3 | 3 | 3 | 2 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 3 | 3 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P1 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 28.9; не процент ускорения и не замена prerequisite.

**Механизм.** Оставить spatial grid прежним; внутри каждой секции выбрать один из coarse mesh variants.

**Primary bottleneck.** Геометрия в умеренной дальней зоне.

**Механизм потенциального выигрыша.** Простая миграция из no-LOD renderer; дешёвая адресация.

**Algorithmic cost / output / worst case.** Mesh triangles decrease, section metadata count still grows O(R²) surface /O(R³) volumetric at fixed footprint.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Умеренная дальность, первая версия LOD, legacy architecture.

**Когда НЕ внедрять.** Огромная view distance: metadata/draw/streaming растут с площадью/объёмом.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G03 G04 G05 · G03 G04 G13/G12 D09.

**Синергии, Technique IDs.** G03 G13

**Конфликты и убывающая отдача.** Сокращает triangles, но не count spatial chunks; G26 качественно меняет масштабируемость.

**Failure modes.** Число далёких чанков не сокращается; seams и variants memory.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Число далёких чанков не сокращается; seams и variants memory.

**Как измерить пользу.** Visible chunk count versus triangles as radius grows.

**Геометрия и LOD.** Любая геометрия при корректной сшивке.

**Real-world implementation / grounding.** Common chunk LOD pattern / Voxel Tools terrain granularity

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S17](#s17) [S18](#s18)



<a id="t-G26"></a>

### G26 · Иерархия укрупняющихся chunks/bricks, не pointer на каждый voxel

**Category:** LOD и дальний мир

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 | 4 | 4 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 1 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P2 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 43.1; не процент ускорения и не замена prerequisite.

**Механизм.** Каждый уровень хранит фиксированную сетку N³, но её world footprint растёт вдвое; traversable region hierarchy выбирает cut.

**Primary bottleneck.** Число объектов/мешей/загрузок на огромной дальности.

**Механизм потенциального выигрыша.** Сокращает и геометрию, и metadata/commands; dense hot leaf data.

**Algorithmic cost / output / worst case.** Fixed-resolution bricks over logarithmic levels; for regular shells selected work can be O(LN²) surface-like or O(LN³) volumetric, excluding feature-driven overrefinement.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Полноценный 3D far world: caves/overhangs должны сохраняться.

**Когда НЕ внедрять.** Небольшая дальность или допустим один heightfield.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G01 G02 G07 G05 G06 · G01 G02 G05 G06 G07 G13 D09 E01.

**Синергии, Technique IDs.** B01 G07 G30 F02

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Reducers, borders, cache residency и edit propagation сложнее.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Reducers, borders, cache residency и edit propagation сложнее.

**Как измерить пользу.** Число selected bricks на octave distance, memory p95, refinement latency.

**Геометрия и LOD.** Основная B архитектура.

**Real-world implementation / grounding.** Voxy hierarchical WorldSection; Voxel Tools LOD terrain

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S10](#s10) [S11](#s11) [S17](#s17) [S53](#s53)



<a id="t-G27"></a>

### G27 · LOD-aware procedural generation + sparse overlay правок

**Category:** LOD и дальний мир

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 4 | 4 | 4 | 4 | 4 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P2 · **Phase:** 6 · **Confidence:** MEDIUM

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 26.3; не процент ускорения и не замена prerequisite.

**Механизм.** Генерировать coarse signal напрямую с ограниченными частотами; persistent edits применять как отдельный пространственный overlay.

**Primary bottleneck.** Генерация full-resolution мира только ради дальнего вида.

**Механизм потенциального выигрыша.** Огромная экономия generation/IO/RAM при far view.

**Algorithmic cost / output / worst case.** Direct target-resolution generator + intersecting edit records; edit overlay worst dense → same order as explicit world data.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Процедурный мир с контролируемой детерминированной генерацией.

**Когда НЕ внедрять.** Чужой мир доступен только как fine данные; arbitrary procedural black box.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G20 G07 I03 · Семантика фильтра/ошибки; versioned generator; edit hierarchy.

**Синергии, Technique IDs.** I03 I04 G20

**Конфликты и убывающая отдача.** Coarse procedural result может расходиться с fine/world edits; нельзя просто обрезать noise octaves без quality contract.

**Failure modes.** Coarse generator может не соответствовать fine; edits и тонкие объекты обязаны попадать в reducer.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Coarse generator может не соответствовать fine; edits и тонкие объекты обязаны попадать в reducer.

**Как измерить пользу.** Fine→coarse reference error и edit persistence на каждом LOD.

**Геометрия и LOD.** Особенно G17/G26 + G20.

**Real-world implementation / grounding.** Voxel Tools generators + edit hierarchy — синтез

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S11](#s11) [S13](#s13) [S15](#s15) [S49](#s49)



<a id="t-G28"></a>

### G28 · Far-field impostors / baked appearance вместо дальней геометрии

**Category:** LOD и дальний мир

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 3 | 4 | 4 | 4 | 3 | 4 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 1 | 4 | 4 | 3 | 0 |

**Recommendation:** ТОЛЬКО ЦЕЛЕВОЙ PROTOTYPE · **Priority:** SPEC · **Phase:** 7 · **Confidence:** MEDIUM

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 23.0; не процент ускорения и не замена prerequisite.

**Механизм.** Представить дальний объект/кластер ограниченным набором видов/depth layers, обновлять редко.

**Primary bottleneck.** Субпиксельная геометрия и shading на огромном расстоянии.

**Механизм потенциального выигрыша.** Может резко сократить primitives и shading.

**Algorithmic cost / output / worst case.** Geometry O(impostor count), texture/depth payload O(views·pixels); multi-layer parallax and dynamic lighting increase cost.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Почти статичные малые по экрану кластеры, горизонты.

**Когда НЕ внедрять.** Близкие caves, проходы внутри, частые edits, freefly рядом.

**Scale gate.** Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G18 G02 · G02 G04 G18; update policy; conservative bounds.

**Синергии, Technique IDs.** G18 G21

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Параллакс, силуэт, освещение, тени и динамика; память растёт с видами.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Параллакс, силуэт, освещение, тени и динамика; память растёт с видами.

**Как измерить пользу.** Image error при орбите и смене света, bake amortization.

**Геометрия и LOD.** Outer far-field hybrid, не general near replacement.

**Real-world implementation / grounding.** Far impostor pattern; production virtual geometry context

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S13](#s13) [S63](#s63) [S65](#s65)



<a id="t-G29"></a>

### G29 · Виртуальная геометрия: page table и demand residency

**Category:** LOD и дальний мир

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 2 | 3 | 4 | 4 | 3 | 5 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 4 | 4 | 4 | 0 |

**Recommendation:** ТОЛЬКО ЦЕЛЕВОЙ PROTOTYPE · **Priority:** SPEC · **Phase:** 7 · **Confidence:** MEDIUM

**Code scope:** XL: архитектура/backend. **Screening score по исходным весам:** 21.0; не процент ускорения и не замена prerequisite.

**Механизм.** Разбить derived geometry на страницы, хранить компактную hierarchy resident; requests и relocation через page table.

**Primary bottleneck.** Far datasets превосходят VRAM; нужна fine-grained residency.

**Механизм потенциального выигрыша.** Жёсткий VRAM working set, небольшие transfers, async streaming.

**Algorithmic cost / output / worst case.** Resident bytes bounded by page budget+root metadata; page requests and misses not bounded by visible pixels alone under rapid movement.

**Memory overhead.** Root/hierarchy+page tables+resident pages+in-flight requests/transfer pages.

**Когда внедрять.** Очень большие static/far datasets, E01 arenas уже недостаточно.

**Когда НЕ внедрять.** Меши просты и помещаются; редактирование дороже streaming.

**Scale gate.** Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G26 E07 D12 · G26/D12 E07 D10 G05; stable page IDs.

**Синергии, Technique IDs.** E07 E17 G05

**Конфликты и убывающая отдача.** Большие E01 arenas с coarse meshes часто уже достаточно хороши; pages нужны при реальном VRAM residency bottleneck.

**Failure modes.** Page faults, fragmentation, feedback lag, сложный fallback и pointers.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Page faults, fragmentation, feedback lag, сложный fallback и pointers.

**Как измерить пользу.** Fault rate, bytes/frame, cache hit, fallback age p99.

**Геометрия и LOD.** Extreme C, не обязательный компонент B.

**Real-world implementation / grounding.** Nanite pipeline precedent; proposed voxel page architecture — синтез

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S38](#s38) [S53](#s53) [S63](#s63) [S65](#s65)



<a id="t-G30"></a>

### G30 · Транзакционная публикация LOD cut и совместимых seams

**Category:** LOD и дальний мир

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 4 | 4 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P2 · **Phase:** 6 · **Confidence:** HIGH

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 9.6; не процент ускорения и не замена prerequisite.

**Механизм.** Собирать следующий render cut отдельно; проверять версии данных и зависимости границ; атомарно заменять только корректное покрытие.

**Primary bottleneck.** Щели из-за смеси версий parent/child/transition.

**Механизм потенциального выигрыша.** Устраняет race-induced cracks, позволяет retain last valid selection.

**Algorithmic cost / output / worst case.** Next cut metadata O(selected nodes); commit after valid deps O(changed cut), memory temporary dual residency; no global GPU wait required.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Async LOD с несколькими workers и streaming.

**Когда НЕ внедрять.** Синхронный фиксированный grid без смены уровней.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** D03 G05 G06 C15 · D03 D08 G05 G06 G13/G12.

**Синергии, Technique IDs.** D03 G05 G06

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Двойной набор metadata/частично meshes; starvation под постоянными edits.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Двойной набор metadata/частично meshes; starvation под постоянными edits.

**Как измерить пользу.** Delayed jobs, edited seam, parent evict, rollback state machine tests.

**Геометрия и LOD.** Критично B/C. Не обязует загружать все невидимые siblings.

**Real-world implementation / grounding.** Cesium loaded-tile cut + Voxel Tools transition deps — синтез

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S12](#s12) [S17](#s17) [S53](#s53)



<a id="t-G31"></a>

### G31 · Согласованный downsampling scalar field и boundary samples

**Category:** LOD и дальний мир

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 1 | 4 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P2 · **Phase:** 6 · **Confidence:** MEDIUM

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 1.8; не процент ускорения и не замена prerequisite.

**Механизм.** Определить общие sample locations/filter и transition extraction contract; тестировать ambiguous signs и thin features.

**Primary bottleneck.** Топологические расхождения coarse/fine iso-surface.

**Механизм потенциального выигрыша.** Seam algorithm получает совместимые данные; меньше топологических сюрпризов.

**Algorithmic cost / output / worst case.** Same sample coordinates/compatible sign contract required; averaging density can remove components despite geometric transition continuity.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Smooth voxel terrain с Transvoxel или собственной transition схемой.

**Когда НЕ внедрять.** Block IDs — категориальные данные, усреднять их нельзя.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G12 A06 · G12; проверенная extraction ambiguity policy.

**Синергии, Technique IDs.** G12 G11

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Усреднение может менять компоненты/дыры; не даёт universal topology guarantee.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Усреднение может менять компоненты/дыры; не даёт universal topology guarantee.

**Как измерить пользу.** Signed field edge cases, topology changes, border sample equality.

**Геометрия и LOD.** Только smooth field branch; parallel to blocky G08/G13.

**Real-world implementation / grounding.** Transvoxel; Voxel Tools scalar sampling

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S12](#s12) [S15](#s15) [S17](#s17)



<a id="t-G32"></a>

### G32 · Монотонные bounds ошибки по иерархии

**Category:** LOD и дальний мир

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 0 | 0 | 2 | 2 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 2 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P2 · **Phase:** 6 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 18.1; не процент ускорения и не замена prerequisite.

**Механизм.** Хранить гарантированный/эмпирический error отдельно; агрегировать так, чтобы bound parent учитывал child error и error преобразования.

**Primary bottleneck.** Selector принимает недостоверный SSE или пропускает важный descendant.

**Механизм потенциального выигрыша.** Ранний hierarchical acceptance с понятной точностью; не нужен fine scan.

**Algorithmic cost / output / worst case.** If parent-child deviations are bounded, εparent≥max_i(εchild_i+δ_i) is a safe triangle-inequality construction for compatible metric; plain max δ loses accumulated error.

**Memory overhead.** Hierarchy metadata + fallback/seams/частично несколько уровней одновременно.

**Когда внедрять.** Adaptive hierarchy и arbitrary simplification.

**Когда НЕ внедрять.** Фиксированные bands с осознанным художественным quality budget.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G07 G02 A06 · G07; заданная метрика и bounds contract.

**Синергии, Technique IDs.** G02 G07

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** max(local error) недостаточен при накоплении errors; QEM не строгий geometric bound.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: max(local error) недостаточен при накоплении errors; QEM не строгий geometric bound.

**Как измерить пользу.** Сравнение с full detail, monotonicity assertions.

**Геометрия и LOD.** Основа обоснованного G02; geometry/material/topology distinct.

**Real-world implementation / grounding.** Cesium error selection; QEM limitations; aggregate bound — вывод

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S38](#s38) [S53](#s53) [S54](#s54)



<a id="t-H01"></a>

### H01 · Texture arrays для повторяющихся block textures

**Category:** Материалы, освещение и прозрачность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 2 | 0 | 0 | 1 | 0 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P1 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 19.2; не процент ускорения и не замена prerequisite.

**Механизм.** Один слой на tile; непрерывные UV внутри greedy quad с корректным repeat; mip каждого слоя отдельно.

**Primary bottleneck.** Texture binds и сложность greedy UV.

**Механизм потенциального выигрыша.** Проще atlas wrapping, меньше смен ресурсов.

**Algorithmic cost / output / worst case.** O(material arrays) binds rather than O(material draws); layer count/format/dimensions limits, storage includes each layer mips.

**Memory overhead.** Material/light/shadow state; зависит от channels и passes.

**Когда внедрять.** Много одноформатных блочных текстур.

**Когда НЕ внедрять.** Разнородные огромные textures не помещаются в array.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Texture arrays + достаточные layers; common modern GPUs

**Dependencies.** H03 · E05, platform support.

**Синергии, Technique IDs.** E05 H13

**Конфликты и убывающая отдача.** Массивы требуют совместимого размера/формата mip chain; bindless E11 нужен только когда этих ограничений недостаточно.

**Failure modes.** Общие размеры/форматы и limits слоёв; нужны shader changes.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Общие размеры/форматы и limits слоёв; нужны shader changes.

**Как измерить пользу.** State changes, sampling correctness и GPU ms.

**Геометрия и LOD.** Кубы и LOD materials.

**Real-world implementation / grounding.** Voxel Tools/0fps; material API; Epic VSM для shadows

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S33](#s33) [S41](#s41)



<a id="t-H02"></a>

### H02 · Atlas с per-tile mipmaps, gutters и верными gradients

**Category:** Материалы, освещение и прозрачность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 3 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P1 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 0.0; не процент ускорения и не замена prerequisite.

**Механизм.** Генерировать mip с учётом границ tile; padding; не давать frac(UV) портить implicit derivatives.

**Primary bottleneck.** Bleeding и качество текстур.

**Механизм потенциального выигрыша.** Сохраняет atlas pipeline и пакетирование.

**Algorithmic cost / output / worst case.** 2D full mip chain≈4/3 base texels; atlas gutter overhead increases for small tiles; wrap gradients prevent wrong LOD samples.

**Memory overhead.** Material/light/shadow state; зависит от channels и passes.

**Когда внедрять.** Arrays недоступны или atlas уже важен для ресурсов.

**Когда НЕ внедрять.** Arrays решают ту же задачу существенно проще.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** H03 A06 · Контракт wrap/filter.

**Синергии, Technique IDs.** H01 G21

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Больше preprocessing/texture fetch; padding уменьшает полезную площадь.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Больше preprocessing/texture fetch; padding уменьшает полезную площадь.

**Как измерить пользу.** Стыки и дальние mip на наклонных плоскостях.

**Геометрия и LOD.** Все atlas-based.

**Real-world implementation / grounding.** Voxel Tools/0fps; material API; Epic VSM для shadows

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S41](#s41)



<a id="t-H03"></a>

### H03 · Разделить opaque, cutout и blended прозрачность

**Category:** Материалы, освещение и прозрачность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 0 | 0 | 1 | 2 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 38.0; не процент ускорения и не замена prerequisite.

**Механизм.** Разные render/cull/merge правила; cutout с alpha test не считать полным occluder.

**Primary bottleneck.** Overdraw и неправильные faces.

**Механизм потенциального выигрыша.** Базовая корректность и возможность независимой оптимизации.

**Algorithmic cost / output / worst case.** Separate opaque/cutout/blend bins O(meshes); correct depth-write and ordering enable early-Z without sorting opaque faces.

**Memory overhead.** Material/light/shadow state; зависит от channels и passes.

**Когда внедрять.** Есть листва, вода, стекло и неполные блоки.

**Когда НЕ внедрять.** Не сводить все материалы к одному solid bit.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A03 · C01, E05.

**Синергии, Technique IDs.** F03 F05

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Больше проходов; tricky границы одинаковых transparent materials.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Больше проходов; tricky границы одинаковых transparent materials.

**Как измерить пользу.** Water/glass/foliage tests и GPU passes.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools/0fps; material API; Epic VSM для shadows

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S07](#s07) [S45](#s45)



<a id="t-H04"></a>

### H04 · Локальный voxel AO через малый stencil/LUT

**Category:** Материалы, освещение и прозрачность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 0 | 0 | 0 | 1 | 2 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 3 | 3 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 21.5; не процент ускорения и не замена prerequisite.

**Механизм.** Три occupancy-соседа на угол; 8-entry lookup; диагональ выбирать по AO согласованно.

**Primary bottleneck.** Цена визуального объёма.

**Механизм потенциального выигрыша.** Очень дёшево и выразительно без screen-space pass.

**Algorithmic cost / output / worst case.** Local AO constant stencil per face corner; table finite occupancy patterns; attribute discontinuities constrain greedy merges.

**Memory overhead.** Material/light/shadow state; зависит от channels и passes.

**Когда внедрять.** Minecraft-like эстетика и дешёвое освещение.

**Когда НЕ внедрять.** Уже нужен динамический physically based AO иной природы.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C05 B09 · B09, C05.

**Синергии, Technique IDs.** C05 I02

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Только локальная аппроксимация; усложняет greedy и dirty radius.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Только локальная аппроксимация; усложняет greedy и dirty radius.

**Как измерить пользу.** AO edge/corner correctness и build cost.

**Геометрия и LOD.** Кубы.

**Real-world implementation / grounding.** Voxel Tools/0fps; material API; Epic VSM для shadows

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S40](#s40)



<a id="t-H05"></a>

### H05 · Отдельные sky/block light и смена времени в shader

**Category:** Материалы, освещение и прозрачность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 0 | 0 | 4 | 4 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P1 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 39.7; не процент ускорения и не замена prerequisite.

**Механизм.** Сохранять компоненты освещения отдельно, коэффициенты неба/солнца менять при shading.

**Primary bottleneck.** Глобальные remesh при day/night.

**Механизм потенциального выигрыша.** Смена времени не перестраивает геометрию мира.

**Algorithmic cost / output / worst case.** Store sky/block components; global sun coefficient uniform update O(1), not O(all meshes). Changed light transport still propagates.

**Memory overhead.** Material/light/shadow state; зависит от channels и passes.

**Когда внедрять.** День/ночь и voxel light model.

**Когда НЕ внедрять.** Нельзя этим заменить изменение геометрических теней.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A03 · Light channel contract.

**Синергии, Technique IDs.** H06 H08

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Изменение самого распространения света всё равно требует updates.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Изменение самого распространения света всё равно требует updates.

**Как измерить пользу.** Rebuild count при day/night; GPU shading cost.

**Геометрия и LOD.** Все с voxel lighting.

**Real-world implementation / grounding.** Voxel Tools/0fps; material API; Epic VSM для shadows

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S42](#s42)



<a id="t-H06"></a>

### H06 · Инкрементальная очередь распространения света

**Category:** Материалы, освещение и прозрачность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 0 | 0 | 2 | 4 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 2 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 25.1; не процент ускорения и не замена prerequisite.

**Механизм.** Обновлять affected wavefront с отдельной логикой добавления/удаления света; dedup work.

**Primary bottleneck.** Light recomputation.

**Механизм потенциального выигрыша.** Не пересчитывает весь объём после одного источника.

**Algorithmic cost / output / worst case.** Queue O(number of changed light cells/edges); removal often needs two-phase invalidate/repropagate; worst huge flood volume.

**Memory overhead.** Material/light/shadow state; зависит от channels и passes.

**Когда внедрять.** Динамические источники/разрушения.

**Когда НЕ внедрять.** Только полностью статичный baked light.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** H05 D01 D02 · D02, bounded light jobs.

**Синергии, Technique IDs.** D01 D02 H07

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Удаления, циклы и границы чанков труднее добавления.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Удаления, циклы и границы чанков труднее добавления.

**Как измерить пользу.** Light updates/edit и convergence correctness.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools/0fps; material API; Epic VSM для shadows

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S42](#s42)



<a id="t-H07"></a>

### H07 · Packed light channels и word-level операции

**Category:** Материалы, освещение и прозрачность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 0 | 0 | 2 | 3 | 3 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 2 | 4 | 3 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 21.1; не процент ускорения и не замена prerequisite.

**Механизм.** Несколько малых каналов в machine word; операции сравнения/max/subtract с guard bits.

**Primary bottleneck.** CPU voxel lighting.

**Механизм потенциального выигрыша.** Алгоритмически компактный SIMD-within-a-register.

**Algorithmic cost / output / worst case.** Several bounded channels/word operations; masks prevent cross-lane borrow/carry. Formal exhaustive tests over small lanes feasible.

**Memory overhead.** Material/light/shadow state; зависит от channels и passes.

**Когда внедрять.** Lighting loop доказанно занимает CPU.

**Когда НЕ внедрять.** Свет редок или главный bottleneck — meshing/upload.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** H06 A06 · H06, эталон scalar light.

**Синергии, Technique IDs.** B06 I04

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Ошибки borrow/carry; выигрыш после memory cost может мал.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Ошибки borrow/carry; выигрыш после memory cost может мал.

**Как измерить пользу.** Full light update ms, exhaustive packed arithmetic tests.

**Геометрия и LOD.** RGB/sky voxel light.

**Real-world implementation / grounding.** Voxel Tools/0fps; material API; Epic VSM для shadows

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S42](#s42)



<a id="t-H08"></a>

### H08 · Свет отдельно от геометрии в shader-accessible field

**Category:** Материалы, освещение и прозрачность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 0 | 0 | 3 | 4 | 4 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 3 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 3 · **Confidence:** MEDIUM

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 17.7; не процент ускорения и не замена prerequisite.

**Механизм.** Хранить light volumes/bricks отдельно; mesh содержит координаты доступа, не весь baked light.

**Primary bottleneck.** Remesh из-за light-only updates.

**Механизм потенциального выигрыша.** Геометрия не меняется при локальном обновлении света.

**Algorithmic cost / output / worst case.** Meshing independent of light samples, but GPU fetch O(shaded vertices/fragments); resident light grids and filtering add bytes.

**Memory overhead.** Material/light/shadow state; зависит от channels и passes.

**Когда внедрять.** Много динамического освещения при стабильных блоках.

**Когда НЕ внедрять.** Слабый fragment budget, простой baked свет дешевле.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** H05 C05 · A03, H06, sampling contract.

**Синергии, Technique IDs.** C05 H05

**Конфликты и убывающая отдача.** Снимает light/AO ограничения с merge C05, но добавляет shader fetch и проблемы interpolation/bleed.

**Failure modes.** Texture bandwidth, interpolation, seams и residency.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Texture bandwidth, interpolation, seams и residency.

**Как измерить пользу.** Avoided mesh CPU против GPU light fetch cost.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools/0fps; material API; Epic VSM для shadows

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S42](#s42) [S43](#s43)



<a id="t-H09"></a>

### H09 · Дистанция и разрешение теней отдельно от view distance

**Category:** Материалы, освещение и прозрачность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 0 | 0 | 3 | 4 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P1 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 40.2; не процент ускорения и не замена prerequisite.

**Механизм.** Ограничить shadow coverage/детальность по значимости; caster cull выполнять в light space.

**Primary bottleneck.** Повторное рисование мира в shadow passes.

**Механизм потенциального выигрыша.** Дальний LOD не умножает весь shadow budget.

**Algorithmic cost / output / worst case.** Shadow draw/cull radius independent; cost reduced per light/cascade; missing distant shadows an explicit quality tradeoff.

**Memory overhead.** Material/light/shadow state; зависит от channels и passes.

**Когда внедрять.** Большой view distance и динамические тени.

**Когда НЕ внедрять.** Тени уже дешевы или обязательна высокая точность вдали.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** F13 H03 · F13, quality budget.

**Синергии, Technique IDs.** G21 J09

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Тени могут исчезать раньше геометрии; transitions заметны.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Тени могут исчезать раньше геометрии; transitions заметны.

**Как измерить пользу.** GPU shadow ms и off-camera caster correctness.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools/0fps; material API; Epic VSM для shadows

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S18](#s18) [S43](#s43)



<a id="t-H10"></a>

### H10 · Кэш статичных теней с dirty invalidation

**Category:** Материалы, освещение и прозрачность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 3 | 0 | 0 | 3 | 4 | 4 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 2 | 4 | 4 | 3 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 5 · **Confidence:** HIGH

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 29.9; не процент ускорения и не замена prerequisite.

**Механизм.** Обновлять только изменённые caster/light regions; камера/солнце/LOD и deformations входят в ключ.

**Primary bottleneck.** Повтор одинакового shadow pass.

**Механизм потенциального выигрыша.** Экономит стабильные дорогие shadow maps.

**Algorithmic cost / output / worst case.** Reuse cached pages/cascades; invalidation work O(changed relevant bounds), moving directional light can invalidate all each frame.

**Memory overhead.** Material/light/shadow state; зависит от channels и passes.

**Когда внедрять.** Статичный свет и мало изменений геометрии.

**Когда НЕ внедрять.** Солнце быстро движется или всё динамично.

**Scale gate.** Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** H09 D02 · D09, H09, F13.

**Синергии, Technique IDs.** D02 F13

**Конфликты и убывающая отдача.** Движущийся sun/light или WPO инвалидирует большой shadow cache; не обещать выигрыш при полном invalidation каждый кадр.

**Failure modes.** Инвалидация при движении света; atlas reuse и границы сложны.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Инвалидация при движении света; atlas reuse и границы сложны.

**Как измерить пользу.** Cache hit и stale-shadow tests.

**Геометрия и LOD.** Stable regions.

**Real-world implementation / grounding.** Epic Virtual Shadow Maps cache

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S22](#s22) [S44](#s44) [S57](#s57)



<a id="t-H11"></a>

### H11 · Сортировка прозрачности по нужной гранулярности

**Category:** Материалы, освещение и прозрачность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 0 | 0 | 0 | 1 | 1 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 3 | 3 | 3 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 4 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 7.2; не процент ускорения и не замена prerequisite.

**Механизм.** Пересортировать indices/ranges при значимом движении камеры; chunk sort — только приближение.

**Primary bottleneck.** Неправильный blending и CPU sorting.

**Механизм потенциального выигрыша.** Корректнее без полной пересборки vertex mesh.

**Algorithmic cost / output / worst case.** Chunk sort O(C log C), exact triangle sort O(T log T); cyclic overlaps cannot be solved by one global scalar ordering.

**Memory overhead.** Material/light/shadow state; зависит от channels и passes.

**Когда внедрять.** Воды/стекла немного и качество blending важно.

**Когда НЕ внедрять.** Огромный хаотичный объём частиц и transparent quads.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** H03 A02 · H03, separate index stream.

**Синергии, Technique IDs.** H03 E04

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Пересекающиеся поверхности не всегда решаются одним порядком.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Пересекающиеся поверхности не всегда решаются одним порядком.

**Как измерить пользу.** Sort CPU, index upload и overlap artifacts.

**Геометрия и LOD.** Blended.

**Real-world implementation / grounding.** Voxel Tools/0fps; material API; Epic VSM для shadows

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S45](#s45)



<a id="t-H12"></a>

### H12 · Weighted blended OIT как компромисс

**Category:** Материалы, освещение и прозрачность

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 0 | 0 | 1 | 2 | 3 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 3 | 3 | 3 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** SPEC · **Phase:** 4 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 12.0; не процент ускорения и не замена prerequisite.

**Механизм.** Order-independent накопление weighted color/opacity с resolve.

**Primary bottleneck.** Сортировка blended surfaces.

**Механизм потенциального выигрыша.** Убирает сортировку и упрощает batching.

**Algorithmic cost / output / worst case.** Approximate accumulation uses bounded MRT storage O(screen pixels), no per-fragment linked list; resolve and bandwidth extra.

**Memory overhead.** Несколько screen-sized accum/revealage render targets + resolve.

**Когда внедрять.** Много прозрачных слоёв, допустима аппроксимация.

**Когда НЕ внедрять.** Требуется точное стекло, refraction или mobile bandwidth предельный.

**Scale gate.** Когда API submission, uploads, allocation либо streaming IO входят в budget bottleneck.

**Hardware / compatibility.** MRT/blending formats; bandwidth budget

**Dependencies.** H03 A02 · H03, render-target budget.

**Синергии, Technique IDs.** H03 H11

**Конфликты и убывающая отдача.** Приближает alpha composition, не точное стекло/refraction; дополнительный MRT/resolve увеличивает GPU bandwidth.

**Failure modes.** Приближённый цвет/глубина; extra RT bandwidth; не точное преломление.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Приближённый цвет/глубина; extra RT bandwidth; не точное преломление.

**Как измерить пользу.** Total GPU + visual diff против sorted blending.

**Геометрия и LOD.** Transparency, не opaque.

**Real-world implementation / grounding.** Voxel Tools/0fps; material API; Epic VSM для shadows

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S45](#s45)



<a id="t-H13"></a>

### H13 · GPU-native texture block compression и корректные mip levels

**Category:** Материалы и свет

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 2 | 0 | 4 | 4 | 3 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 3 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P1 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 35.3; не процент ускорения и не замена prerequisite.

**Механизм.** Выбрать поддерживаемый BC/ASTC/ETC формат для канала, offline/async подготовить mips; не путать с ZIP данных.

**Primary bottleneck.** Texture VRAM и sampling bandwidth.

**Механизм потенциального выигрыша.** Сильная экономия VRAM/texture bandwidth без mesh changes.

**Algorithmic cost / output / worst case.** BC1 8B/4×4=4bpp; BC3/BC7 16B/4×4=8bpp; whole mips≈4/3. Format artifacts and platform support differ.

**Memory overhead.** BC1 4bpp, BC3/BC7 8bpp; mips обычно ×4/3 до малых levels.

**Когда внедрять.** Большие material packs, texture-bound shading.

**Когда НЕ внедрять.** Маленькие текстуры уже помещаются/кэшируются; геометрия единственный bottleneck.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** BC/ASTC/ETC support по target; formats differ

**Dependencies.** H03 H02 · Hardware format support; H02 mip correctness.

**Синергии, Technique IDs.** H01 G21

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Артефакты alpha/normal; мобильные форматы отличаются; runtime encoding дорого.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Артефакты alpha/normal; мобильные форматы отличаются; runtime encoding дорого.

**Как измерить пользу.** Texture bytes, cache misses, GPU sampling pass, alpha image diff.

**Геометрия и LOD.** Особенно far mip residency и H01 arrays.

**Real-world implementation / grounding.** Direct3D/Khronos hardware texture formats

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S33](#s33) [S41](#s41) [S58](#s58)



<a id="t-I01"></a>

### I01 · Кэш 2D noise/биомов вне вертикального цикла

**Category:** Генерация и предвычисления

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 0 | 0 | 0 | 2 | 1 | 1 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** ПЕРВЫЙ ЭШЕЛОН · **Priority:** P0 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 29.6; не процент ускорения и не замена prerequisite.

**Механизм.** Значения, зависящие только от x,z, считать один раз на колонку и использовать по y.

**Primary bottleneck.** Повторная процедурная арифметика.

**Механизм потенциального выигрыша.** Один из самых простых сильных выигрышей в terrain generator.

**Algorithmic cost / output / worst case.** Compute height/noise(x,z) O(N²), not redundantly O(N³), if expression independent of y; allocate O(N²) temporary.

**Memory overhead.** Temporary sampling buffers, ranges/LUTs.

**Когда внедрять.** Height/biome masks повторяются по вертикали.

**Когда НЕ внедрять.** Поле действительно полноценно зависит от x,y,z.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A02 · Граф зависимостей генератора.

**Синергии, Technique IDs.** B10 I03

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Неверная классификация зависимости меняет мир; занимает scratch.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Неверная классификация зависимости меняет мир; занимает scratch.

**Как измерить пользу.** Generator ms и совпадение output с эталоном.

**Геометрия и LOD.** Все terrain LOD.

**Real-world implementation / grounding.** Voxel Tools generator graphs; FastNoise2

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S49](#s49)



<a id="t-I02"></a>

### I02 · Предвычисленные strides, координатные bases и LUT

**Category:** Генерация и предвычисления

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 0 | 0 | 0 | 2 | 1 | 1 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P0 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 25.0; не процент ускорения и не замена prerequisite.

**Механизм.** Вынести invariant math; инкременты вместо повторных умножений; small lookup вместо branching.

**Primary bottleneck.** Inner-loop arithmetic.

**Механизм потенциального выигрыша.** Дёшево внедрять после профиля.

**Algorithmic cost / output / worst case.** Loop base+stride avoids repeated multiplications/divisions/hash; asymptotic O(N³) unchanged; compiler may already do it.

**Memory overhead.** Temporary sampling buffers, ranges/LUTs.

**Когда внедрять.** Профиль/assembly показывают оставшуюся повторную работу.

**Когда НЕ внедрять.** Вычисление уже memory-bound и compiler hoisted.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B05 A02 · B05, микробенчмарк с реальным data.

**Синергии, Technique IDs.** B05 C12

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Компилятор часто делает сам; большой LUT ухудшает cache.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Компилятор часто делает сам; большой LUT ухудшает cache.

**Как измерить пользу.** Full loop cost, не число операций на бумаге.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools generator graphs; FastNoise2

**Evidence type.** SYNTHESIS (supported components); PUBLISHED BENCH (scope-limited)

**Числа и границы применимости.** Vercidium0.89→0.48ms combined optimizations:46.1% меньше времени,1.85×throughput; не54% уменьшения времени.

**Sources:** [S05](#s05) [S43](#s43)



<a id="t-I03"></a>

### I03 · Interval/range analysis для пропуска пустых блоков

**Category:** Генерация и предвычисления

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 4 | 0 | 3 | 3 | 3 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 32.9; не процент ускорения и не замена prerequisite.

**Механизм.** Вывести гарантированные min/max поля на AABB; не считать детали без пересечения iso-level.

**Primary bottleneck.** Генерация бесполезных density samples.

**Механизм потенциального выигрыша.** Математически сильное устранение целых областей.

**Algorithmic cost / output / worst case.** Range eval O(graph nodes/block) can skip N³ samples; conservative intervals may be loose and skip nothing.

**Memory overhead.** Temporary sampling buffers, ranges/LUTs.

**Когда внедрять.** Scalar procedural terrain с поддерживаемыми функциями.

**Когда НЕ внедрять.** Неизвестный black-box noise без безопасных bounds.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** B08 A06 · Эталон генератора, interval operations.

**Синергии, Technique IDs.** B02 I08

**Конфликты и убывающая отдача.** Неосновательный range bound создаёт holes; conservative false positives допустимы, false negatives нет.

**Failure modes.** Loose bounds мало помогают; неверные bounds дают пропуски.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Loose bounds мало помогают; неверные bounds дают пропуски.

**Как измерить пользу.** Skipped samples и отсутствие missed surfaces.

**Геометрия и LOD.** Smooth density; occupancy при строгом контракте.

**Real-world implementation / grounding.** Voxel Tools generator graphs; FastNoise2

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S49](#s49)



<a id="t-I04"></a>

### I04 · Пакетная evaluation графа и SIMD

**Category:** Генерация и предвычисления

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 0 | 0 | 3 | 3 | 3 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 25.7; не процент ускорения и не замена prerequisite.

**Механизм.** Обрабатывать массив позиций узлом графа; векторизовать арифметику; не интерпретировать граф заново на voxel.

**Primary bottleneck.** Function dispatch и noise CPU.

**Механизм потенциального выигрыша.** Лучше locality/SIMD, меньше dispatch.

**Algorithmic cost / output / worst case.** SIMD W lanes ideal O(N³/W) vector ops; branch/divergence, math ops and bandwidth prevent ideal W× pipeline gain.

**Memory overhead.** Temporary sampling buffers, ranges/LUTs.

**Когда внедрять.** Дорогой процедурный generator.

**Когда НЕ внедрять.** Небольшая ручная функция уже компилируется оптимально.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** SIMD backend для целевого ISA; portable scalar fallback

**Dependencies.** B05 A02 · I01, buffer ownership.

**Синергии, Technique IDs.** B05 I05

**Конфликты и убывающая отдача.** Если pipeline IO/upload-bound, SIMD generation мало влияет на frame; ветвящийся noise graph снижает lanes utilization.

**Failure modes.** Промежуточные buffers и branch divergence.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Промежуточные buffers и branch divergence.

**Как измерить пользу.** Full chunk generation и scratch bytes.

**Геометрия и LOD.** Все procedural.

**Real-world implementation / grounding.** Voxel Tools generator graphs; FastNoise2

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S49](#s49) [S61](#s61)



<a id="t-I05"></a>

### I05 · Partial evaluation и устранение неактивных ветвей

**Category:** Генерация и предвычисления

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 0 | 0 | 2 | 3 | 3 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 23.7; не процент ускорения и не замена prerequisite.

**Механизм.** На блоке доказать постоянный выбор ветви/маски; вычислять только её; subdivide для tighter bounds.

**Primary bottleneck.** Вычисление ненужных биомов.

**Механизм потенциального выигрыша.** Не считает горный noise в области чистого океана.

**Algorithmic cost / output / worst case.** Constant/range-driven branch elimination removes entire subgraphs; maintain valid ranges after domain warps/CSG.

**Memory overhead.** Temporary sampling buffers, ranges/LUTs.

**Когда внедрять.** Generator имеет дорогие альтернативные ветви.

**Когда НЕ внедрять.** Почти все masks плавно смешиваются везде.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** I03 I04 · I03, graph semantics.

**Синергии, Technique IDs.** I03 I04

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Слишком мелкое subdivision создаёт overhead.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Слишком мелкое subdivision создаёт overhead.

**Как измерить пользу.** Skipped nodes минус analysis cost.

**Геометрия и LOD.** Procedural LOD.

**Real-world implementation / grounding.** Voxel Tools generator graphs; FastNoise2

**Evidence type.** CODE / ENGINE / API

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S49](#s49)



<a id="t-I06"></a>

### I06 · Reuse временных массивов по времени жизни

**Category:** Генерация и предвычисления

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 2 | 0 | 0 | 2 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P1 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 22.5; не процент ускорения и не замена prerequisite.

**Механизм.** Анализ liveness узлов генератора; один buffer для несовпадающих временных значений.

**Primary bottleneck.** Scratch RAM и allocation.

**Механизм потенциального выигрыша.** Уменьшает рабочий набор и allocator pressure.

**Algorithmic cost / output / worst case.** Allocate buffers by graph lifetime intervals; peak live intermediates instead of sum(all nodes·sample count).

**Memory overhead.** Temporary sampling buffers, ranges/LUTs.

**Когда внедрять.** Большой procedural graph.

**Когда НЕ внедрять.** Генератор использует пару локальных массивов.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C11 · I04, lifetime tests.

**Синергии, Technique IDs.** C11 E15

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Ошибка aliasing портит результат; parallel tasks не должны делить scratch.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Ошибка aliasing портит результат; parallel tasks не должны делить scratch.

**Как измерить пользу.** Peak scratch и jobs concurrency.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools generator graphs; FastNoise2

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S06](#s06) [S49](#s49)



<a id="t-I07"></a>

### I07 · Предвычислять только при окупаемости и дешёвой invalidation

**Category:** Генерация и предвычисления

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 0 | 0 | 0 | 0 | 2 | 1 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P0 · **Phase:** 2 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 22.3; не процент ускорения и не замена prerequisite.

**Механизм.** Сравнить build + memory + invalidate с количеством будущих обращений; измерять hit ratio.

**Primary bottleneck.** Кэши дороже исходных вычислений.

**Механизм потенциального выигрыша.** Отсекает бесполезные «ускоряющие» таблицы и кэши.

**Algorithmic cost / output / worst case.** Break-even N>Cbuild/(Cdirect−Clookup), denominator>0; include invalidations, memory opportunity cost and cache misses.

**Memory overhead.** Temporary sampling buffers, ranges/LUTs.

**Когда внедрять.** Любой новый LUT/cache/prebake.

**Когда НЕ внедрять.** Не оценивать пользу только временем lookup.

**Scale gate.** Когда counters показывают memory/layout/allocator work; сотни hot секций — пример, не фиксированный порог.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A01 D09 · A01, D09.

**Синергии, Technique IDs.** D09 D12

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Нужны реальные распределения сроков жизни.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Нужны реальные распределения сроков жизни.

**Как измерить пользу.** Amortized cost и cache hit lifetime.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Voxel Tools generator graphs; FastNoise2

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S01](#s01) [S22](#s22)



<a id="t-I08"></a>

### I08 · Аналитический sign/range bound по Lipschitz для пропуска блоков

**Category:** Генерация и преподсчёт

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 0 | 3 | 0 | 3 | 3 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 3 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 3 · **Confidence:** MEDIUM

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 21.9; не процент ускорения и не замена prerequisite.

**Механизм.** При достоверном Lipschitz L и радиусе r: f(c)>Lr ⇒ весь блок одного положительного знака; f(c)<−Lr ⇒ отрицательного.

**Primary bottleneck.** Дорогой scalar-field sampling пустых/полных областей.

**Механизм потенциального выигрыша.** Одна/несколько оценок могут заменить N³ samples; математически проверяемый skip.

**Algorithmic cost / output / worst case.** If |f(x)−f(c)|≤L||x−c|| and r bounds block, f(c)>Lr proves all positive; unknown/incorrect L invalidates proof.

**Memory overhead.** Temporary sampling buffers, ranges/LUTs.

**Когда внедрять.** SDF/range-aware generator с известными bounds.

**Когда НЕ внедрять.** Категориальный arbitrary voxel dump или поля без ограничений.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** I03 A06 · I03; interval composition; sign convention.

**Синергии, Technique IDs.** I03 B08

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Неверный L у noise warp/CSG/composition даёт holes; точный SDF не предполагать без доказательства.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Неверный L у noise warp/CSG/composition даёт holes; точный SDF не предполагать без доказательства.

**Как измерить пользу.** Exhaustive fine samples для rejected blocks; false skip=0.

**Геометрия и LOD.** Полезно coarse generation и пустые bricks.

**Real-world implementation / grounding.** Аналитический вывод по Lipschitz; Voxel Tools range-analysis precedent

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S17](#s17) [S49](#s49)



<a id="t-J01"></a>

### J01 · SVO ray casting вместо обычного mesh rasterization

**Category:** Специальные альтернативы и границы применимости

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 3 | 4 | 4 | 3 | 3 | 5 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 1 | 4 | 4 | 3 | 0 |

**Recommendation:** ТОЛЬКО ЦЕЛЕВОЙ PROTOTYPE · **Priority:** SPEC · **Phase:** 7 · **Confidence:** HIGH

**Code scope:** XL: архитектура/backend. **Screening score по исходным весам:** 27.8; не процент ускорения и не замена prerequisite.

**Механизм.** Иерархический обход лучами с пропуском пустоты и compact node layout.

**Primary bottleneck.** Огромный разреженный voxel detail.

**Механизм потенциального выигрыша.** Не требует обычного surface mesh для каждого detail.

**Algorithmic cost / output / worst case.** Traversal per ray O(visited nodes), worst dependent on depth/scene; storage O(nonempty nodes), not constant-time ray hit.

**Memory overhead.** Специализированная структура; overhead может превосходить baseline на малой сцене.

**Когда внедрять.** Особая разреженная статичная/volume сцена и ray pipeline.

**Когда НЕ внедрять.** Нужен простой универсальный editable Minecraft renderer.

**Scale gate.** Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype.

**Hardware / compatibility.** Compute/fragment ray traversal; CPU/GPU cache topology важна

**Dependencies.** B13 A02 · Отдельный прототип и честный raster baseline.

**Синергии, Technique IDs.** B13 F12

**Конфликты и убывающая отдача.** Ray steps и diverging memory на пиксель могут проиграть raster; не default замена B01/C02.

**Failure modes.** Random access, traversal divergence, edits, shading и hardware tradeoffs.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Random access, traversal divergence, edits, shading и hardware tradeoffs.

**Как измерить пользу.** Full image cost, RAM и edit latency.

**Геометрия и LOD.** Full 3D; другой renderer.

**Real-world implementation / grounding.** NVIDIA Laine/Karras SVO

**Evidence type.** CODE / ENGINE / API; PAPER / RESEARCH; HARDWARE-DEPENDENT; SPECIALIZED

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S20](#s20)



<a id="t-J02"></a>

### J02 · SVDAG / слияние одинаковых поддеревьев

**Category:** Специальные альтернативы и границы применимости

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 4 | 4 | 3 | 2 | 5 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 1 | 4 | 4 | 4 | 0 |

**Recommendation:** ТОЛЬКО ЦЕЛЕВОЙ PROTOTYPE · **Priority:** SPEC · **Phase:** 7 · **Confidence:** HIGH

**Code scope:** XL: архитектура/backend. **Screening score по исходным весам:** 18.5; не процент ускорения и не замена prerequisite.

**Механизм.** Дедуплицировать одинаковые subtrees; specialized editing сохраняет sharing.

**Primary bottleneck.** Память повторяемых sparse volumes.

**Механизм потенциального выигрыша.** Очень сильное сжатие при повторяемости.

**Algorithmic cost / output / worst case.** Merge identical subtrees, memory O(unique nodes); worst random values no sharing; edits trigger copy-on-write/rehash paths.

**Memory overhead.** Специализированная структура; overhead может превосходить baseline на малой сцене.

**Когда внедрять.** Очень большие повторяемые сцены с доминирующей памятью.

**Когда НЕ внедрять.** Первый шаг оптимизации обычных чанков.

**Scale gate.** Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype.

**Hardware / compatibility.** GPU-friendly DAG traversal implementation; pointerless layout

**Dependencies.** B13 D16 A02 · Content sharing и ray/volume architecture.

**Синергии, Technique IDs.** D16 B13

**Конфликты и убывающая отдача.** Одинаковая форма с разным material/light не одинаковое поддерево; arbitrary dynamic edits требуют сложного copy-on-write.

**Failure modes.** Сложные update/GC/attributes; динамические DAG возможны, но не просты.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Сложные update/GC/attributes; динамические DAG возможны, но не просты.

**Как измерить пользу.** Net bytes + edit cost + traversal GPU.

**Геометрия и LOD.** Sparse static/специализированная динамика.

**Real-world implementation / grounding.** Compressed sparse voxel research; editable variants at TU Delft

**Evidence type.** CODE / ENGINE / API; PAPER / RESEARCH; HARDWARE-DEPENDENT; SPECIALIZED

**Числа и границы применимости.** Есть editable compressed voxel research; утверждение «DAG нельзя редактировать» неверно. Нет universal dynamic advantage.

**Sources:** [S20](#s20) [S46](#s46)



<a id="t-J03"></a>

### J03 · Instancing повторяемых неполных моделей

**Category:** Специальные альтернативы и границы применимости

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 3 | 3 | 3 | 2 | 2 | 2 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 3 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 49.6; не процент ускорения и не замена prerequisite.

**Механизм.** Один mesh для формы, transforms/material data в instance buffer; terrain faces meshing отдельно.

**Primary bottleneck.** Дубли вершин props/block models.

**Механизм потенциального выигрыша.** Хорошо для повторяющихся объектов и сложных блоков.

**Algorithmic cost / output / worst case.** Geometry stored once + per-instance records; does not remove hidden-face problem for full terrain cubes.

**Memory overhead.** Специализированная структура; overhead может превосходить baseline на малой сцене.

**Когда внедрять.** Много одинаковых несливаемых моделей/декора.

**Когда НЕ внедрять.** Миллионы полнотелых соседних terrain cubes.

**Scale gate.** Когда meshing/generation составляет заметную долю CPU critical path или edit latency.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** C12 E05 · E06, per-instance bounds.

**Синергии, Technique IDs.** C12 E05

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Отдельные cubes сохраняют внутренние faces и instance overhead.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Отдельные cubes сохраняют внутренние faces и instance overhead.

**Как измерить пользу.** Vertex bytes, draws и GPU total.

**Геометрия и LOD.** Props и block models.

**Real-world implementation / grounding.** Voxel Tools block models; conventional GPU instancing

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S07](#s07) [S21](#s21)



<a id="t-J04"></a>

### J04 · Cluster/HLOD proxies для крупных построек

**Category:** Специальные альтернативы и границы применимости

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 4 | 4 | 3 | 2 | 4 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 1 | 4 | 4 | 4 | 0 |

**Recommendation:** ОСНОВА LOD, ПОСЛЕ ВЫБОРА ВЕТКИ · **Priority:** P3 · **Phase:** 6 · **Confidence:** MEDIUM

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 25.9; не процент ускорения и не замена prerequisite.

**Механизм.** Объединять статичный ансамбль в far proxy с error budget; рядом original instances.

**Primary bottleneck.** Множество distant instances.

**Механизм потенциального выигрыша.** Снижает submission на больших повторных сценах.

**Algorithmic cost / output / worst case.** Replace many static draw objects by bounded-error cluster proxies; invalidation of dynamic members can rebuild large cluster.

**Memory overhead.** Специализированная структура; overhead может превосходить baseline на малой сцене.

**Когда внедрять.** Дальние города/prefabs относительно стабильны.

**Когда НЕ внедрять.** Полностью разрушаемые быстрые постройки.

**Scale gate.** Когда рост radius нарушает CPU/GPU/RAM/IO budget при целевой картинке; meters зависят от voxel scale.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G19 D09 · G02, D09, source instances.

**Синергии, Technique IDs.** G19 G29

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Bake, material atlas, invalidation при редактировании.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Bake, material atlas, invalidation при редактировании.

**Как измерить пользу.** Distant draw CPU + bake amortization.

**Геометрия и LOD.** Static structures + terrain hybrid.

**Real-world implementation / grounding.** Специализированные проекты/исследования, не общий Minecraft default

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S18](#s18) [S38](#s38)



<a id="t-J05"></a>

### J05 · World-relative precision: camera-relative + reversed-Z

**Category:** Специальные альтернативы и границы применимости

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 2 | 3 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 3 |

**Recommendation:** БАЗОВЫЙ ИНВАРИАНТ / ИЗМЕРЕНИЕ · **Priority:** P1 · **Phase:** 1 · **Confidence:** HIGH

**Code scope:** S: один subsystem. **Screening score по исходным весам:** 0.0; не процент ускорения и не замена prerequisite.

**Механизм.** Вычитать origin камеры до потери точности; локальные coords; reversed-Z с корректным depth format/convention.

**Primary bottleneck.** Дрожание и depth artifacts на дальности.

**Механизм потенциального выигрыша.** Делает большой мир устойчивее без double на всех vertex данных.

**Algorithmic cost / output / worst case.** CPU high precision/integer world + small camera-relative GPU positions; reversed-Z float redistributes depth precision, not geometry compute throughput.

**Memory overhead.** Специализированная структура; overhead может превосходить baseline на малой сцене.

**Когда внедрять.** Большие координаты и широкий near/far диапазон.

**Когда НЕ внедрять.** Малый мир без проблем точности; не путать две задачи.

**Scale gate.** Сразу при появлении соответствующего subsystem; нет обязательного порога чанков.

**Hardware / compatibility.** Floating-point depth полезен для reversed-Z; API clip/depth conventions

**Dependencies.** A06 · C08, единые matrix conventions.

**Синергии, Technique IDs.** C08 C15

**Конфликты и убывающая отдача.** Не даёт FPS сам по себе; reversed-Z с floating depth и camera-relative решают разные precision задачи.

**Failure modes.** Не оптимизация FPS сама по себе; reverse-Z не исправляет world-coordinate cancellation.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Не оптимизация FPS сама по себе; reverse-Z не исправляет world-coordinate cancellation.

**Как измерить пользу.** Тест 10⁶+ world coords, швы, shadow precision.

**Геометрия и LOD.** Все LOD.

**Real-world implementation / grounding.** NVIDIA depth precision; Binary Greedy eye-space positions

**Evidence type.** CODE / ENGINE / API; HARDWARE-DEPENDENT

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S09](#s09) [S34](#s34)



<a id="t-J06"></a>

### J06 · Не заменять raster baseline модной технологией без профиля

**Category:** Специальные альтернативы и границы применимости

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 1 | 1 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 4 |

**Recommendation:** БАЗОВЫЙ ИНВАРИАНТ / ИЗМЕРЕНИЕ · **Priority:** P0 · **Phase:** 0 · **Confidence:** HIGH

**Code scope:** XS: локальный helper/настройка. **Screening score по исходным весам:** 0.0; не процент ускорения и не замена prerequisite.

**Механизм.** Сравнить SVO, mesh shaders, GPU meshing, bindless с готовым baseline на одинаковом quality budget.

**Primary bottleneck.** Архитектурная сложность без выигрыша.

**Механизм потенциального выигрыша.** Сохраняет удобство и отсекает дорогие тупики.

**Algorithmic cost / output / worst case.** Optimization decision compares measured removed critical-path cost to development/runtime costs; no direct runtime gain score.

**Memory overhead.** Специализированная структура; overhead может превосходить baseline на малой сцене.

**Когда внедрять.** Перед большим переписыванием движка.

**Когда НЕ внедрять.** Не запрещать эксперимент, если bottleneck подтверждён.

**Scale gate.** Любой масштаб; до выбора архитектуры.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** A01 A02 · A01, A02, полный baseline.

**Синергии, Technique IDs.** A01 A02

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Иногда специализированный подход действительно нужен.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Иногда специализированный подход действительно нужен.

**Как измерить пользу.** Full-frame + memory + edit latency + поддерживаемые GPU.

**Геометрия и LOD.** Все.

**Real-world implementation / grounding.** Специализированные проекты/исследования, не общий Minecraft default

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S20](#s20) [S25](#s25) [S38](#s38)



<a id="t-J07"></a>

### J07 · Nanite-подобный hybrid compute/hardware raster для микротреугольников

**Category:** Специальные архитектуры

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3 | 3 | 4 | 4 | 3 | 2 | 5 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 1 | 4 | 4 | 4 | 0 |

**Recommendation:** ТОЛЬКО ЦЕЛЕВОЙ PROTOTYPE · **Priority:** SPEC · **Phase:** 7 · **Confidence:** MEDIUM

**Code scope:** XL: архитектура/backend. **Screening score по исходным весам:** 21.9; не процент ускорения и не замена prerequisite.

**Механизм.** Кластеры, virtual pages, GPU hierarchy, software raster маленьких primitives и hardware крупных, отложенный material resolve.

**Primary bottleneck.** Raster efficiency и submission при огромном числе subpixel triangles.

**Механизм потенциального выигрыша.** Следующий класс масштабируемости для static microgeometry.

**Algorithmic cost / output / worst case.** Goal work near visible clusters/pixels, but raster/overdraw/material/decompression overhead persists; no universal O(pixels) bound for arbitrary scene.

**Memory overhead.** Специализированная структура; overhead может превосходить baseline на малой сцене.

**Когда внедрять.** Экстремальный static geometry budget и команда renderer specialists.

**Когда НЕ внедрять.** Minecraft greedy quads уже крупные; динамический meshing bottleneck.

**Scale gate.** Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype.

**Hardware / compatibility.** Modern compute, indirect, storage atomics; platform-specific raster backend

**Dependencies.** G29 E07 G32 · E07 G29 G32; visibility buffer; robust raster rules.

**Синергии, Technique IDs.** G29 E17 E07

**Конфликты и убывающая отдача.** На blocky large quads нет исходной проблемы микротреугольников; перенос production virtual geometry — большой проект.

**Failure modes.** Огромная сложность всей системы, atomics/visibility/material constraints; не технология одного shader.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Огромная сложность всей системы, atomics/visibility/material constraints; не технология одного shader.

**Как измерить пользу.** Преимущество на целевых сценах против упакованных quads, не synthetic triangles alone.

**Геометрия и LOD.** Только C, как альтернативная специализация.

**Real-world implementation / grounding.** Nanite production pipeline; перенос на voxel engine не верифицирован

**Evidence type.** CODE / ENGINE / API; PAPER / RESEARCH; HARDWARE-DEPENDENT; SPECIALIZED

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S25](#s25) [S62](#s62) [S63](#s63) [S65](#s65)



<a id="t-J08"></a>

### J08 · Brick / macrocell DDA ray traversal вместо polygon mesh

**Category:** Специальные архитектуры

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 3 | 3 | 4 | 3 | 3 | 4 | 5 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 3 | 3 | 3 | 0 |

**Recommendation:** ТОЛЬКО ЦЕЛЕВОЙ PROTOTYPE · **Priority:** SPEC · **Phase:** 7 · **Confidence:** MEDIUM

**Code scope:** L: несколько стадий pipeline. **Screening score по исходным весам:** 26.8; не процент ускорения и не замена prerequisite.

**Механизм.** Шагать по macrocell grid; пропускать empty bricks, внутри непустых — точный DDA; shader ray termination.

**Primary bottleneck.** Mesh rebuild в очень динамичных объёмах или rendering sparse volumes.

**Механизм потенциального выигрыша.** Нет surface mesh rebuild; occupancy reuse; простая относительно SVO адресация.

**Algorithmic cost / output / worst case.** DDA O(number of crossed cells), skip empty macrocells; worst long ray crosses O(world extent/cell size) or hierarchy nodes; per-pixel rays multiply cost.

**Memory overhead.** Специализированная структура; overhead может превосходить baseline на малой сцене.

**Когда внедрять.** Specialized dynamic volume renderer / secondary rays.

**Когда НЕ внедрять.** Обычный raster block world с компактными стабильными quads и широким hardware target.

**Scale gate.** Только при доказанном пределе B-архитектуры; большой hardware/dev budget и отдельный A/B prototype.

**Hardware / compatibility.** Compute/fragment shaders; memory bandwidth and ray coherence

**Dependencies.** B07 B08 A06 · B07 B08; ray/box robust boundary conventions.

**Синергии, Technique IDs.** B07 F12 B13

**Конфликты и убывающая отдача.** Убирает mesh generation, но не shading/ray traversal cost; хуже на длинных лучах через сложные объёмы.

**Failure modes.** Стоимость на пиксель × steps, incoherence, transparent multi-hit, тени; dense worst-case.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Стоимость на пиксель × steps, incoherence, transparent multi-hit, тени; dense worst-case.

**Как измерить пользу.** Steps/ray p99, rays/sec, image agreement, full shading cost.

**Геометрия и LOD.** Возможен coarse/fine brick LOD, нужны независимые pixel-error правила.

**Real-world implementation / grounding.** Amanatides–Woo DDA implementation; brick skipping — синтез

**Evidence type.** SYNTHESIS (supported components); HARDWARE-DEPENDENT; SPECIALIZED

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S20](#s20) [S48](#s48) [S64](#s64)



<a id="t-J09"></a>

### J09 · Multi-view selection и общий residency working set

**Category:** Специальные архитектуры

| CPU | GPU | RAM | VRAM | Bandwidth | Latency | Implementation | Debug |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 | 2 | 2 | 2 | 2 | 3 | 3 | 4 |

| Dynamic | Static | LOD | Huge distance | Small scale |
| --- | --- | --- | --- | --- |
| 4 | 4 | 4 | 4 | 2 |

**Recommendation:** ВНЕДРЯТЬ ПРИ ДАННОМ BOTTLENECK · **Priority:** P2 · **Phase:** 5 · **Confidence:** HIGH

**Code scope:** M: несколько модулей. **Screening score по исходным весам:** 28.9; не процент ускорения и не замена prerequisite.

**Механизм.** Объединить требования видимости/residency всех relevant views; SSE=max по views, отдельные budgets/quality для secondary.

**Primary bottleneck.** Раздельные кэши views thrash; main-camera culling ломает shadows/reflections.

**Механизм потенциального выигрыша.** Переиспользование ресурсов; корректные дополнительные проходы.

**Algorithmic cost / output / worst case.** Selected residency is union of views; desired error=max_e across views; upper memory demand may approach sum of disjoint views.

**Memory overhead.** Специализированная структура; overhead может превосходить baseline на малой сцене.

**Когда внедрять.** Тени, отражения, split-screen, VR.

**Когда НЕ внедрять.** Единственный view без дополнительных геометрических проходов.

**Scale gate.** Когда стоимость обработки/рисования отбрасываемого существенно больше стоимости culling; тысячи candidates — возможный, не обязательный масштаб.

**Hardware / compatibility.** Нет специальной GPU-фичи; обычные CPU/data/API операции.

**Dependencies.** G02 D10 F13 · F13 H09 G02 D10; fair queue scheduling.

**Синергии, Technique IDs.** G02 D10 H09

**Конфликты и убывающая отдача.** После реализации связанных более общих техник измерить остаточный bottleneck; эффект не складывается линейно.

**Failure modes.** Рабочий набор увеличивается; нельзя считать один camera LOD оптимальным для всех shadow texels.

**Дополнительные затраты / риск.** Возможные дополнительные затраты: Рабочий набор увеличивается; нельзя считать один camera LOD оптимальным для всех shadow texels.

**Как измерить пользу.** Per-view quality, resident bytes, starvation and workload.

**Геометрия и LOD.** Важен huge far view с разной shadow distance.

**Real-world implementation / grounding.** Cesium Native multi-view selection; Epic shadow quality separation

**Evidence type.** SYNTHESIS (supported components)

**Числа и границы применимости.** Нет надёжного переносимого численного speedup; формулы в cost — аналитические, рейтинги — условные.

**Sources:** [S53](#s53) [S57](#s57)



## Приложение K. Реестр 68 первичных источников

Дата доступа: 15 сентября 2026. Ссылки на moving branches и latest docs могут измениться. При реализации следует зафиксировать commit/version. Область подтверждения указана отдельно; наличие проекта не доказывает универсальный speedup.



<a id="s01"></a>

### S01 · 0 FPS — Meshing in a Minecraft Game

https://0fps.net/2012/06/30/meshing-in-a-minecraft-game/

Автор алгоритма / анализ. **Область подтверждения:** Culled и greedy meshing; размер меша и задержка его построения — разные цели.

Дата доступа: 2026-09-15.


<a id="s02"></a>

### S02 · 0 FPS — Meshing in a Minecraft Game, Part 2

https://0fps.net/2012/07/07/meshing-minecraft-part-2/

Автор алгоритма / сравнение. **Область подтверждения:** Материалы, направления граней, T-junctions и monotone meshing; результаты на тестах автора.

Дата доступа: 2026-09-15.


<a id="s03"></a>

### S03 · Binary Greedy Meshing v2

https://github.com/cgerikj/binary-greedy-meshing

Открытая реализация / микробенчмарк. **Область подтверждения:** Битовые маски, greedy, упакованные quads и vertex pulling. Скорости автора не переносить на полный игровой пайплайн.

Дата доступа: 2026-09-15.


<a id="s04"></a>

### S04 · Vercidium — Voxel World Optimisations

https://vercidium.com/blog/voxel-world-optimisations/

Разработчик игры Sector's Edge. **Область подтверждения:** Run-based meshing для разрушаемого мира; компромисс времени сборки и размера меша.

Дата доступа: 2026-09-15.


<a id="s05"></a>

### S05 · Vercidium — Further Voxel World Optimisations

https://vercidium.com/blog/further-voxel-world-optimisations/

Разработчик игры / измерения. **Область подтверждения:** Порядок обхода, предвычисление смещений, высотные границы и упаковка. Числа специфичны для движка автора.

Дата доступа: 2026-09-15.


<a id="s06"></a>

### S06 · Voxel Tools — Performance

https://voxel-tools.readthedocs.io/en/latest/performance/

Документация действующего движка. **Область подтверждения:** Потоки, бюджеты, буферы, пространственные блокировки, пакетные изменения и генератор; часть замечаний привязана к версиям Godot.

Дата доступа: 2026-09-15.


<a id="s07"></a>

### S07 · Voxel Tools — Blocky terrains

https://voxel-tools.readthedocs.io/en/latest/blocky_terrain/

Документация действующего движка. **Область подтверждения:** Кубические и неквадратные модели, материалы, culling и ограничения blocky terrain.

Дата доступа: 2026-09-15.


<a id="s08"></a>

### S08 · Sodium — официальный репозиторий

https://github.com/CaffeineMC/sodium

Действующий Minecraft-рендерер. **Область подтверждения:** Практический ориентир для Minecraft; README сам по себе не доказывает детали реализации.

Дата доступа: 2026-09-15.


<a id="s09"></a>

### S09 · Sodium: OcclusionCuller.java

https://raw.githubusercontent.com/CaffeineMC/sodium/dev/common/src/main/java/net/caffeinemc/mods/sodium/client/render/chunk/occlusion/OcclusionCuller.java

Код Minecraft-рендерера. **Область подтверждения:** Обход секций, связность, frustum, относительные координаты; ветка dev изменяема.

Дата доступа: 2026-09-15.


<a id="s10"></a>

### S10 · Voxy: WorldSection.java

https://raw.githubusercontent.com/MCRcortex/voxy/dev/src/main/java/me/cortex/voxy/common/world/WorldSection.java

Код Minecraft LOD-рендерера. **Область подтверждения:** Плотный массив 32³ внутри секции уровня; сведения о непустых детях и жизненный цикл данных. Не доказательство оптимальности размера.

Дата доступа: 2026-09-15.


<a id="s11"></a>

### S11 · Voxy: Mipper.java

https://raw.githubusercontent.com/MCRcortex/voxy/dev/src/main/java/me/cortex/voxy/common/world/other/Mipper.java

Код LOD-фильтра. **Область подтверждения:** Выбор представителя из восьми ячеек по непрозрачности и порядку; это эвристика, не универсально корректный фильтр.

Дата доступа: 2026-09-15.


<a id="s12"></a>

### S12 · Transvoxel — официальный алгоритм

https://transvoxel.org/

Автор алгоритма. **Область подтверждения:** Переходные ячейки между изоповерхностями разрешений 2:1; не готовая сшивка кубических greedy-мешей.

Дата доступа: 2026-09-15.


<a id="s13"></a>

### S13 · GPU Gems 2: Geometry Clipmaps

https://developer.nvidia.com/gpugems/gpugems2/part-i-geometric-complexity/chapter-2-terrain-rendering-using-gpu-based-geometry

Авторы метода / реализация. **Область подтверждения:** Вложенные регулярные сетки и инкрементальное обновление heightfield. Ограничение 2.5D.

Дата доступа: 2026-09-15.


<a id="s14"></a>

### S14 · Geometry clipmaps: страница Hugues Hoppe

https://hhoppe.com/proj/geomclipmap/

Автор исследования. **Область подтверждения:** Исходная работа и её область применения — большие heightfield-ландшафты.

Дата доступа: 2026-09-15.


<a id="s15"></a>

### S15 · 0 FPS: Simplifying Isosurfaces, Part 2

https://0fps.net/2012/08/20/simplifying-isosurfaces-part-2/

Автор анализа / эксперименты. **Область подтверждения:** Тонкие объекты, фильтрация объёма, морфология. Морфологический подход у автора не завершён в универсальный экстрактор.

Дата доступа: 2026-09-15.


<a id="s16"></a>

### S16 · 0 FPS: An Analysis of Minecraft-like Engines

https://0fps.net/2012/01/14/an-analysis-of-minecraft-like-engines/

Автор алгоритмического анализа. **Область подтверждения:** Стоимость итерации, интервальные структуры и массивы; историческая модель, не современный универсальный бенчмарк.

Дата доступа: 2026-09-15.


<a id="s17"></a>

### S17 · Voxel Tools: Smooth Terrains

https://voxel-tools.readthedocs.io/en/latest/smooth_terrain/

Документация движка. **Область подтверждения:** Гладкий voxel terrain, LOD и переходы; не переносить автоматически на blocky.

Дата доступа: 2026-09-15.


<a id="s18"></a>

### S18 · Cesium3DTileset API

https://cesium.com/learn/cesiumjs/ref-doc/Cesium3DTileset.html

Документация потокового LOD-движка. **Область подтверждения:** Screen-space error, загрузка и бюджеты кэша. Перенос принципов на вокселы — инженерный вывод.

Дата доступа: 2026-09-15.


<a id="s19"></a>

### S19 · OpenVDB: Overview

https://www.openvdb.org/documentation/doxygen/overview.html

Документация библиотеки. **Область подтверждения:** Разреженная иерархия с плотными листьями и однородными tiles; не рецепт Minecraft-рендеринга целиком.

Дата доступа: 2026-09-15.


<a id="s20"></a>

### S20 · Efficient Sparse Voxel Octrees

https://research.nvidia.com/publication/2010-02_efficient-sparse-voxel-octrees

Авторы исследования. **Область подтверждения:** SVO для ray casting детальной геометрии; другой набор компромиссов, чем редактируемый raster terrain.

Дата доступа: 2026-09-15.


<a id="s21"></a>

### S21 · Vulkan Samples: Multi Draw Indirect

https://docs.vulkan.org/samples/latest/samples/performance/multi_draw_indirect/README.html

Официальный пример API. **Область подтверждения:** GPU-формирование indirect-команд и снижение CPU submission. Проверять доступные features.

Дата доступа: 2026-09-15.


<a id="s22"></a>

### S22 · Writing an Efficient Vulkan Renderer

https://zeux.io/2020/02/27/writing-an-efficient-vulkan-renderer/

Разработчик рендерера / meshoptimizer. **Область подтверждения:** Управление ресурсами и состояниями, минимизация накладных расходов; архитектурные рекомендации.

Дата доступа: 2026-09-15.


<a id="s23"></a>

### S23 · ARB_buffer_storage Specification

https://registry.khronos.org/OpenGL/extensions/ARB/ARB_buffer_storage.txt

Спецификация API. **Область подтверждения:** Persistent/coherent mapping и обязанности по синхронизации; coherent не разрешает перезапись занятого GPU диапазона.

Дата доступа: 2026-09-15.


<a id="s24"></a>

### S24 · NVIDIA: Vulkan Dos and Don'ts

https://developer.nvidia.com/blog/vulkan-dos-donts/

Производитель GPU. **Область подтверждения:** Suballocation, пакетирование и синхронизация. Конкретные предпочтения проверять на целевых GPU.

Дата доступа: 2026-09-15.


<a id="s25"></a>

### S25 · AMD: Mesh Shader Optimization and Best Practices

https://gpuopen.com/learn/mesh_shaders/mesh_shaders-optimization_and_best_practices/

Производитель GPU / пример. **Область подтверждения:** Meshlets, output sizes и occupancy; выигрыши зависят от архитектуры и нагрузки.

Дата доступа: 2026-09-15.


<a id="s26"></a>

### S26 · Vulkan Samples: Pipeline Barriers

https://docs.vulkan.org/samples/latest/samples/performance/pipeline_barriers/README.html

Официальный пример API. **Область подтверждения:** Точная синхронизация вместо глобальных барьеров; нельзя убирать необходимые зависимости.

Дата доступа: 2026-09-15.


<a id="s27"></a>

### S27 · Vulkan Samples: Constant Data

https://docs.vulkan.org/samples/latest/samples/performance/constant_data/README.html

Официальный пример API. **Область подтверждения:** Push constants, dynamic UBO, SSBO: нет единственного быстрого варианта для всех платформ.

Дата доступа: 2026-09-15.


<a id="s28"></a>

### S28 · Vulkan Samples: Descriptor Management

https://docs.vulkan.org/samples/latest/samples/performance/descriptor_management/README.html

Официальный пример API. **Область подтверждения:** Кэширование descriptor sets и общие буферы с offsets вместо множества аллокаций.

Дата доступа: 2026-09-15.


<a id="s29"></a>

### S29 · Vulkan Samples: Wait Idle

https://docs.vulkan.org/samples/latest/samples/performance/wait_idle/README.html

Официальный пример API. **Область подтверждения:** Fence вместо грубого ожидания idle; безопасность повторного использования ресурсов обязательна.

Дата доступа: 2026-09-15.


<a id="s30"></a>

### S30 · Vulkan Samples: Command Buffer Usage

https://docs.vulkan.org/samples/latest/samples/performance/command_buffer_usage/README.html

Официальный пример API. **Область подтверждения:** Многопоточная запись достаточно крупных порций; слишком мелкие secondary buffers дают overhead.

Дата доступа: 2026-09-15.


<a id="s31"></a>

### S31 · Vulkan Memory Allocator

https://github.com/GPUOpen-LibrariesAndSDKs/VulkanMemoryAllocator

Промышленная открытая библиотека. **Область подтверждения:** Suballocation, pools, budget и defragmentation; применение библиотеки не отменяет управление временем жизни.

Дата доступа: 2026-09-15.


<a id="s32"></a>

### S32 · NVIDIA: Advanced API Performance — Descriptors

https://developer.nvidia.com/blog/advanced-api-performance-descriptors/

Производитель GPU. **Область подтверждения:** Descriptor tables, bindless и push constants; учитывать limits и поддержку платформ.

Дата доступа: 2026-09-15.


<a id="s33"></a>

### S33 · EXT_texture_array Specification

https://registry.khronos.org/OpenGL/extensions/EXT/EXT_texture_array.txt

Спецификация API. **Область подтверждения:** Массивы текстур, отдельные слои и ограничения общего формата/размеров.

Дата доступа: 2026-09-15.


<a id="s34"></a>

### S34 · NVIDIA: Depth Precision Visualized

https://developer.nvidia.com/content/depth-precision-visualized

Производитель GPU / математический разбор. **Область подтверждения:** Reversed-Z и точность depth; это не замена camera-relative координатам мира.

Дата доступа: 2026-09-15.


<a id="s35"></a>

### S35 · GPU Gems 2: Hardware Occlusion Queries Made Useful

https://developer.nvidia.com/gpugems/gpugems2/part-i-geometric-complexity/chapter-6-hardware-occlusion-queries-made-useful

Авторы алгоритма. **Область подтверждения:** Иерархическая когерентность, полезная работа вместо ожидания, цена запросов в открытых сценах.

Дата доступа: 2026-09-15.


<a id="s36"></a>

### S36 · Intel Masked Software Occlusion Culling

https://github.com/GameTechDev/MaskedOcclusionCulling

Реализация разработчиков Intel. **Область подтверждения:** SIMD software occlusion; перенос нагрузки на CPU может мешать meshing.

Дата доступа: 2026-09-15.


<a id="s37"></a>

### S37 · VkGuide: GPU Driven Compute Culling

https://vkguide.dev/docs/gpudriven/compute_culling/

Автор реализации. **Область подтверждения:** Frustum, compaction и Hi-Z. Для min/max отдельно вывести соглашение depth; прошлый кадр не универсально безопасен.

Дата доступа: 2026-09-15.


<a id="s38"></a>

### S38 · meshoptimizer

https://github.com/zeux/meshoptimizer

Разработчик открытой библиотеки. **Область подтверждения:** Index/vertex locality, quantization, simplification, meshlets и codecs; не все шаги окупаются на voxel-quads.

Дата доступа: 2026-09-15.


<a id="s39"></a>

### S39 · Tracy Profiler

https://github.com/wolfpld/tracy

Открытый инструмент профилирования. **Область подтверждения:** CPU/GPU zones, allocations и locks. Рекомендованные тесты в книге — собственный протокол.

Дата доступа: 2026-09-15.


<a id="s40"></a>

### S40 · 0 FPS: Ambient Occlusion for Minecraft-like Worlds

https://0fps.net/2013/07/03/ambient-occlusion-for-minecraft-like-worlds/

Автор метода / реализация. **Область подтверждения:** Локальный AO по трём соседям и выбор диагонали; совместимость с greedy требует проверки атрибутов.

Дата доступа: 2026-09-15.


<a id="s41"></a>

### S41 · 0 FPS: Texture Atlases, Wrapping and Mip Mapping

https://0fps.net/2013/07/09/texture-atlases-wrapping-and-mip-mapping/

Автор анализа / реализация. **Область подтверждения:** Per-tile mipmaps, atlas bleeding и производные UV; arrays — более простой вариант при поддержке.

Дата доступа: 2026-09-15.


<a id="s42"></a>

### S42 · 0 FPS: Voxel Lighting

https://0fps.net/2018/02/21/voxel-lighting/

Автор алгоритма / реализация. **Область подтверждения:** Flood fill, отдельные sky/block каналы, packed word-level операции. Новые световые зависимости всё равно надо обновлять.

Дата доступа: 2026-09-15.


<a id="s43"></a>

### S43 · GPU Gems 3: Generating Complex Procedural Terrains Using the GPU

https://developer.nvidia.com/gpugems/gpugems3/part-i-geometry/chapter-1-generating-complex-procedural-terrains-using-gpu

Авторы GPU terrain-реализации. **Область подтверждения:** Density-field generation и extraction на GPU; исторический geometry-shader pipeline не современная рекомендация по умолчанию.

Дата доступа: 2026-09-15.


<a id="s44"></a>

### S44 · Sodium issue: culling vs shader vertex displacement

https://github.com/CaffeineMC/sodium/issues/2349

Первичный отчёт о дефекте. **Область подтверждения:** Наглядный контрпример: undeformed bounds нельзя безусловно применять к деформируемой геометрии.

Дата доступа: 2026-09-15.


<a id="s45"></a>

### S45 · McGuire: Implementing Weighted Blended OIT

https://casual-effects.blogspot.com/2015/03/implemented-weighted-blended-order.html

Автор метода / реализация. **Область подтверждения:** Устраняет сортировку прозрачности ценой приближённого смешивания; не физически точная замена стеклу и преломлению.

Дата доступа: 2026-09-15.


<a id="s46"></a>

### S46 · Interactively Modifying Compressed Sparse Voxel Representations

https://research.tudelft.nl/en/publications/interactively-modifying-compressed-sparse-voxel-representations/

Авторы исследования, 2020. **Область подтверждения:** Интерактивное редактирование сжатых DAG возможно специальными методами. Работа не делает DAG простым выбором по умолчанию.

Дата доступа: 2026-09-15.


<a id="s47"></a>

### S47 · Kitware: indexed vertex pulling, desktop benchmark, 11 June 2026

https://www.kitware.com/one-polydata-mapper-instead-of-two-measuring-vertex-pulling-on-the-desktop/

Опубликованный prototype benchmark; одна RTX A5000, OpenGL. Indexed pulling сравнивается с non-indexed и VBO/IBO; не voxel benchmark.

Дата доступа: 2026-09-15.


<a id="s48"></a>

### S48 · NVIDIA: NanoVDB, linearized sparse volume

https://developer.nvidia.com/blog/accelerating-openvdb-on-gpus-with-nanovdb/

Архитектура компактного pointerless volume для GPU; ограничения описанной версии, не универсальное обещание дешёвых topology edits.

Дата доступа: 2026-09-15.


<a id="s49"></a>

### S49 · Voxel Tools: generators, range analysis, graph optimization

https://voxel-tools.readthedocs.io/en/latest/generators/

Реальные генераторы: переиспользование 2D-результатов, SIMD/графы, диапазоны и исключение ненужных ветвей.

Дата доступа: 2026-09-15.


<a id="s50"></a>

### S50 · Vulkan Memory Allocator: usage patterns

https://gpuopen-librariesandsdks.github.io/VulkanMemoryAllocator/html/usage_patterns.html

Upload/readback, device-local vs host-visible и UMA; решение зависит от memory types.

Дата доступа: 2026-09-15.


<a id="s51"></a>

### S51 · Vulkan Memory Allocator: defragmentation

https://gpuopen-librariesandsdks.github.io/VulkanMemoryAllocator/html/defragmentation.html

Перемещение allocations требует участия приложения; дефрагментация не бесплатна и не исправляет ссылки сама.

Дата доступа: 2026-09-15.


<a id="s52"></a>

### S52 · Khronos Vulkan Guide: subgroups

https://docs.vulkan.org/guide/latest/subgroups.html

Subgroup операции, feature checks; размер subgroup нельзя безусловно принять равным 32.

Дата доступа: 2026-09-15.


<a id="s53"></a>

### S53 · Cesium Native: 3D Tiles Selection Algorithm

https://cesium.com/learn/cesium-native/ref-doc/selection-algorithm-details.html

SSE, multi-view, resident selection, kicking, bypass промежуточных payloads, отдельные очереди. Прямой контрпример требованию загрузить всех детей.

Дата доступа: 2026-09-15.


<a id="s54"></a>

### S54 · Garland and Heckbert: Quadric Error Metrics

https://www.cs.cmu.edu/~garland/quadrics/

Авторская страница QEM и исходные работы; квадрика — суррогат ошибки, не автоматически Hausdorff bound.

Дата доступа: 2026-09-15.


<a id="s55"></a>

### S55 · Fabian Giesen: Texture tiling and swizzling

https://fgiesen.wordpress.com/2011/01/17/texture-tiling-and-swizzling/

Инженерный разбор локальности и tiled layout; не доказательство преимущества Morton для любого mesher.

Дата доступа: 2026-09-15.


<a id="s56"></a>

### S56 · GPU Gems 3: Parallel Prefix Sum (Scan)

https://developer.nvidia.com/gpugems/gpugems3/part-vi-gpu-computing/chapter-39-parallel-prefix-sum-scan-cuda

Work-efficient scan и stream compaction; старый CUDA-код не переносить как современный оптимум.

Дата доступа: 2026-09-15.


<a id="s57"></a>

### S57 · Epic: Virtual Shadow Maps

https://dev.epicgames.com/documentation/en-us/unreal-engine/virtual-shadow-maps-in-unreal-engine

Страничные shadow caches, invalidation от движущегося света, bounds и deformation; переносимы принципы, не готовая voxel архитектура.

Дата доступа: 2026-09-15.


<a id="s58"></a>

### S58 · Microsoft: Texture Block Compression in Direct3D 11

https://learn.microsoft.com/en-us/windows/win32/direct3d11/texture-block-compression-in-direct3d-11

Фиксированные блоки BC; GPU texture bandwidth/VRAM, артефакты и поддержка форматов.

Дата доступа: 2026-09-15.


<a id="s59"></a>

### S59 · LZ4: official project

https://lz4.org/

Lossless byte codec; конкретный voxel ratio зависит от входных данных.

Дата доступа: 2026-09-15.


<a id="s60"></a>

### S60 · Zstandard: official project

https://facebook.github.io/zstd/

Lossless codec со сменой speed/ratio; не GPU-native формат.

Дата доступа: 2026-09-15.


<a id="s61"></a>

### S61 · FastNoise2: SIMD noise graph implementation

https://github.com/Auburn/FastNoise2

SIMD graph-based noise generation, feature/architecture variants; производительность полного generator pipeline измерять отдельно.

Дата доступа: 2026-09-15.


<a id="s62"></a>

### S62 · Towards Practical Meshlet Compression, 2024

https://arxiv.org/abs/2404.06359

Первичный research abstract: GPU-friendly meshlet compression. Числа из abstract не используются как прогноз для вокселей; полный PDF не разбирался.

Дата доступа: 2026-09-15.


<a id="s63"></a>

### S63 · SIGGRAPH 2021: A Deep Dive into Nanite — author/course page

https://www.wihlidal.com/projects/nanite-deepdive/

Подтверждает целостный production pipeline streaming/decompression/culling/raster/shading. PDF не был доступен для полного анализа; детальные оценки extreme-переноса — синтез, не benchmark.

Дата доступа: 2026-09-15.


<a id="s64"></a>

### S64 · Amanatides–Woo DDA: author implementation and derivation

https://m4xc.dev/articles/amanatides-and-woo/

Инженерная реализация grid traversal, 2024. Оригинальный PDF был недоступен; затраты macrocell extension в отчёте выведены аналитически.

Дата доступа: 2026-09-15.


<a id="s65"></a>

### S65 · Epic Nanite documentation, pinned to UE5.4

https://dev.epicgames.com/documentation/en-us/unreal-engine/nanite-virtualized-geometry-in-unreal-engine?application_version=5.4

Зафиксированная историческая версия документации, не описание current support. Hierarchical clusters, on-demand residency, resource overflow, bounds и practical limits; не voxel benchmark.

Дата доступа: 2026-09-15.


<a id="s66"></a>

### S66 · id Software Quake III Arena: tr_world.c / R_ClusterPVS

https://raw.githubusercontent.com/id-Software/Quake-III-Arena/master/code/renderer/tr_world.c

Реальная PVS/cluster visibility реализация для статичного BSP. Историческое подтверждение применимости; не доказательство для редактируемых вокселей.

Дата доступа: 2026-09-15.


<a id="s67"></a>

### S67 · Voxel Tools VoxelBlockyModel: LOD skirts

https://voxel-tools.readthedocs.io/en/latest/api/VoxelBlockyModel/

Реальный блоковый механизм skirts для маскирования cracks. Не утверждается, что это exact topology-preserving transition.

Дата доступа: 2026-09-15.


<a id="s68"></a>

### S68 · Prismarine Chunk PaletteContainer implementation

https://raw.githubusercontent.com/PrismarineJS/prismarine-chunk/master/src/pc/common/PaletteContainer.js

Реальные single/indirect/direct palette representations; resize и conversion. Palette search в этой реализации линейный, не универсальный O(1) edit.

Дата доступа: 2026-09-15.
