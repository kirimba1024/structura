# Structura: техническая карта решений для большого редактируемого voxel world

**Дата исследования:** 15 сентября 2026. **Предмет:** существующий Minecraft-мир, Python/Qt/VTK-редактор, точные блоки и модели вблизи, дальний 3D-вид, карта, X/Y/Z-срезы, осевое 3D-отсечение, edits/Undo и внешний импорт изменений.

**Артефакты:** `decision_matrix.xlsx` — сортируемая матрица 144 техник с 46 полями; `techniques.csv` и `techniques.json` — машинные версии; `sources.json` — каталог первичных источников; `benchmarks.json`, `rankings.json`, `roadmap.json`, `hardware.json` — самостоятельные наборы решений.

**Что проверено:** исходники и документация, условия опубликованных измерений, совместимость предпосылок разных алгоритмов, целостность ID/ссылок и отсутствие циклов в графе prerequisites матрицы. **Что не проверено:** реальный FPS Structura, GPU-трасса на пользовательском мире, build-time полного мира, величина каждого выигрыша на целевых компьютерах. В этом исследовании не выполнялся новый GPU/mesher benchmark. Числа чужих тестов не являются прогнозом для Structura.

## 1. Итоговый выбор

Рекомендую **архитектуру A как первую законченную поставку, затем выборочные компоненты B**. Это mesh-based renderer: разреженная адресация точных секций, immutable render-пакеты, HLOD, CPU-определение спроса и видимости, ограниченная доставка, повторное использование GPU-ресурсов. Общие данные поддерживают карту и срезы, но изображения этих видов не выводятся из HLOD-меша.

Не рекомендую начинать с архитектуры C: GPU-driven virtual geometry/voxel ray casting, DAG, bindless и mesh shaders. Эти методы могут обеспечивать следующую ступень масштаба, но решают не обнаруженные первыми проблемы текущего редактора и требуют более дорогой поддержки.

Самая важная последовательность: **удалить ненужную работу → сделать оставшиеся данные компактными → обеспечить locality и reuse → сократить CPU submissions → отсеять невидимое → ограничить дальнюю детализацию → только затем переносить управление на GPU.** Дешёвое исправление ключа кеша иногда полезнее замены всей архитектуры рисования.

Кодом закрепляются источник истины, version/lifetime safety, покрытие, bounded memory и максимум размера одного задания. Эти свойства не равны универсальному hard-real-time FPS: ОС, driver compilation, residency/paging, другие приложения и throttling остаются вне наших доказательств. Критерий продукта — одновременно frame-time и время появления требуемой картинки, а не только средний FPS.

## 2. Метод исследования и обозначения доказательств

Приоритет отдан первичным источникам: исходникам Structura/Sodium/Binary Greedy Meshing; документации библиотек meshoptimizer/OpenVDB/OpenVDS/SQLite; engine-материалам Unreal/Voxel Tools; papers и авторским страницам; руководствам AMD/NVIDIA/Intel/Apple/Khronos/Microsoft. Историческая wiki.vg используется только как ориентир формата Anvil, не как доказательство согласованного чтения живого мира. Форумные советы не являются основанием рекомендаций.

В матрице **Mechanism confidence** означает уверенность в объяснении алгоритма. **Performance confidence** — насколько обосновано ожидать пользу именно в указанном классе задач, не вероятность конкретного FPS. HIGH не означает «реализовано в Structura».

- `CODE/DOC`: механизм подтверждается реализацией/контрактом; локального A/B может не быть.
- `BENCH/CONDITIONAL`: опубликованное измерение с ограничениями сцены и железа.
- `DOC/PAPER`: теория/спецификация подтверждает возможность, но не end-to-end эффективность комбинации.
- `PROPOSED`: наш архитектурный синтез или вывод; не выдаётся за протестированный продукт.

Оценки NONE/LOW/MEDIUM/HIGH/VERY HIGH — **условный потенциал**, когда совпал bottleneck из строки. Они не складываются в ожидаемый speedup. Дополнительные расходы описаны в conflicts, failure modes и memory overhead. Нельзя суммировать «HIGH CPU» и «HIGH VRAM» как проценты ускорения.

`Effect/complexity = 10 × Effect × EvidenceFactor / (Implementation + Debug)` — прозрачная субъективная эвристика сортировки. Effect 1–5; сложности 1–5; EvidenceFactor HIGH=1, MEDIUM=0.75, LOW=0.5. Это не benchmark, вероятность или оптимальный план. В XLSX коэффициенты вынесены на лист Legend; формулы пересчитываются. Dependencies и hardware gates имеют приоритет над score. Инструментация имеет высокий организационный effect, но нулевые прямые gain-колонки — это намеренно.

## 3. Аудит текущего проекта: не рекомендовать уже реализованное как открытие

Исследован `main` на коммите `a302ff6000f1513da89bb8c41d79f4616a9aaa67` [S01].

`overview_batches.py` формирует key из `(group, tuple(selected_tiles))`. На промахе выполняются объединения массивов, `merge_lods`, упаковка атласов и подготовка packet [S02]. Это означает, что изменение видимой комбинации способно изменить identity производного большого batch, даже когда исходные tiles уже кешированы. **Первое исправление — стабильные packets по содержимому узла, а не по набору текущего кадра.** Объединять commands/ranges допустимо; повторно объединять geometry из-за камеры — нет.

Документация world-view описывает immutable overview, reuse sections, halo и HLOD-предков, bounded packets и подготовку вне GUI. Она же описывает паузу GPU-installation при движении и глобальную замену подготовленного покрытия [S03]. Нужна непрерывная ограниченная установка и локальная публикация готовых поддеревьев. Просто удалить проверку `camera.moving` и выгрузить всю очередь одним кадром — неверное исправление.

Текущий HLOD сохраняет кубические координаты, объединяя coplanar faces. Это снижает некоторые накладные расходы, но **не гарантирует достаточного сокращения geometry в сложном мире**. Геометрическая ошибка 0 не означает error0 изображения: далёкие materials/alpha представляются иначе. Улучшать форму, текстуры и готовность следует раздельно [S03].

Minecraft section16³ — логическая единица точных данных. Нельзя без проверки утверждать, что каждый текущий editable mesh также16³: контракт проекта описывает и более крупную мировую сетку для части точных render-пакетов. Размеры должны быть разными по назначению, а не унифицированы ради краткой диаграммы.

## 4. Производительность — это вектор, а не одна цифра

Для steady-state throughput грубо полезна модель `Tframe ≳ max(Tcpu-submit, Tgpu)`, но она не учитывает fill/drain pipeline, синхронизацию и latency ввода. Последовательные стадии загрузки ограничены суммой, перекрытые стадии — критическим путём. Уменьшение IO CPU не ускоряет GPU-bound кадр автоматически.

Раздельно измеряются:

| Ось | Что измерять | Ошибка интерпретации |
|---|---|---|
| CPU | wall/self time, process/thread CPU, submit и подготовка | суммировать перекрывающиеся worker spans как задержку пользователя |
| GPU | timestamps по passes, primitives, shader/fetch/ROP/occupancy | длительность Python `Render()` объявить GPU-time |
| RAM | live exact, decoded cache, scratch, IPC copies, old revisions | RSS назвать объёмом полезных блоков |
| VRAM | actual live buffers, pool free, pinned, retired, textures | считать только visible mesh bytes |
| Bandwidth | чтения/копии/декодирование/upload/texture fetch отдельно | storage compression считать GPU texture compression |
| Feedback | input→first coverage, input→target detail, age of fallback | высокий FPS при бесконечно грубом виде считать успехом |
| Stutter | распределение активных frame-times и длинные GUI spans | idle interval редактора считать фризом |

Время CPU→GPU submission, GPU-ready и физического present различается. GPU timestamps собираются позднее, без `glFinish`/blocking read [S39,S41,S70].

Из закона Амдала следует: если участок занимает долю p критического пути и ускорен в s раз, общий верхний предел `1/((1−p)+p/s)`. Например, p=0.1, s=10 дают только1.099×. Это математический пример, не замер. Поэтому таблица отдельно ранжирует CPU, GPU и память.

## 5. World data: простое плотное ядро внутри разреженного мира

### 5.1. Выбранная база

`принятый snapshot Minecraft + журнал несохранённых edits` — источник редактируемой истины. HLOD, карта, slice images и GPU packet — производные. Неизвестная секция не равна известному воздуху. Сущности имеют отдельную идентичность и spatial data; визуально значимый block NBT входит в соответствующие зависимости [S03,S74].

Для основной реализации: sparse directory секций, uniform/empty marker и dense leaf payload. Палитра уменьшает storage; часто изменяемая секция временно представляется удобным writable array, затем repack. Случайная смена palette width не должна происходить внутри каждого рисуемого кадра. OpenVDB подтверждает эффективность сочетания sparse иерархии, uniform tiles и dense leaves, но не требует импортировать библиотеку ради обычного Minecraft mesher [S22].

Правило «точно рисуем» не означает «загрузили все blocks/NBT под mesh». Geometry может быть resident дальше области активного editing. Selection/picking получают exact data адресно. Это один из лучших способов сохранить качество без избыточной RAM.

### 5.2. Гранулярность: шесть единиц, которые не обязаны совпадать

Логическая секция, compression block, mesh job, HLOD node, GPU packet и render-region имеют разные критерии. Маленькая секция даёт быстрый edit, крупный render-region — мало submissions, bounded packet — ограниченную установку. Sodium является реальным примером группировки секций в regions с сохранением независимых данных и команд [S04,S05].

При кубической стороне n и одноблочном halo:

`overhead = ((n+2)^3 − n^3)/n^3`.

Для16 это42.38%,32 —19.95%,64 —9.67%. Увеличение n вдвое снижает относительный halo, но потенциальный полный scan одного job растёт в8раз. Кроме того, появляются более крупные неделимые decoded/output buffers. Поэтому «64³ быстрее в benchmark» не доказательство меньшей latency после одиночного edit. Voxel Tools описывает и обратный tradeoff: мелкие meshes могут вызвать тяжёлое массовое удаление на main thread [S10].

### 5.3. Morton, sparse trees и DAG

Morton полезен для сортировки похожих spatial запросов и плоского представления дерева [S64]. Он не гарантирует, что любая X/Y/Z-плоскость читается одним непрерывным диапазоном. Row-major внутри leaf часто проще и быстрее для обычного scan; Morton можно применять между bricks, не обязательно между всеми voxels.

SVO/VDB уместны при глубокой sparse-volume задаче. HashDAG/SymmetryDAG могут радикально сокращать повторяющуюся topology [S25–S27], но это не столько же раз меньше всех текстур/NBT. Редактируемые DAG существуют: утверждение «DAG нельзя менять» неверно. Верное ограничение — дорогая canonicalization, COW, hash tables, refcounts и attribute handling. Для Structura это архитектура C, не экономия нескольких простых файлов.

## 6. Meshing: где математика действительно отменяет работу

### 6.1. Нижний полезный предел

Полностью заполненный n³ volume содержит6n³ наивных граней. После hidden-face elimination остаётся6n², а однородная коробка после greedy может стать6прямоугольниками. На checkerboard с разрозненными кубами output остаётся Θ(n³). Никакой mesher не может в общем сохранить все разрозненные поверхности и одновременно выдать постоянное число точных полигонов [S07].

Occupancy16³ занимает512B на один bitset. Mask операции могут проверять w соседств за машинное слово, но это не обещание ускорения meshing в w раз: нужно построить маски, проверить материалы и записать output. Binary Greedy Meshing использует этот механизм в коде [S06].

Для полного cube-fast-path есть безопасная грубая граница `Q≤6n³`. Для16³ и16B/quad это384KiB дескрипторов. Она относится только к данному формату и классу блоков; input/halo/scratch/texture metadata считаются отдельно. У generic models bound определяется их templates.

### 6.2. Greedy, monotone и run-based

**Greedy** — первая практическая оптимизация точной кубической геометрии. Его реальные ограничения — material/normal/UV/AO совместимость и output complexity. **Monotone** иногда сокращает число вершин, но повышает сложность topology и теряет rectangular representation. Историческое сравнение 0fps не делает его универсальным победителем современного native renderer [S08].

**Run meshing** экономит CPU-build ценой большей geometry. Для часто разрушимого мира это может окупаться; для mostly-static editor меш потом рисуется тысячи кадров, и более дорогое построение компактного результата выгоднее. Sector’s Edge — пример того, что простая специализированная стратегия с лучшим layout может оказаться успешнее сложного универсального mesher [S09].

Формула амортизации: дополнительный build cost `Δb` оправдан, если меш живёт F кадров и экономит r времени критического GPU/CPU пути на кадр: `F·r > Δb`, с учётом upload и памяти. Это не нужно вычислять адаптивно на каждом движении; это критерий выбора алгоритма для класса assets.

Двухступенчатый `fast exact mesh→optimized mesh` стоит применять только когда локальный edit-feedback действительно не успевает. Он означает две генерации и часто два upload. В режиме полёта по подготовленному миру ценность почти нулевая.

### 6.3. Incremental remeshing

Для пачки изменений собираются unique dirty leaves. Neighbour remesh запускается лишь при изменении его реальных входов. Boundary signatures позволяют не трогать соседа после внутреннего edit. Однако AO использует углы/рёбра, свет иногда распространяется дальше: нельзя универсально ограничить всё шестью прямыми соседями.

Предки считаются снизу вверх; если экспортированный результат узла неизменен, downstream propagation можно остановить. Экспорт включает bounds, material metadata и error, не только vertices. Parent, который читает исходные данные глубже дочернего interface, не имеет права пропускать обновление по одному hash mesh. Принцип полных входных зависимостей применяется в build caches [S68].

Грубая верхняя граница числа затронутых узлов — O(kh), k листьев, h уровней, после dedup. Это **не** O(kh) времени: каждый узел ещё упрощается/сжимается с собственной стоимостью.

Microtile remeshing и GPU-meshing откладываются. Первый дробит greedy и увеличивает metadata; второй требует worst-case output allocation, compute/graphics synchronization и нередко readback для дискового cache. Они полезны при конкретном dynamic bottleneck, а не как baseline.

## 7. Mesh format и compression: отделить storage от GPU

Offline index ordering, vertex-fetch ordering и compact attributes — низкая/средняя цена внедрения стандартной библиотекой. Они не меняют gameplay/world data. Индексы16bit дают2I вместо4I bytes, если пакет действительно укладывается в local index range; принудительное дробление может увеличить число vertices на границах.

Для полных cube faces descriptor хранит origin, extents, direction, material и нужные световые атрибуты. Иллюстративно четыре32B vertices и шесть2B indices занимают140B;16B descriptor — в8.75раз меньше **geometry bytes**. Это не обещание8.75× FPS: shader восстанавливает vertices, а raster всё ещё обрабатывает triangles. Реальный Binary Greedy формат8B ограничен допустимыми координатами и атрибутами [S06]. Generic-меши остаются отдельным вариантом packet, а не ломаются ради fast path.

Vertex pulling особенно полезен вместе с descriptors и shared quad topology. Если уже используется compact indexed mesh, дополнительная выгода меньше. Если VTK распаковывает descriptor в обычные массивы на каждом кадре, смысл оптимизации потерян. Нужен narrow backend adapter; до его готовности возможен decode-once в worker.

meshoptimizer codecs сохраняют выбранный подготовленный vertex/index format; general-purpose compression можно применять поверх для диска [S11]. Но GPU-native texture compression, CPU-decode geometry codec и mesh-shader compressed geometry — три разных техники. Последняя экономит VRAM/fetch ценой shader ALU/occupancy и может замедлять рисование [S36].

### 7.1. Когда disk compression вообще окупается

Пусть S — decoded bytes, r — compression ratio S/encoded, B — storage bandwidth, D — decode throughput. Без overlap:

`Traw = S/B`, `Tcompressed = S/(rB) + S/D`.

Для r>1 compression выгодна по latency, когда `D > B/(1−1/r)`. Если чтение и decode перекрываются, модель ближе к максимуму стадий плюс pipeline fill/drain. Tiny records добавляют фиксированную цену вызовов. LZ4/Zstd публикуют benchmark corpus, но его нельзя использовать как гарантированный throughput этой системы [S46,S47].

SQLite лучше оставить первым backend. Benchmark небольших BLOB против отдельных файлов не доказывает преимущество над spatial pack [S48]. Pack имеет смысл только после подтверждённого I/O bottleneck: потребуются manifest publication, compaction, recovery и offset-lifetime. mmap не делает I/O бесплатным — page fault в GUI способен дать тот же freeze.

DirectStorage/GPU decompression и native Metal I/O нужны большим batches уже подготовленных GPU-ресурсов [S50–S53]. Они мало помогают NBT, который всё равно должен превратиться в точные CPU BlockStates. Приложение с насыщенным GPU может получить конфликт между rendering и decode.

## 8. GPU submission, buffers и hardware

### 8.1. Сначала изменить количество вызовов, не количество SDK

Region batching означает общий набор buffers/materials и отдельные draw ranges, а не постоянное concatenate. Если N секций группируются в R regions и P passes, число API submits может стать порядка R·P; логических draws/triangles при этом не становится1. Sodium показывает, как хранить такую организацию и общие quad indices [S04,S05].

MDI уменьшает CPU API overhead. Оно особенно сочетается с compute-generated commands, но не требуется для первых wins A. Стандартный multi-draw/direct batching может быть достаточен. Bindless имеет смысл после того, как разнородные texture bindings действительно ограничивают batch; общий Minecraft texture array часто уже решает большую часть этой проблемы.

### 8.2. Три разных владельца памяти

- Long-lived mesh pool/arena: geometry остаётся, пока полезна виду.
- Staging ring: FIFO временная память новых передач.
- Retire list: старые ranges ещё заняты GPU, даже если больше не видимы.

Смешение этих lifetimes приводит к fragmentation и stalls. VMA Virtual Allocator можно использовать как готовый учёт виртуальных диапазонов, даже не переводя renderer на Vulkan; реальные buffers, fences и handles остаются ответственностью приложения [S40].

При refinement резервируется полный пик: old cover + new children + dependencies + staging + temporary + retired. Если считать только финальный scene size, система может упереться в ситуацию «всё pinned, children больше некуда загружать». Memory budget должен включать запас именно для допустимого локального replacement, не обязательно второй полный мир.

Persistent mapping избегает map/unmap, но **coherent не означает безопасное перезаписывание занятого ресурса**. Нужны корректные ranges/fences и flush/barrier semantics. GL buffer storage является core4.4; MDI —core4.3 [S76,S79]. macOS legacy OpenGL4.1 не позволяет сделать эти функции обязательной основой [S75]. Modern Metal — отдельный путь с собственными device capabilities.

На discrete GPU обычно выгодно хранить долгоживущую geometry в device-local memory и передавать через staging. На UMA физические копии могут сократиться, но CPU/GPU всё ещё конкурируют за bandwidth и lifetime [S41]. «Мапнули shared memory — значит больше нет stalls» неверно.

### 8.3. Где explicit API помогает, а где только увеличивает цену

Vulkan/DX12/Metal дают контроль allocations, barriers и command submission. Такой контроль полезен, когда реально есть CPU submission/sync bottleneck. Но они не превращают непомерную geometry или overdraw в дешёвый кадр. Vendor guides также предупреждают о цене маленьких submissions, излишних barriers и resource overcommit [S39,S44].

Обязательная политика базового renderer: постоянные resources, finite packets, никаких shader compilation и whole-arena compaction внутри обычного frame. Прогрев проверяет действительные pipeline variants, не только название материала. Даже cached creation может занимать десятки миллисекунд в опубликованном примере [S43].

## 9. Visibility: порядок выгодности и безопасность

Сначала — conservative bounds и frustum culling. Иерархия позволяет отвергать целую область, а plane masks не повторять проверки уже полностью пройденных planes. Worst-case остаётся O(N): когда всё внутри frustum, дерево не творит чудес.

Для кубических surfaces есть особенно дешёвая специализация: шесть групп normal directions. Можно не отправлять гарантированно отвернувшиеся диапазоны. Это экономит fetch/vertex work раньше обычного raster backface test [S04]. Generic-модели и normals, которые не дают безопасного вывода, остаются видимыми.

Cave connectivity — ещё одна сильная предвычисленная сводка: связи между шестью faces секции. До15 неупорядоченных пар плюс договорённость о пустых/solid состояниях. Реальный Minecraft использовал такой подход [S28]. Для editor noclip/cutaway нужны fail-open правила. Darkness/depth penalties из продолжения статьи не копируем как безопасное occlusion [S29].

### 9.1. Hi-Z и temporal coherence

Hi-Z хранит консервативную сводку depth, не обычный усреднённый mip. Для conventional depth «дальше — больше» нужна дальняя/max сводка; для reversed-Z соответствующая min, включая background. Объект можно отвергнуть, только когда его ближайшая возможная глубина гарантированно за occluder на всей консервативной проекции. Near-plane crossing и неопределённые bounds должны приводить к visible, не random reject.

Предыдущий depth — не автоматически допустимый occluder текущего кадра. Поворот, teleport, изменение plane, удаление стены или смещение объекта создают disocclusion. Для высокой correctness используют текущие надёжные occluders или temporal first pass с same-frame retest; простое «один кадр потерпим невидимость» противоречит точному editor. Учебный compute-culling путь показывает сам механизм, но production guards необходимо добавить [S30].

Цена Hi-Z: depth production + pyramid + queries + barriers. Если открытая местность почти не закрывает сама себя, эта работа может не окупиться. Depth pre-pass дополнительно повторяет vertex/geometry работу. На tile GPUs hidden-surface removal и bandwidth attachments меняют баланс — desktop рекомендация не универсальна [S45,S77].

CPU software occlusion может быть выгодно при свободном CPU и крупных occluders. На CPU-bound Python editor оно способно ухудшить результат; переносимость x86 SIMD и выбор proxy важны [S31].

### 9.2. Meshlets и mesh shaders — следующий шаг, не первая помощь

Meshlets дают более мелкое culling и локальную topology, но добавляют descriptors и duplication boundary vertices. Их можно использовать и без mesh shaders. Mesh shaders снимают часть fixed geometry front-end ограничений, но требуют хорошей occupancy и подходящего размера workgroup/output [S34,S35].

Cone culling эффективен на согласованно ориентированных clusters. На blocky interior/листве normals часто направлены в разные стороны. В реальном измерении Zeux precomputed masks уменьшили число triangles, но слегка ухудшили frame-time; cone+brute-force оказался сильнее именно на tested RTX4070Ti scene [S32]. Это прямой контрпример «больше culled = всегда быстрее».

## 10. Глубокое сравнение LOD-архитектур

| Архитектура | Что сокращает | Чего не решает | Основная цена | Вердикт для Structura |
|---|---|---|---|---|
| Independent chunk LOD | Triangles внутри одного chunk | Число chunks растёт с дальностью | Несколько mesh copies, соседние seams | A для умеренной области; не endgame огромной дальности |
| Mesh HLOD | Triangles и число дальних nodes | Качество плохого proxy/материалов | Offline build, dirty ancestors, boundary contract | Основной B; совместим с текущим полигональным renderer |
| Lossless merging HLOD | Иногда faces и submissions | Worst geometry всё ещё огромна | Почти все triangles могут повторяться на уровнях | Near/mid-представление; не единственный дальний LOD |
| Attribute QEM | General mesh topology | Строгий image-error bound; тонкие компоненты | Build topology, material seams, locked borders | Стандартная библиотека для B, не собственный simplifier |
| Voxel downsampling | Resolution и occupancy samples | Тонкие мосты, точный normal-axis slice | Alias rules, transition surfaces | Альтернатива далёкому стилю B; не источник истины |
| Geometry clipmaps / CDLOD | Регулярная heightfield geometry | Пещеры, underside, overhangs | Дополнительный far-field representation | Только поверхностный слой там, где допустим |
| Voxel clipmaps | Ограниченный resident 3D volume | n³L memory и sparse inefficiency | 3D updates/attributes, wrap logic | C/volume-focused path |
| SVO/VDB | Sparse space, hierarchical traversal | Не гарантирует дешевизну dense edits | Topology/leaf handling and attributes | Опционально; sparse directory+dense bricks проще |
| DAG/HashDAG | Повторяющаяся topology | Весь Minecraft state/cache pipeline | Canonicalization/COW/refcounts, material streams | C; edits возможны, но сложны |
| Procedural regeneration | Disk storage при известной функции мира | Произвольный импортированный мир | Runtime compute и edit overlay | Не для исходных произвольных .mca |
| Impostors/far proxy | Сложную дальнюю geometry | Все ракурсы, interior, точный picking | Texture views/parallax/popping | Выборочно, не универсальная оболочка |
| GPU virtual cluster geometry | CPU/node/page scalability | Простоту integration/debug | GPU traversal, feedback, decompression, seams | C при выделенной команде renderer |

Основания: HLOD/selection [S15,S16]; meshes/QEM [S11,S12]; clipmaps [S18–S20]; voxels/DAG [S22–S27]; aggregate geometry limitations [S37,S38].

### 10.1. Screen-space error и ограничения гарантии

Для perspective `f=H/(2tan(FOVy/2))`, projected error примерно `e·f/d`. Нужны conservative distance to bounds, правильный scale и накапливаемая error по chain. Если каждое преобразование действительно имеет строгую Hausdorff bound e_i, сумма e_i даёт conservative bound композиции через неравенство треугольника. Но QEM result обычно только proxy этой ошибки; texture/alpha/lighting этим не ограничены.

Ортографический слой выбирает in-plane resolution по world-units-per-pixel, не расстоянию до 3D-игрока. Node size не равен visual error: плоская стена1000блоков может иметь error0, тонкий мост при грубом downsample исчезнуть.

Для цели используются camera cell, projection, viewport, quality profile и budget. Порядок доставки не меняет Desired. Hysteresis — детерминированная state machine, а не random поведение; она path-dependent. Если нужно history-independent целевое качество, hysteresis оставляют только в residency. Прежнее противопоставление «всё зависит от float ⇒ непредсказуемо» было ошибочным: геометрическая float-формула не равна FPS feedback.

### 10.2. Швы и переходы — три разных задачи

**Coverage:** frontier покрывает существующие leaves без пропусков. Локальная замена parent всеми готовыми children сохраняет это по индукции. **Boundary compatibility:** геометрические поверхности совпадают на стыке. **Visual continuity:** переход не бросается в глаза. Одно свойство не доказывает два других.

Border locks сохраняют согласованные исходные границы, но ограничивают упрощение. Если в каждом далёком parent сохранять всю исходную высокодетальную границу, стоимость coarse уровня может не снижаться достаточно. Нужны общая quantization lattice и явно оговорённая boundary policy; для extreme clusters — отдельное проектирование shared edges/partitions [S11].

Balanced2:1 сокращает число случаев для transition meshes, но вводит дополнительные refinements соседей и требует их бюджета. Transvoxel применим к scalar-field/marching-cubes surfaces, а не произвольному QEM или greedy block mesh [S21]. Skirts лишь скрывают щель и видны снизу/на разрезе; для точного editor это не универсальная корректность.

Geomorph требует correspondence. Для регулярной сетки это относительно просто; для двух произвольных independently simplified meshes — нет. Crossfade/dither повышает transient geometry/overdraw и иногда добавляет shimmer/ghosting. POP упорядочивает primitives по precision, экономя copies, но всё ещё нуждается в корректной partition и transitions; короткая iterative morph из авторского описания не является строгой гарантией всех входов [S13,S14].

### 10.3. Память и updates

Dense3D mip samples: `N(1+1/8+1/64+…)=8N/7`. Это не bound размера mesh HLOD. Если каждый mesh level уменьшается в r раз, ideal payload sum `M/(1−1/r)`; если r≈1, chain почти повторяет весь mesh. Отсюда необходимость измерять offline размеры и проверять coarse cover до входа.

Pinned roots допустимы только после такой проверки. No-data/background не маскируется ложным «весь мир coarse resident». При дополнительном near-edit pinning бюджет может быть исчерпан; exact job откладывается, а не совершает скрытый full-arena realloc.

## 11. Карты, срезы, preview и инструменты

Top map — собственная2D image pyramid, обычно4/3 базового числа texel. Цена просмотра зависит прежде всего от viewport, tile size и выбранного масштаба, не от числа всех Minecraft blocks [S57]. При zoom-out сразу используется подходящий готовый parent. Поздний detailed tile пополняет cache, но не меняет текущий zoom.

Точный слой X=k не может быть восстановлен из mip, усреднившего X вместе с Y/Z. Для предсказуемых дальних X/Y/Z layers выбираем ориентированные coarse данные: normal coordinate exact, decimation только в плоскости [S55,S56]. Если full-resolution общий ExactBrick, а coarse начинаются4×4, три dense pyramids содержат `3N(1/16+1/64+…)=N/4` дополнительных **samples**. Цвет/coverage bytes, padding, sparsity и palettes влияют на фактический размер.

При движении внутри resident brick слой можно читать шейдером или собирать короткой native-функцией. При пересечении plane по нормали за границу brick может понадобиться новый слой всех пересекаемых секций, не только краевая полоска. Именно тут подготовленный oriented cache полезен. Произвольный прыжок на другую plane всё же может потребовать чтения: нельзя показывать старую plane под новым названием.

3D cutaway — не только clipping shader. Для целых непрозрачных кубов на retained sideA и удаляемом соседнем слоеB новые ранее скрытые faces определяются A∧B; retained-existing faces надо правильно обрезать по владельцу. Generic model и coarse HLOD boundary требуют дополнительных правил. Это локальная разработка над mesher, но не универсальный CAD cap без проверки.

Box selection — O(1) описание bounds. Fill/replace потребует минимум чтения/записи реально затронутых данных. Clipboard с lazy snapshot references должен закреплять исходную версию до последующего изменения мира; иначе Copy перестанет означать копию. Вращение preview меняет transform/view, не meshes. Изолированная выборка может требовать новых boundary faces, скрытых в исходном мире; эта особенность должна быть частью cache key [S72–S74].

## 12. Три целостные архитектуры

### A. Простая высокопроизводительная: первый достижимый продукт

**Предпосылки:** небольшая команда; Qt/VTK сохраняется; умеренный/большой, но не экстремальный рендерный набор. CPU выбирает нужные tiles. Подготовка до работы или после data edits. Без обязательных compute/MDI/mesh shaders.

```text
Minecraft snapshot + editor journal
→ sparse directory + exact bricks16³ / uniform markers
→ dirty unique sections + real halo dependencies
→ native/common exact mesher + стандартный generic-model путь
→ стабильные mesh packets + modest prepared HLOD + material resources
→ SQLite keyed bounded blobs
→ IO/decode workers, общий cache, admission по байтам
→ переиспользуемые vertex/index buffers / renderer packets
→ CPU hierarchical frustum + optional six-face rejection
→ фиксированная геометрическая LOD policy / actual cost metadata
→ локальная готовая parent↔children замена
→ региональные draws стандартного backend
```

Здесь HLOD есть, но он не требует GPU traversal. Точная geometry/blocks разделены. Map/slice — отдельные ресурсы той же инфраструктуры. Coarse появляется при телепорте сразу, насколько он подготовлен и resident; уточнение не останавливает навигацию. В A не требуется специальный quad decoder: обычные компактные vertices достаточно полезны.

**Почему сочетается:** dirty гранулярность небольшая; submission groups крупнее; packets immutable; код renderer не принимает edits; нет GPU feedback control loop. Можно получить значительную пользу без смены API.

**Потолок:** много visible commands/vertices всё ещё нагружает CPU/legacy backend; material diversity ограничивает simplification; coarse quality/distance нельзя увеличить бесконечно. A уже может быть окончательным решением для части миров. Переход в B не обязателен ради маркетинга.

### B. Продвинутая: рекомендуемый целевой профиль для очень большой дальности

```text
Та же world/edit истина и exact-brick API
→ dirty DAG с canonical signatures + early stop неизменного export
→ binary/greedy cube fast path + model fallback
→ offline HLOD с actual error/cost и согласованными boundaries
→ quantized packets / optional quad descriptors / mesh codec
→ versioned spatial disk cache, oriented slice и map pyramids
→ shared latest-demand streaming + pinned coarse + replacement reserve
→ paged arena + отдельный staging ring + fence retirement
→ CPU hierarchy/frustum/six-face; optional conservative cave summary
→ CPU SSE + actual cost; при доказанной выгоде GPU Hi-Z
→ region MDI/indirect или эффективный equivalent по capability
```

Общий документ, инструменты, кеш и telemetry из A остаются. Меняется narrow renderer adapter и часть packet encoding. Texture arrays сохраняют материал дальше; alpha coverage mips и local AO улучшают вид без обязательной геометрической перегрузки. Bit mesher даёт быстрый feedback после edits; обычный полёт читает готовое.

**Что требует денег:** корректный arena/subrange backend, lifetime, shared materials, HLOD geometry QA, поддержка нескольких capability profiles. MDI не обязателен на unsupportedGL; fallback сохраняет корректность, но его performance envelope иной. Hi-Z вводится только после измерения occlusion и цены culling.

**Почему это не набор несвязанных оптимизаций:** все части уменьшают число или размер стабильных ресурсов; versions/admission/visibility/publishing одинаковы. Tools и maps не знают о MDI. Стоимость перехода локализована.

### C. Extreme: отдельная инвестиция в renderer

```text
Та же точная edit/core модель
→ region/cluster build DAG и большие offline datasets
→ error-driven cluster hierarchy + compressed geometry pages
→ spatial cache / optional native GPU-decompression IO
→ GPU page tables + pinned coarse closure + CPU admission/ownership
→ GPU hierarchy traversal + conservative temporal Hi-Z recovery
→ compact indirect commands / task+mesh shaders
→ compressed cluster decode and raster
→ optional validated far proxies / voxel aggregates для подходящих классов
```

Это путь Nanite-подобного принципа virtual geometry, не попытка скопировать Unreal [S37,S38]. Иной вариант C — volume ray renderer с SVO/VDB/DAG и ray-guided streaming [S24–S27]. Эти два extreme направления **альтернативны**, не обязательный единый super-engine.

Цена: GPU work queues, descriptor residency, compressed dependencies, shader tools, two-pass visibility, error/boundary construction, per-vendor profiling и большой объём regression QA. Dynamic edits требуют data→cluster/page rebuild и точной публикации. Закачанный API не отменяет indirect overflow и source hazards.

**Gate:** A/B уже корректны и доказанно упираются в CPU traversal/submission или VRAM при нужном качестве. Наличие мощной видеокарты само по себе не оправдывает C.

## 13. Что сохраняет поддерживаемость

Один владелец документа принимает Changeset. Builder читает immutable input и возвращает payload. Residency coordinator отслеживает спрос/стоимость/доставку. ViewSpec описывает текущий вид. Renderer принимает DrawPlan и управляет GPU. SQL/mesher не читают widgets; tool не создаёт GPU actors.

Ключ контента не включает camera epoch. Key вида включает выбранную plane/source revision. При позднем ответе ресурс можно кешировать, но callback не возвращает старый zoom и не применяет edit. Singleflight разделяет общий load между viewers. Cancel одного preview снимает его подписку, не уничтожает работу другого вида.

Маленькие контракты и статические handlers важнее фабрик и event bus. Не нужен service locator, в котором функция достаёт всё приложение. Format variants позволяют использовать обычные mesh packets и compact quads параллельно, не создавать два документа. Отключение инструмента не делает невозможным Undo, потому что история хранит изменения, а не только имя plugin [S74].

Source внешнего Minecraft обновляется отдельно. Timestamp/location — подсказки, но равенство header не доказывает unchanged payload. Повторное чтение header не seqlock без участия writer. Надёжный snapshot и запись требуют согласования с игрой/эксклюзивного writer; локальная SQLite-транзакция не атомарна по всем .mca. Для baseline — stable snapshot/import batches, patch отдельно, явные conflicts [S74,S78].

## 14. Что не окупается первым и почему

**GPU-driven до исправления keys/cache.** Ускоряет отправку уже бессмысленно пересобранных массивов. **DAG ради универсальности.** Поднимает сложность states и edits без гарантии сжатия материалов. **Full CPU software occlusion в CPU-bound editor.** Перекладывает нагрузку на занятый ресурс. **Hi-Z без occlusion.** Добавляет depth/pyramid/dispatch, не исключая достаточную работу.

**Всегда depth prepass.** Дважды рисует geometry, может не окупиться. **Bindless при небольшом block atlas.** Материальные bindings уже не bottleneck. **Mesh shaders без geometry bottleneck.** Новые shaders не ускоряют тяжёлую transparency. **Свой pack до трассы IO.** Добавляет storage/recovery проект; SQLite vs small-files benchmark не выбирает победителя над pack.

**Всегда voxel downsample.** Тонкие мосты/пустоты теряются; это качество, а не ошибка загрузки. **Transvoxel к любому mesh.** Неверная область применимости. **Просто border lock и ждать идеального coarse.** Locks могут блокировать сокращение. **Растянуть quads на пиксель для всех seams.** Это masking артефактов, не watertight proof; неприемлемо как универсальная точность редактора.

**Бесконечная prefetch очередь.** Съедает память и пропускную способность нужного. **Нулевой upload budget во время движения.** Создаёт бесконечную задержку детализации. **Unlimited drain после остановки.** Переносит проблему в один длинный кадр. **Фоновая полная compaction/checkpoint в произвольный момент.** Может украсть IO/CPU несмотря на формальное нахождение вне GUI.

## 15. Строгие и нестрогие гарантии

| Свойство | Чем обеспечивается | Чего оно не обещает |
|---|---|---|
| Инкрементальная истина = полная операция | Reference model, canonical data, before/revision check | Правильность неизвестной mod-семантики |
| Нет логических дыр покрытия | Полный стартовый frontier, atomic local replacement | Нет geometric cracks/popping |
| Ограниченная память известных ресурсов | Reservation до старта, pin owners, retired accounting | RSS драйвера и OS page cache точно равны этой сумме |
| Нет stale result overwrite | Resource version и view/action tokens | Неизвестные ошибки стороннего кода отсутствуют |
| Нет meshing из camera path | Separation selection/delivery/build | Произвольный edit не требует meshing |
| Нет ожидания IO на render thread | Async delivery, ready check, fallback | GPU/OS никогда не preempt/stall |
| Ограниченный размер одного job | Packet bounds, model complexity caps | Время bounded job одинаково на любом CPU |
| Target не зависит от FPS | Fixed geometric policy и settings | Видимые кадры одинаковы при разных временах доставки |

При arbitrarily fast camera или teleport нельзя гарантировать exact-ready без resident всего потенциального места. Выбранное продуктом правило — лететь дальше и показывать готовое coarse, затем уточнять. Не возвращаемся к остановке движения ради красивого доказательства.

## 16. Как принимать реализацию без бесконечных ручных экспериментов

Нужен один фиксированный корпус: solid/uniform, checkerboard, разноцветные блоки, город с интерьерами, лес/cutout, вода+стекло, тонкие мосты, пещеры и custom block models. Есть slow/fast flight,180° rotation, teleport, large paste, continuous brush, external refresh, multi-view preview и rapid map/slice zoom. Раздельные cold/warm caches, одинаковые ресурсы и resolution. Perfetto/SQL собирает причинную историю; GPU timer читается nonblocking [S69,S70].

Не публиковать только successful request latency: superseded/failed/pending нужно считать отдельно, иначе частые отмены улучшают статистику искусственно. Измерять p50/p95/p99, max active-frame, time-to-first-cover и time-to-target, source bytes, decoded bytes, copied bytes, mesh counts и peak memory. Не усреднять процентили разных runs.

Correctness tests управляют порядком сообщений и fake clock, без sleep. Проверяются отрицательные координаты, границы16³, full vs incremental build, permutations completes, interrupted cache generation, disk-full, concurrent view changes и Undo/Redo. Hypothesis state machine пригоден для сокращения найденных ошибок, но не заменяет тесты GPU/швов [S71].

В данном исследовании такой performance suite не запускался. Проверены только качество собранных данных/ссылок и ацикличность prerequisites. Неопределённые параметры — минимальные платформы, целевые resolution/FPS и accepted visual error — фиксируются как продуктовый профиль перед аппаратной приёмкой. Это конечная проверка реализации, не FPS feedback в runtime.

## 17. Современные уточнения, чтобы не закрепить устаревшее

1. **NanoVDB нельзя навсегда называть только read-only.** Release notes OpenVDB13 описывают расширение GPU construction/morphology/merge. Это не делает все Minecraft edits дешёвыми, но blanket rejection неверен [S23].
2. **GPU decompression не ограничивается навечно GDeflate.** Microsoft опубликовала DirectStorage1.4 с Zstd как public preview в марте2026. Это перспективная platform-specific ветка, не обязательный stable baseline [S52].
3. **Nanite — не просто QEM над непрерывной землёй.** Новая документация Nanite Foliage описывает сочетание triangles и voxel aggregates для класса сложной листвы. Это подтверждает трудность aggregate geometry, но не оправдывает внедрение такого стека первой задачей [S38].
4. **Старые papers остаются хорошей алгоритмической основой, но не современным speed forecast.** GTX6902012, JS meshing2012 и D3D9 heightfield demos помечаются историческими. Их структурные идеи отделяются от аппаратных рекомендаций.
5. **Лицензии проверяются перед заимствованием кода.** Наличие исходника и название алгоритма не означают, что весь проект можно включить в коммерческую поставку. В данном отчёте нет юридического license audit конкретных версий; API/format integration и algorithm reimplementation решаются отдельно.

## 18. Финальное решение

**Зафиксировать:** точные секции отдельно от отображения; стабильные versioned packets; один документ и независимые views; immutable cache; byte/cost admission; постоянные ресурсы; frustum и простое directional culling; корректные материалы; prepared HLOD с реальной стоимостью; локальная публикация; dirty dependency graph; текстовая observability.

**Внедрять по bottleneck:** binary greedy/native SIMD; compact quad shader; arenas+MDI; portals/Hi-Z; GPU-native texture compression; attribute-aware simplification; сжатие и coalescing IO.

**Отложить:** свои pack databases, POP, temporalGPU-driven cluster pipelines, bindless, mesh shaders, GPU decompress, DAG/ray-volume renderer. Они не запрещены: просто требуют доказанного потолка предыдущего уровня и отдельного бюджета.

Именно A→выборочный B даёт лучшее отношение поддерживаемости к производительности для Structura. Обещание получить C без сложности и hardware acceptance было бы недостоверным. Карта решений ниже позволяет не гадать заново: определить bottleneck, проверить prerequisites и contraindications, выбрать ограниченную технику, пройти заранее установленный gate.

---

## Приложения

Далее автоматически добавлены опубликованные измерения, независимые рейтинги, roadmap, compact index144 техник и каталог источников. Полная46-полевая матрица находится в XLSX/CSV/JSON, чтобы её можно было сортировать и анализировать без чтения всего отчёта.

## A1. Опубликованные измерения — не собственные результаты


| ID | Результат | Условия/измеряемый участок | Что нельзя заключить | Источники |
| --- | --- | --- | --- | --- |
| B01 | 74 µs single-thread;108 µs thread pool; demo 8 bytes/quad | Binary Greedy Meshing README; Ryzen3800X; до64³ с halo; авторская сцена; Meshing; occupancy mask создаётся вне главной meshing function | Не полный Minecraft ingest; не VTK install; не4K frametime; формат не весь BlockState/AO | S06 |
| B02 | 807 chunks:4158→722 ms; среднее5.15→0.89 ms/chunk | Sector’s Edge2019;32³; автор усредняет3 одиночных runs; hardware на странице не указан; Совокупность layout/run-meshing/CPU оптимизаций | Не isolated greedy A/B; не финальный FPS и не универсальная выгода threads | S09 |
| B03 | 24.4 ms cached pipeline recreation vs50.4 ms uncached | Khronos pipeline cache sample, MaliG76, Sponza, sample recreation operation; Pipeline creation latency | Cached всё ещё >16.67ms; это не стоимость каждого render call и не всех desktop drivers | S43 |
| B04 | Vertex invocations ~143.9k→48.9k после index ordering для34.8k-vertex example | AMD vertex-to-mesh-shader article; topology/order example; Количество vertex shader invocations | Не доказательство такого же FPS gain; не все gains принадлежат mesh shaders | S35 |
| B05 | 0.8 s GPU path vs2.36 s CPU path | Microsoft optimized DirectStorage demo2022;GPU GDeflate vs CPU zlib; End-to-end loading demonstration | Меняются codec и execution path; не isolated GPU advantage, не stutter guarantee | S51 S50 |
| B06 | ~35% faster read/write для small blobs vs individual files в опубликованном тесте | SQLite fasterthanfs;примерно8–12KB blobs; опубликованы platform variants; SQLite BLOB vs россыпь отдельных файлов | Не сравнение с packed sequential stream; результат зависит от OS и cache state | S48 |
| B07 | LOD:106.1M tris/8.38ms baseline;92.4M/8.58ms six-mask;91.8M/7.25ms cone;49.4M/6.96ms cone+brute-force | Niagara kittens,RTX4070Ti, Nsight locks clocks; author2023; geometry-bound; up to64 triangles/meshlet; Full-frame GPU time and primitive counts in fixed scene | −13% triangles не гарантируют speedup: six-mask path медленнее; scene andGPU dependent | S32 |
| B08 | Tree hierarchy build1.04→0.02 ms в сравнении методов; total pipeline0.53ms | Karras2012;12486 objects; GTX690; author parallel BVH construction; BVH hierarchy construction and example collision pipeline | Не modern terrain FPS; sort0.18ms остаётся; алгоритм меняется, не только Morton layout | S64 |

## A2. Десять независимых рейтингов

Порядок внутри рейтинга — инженерная оценка по его критерию, не автоматически рассчитанный общий score. Количество позиций намеренно разное.

### 1. Максимальный эффект

Убирает наибольшую работу при соответствующем bottleneck; не общий FPS рейтинг

| # | Техника | Причина | Ограничение |
| --- | --- | --- | --- |
| 1 | T026 Удаление скрытых граней | Плотный volume превращается в surface ещё до GPU | Полностью разрозненные кубы; прозрачные/partial shapes особые |
| 2 | T087 Hierarchical mesh tiles / HLOD frontier | Снижает и geometry, и количество дальних узлов | Очень частые edits всей иерархии; parent не уменьшает стоимость |
| 3 | T049 Region batching без geometry concatenation | Устраняет Python/driver overhead тысяч объектов без нового meshing | Уже единицы draws; главный bottleneck fragment shader |
| 4 | T025 Versioned offline build manifest | Для mostly-static мира удаляет ingest/meshing из camera path | Полная подготовка гигантского редко посещаемого мира может долго стоить |
| 5 | T079 Hi-Z текущего кадра из надёжных occluders | При высокой occlusion не исполняется дорогая скрытая геометрия | Открытый ландшафт без закрытий; tiny candidate set |
| 6 | T114 Virtualized compressed mesh-cluster pages | Качественный скачок extreme scale, но самый высокий бюджет разработки | Умеренный editor: стоимость поддержки выше выгоды |

### 2. Effect / complexity

Практический приоритет для текущего редактора, с учетом цены интеграции

| # | Техника | Причина | Ограничение |
| --- | --- | --- | --- |
| 1 | T026 Удаление скрытых граней | Простой точный отказ от внутренних граней | Полностью разрозненные кубы; прозрачные/partial shapes особые |
| 2 | T034 Dirty set: dedup per section и revision | Set вместо очереди всех повторных edits | Бесконечное откладывание всех результатов до конца очень длинного stroke |
| 3 | T073 Frustum culling по conservative AABB/sphere | Несколько plane tests исключают ненужные draws | Один огромный batch bounds пересекает frustum всегда |
| 4 | T003 Uniform/empty brick fast path | Одно значение вместо тысяч одинаковых | Случайные materials; внешняя поверхность всё равно нужна |
| 5 | T040 Vertex-cache index ordering | Готовая библиотечная обработка index buffer | Quad с отдельными вершинами каждого лица почти не разделяет vertices |
| 6 | T060 Прогрев shader/pipeline и постоянных ресурсов | Убирает известный класс first-use spikes | Произвольный shader plugin появляется позже; cold driver после обновления |
| 7 | T118 Offline linear-light mipmaps + anisotropic sampling | Подготовка качества/texture locality без нового renderer | Block-state integer volume нельзя фильтровать как цвет; anisotropy не бесплатна |

### 3. Проще внедрить

Локальные изменения с ограниченной областью регрессии

| # | Техника | Причина | Ограничение |
| --- | --- | --- | --- |
| 1 | T008 Целочисленные координаты + camera-relative GPU origin | Floor coords и локальный origin | Не ускоряет сами тяжёлые shaders |
| 2 | T063 Один уровень параллелизма и GIL-aware routing | Зафиксировать thread policies и обнаружить nested pools | Thread-safe independent IO уже работает; не форсировать processes для всего |
| 3 | T045 Общий index buffer для quad | Общий topology buffer при подходящем пути | Translucent order уникален; generic indexed mesh |
| 4 | T041 Vertex-fetch ordering | Один offline remap для всех streams | Данные уже оптимально размещены |
| 5 | T137 Stage/queue tracing и текстовый SQL API | Разметить границы этапов, не каждый voxel | Лог каждого блока создаёт собственный bottleneck |

### 4. Алгоритмическая элегантность

Небольшая структура отменяет целые классы работы

| # | Техника | Причина | Ограничение |
| --- | --- | --- | --- |
| 1 | T006 Occupancy/opacity bitsets | Булевы соседства обрабатываются машинными словами | Произвольные полупрозрачные/частичные модели требуют общей логики |
| 2 | T036 Stop propagation on unchanged exported result | Неизменный export прекращает распространение rebuild | Изменились error metadata/halo или parent читает base напрямую |
| 3 | T109 Local atomic parent↔children replacement | Prefix-free frontier даёт индуктивное доказательство покрытия | Недостаточная memory reserve — всё останется coarse |
| 4 | T133 Ленивый region/selection и section masks | Огромное выделение хранится геометрией области | Flood fill/произвольный predicate всё равно читает данные |
| 5 | T075 Шесть групп направлений кубических граней | Шесть направлений отбрасываются до fetch | Generic smooth mesh/HLOD потерял осевую ориентацию; camera inside bounds |
| 6 | T107 POP buffers / precision-ordered primitives | Precision ordering нескольких LOD в одном buffer — красиво, но не обязательно | NBT/model variety; streaming hierarchy всё равно нужна |

### 5. CPU

CPU-time уменьшается в указанном месте

| # | Техника | Причина | Ограничение |
| --- | --- | --- | --- |
| 1 | T065 Latest desired set, не FIFO camera history | Не выполняется история устаревших положений | Нельзя так отменять пользовательскую write transaction |
| 2 | T049 Region batching без geometry concatenation | Меньше driver/Python draw overhead | Уже единицы draws; главный bottleneck fragment shader |
| 3 | T028 Binary greedy meshing | Дешёвое извлечение cube faces | Masked/liquid/custom models; I/O/installation bottleneck вместо CPU |
| 4 | T062 Native kernels + SIMD над плоскими masks | Flat native loops вместо interpreter | Малые calls dominated by FFI; Python orchestration уже не hot |
| 5 | T035 Подписи границ/halo зависимостей | Не перестраивать соседей без изменения inputs | Light propagation имеет более дальнюю зависимость |
| 6 | T024 Ownership-based zero-copy views / shared memory | Избежать полных IPC/concat copies | Маленькие сообщения; backend всё равно копирует |

### 6. GPU

Vertex/pixel/sync эффекты различаются

| # | Техника | Причина | Ограничение |
| --- | --- | --- | --- |
| 1 | T026 Удаление скрытых граней | Меньше геометрии без потери поверхности | Полностью разрозненные кубы; прозрачные/partial shapes особые |
| 2 | T087 Hierarchical mesh tiles / HLOD frontier | Дальняя поверхность реально упрощается | Очень частые edits всей иерархии; parent не уменьшает стоимость |
| 3 | T073 Frustum culling по conservative AABB/sphere | Не рисовать вне frustum | Один огромный batch bounds пересекает frustum всегда |
| 4 | T079 Hi-Z текущего кадра из надёжных occluders | Не рисовать доказанно скрытое | Открытый ландшафт без закрытий; tiny candidate set |
| 5 | T120 GPU-native texture compression (BC/ASTC/ETC) | Меньше texture bandwidth | Tiny nearest pixel-art может иметь visible codec errors; format mismatch |
| 6 | T075 Шесть групп направлений кубических граней | Отказ от back-facing ranges до vertex stage | Generic smooth mesh/HLOD потерял осевую ориентацию; camera inside bounds |

### 7. Память

Сначала сокращаем данные, затем управляем residency

| # | Техника | Причина | Ограничение |
| --- | --- | --- | --- |
| 1 | T003 Uniform/empty brick fast path | Uniform markers вместо dense payload | Случайные materials; внешняя поверхность всё равно нужна |
| 2 | T002 Локальная палитра + packed indices | Palette indices вместо int32 states | Очень частые случайные записи в packed array; сначала writable dense staging |
| 3 | T001 Разделить exact-data и render representation | Точный volume не загружается ради видимого mesh | Маленькая схема уже целиком в памяти |
| 4 | T044 Quad descriptors + vertex pulling | Rectangular descriptors вместо expanded vertices, условно | Generic QEM triangles, сложные models; VTK разворачивает всё обратно |
| 5 | T120 GPU-native texture compression (BC/ASTC/ETC) | Аппаратно сжатые texture blocks | Tiny nearest pixel-art может иметь visible codec errors; format mismatch |
| 6 | T067 Byte-bounded LRU с pin ownership | Bounded cache не растёт бесконечно | Нужен весь pinned set больше бюджета: LRU не исправит |
| 7 | T093 HashDAG / symmetry DAG sharing | Extreme repetition topology only; не размер NBT/materials | Разнообразные materials/NBT, обычный editable mesh world |

### 8. Для LOD

Correctness и эффективное refinement важнее названия алгоритма

| # | Техника | Причина | Ограничение |
| --- | --- | --- | --- |
| 1 | T087 Hierarchical mesh tiles / HLOD frontier | Пространственная иерархия снижает число дальних элементов | Очень частые edits всей иерархии; parent не уменьшает стоимость |
| 2 | T100 SSE по консервативным bounds и error | Одинаковый quality input при разных FOV и resolution | Approx QEM error нельзя выдать за строгую image guarantee |
| 3 | T102 Общая решётка / boundary contract / border locks | Согласованные boundaries и precision | Произвольно огрублённые разные occupancy не становятся совместимыми от одного lock |
| 4 | T109 Local atomic parent↔children replacement | Готовый parent сохраняется до совместимого replacement | Недостаточная memory reserve — всё останется coarse |
| 5 | T036 Stop propagation on unchanged exported result | Локальные updates не гонят весь дерево | Изменились error metadata/halo или parent читает base напрямую |
| 6 | T101 Раздельный hysteresis качества/резидентности | Контролируемая temporal stability без FPS regulator | Требуется history-independent exact target: оставить hysteresis только residency |

### 9. Огромная дальность

Не все варианты универсальны по topology

| # | Техника | Причина | Ограничение |
| --- | --- | --- | --- |
| 1 | T087 Hierarchical mesh tiles / HLOD frontier | Основной универсальный mesh-world backbone | Очень частые edits всей иерархии; parent не уменьшает стоимость |
| 2 | T110 Pinned validated coarse cover | Гарантированное готовое coarse покрытие в пределах бюджета | Lossless root может быть огромным; не всё помещается автоматически |
| 3 | T099 Гибрид HLOD → top-surface proxy | Очень дешёвый far-field там, где height approximation допустима | Nether/caves/cutaway/парящие конструкции без подходящего fallback |
| 4 | T129 2D tiled map pyramid + parent fallback | Map масштаба мира без geometry loading | Точный block source нельзя вывести из пиксельного среднего |
| 5 | T113 GPU-driven hierarchical traversal | Дальнейший CPU-scaling после исчерпания A/B | Умеренный tree; dynamic edits намного сложнее |
| 6 | T115 Sparse voxel ray casting / ray-guided streaming | Альтернативная volume architecture для иного бюджета/материалов | Conventional Minecraft model/material path; маленькая команда |

### 10. Делать первым

Для текущего Structura, а не greenfield GPU demo

| # | Техника | Причина | Ограничение |
| --- | --- | --- | --- |
| 1 | T137 Stage/queue tracing и текстовый SQL API | Снять stage и latency baseline | Лог каждого блока создаёт собственный bottleneck |
| 2 | T142 Reference model + property/state-machine tests | Проверить переносимость версий/порядков завершения | Не заменяет GPU visual/hardware acceptance |
| 3 | T049 Region batching без geometry concatenation | Убрать camera-dependent объединение geometry | Уже единицы draws; главный bottleneck fragment shader |
| 4 | T072 Малые upload/install/retire квоты без pause-on-move | Непрерывные мелкие installations без pause-on-move | Одна неделимая driver call сама медленная — таймер её не прерывает |
| 5 | T059 Паспорт стоимости + admission reservation | Запрет unreserved allocation и hidden peak | Не гарантирует FPS только фактом размера; draw/overdraw тоже budget |
| 6 | T064 Singleflight по resource key и version | Устранить duplicate loads между views | Данные разных versions действительно разные |
| 7 | T060 Прогрев shader/pipeline и постоянных ресурсов | Прогреть нужные shader/pipeline варианты | Произвольный shader plugin появляется позже; cold driver после обновления |

## A3. Dependency-aware roadmap

Фазы — направление внедрения, не строго линейная очередь всех144 пунктов. Основа уже частично присутствует; сначала подтвердить конкретный gap. Prerequisites из матрицы ацикличны и имеют отдельный topological-order файл. Существующий HLOD поддерживается в фазе1; расширение quality/дальности — фаза6.

| Фаза | Область | Prerequisite | Польза | Риск | Gate |
| --- | --- | --- | --- | --- | --- |
| 0 | Наблюдаемость и контракты | Никаких новых GPU техник | CPU/GPU/queue/quality baseline; reproducible traces | Не потерять влияние instrumentation | Есть cold/warm сценарии; frame submit отличается от GPU time; model tests без sleep |
| 1 | Убрать архитектурную повторную работу | Phase0 + существующий renderer | Доставка разницы и корректный fallback вместо window rebuild | Неверный resource identity или scene ownership | Камера не запускает mesh generation/cache-valid rebuild; late results безопасны; continuous install |
| 2 | Данные и I/O layout | Phase1 measurements и exact-data API | Меньше bytes, копий и read amplification | Palette/halo семантика; state preservation | CPU/RSS/read amplification ниже на одном dataset; verified cache invalidation; ничего не теряется при disk-full |
| 3 | Native meshing и mesh encoding | Phase2; реальный CPU или geometry bottleneck | Меньше CPU build и переносимой геометрии | AO/material seam errors; generic models fallback | Reference mesher parity на corpus; p95 edit-feedback укладывается в продуктовый профиль без деградации visuals |
| 4 | GPU submission/lifetime | Stable packets + bounds + renderer adapter | Меньше create/delete/submission stalls | Driver support, allocator use-after-free | Если CPU submit уже малая доля — остановиться; MDI только при подтверждённом bottleneck/feature support |
| 5 | Visibility | Готовые bounds и GPU/CPU timers | Отказ от невидимой работы | False occlusion особенно после edits/cut/teleport | Culling never hides visible reference geometry; passes дают net выигрыш на целевых scenes; openfield тоже не регрессирует |
| 6 | Качество/distance HLOD и представления | Phase1 frontier; Phase3 boundary contract | Дальняя детальность, карты/срезы и быстрые updates | Thin geometry/materials, cap/LOD seams | Утверждённые scenes+material limits; root cost в бюджете; bounded refinement latency измерена; нет неправильных слоёв |
| 7 | Только оправданный extreme | Чётко подтверждён потолок phase4/5/6 | Следующий scalability уровень | Самая дорогая поддержка/portability | Есть отдельный benchmark доказывающий bottleneck, hardware support и regression budget; иначе не внедрять |

## A4. Компактный индекс144 техник

Полные tradeoffs, источники, сложности, шесть независимых gains и46 полей: `decision_matrix.xlsx`, `techniques.csv`, `techniques.json`. NONE в gain не означает отсутствие ценности; observability/корректность часто не ускоряют напрямую.

| ID | Категория | Техника | CPU | GPU | RAM | VRAM | Latency | Решение | Фаза |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| T001 | Data | Разделить exact-data и render representation | MEDIUM | MEDIUM | HIGH | MEDIUM | MEDIUM | MUST | 1 |
| T002 | Data | Локальная палитра + packed indices | LOW | MEDIUM | HIGH | NONE | MEDIUM | NEXT | 2 |
| T003 | Data | Uniform/empty brick fast path | HIGH | HIGH | VERY HIGH | HIGH | HIGH | MUST | 1 |
| T004 | Data | Sparse directory + dense leaf bricks | HIGH | HIGH | HIGH | MEDIUM | HIGH | MUST | 2 |
| T005 | Data | Плоские массивы, SoA только для нужных проходов | HIGH | HIGH | HIGH | MEDIUM | MEDIUM | NEXT | 2 |
| T006 | Data | Occupancy/opacity bitsets | VERY HIGH | HIGH | NONE | LOW | HIGH | NEXT | 2 |
| T007 | Data | Разные размеры для brick, job, packet и render-region | HIGH | HIGH | HIGH | HIGH | VERY HIGH | MUST | 1 |
| T008 | Data | Целочисленные координаты + camera-relative GPU origin | LOW | LOW | NONE | NONE | LOW | MUST | 1 |
| T009 | Index | Morton/Z-order для batch layout | MEDIUM | MEDIUM | NONE | LOW | MEDIUM | CONDITIONAL | 2 |
| T010 | Data | Канонические подписи semantic inputs | HIGH | HIGH | NONE | MEDIUM | HIGH | MUST | 1 |
| T011 | Data | Snapshot + copy-on-write dirty bricks | MEDIUM | HIGH | MEDIUM | NONE | HIGH | MUST | 1 |
| T012 | Cache | Content-addressed immutable payloads | HIGH | MEDIUM | HIGH | LOW | HIGH | NEXT | 2 |
| T013 | Data | Entities и block entities по отдельным каналам | HIGH | HIGH | NONE | NONE | HIGH | MUST | 1 |
| T014 | Index | Иерархические conservative summaries | HIGH | HIGH | HIGH | MEDIUM | HIGH | NEXT | 2 |
| T015 | Compression | Независимо сжатые bounded blocks + индекс | MEDIUM | MEDIUM | HIGH | MEDIUM | VERY HIGH | MUST | 1 |
| T016 | Compression | LZ4 block codec | LOW | MEDIUM | MEDIUM | MEDIUM | MEDIUM | CONDITIONAL | 2 |
| T017 | Compression | Zstd low-level + optional shared dictionary | LOW | MEDIUM | HIGH | HIGH | HIGH | CONDITIONAL | 2 |
| T018 | Compression | RLE для действительно длинных runs | LOW | MEDIUM | MEDIUM | NONE | LOW | CONDITIONAL | 2 |
| T019 | Storage | SQLite keyed blobs + explicit WAL policy | MEDIUM | MEDIUM | MEDIUM | NONE | HIGH | MUST | 1 |
| T020 | Storage | Spatial pack files + компактный index | MEDIUM | MEDIUM | NONE | LOW | MEDIUM | LATER | 7 |
| T021 | Storage | mmap только вне критического render path | LOW | MEDIUM | LOW | NONE | MEDIUM | CONDITIONAL | 2 |
| T022 | Storage | Coalesced asynchronous reads | MEDIUM | HIGH | NONE | MEDIUM | VERY HIGH | NEXT | 2 |
| T023 | Storage | DirectStorage / Metal I/O + GPU decompression | VERY HIGH | MEDIUM | NONE | HIGH | HIGH | LATER | 7 |
| T024 | Data transfer | Ownership-based zero-copy views / shared memory | VERY HIGH | HIGH | MEDIUM | MEDIUM | HIGH | NEXT | 2 |
| T025 | Cache | Versioned offline build manifest | HIGH | HIGH | HIGH | HIGH | VERY HIGH | MUST | 1 |
| T026 | Meshing | Удаление скрытых граней | HIGH | VERY HIGH | VERY HIGH | VERY HIGH | VERY HIGH | MUST | 1 |
| T027 | Meshing | Greedy rectangle merging | MEDIUM | VERY HIGH | VERY HIGH | VERY HIGH | HIGH | NEXT | 3 |
| T028 | Meshing | Binary greedy meshing | VERY HIGH | VERY HIGH | NONE | NONE | HIGH | NEXT | 3 |
| T029 | Meshing | Monotone meshing | LOW | MEDIUM | MEDIUM | MEDIUM | MEDIUM | AVOID_BASE | 7 |
| T030 | Meshing | Run meshing вместо полного greedy | VERY HIGH | HIGH | NONE | NONE | MEDIUM | CONDITIONAL | 3 |
| T031 | Meshing | Material/AO/light-compatible merge key | LOW | LOW | NONE | NONE | NONE | MUST | 1 |
| T032 | Meshing | Baked block model templates + occlusion classes | HIGH | HIGH | NONE | LOW | MEDIUM | NEXT | 2 |
| T033 | Meshing | Подготовленный halo и неизменяемый input snapshot | HIGH | HIGH | NONE | LOW | HIGH | MUST | 1 |
| T034 | Updates | Dirty set: dedup per section и revision | VERY HIGH | VERY HIGH | NONE | MEDIUM | VERY HIGH | MUST | 1 |
| T035 | Updates | Подписи границ/halo зависимостей | HIGH | HIGH | NONE | LOW | HIGH | NEXT | 3 |
| T036 | Updates | Stop propagation on unchanged exported result | VERY HIGH | HIGH | NONE | MEDIUM | VERY HIGH | NEXT | 3 |
| T037 | Updates | Двухступенчатый меш: быстрый → улучшенный | MEDIUM | HIGH | NONE | NONE | VERY HIGH | CONDITIONAL | 7 |
| T038 | Updates | Microtile remeshing для локальных edits | HIGH | MEDIUM | NONE | LOW | HIGH | CONDITIONAL | 7 |
| T039 | Meshing | GPU mesh generation | VERY HIGH | MEDIUM | NONE | LOW | HIGH | LATER | 7 |
| T040 | Mesh encoding | Vertex-cache index ordering | NONE | HIGH | NONE | MEDIUM | MEDIUM | NEXT | 3 |
| T041 | Mesh encoding | Vertex-fetch ordering | NONE | MEDIUM | NONE | MEDIUM | MEDIUM | NEXT | 3 |
| T042 | Mesh encoding | 16-bit local indices и ограниченные mesh pages | NONE | LOW | HIGH | HIGH | MEDIUM | NEXT | 3 |
| T043 | Mesh encoding | Quantized local positions / packed vertex | NONE | MEDIUM | VERY HIGH | VERY HIGH | HIGH | NEXT | 3 |
| T044 | Mesh encoding | Quad descriptors + vertex pulling | NONE | MEDIUM | VERY HIGH | VERY HIGH | VERY HIGH | CONDITIONAL | 4 |
| T045 | GPU memory | Общий index buffer для quad | NONE | LOW | HIGH | HIGH | MEDIUM | NEXT | 3 |
| T046 | Compression | meshoptimizer vertex/index codecs | LOW | MEDIUM | HIGH | MEDIUM | HIGH | NEXT | 3 |
| T047 | Mesh encoding | Упаковка нормалей/цветов + position-only stream | NONE | MEDIUM | MEDIUM | HIGH | MEDIUM | CONDITIONAL | 3 |
| T048 | GPU submission | Instancing повторяемых моделей | HIGH | HIGH | HIGH | HIGH | HIGH | NEXT | 4 |
| T049 | GPU submission | Region batching без geometry concatenation | VERY HIGH | HIGH | NONE | LOW | HIGH | MUST | 1 |
| T050 | GPU memory | Persistent resource pools | HIGH | HIGH | NONE | MEDIUM | VERY HIGH | MUST | 1 |
| T051 | GPU memory | Paged arena / suballocation | HIGH | HIGH | NONE | MEDIUM | HIGH | NEXT | 4 |
| T052 | GPU upload | Отдельный staging ring | MEDIUM | HIGH | NONE | MEDIUM | VERY HIGH | NEXT | 4 |
| T053 | GPU upload | Persistent mapped upload buffers | MEDIUM | HIGH | NONE | LOW | HIGH | CONDITIONAL | 4 |
| T054 | GPU upload | Orphaning / multi-buffer fallback | MEDIUM | MEDIUM | NONE | LOW | HIGH | CONDITIONAL | 4 |
| T055 | GPU lifecycle | Fence-based retirement | MEDIUM | MEDIUM | NONE | NONE | VERY HIGH | MUST | 1 |
| T056 | GPU upload | Async copy queue и transfer batching | LOW | HIGH | NONE | LOW | HIGH | LATER | 7 |
| T057 | GPU sync | Точные и сгруппированные barriers | LOW | HIGH | NONE | LOW | HIGH | NEXT | 4 |
| T058 | GPU memory | Плановая инкрементальная defragmentation | LOW | LOW | LOW | HIGH | LOW | LATER | 7 |
| T059 | Resources | Паспорт стоимости + admission reservation | MEDIUM | MEDIUM | MEDIUM | MEDIUM | VERY HIGH | MUST | 0 |
| T060 | GPU setup | Прогрев shader/pipeline и постоянных ресурсов | MEDIUM | HIGH | NONE | NONE | VERY HIGH | MUST | 1 |
| T061 | Jobs | Ограниченные executors и bounded task size | HIGH | HIGH | NONE | MEDIUM | VERY HIGH | MUST | 1 |
| T062 | CPU | Native kernels + SIMD над плоскими masks | VERY HIGH | VERY HIGH | NONE | NONE | HIGH | NEXT | 3 |
| T063 | Jobs | Один уровень параллелизма и GIL-aware routing | HIGH | HIGH | NONE | NONE | VERY HIGH | MUST | 1 |
| T064 | Cache | Singleflight по resource key и version | HIGH | HIGH | MEDIUM | MEDIUM | VERY HIGH | MUST | 1 |
| T065 | Streaming | Latest desired set, не FIFO camera history | HIGH | HIGH | MEDIUM | MEDIUM | VERY HIGH | MUST | 1 |
| T066 | Views | Общий resource cache, независимые ViewSpec | HIGH | HIGH | HIGH | MEDIUM | HIGH | MUST | 1 |
| T067 | Cache | Byte-bounded LRU с pin ownership | LOW | MEDIUM | HIGH | HIGH | HIGH | MUST | 1 |
| T068 | Cache | Replacement headroom reservation | LOW | LOW | LOW | LOW | VERY HIGH | MUST | 1 |
| T069 | Streaming | Фиксированный spatial guard band | LOW | LOW | NONE | NONE | VERY HIGH | NEXT | 1 |
| T070 | Streaming | Velocity/path predictive prefetch | NONE | LOW | NONE | NONE | HIGH | LATER | 7 |
| T071 | Updates | Один writer + короткая immutable publication | LOW | MEDIUM | NONE | NONE | HIGH | MUST | 1 |
| T072 | Streaming | Малые upload/install/retire квоты без pause-on-move | MEDIUM | HIGH | NONE | MEDIUM | VERY HIGH | MUST | 1 |
| T073 | Visibility | Frustum culling по conservative AABB/sphere | MEDIUM | HIGH | NONE | LOW | MEDIUM | MUST | 1 |
| T074 | Visibility | Hierarchical rejection + plane masks | HIGH | HIGH | NONE | LOW | MEDIUM | NEXT | 5 |
| T075 | Visibility | Шесть групп направлений кубических граней | NONE | HIGH | NONE | MEDIUM | MEDIUM | NEXT | 4 |
| T076 | Visibility | Conservative air-connectivity/cave culling | HIGH | HIGH | NONE | MEDIUM | MEDIUM | CONDITIONAL | 5 |
| T077 | Visibility | Coarse front-to-back ordering непрозрачных packets | NONE | MEDIUM | NONE | NONE | MEDIUM | CONDITIONAL | 5 |
| T078 | Visibility | Hardware occlusion queries с поздним результатом | LOW | MEDIUM | NONE | NONE | MEDIUM | AVOID_BASE | 7 |
| T079 | Visibility | Hi-Z текущего кадра из надёжных occluders | LOW | VERY HIGH | NONE | LOW | MEDIUM | CONDITIONAL | 5 |
| T080 | Visibility | Temporal Hi-Z + same-frame recovery pass | LOW | HIGH | NONE | LOW | HIGH | LATER | 7 |
| T081 | Visibility | SIMD CPU masked software occlusion | LOW | HIGH | NONE | LOW | MEDIUM | CONDITIONAL | 7 |
| T082 | Visibility | Meshlet normal-cone culling | NONE | HIGH | NONE | LOW | MEDIUM | CONDITIONAL | 7 |
| T083 | Visibility | Compute culling + compact visible list | HIGH | VERY HIGH | NONE | LOW | HIGH | LATER | 7 |
| T084 | GPU submission | MultiDrawIndirect / indirect count | VERY HIGH | HIGH | NONE | NONE | HIGH | CONDITIONAL | 4 |
| T085 | GPU binding | Bindless/descriptor indexing | HIGH | MEDIUM | NONE | LOW | MEDIUM | LATER | 7 |
| T086 | LOD | Независимые LOD каждого chunk | NONE | MEDIUM | MEDIUM | HIGH | MEDIUM | CONDITIONAL | 6 |
| T087 | LOD | Hierarchical mesh tiles / HLOD frontier | HIGH | VERY HIGH | VERY HIGH | VERY HIGH | VERY HIGH | NEXT | 6 |
| T088 | LOD | Lossless coplanar merge hierarchy | MEDIUM | MEDIUM | HIGH | HIGH | MEDIUM | CONDITIONAL | 6 |
| T089 | LOD | Attribute-aware mesh simplification (QEM family) | MEDIUM | VERY HIGH | VERY HIGH | VERY HIGH | HIGH | NEXT | 6 |
| T090 | LOD | Voxel downsampling / occupancy LOD | MEDIUM | VERY HIGH | VERY HIGH | VERY HIGH | HIGH | CONDITIONAL | 6 |
| T091 | Sparse LOD | Sparse Voxel Octree | MEDIUM | MEDIUM | HIGH | HIGH | HIGH | CONDITIONAL | 7 |
| T092 | Sparse LOD | VDB / NanoVDB sparse bricks | MEDIUM | MEDIUM | HIGH | HIGH | HIGH | CONDITIONAL | 7 |
| T093 | Sparse LOD | HashDAG / symmetry DAG sharing | LOW | LOW | VERY HIGH | VERY HIGH | MEDIUM | LATER | 7 |
| T094 | LOD | Geometry clipmaps | HIGH | HIGH | VERY HIGH | VERY HIGH | HIGH | CONDITIONAL | 6 |
| T095 | LOD | Voxel clipmaps | MEDIUM | MEDIUM | HIGH | HIGH | HIGH | CONDITIONAL | 7 |
| T096 | LOD | CDLOD heightfield quadtree | MEDIUM | HIGH | HIGH | HIGH | HIGH | CONDITIONAL | 6 |
| T097 | LOD | Procedural regeneration вместо mesh storage | LOW | LOW | NONE | HIGH | MEDIUM | AVOID_BASE | 7 |
| T098 | Far field | Impostors / billboards / depth impostors | NONE | HIGH | VERY HIGH | HIGH | MEDIUM | CONDITIONAL | 7 |
| T099 | Far field | Гибрид HLOD → top-surface proxy | HIGH | HIGH | VERY HIGH | VERY HIGH | HIGH | CONDITIONAL | 7 |
| T100 | LOD selection | SSE по консервативным bounds и error | MEDIUM | HIGH | HIGH | HIGH | HIGH | MUST | 6 |
| T101 | LOD stability | Раздельный hysteresis качества/резидентности | MEDIUM | MEDIUM | NONE | LOW | VERY HIGH | NEXT | 6 |
| T102 | LOD seams | Общая решётка / boundary contract / border locks | LOW | NONE | NONE | NONE | LOW | MUST | 6 |
| T103 | LOD seams | Balanced 2:1 neighbour levels | LOW | LOW | NONE | NONE | MEDIUM | CONDITIONAL | 6 |
| T104 | LOD seams | Transvoxel transition cells | NONE | MEDIUM | NONE | NONE | LOW | CONDITIONAL | 7 |
| T105 | LOD seams | Skirts | NONE | NONE | NONE | NONE | NONE | CONDITIONAL | 7 |
| T106 | LOD transition | Geomorph с установленным correspondence | NONE | NONE | NONE | NONE | MEDIUM | CONDITIONAL | 6 |
| T107 | LOD encoding | POP buffers / precision-ordered primitives | LOW | MEDIUM | HIGH | HIGH | MEDIUM | LATER | 7 |
| T108 | LOD transition | Dither/crossfade переключение | NONE | NONE | NONE | NONE | LOW | CONDITIONAL | 7 |
| T109 | LOD publication | Local atomic parent↔children replacement | LOW | LOW | NONE | NONE | VERY HIGH | MUST | 1 |
| T110 | LOD residency | Pinned validated coarse cover | NONE | LOW | NONE | NONE | VERY HIGH | MUST | 1 |
| T111 | Advanced GPU | Meshlets на обычном graphics pipeline | LOW | MEDIUM | MEDIUM | LOW | MEDIUM | CONDITIONAL | 7 |
| T112 | Advanced GPU | Mesh shaders / task shaders | LOW | VERY HIGH | NONE | LOW | MEDIUM | LATER | 7 |
| T113 | Advanced GPU | GPU-driven hierarchical traversal | VERY HIGH | HIGH | NONE | LOW | HIGH | LATER | 7 |
| T114 | Advanced GPU | Virtualized compressed mesh-cluster pages | MEDIUM | HIGH | VERY HIGH | VERY HIGH | HIGH | LATER | 7 |
| T115 | Advanced GPU | Sparse voxel ray casting / ray-guided streaming | LOW | MEDIUM | VERY HIGH | HIGH | MEDIUM | LATER | 7 |
| T116 | Advanced GPU | Hardware RT для secondary/picking queries | LOW | MEDIUM | LOW | NONE | LOW | LATER | 7 |
| T117 | Materials | Постоянные texture arrays / stable atlases | HIGH | HIGH | MEDIUM | HIGH | HIGH | MUST | 1 |
| T118 | Materials | Offline linear-light mipmaps + anisotropic sampling | NONE | MEDIUM | LOW | HIGH | LOW | MUST | 1 |
| T119 | Materials | Alpha-test coverage-preserving mips | NONE | NONE | NONE | LOW | LOW | NEXT | 1 |
| T120 | Materials | GPU-native texture compression (BC/ASTC/ETC) | NONE | LOW | VERY HIGH | VERY HIGH | LOW | NEXT | 2 |
| T121 | Materials | Virtual texturing / texture-page residency | LOW | MEDIUM | HIGH | VERY HIGH | MEDIUM | LATER | 7 |
| T122 | Materials | Baked local voxel AO | NONE | LOW | NONE | NONE | LOW | NEXT | 3 |
| T123 | Materials | Отдельные opaque/cutout/blend passes | LOW | HIGH | NONE | LOW | MEDIUM | MUST | 1 |
| T124 | Materials | Weighted blended OIT | HIGH | MEDIUM | NONE | NONE | MEDIUM | CONDITIONAL | 7 |
| T125 | Pixel cost | Depth pre-pass только при pixel-bound сцене | NONE | HIGH | NONE | NONE | LOW | CONDITIONAL | 5 |
| T126 | Precision | Reversed-Z float depth + camera-relative positions | NONE | NONE | NONE | NONE | LOW | NEXT | 2 |
| T127 | Views | Обновлять статичные вспомогательные виды по событиям | HIGH | HIGH | NONE | LOW | HIGH | NEXT | 1 |
| T128 | Pixel cost | Temporal upscaling / dynamic resolution | NONE | VERY HIGH | NONE | NONE | MEDIUM | AVOID_BASE | 7 |
| T129 | Maps | 2D tiled map pyramid + parent fallback | HIGH | HIGH | VERY HIGH | HIGH | VERY HIGH | MUST | 2 |
| T130 | Slices | Axis-preserving in-plane coarse pyramids | HIGH | HIGH | VERY HIGH | HIGH | VERY HIGH | NEXT | 6 |
| T131 | Slices | Слой из resident exact brick без CPU remesh | HIGH | HIGH | NONE | LOW | HIGH | CONDITIONAL | 6 |
| T132 | Slices | Локальный meshing boundary при осевом cutaway | HIGH | HIGH | NONE | MEDIUM | HIGH | NEXT | 6 |
| T133 | Tools | Ленивый region/selection и section masks | VERY HIGH | HIGH | HIGH | NONE | HIGH | MUST | 1 |
| T134 | Updates | Chunk deltas и transactional edit journal | HIGH | HIGH | NONE | LOW | HIGH | MUST | 1 |
| T135 | Updates | Координатный seed и стабильный порядок редукции | LOW | LOW | NONE | NONE | LOW | MUST | 1 |
| T136 | Tools | Hierarchical voxel DDA exact picking | HIGH | HIGH | NONE | NONE | MEDIUM | NEXT | 2 |
| T137 | Observability | Stage/queue tracing и текстовый SQL API | NONE | NONE | NONE | NONE | NONE | MUST | 0 |
| T138 | Observability | Асинхронные GPU timestamps по frame_id | NONE | NONE | NONE | NONE | NONE | MUST | 0 |
| T139 | Observability | Bounded flight recorder с reason codes | NONE | NONE | NONE | NONE | NONE | MUST | 0 |
| T140 | Observability | Учёт allocation/copy/churn по байтам | NONE | NONE | NONE | NONE | NONE | MUST | 0 |
| T141 | Offline validation | Cost/error manifests и conservative validation | LOW | LOW | NONE | NONE | MEDIUM | MUST | 0 |
| T142 | Testing | Reference model + property/state-machine tests | NONE | NONE | NONE | NONE | NONE | MUST | 0 |
| T143 | Updates | Свет и biome dependencies отдельно от geometry | HIGH | MEDIUM | NONE | LOW | HIGH | NEXT | 6 |
| T144 | External updates | Snapshot import + conflict-aware write boundary | LOW | LOW | NONE | NONE | HIGH | MUST | 1 |

## A5. Первичные источники и ограничения

Дата обращения15.09.2026. Внешние dev/nightly страницы изменяемы; для повторяемости реализации зависимости должны быть pinned. Ссылки в таблице служат основаниями механизма; оценки применимости — авторский синтез этого отчёта.

<a id="S01"></a>
### S01 — Structura: pinned commit

CODE · 2026 · [Источник](https://github.com/kirimba1024/structura-edit/commit/a302ff6000f1513da89bb8c41d79f4616a9aaa67)

Подтверждает: Зафиксированный объект аудита. Ограничения: Код прочитан; приложение и пользовательский мир не запускались.

<a id="S02"></a>
### S02 — Structura overview_batches.py

CODE · 2026 · [Источник](https://github.com/kirimba1024/structura-edit/blob/a302ff6000f1513da89bb8c41d79f4616a9aaa67/src/structura_edit/overview_batches.py)

Подтверждает: Ключ батча зависит от выбранных тайлов; runtime concatenate и atlas merge. Ограничения: Наличие операции не доказывает величину bottleneck без трассы.

<a id="S03"></a>
### S03 — Structura world-view contract

CODE/DOC · 2026 · [Источник](https://github.com/kirimba1024/structura-edit/blob/a302ff6000f1513da89bb8c41d79f4616a9aaa67/docs/world-view.md)

Подтверждает: HLOD, размеры пакетов, кеши, материал и lifecycle. Ограничения: Контракт проекта, не независимый benchmark.

<a id="S04"></a>
### S04 — Sodium regional renderer

CODE · 2026 · [Источник](https://github.com/CaffeineMC/sodium/blob/dev/common/src/main/java/net/caffeinemc/mods/sodium/client/render/chunk/DefaultChunkRenderer.java)

Подтверждает: Региональные команды, группы направлений, общие индексы. Ограничения: Исследованный blob 18694e782d85011b2574f3c805e62a8e17239e66; dev может измениться.

<a id="S05"></a>
### S05 — Sodium RenderRegion

CODE · 2026 · [Источник](https://github.com/CaffeineMC/sodium/blob/dev/common/src/main/java/net/caffeinemc/mods/sodium/client/render/chunk/region/RenderRegion.java)

Подтверждает: 8×4×8 секций; диапазоны и кеш команд. Ограничения: Размер региона не универсальная рекомендация; blob 8a13506d75badf8943b402903ebc6df228bd6d48.

<a id="S06"></a>
### S06 — Binary Greedy Meshing v2

CODE/BENCH · 2026 read · [Источник](https://github.com/cgerikj/binary-greedy-meshing/blob/master/README.md)

Подтверждает: Битовые маски, quad descriptors, vertex pulling, demo timings. Ограничения: Маска строится вне основного mesher; 8 B descriptor не покрывает все атрибуты Minecraft; blob 2e9bb43181a458bf90fd6845c2ca6ea9a8e508e3.

<a id="S07"></a>
### S07 — 0fps: Meshing in a Minecraft game

AUTHOR/ALGORITHM · 2012 · [Источник](https://0fps.net/2012/06/30/meshing-in-a-minecraft-game/)

Подтверждает: Hidden faces, greedy rectangle merging, worst-case geometry. Ограничения: Анализ простых кубов; не весь resource-pack mesher.

<a id="S08"></a>
### S08 — 0fps: Meshing Minecraft part 2

AUTHOR/BENCH · 2012 · [Источник](https://0fps.net/2012/07/07/meshing-minecraft-part-2/)

Подтверждает: Greedy vs monotone, vertices/triangles and caveats. Ограничения: Исторический JS-тест, не итоговая скорость современного native renderer.

<a id="S09"></a>
### S09 — Sector’s Edge optimisations

ENGINE/BENCH · 2019 · [Источник](https://vercidium.com/blog/voxel-world-optimisations/)

Подтверждает: Run meshing, contiguous arrays, cost of dynamic rebuild. Ограничения: Смешаны несколько оптимизаций; все цифры принадлежат тесту автора.

<a id="S10"></a>
### S10 — Voxel Tools performance

ENGINE/DOC · 2026 read · [Источник](https://voxel-tools.readthedocs.io/en/latest/performance/)

Подтверждает: Mesh deletion stalls, granularity, worker memory and edits. Ограничения: Описанные проблемы относятся к конкретному Godot/backend; не доказательство универсальной медлительности API.

<a id="S11"></a>
### S11 — meshoptimizer

LIBRARY/DOC · 2026 read · [Источник](https://meshoptimizer.org/)

Подтверждает: Ordering, quantization, codecs, simplification, meshlets. Ограничения: Метрики GPU и ошибки приближённые; ограничения материалов и границ.

<a id="S12"></a>
### S12 — Garland–Heckbert QEM

PAPER/AUTHOR · 1997/1998 · [Источник](https://www.cs.cmu.edu/~garland/quadrics/)

Подтверждает: Quadric contractions и вариант с атрибутами. Ограничения: QEM — локальная мера, не строгая image-error bound; исторические скорости не переносим.

<a id="S13"></a>
### S13 — POP for blocky voxels

AUTHOR/IMPLEMENTATION · 2018 · [Источник](https://0fps.net/2018/03/03/a-level-of-detail-method-for-blocky-voxels/)

Подтверждает: Quantized ordered primitives, LOD morph. Ограничения: Универсальная сходимость короткой итерации morph не доказана этим текстом.

<a id="S14"></a>
### S14 — Original POP buffers

PAPER · 2013 · [Источник](https://diglib.eg.org/items/1da73acd-7ab1-4abf-a158-3bb3366b3737)

Подтверждает: Progressive precision; partitioned mesh representation. Ограничения: Не готовый Minecraft editor или out-of-core streamer.

<a id="S15"></a>
### S15 — OGC 3D Tiles

STANDARD · 2019 · [Источник](https://docs.ogc.org/cs/18-053r2/18-053r2.html)

Подтверждает: Hierarchical tiles, ADD/REPLACE, geometricError. Ограничения: Стандарт не гарантирует latency и readiness конкретной реализации.

<a id="S16"></a>
### S16 — Unreal World Partition HLOD

ENGINE/DOC · 2026 read · [Источник](https://dev.epicgames.com/documentation/unreal-engine/world-partition---hierarchical-level-of-detail-in-unreal-engine)

Подтверждает: Merged/simplified/instanced proxies, distant unloaded cells. Ограничения: Нет оснований переносить затраты Unreal в Qt/VTK.

<a id="S17"></a>
### S17 — Unreal World Partition

ENGINE/DOC · 2026 read · [Источник](https://dev.epicgames.com/documentation/unreal-engine/world-partition-in-unreal-engine)

Подтверждает: Streaming sources, grids, preloading destination. Ограничения: Для Structura выбрано перемещение сразу с coarse, не обязательное ожидание teleport.

<a id="S18"></a>
### S18 — Geometry clipmaps GPU Gems 2

PAPER/IMPLEMENTATION · 2005 · [Источник](https://developer.nvidia.com/gpugems/gpugems2/part-i-geometric-complexity/chapter-2-terrain-rendering-using-gpu-based-geometry)

Подтверждает: Nested regular grids, toroidal updates, geomorph. Ограничения: Height fields; не пещеры/навесы; детали hardware-era устарели.

<a id="S19"></a>
### S19 — Geometry clipmaps project

PAPER/AUTHOR · 2004 · [Источник](https://hhoppe.com/proj/geomclipmap/)

Подтверждает: Out-of-core terrain and compression context. Ограничения: Большой пример heightmap не является Minecraft benchmark.

<a id="S20"></a>
### S20 — Continuous distance dependent LOD

PAPER · 2009 · [Источник](https://www.tandfonline.com/doi/abs/10.1080/2151237X.2009.10129287)

Подтверждает: CDLOD regular grids + quadtree. Ограничения: Height field; основание выбора, не проверенный в этом исследовании код.

<a id="S21"></a>
### S21 — Transvoxel

PAPER/REFERENCE · 2010 · [Источник](https://transvoxel.org/)

Подтверждает: Transition cells between scalar-surface resolutions. Ограничения: Не универсальный seam solver для blocky greedy meshes.

<a id="S22"></a>
### S22 — OpenVDB overview

LIBRARY/DOC · 2026 read · [Источник](https://www.openvdb.org/documentation/doxygen/overview.html)

Подтверждает: Sparse hierarchy, uniform tiles, leaf blocks. Ограничения: Grid semantics и topology не равны Minecraft NBT/BlockState model.

<a id="S23"></a>
### S23 — OpenVDB release notes

LIBRARY/RELEASE · 2025–2026 · [Источник](https://www.openvdb.org/documentation/doxygen/changes.html)

Подтверждает: NanoVDB 13: growing GPU construction/morphology support. Ограничения: Неверно считать NanoVDB навсегда только read-only; конкретные операции и device limits проверять.

<a id="S24"></a>
### S24 — GigaVoxels

PAPER/AUTHOR · 2009 · [Источник](https://maverick.inria.fr/Publications/2009/CNLE09/)

Подтверждает: Ray-guided sparse volume streaming. Ограничения: Volume renderer, другой стек и сложность, не drop-in HLOD.

<a id="S25"></a>
### S25 — Sparse Voxel DAGs

PAPER · 2013 · [Источник](https://doi.org/10.1145/2461912.2462024)

Подтверждает: Identical subtree sharing. Ограничения: Выигрыш binary topology, не те же коэффициенты для всех материалов и NBT.

<a id="S26"></a>
### S26 — Editable compressed sparse voxels

PAPER · 2020 · [Источник](https://research.tudelft.nl/en/publications/interactively-modifying-compressed-sparse-voxel-representations)

Подтверждает: HashDAG demonstrates editing compressed topology. Ограничения: Динамические DAG возможны, но намного сложнее обычных dirty bricks.

<a id="S27"></a>
### S27 — Symmetry-aware voxel DAGs

PAPER · 2017 · [Источник](https://jcgt.org/published/0006/02/01/)

Подтверждает: Symmetry compression. Ограничения: Трансформации/атрибуты/обновления повышают стоимость.

<a id="S28"></a>
### S28 — Minecraft cave culling

ENGINE/AUTHOR · 2014 · [Источник](https://tomcc.github.io/2014/08/31/visibility-1.html)

Подтверждает: Face-connectivity summary and graph traversal. Ограничения: Геометрическое отбрасывание не равно FPS; для editor noclip нужны conservative exceptions.

<a id="S29"></a>
### S29 — Cave culling caveats

ENGINE/AUTHOR · 2014 · [Источник](https://tomcc.github.io/2014/08/31/visibility-2.html)

Подтверждает: Ravine counterexample, extra visibility heuristics. Ограничения: Darkness/distance penalties не переносим в точный editor как безопасные.

<a id="S30"></a>
### S30 — Compute culling Vulkan Guide

IMPLEMENTATION · 2026 read · [Источник](https://vkguide.dev/docs/gpudriven/compute_culling/)

Подтверждает: Indirect compaction, frustum and Hi-Z. Ограничения: Учебный previous-depth путь требует доп. защиты при телепорте и удалении occluder.

<a id="S31"></a>
### S31 — Masked Software Occlusion Culling

PAPER/IMPLEMENTATION · 2016 · [Источник](https://www.intel.com/content/www/us/en/developer/articles/technical/masked-software-occlusion-culling.html)

Подтверждает: SIMD CPU hierarchical coverage/depth. Ограничения: x86 workload и library versions; не обязательный выигрыш на всех CPU.

<a id="S32"></a>
### S32 — Fine-grained backface culling

IMPLEMENTATION/BENCH · 2023 · [Источник](https://zeux.io/2023/04/28/triangle-backface-culling/)

Подтверждает: Measured culling cost vs triangle savings. Ограничения: RTX4070Ti kittens; LOD changes benefit; masks may reduce triangles and worsen time.

<a id="S33"></a>
### S33 — Vulkan MDI sample

STANDARD/IMPLEMENTATION · 2026 read · [Источник](https://docs.vulkan.org/samples/latest/samples/performance/multi_draw_indirect/README.html)

Подтверждает: GPU commands and CPU submission reduction. Ограничения: Состояния pipeline всё равно группируются; 1 API call не 1 triangle operation.

<a id="S34"></a>
### S34 — AMD mesh shader best practices

HARDWARE/DOC · 2024 · [Источник](https://gpuopen.com/learn/mesh_shaders/mesh_shaders-optimization_and_best_practices/)

Подтверждает: Cluster size, occupancy, output duplication. Ограничения: Optimal meshlet dimensions hardware-dependent.

<a id="S35"></a>
### S35 — AMD vertex to mesh shaders

HARDWARE/EXAMPLE · 2023-12-19 · [Источник](https://gpuopen.com/learn/mesh_shaders/mesh_shaders-from_vertex_shader_to_mesh_shader/)

Подтверждает: Invocation count vs ordering and meshlets. Ограничения: Invocation reduction not same measured frame speedup.

<a id="S36"></a>
### S36 — AMD meshlet compression

HARDWARE/BENCH · 2024 · [Источник](https://gpuopen.com/learn/mesh_shaders/mesh_shaders-meshlet_compression/)

Подтверждает: Compressed GPU geometry vs shader decode. Ограничения: Extra ALU/registers can lower render performance.

<a id="S37"></a>
### S37 — Nanite content guidance

ENGINE/DOC · 2026 read · [Источник](https://dev.epicgames.com/documentation/unreal-engine/working-with-naniteenabled-content)

Подтверждает: Geometry scale, aggregate foliage, overdraw. Ограничения: Dense leaves do not simplify like a continuous opaque wall.

<a id="S38"></a>
### S38 — Nanite Foliage

ENGINE/DOC · 2026 read · [Источник](https://dev.epicgames.com/documentation/unreal-engine/nanite-foliage)

Подтверждает: Mixed triangle/voxel aggregate direction. Ограничения: Current UE5.8 pipeline; не зрелый переносимый plugin для editor.

<a id="S39"></a>
### S39 — NVIDIA Vulkan dos and donts

HARDWARE/DOC · updated 2025 · [Источник](https://developer.nvidia.com/blog/vulkan-dos-donts/)

Подтверждает: Suballocation, submissions, barriers, memory budget. Ограничения: Vendor guidance; explicit API is not automatically faster.

<a id="S40"></a>
### S40 — VMA virtual allocator

LIBRARY/DOC · 2026 read · [Источник](https://gpuopen-librariesandsdks.github.io/VulkanMemoryAllocator/html/virtual_allocator.html)

Подтверждает: Reusable allocation bookkeeping usable outside Vulkan. Ограничения: Does not allocate actual buffers or solve synchronization.

<a id="S41"></a>
### S41 — Apple resource synchronization

HARDWARE/DOC · 2026 read · [Источник](https://developer.apple.com/documentation/metal/synchronizing-cpu-and-gpu-work)

Подтверждает: Multibuffer resource ownership. Ограничения: More frames consume memory and add latency; UMA still needs synchronization.

<a id="S42"></a>
### S42 — Apple persistent objects

HARDWARE/DOC · 2017 · [Источник](https://developer.apple.com/library/archive/documentation/3DDrawing/Conceptual/MTLBestPracticesGuide/PersistentObjects.html)

Подтверждает: Create/reuse resources and pipelines. Ограничения: Archived guidance; current limits query on device.

<a id="S43"></a>
### S43 — Vulkan pipeline cache sample

IMPLEMENTATION/BENCH · 2026 read · [Источник](https://docs.vulkan.org/samples/latest/samples/performance/pipeline_cache/README.html)

Подтверждает: Cache reduces but does not eliminate compilation spikes. Ограничения: Mali G76 Sponza sample: 24.4 vs50.4ms for sample recreation, not all backends.

<a id="S44"></a>
### S44 — AMD RDNA guide

HARDWARE/DOC · 2026 read · [Источник](https://gpuopen.com/learn/rdna-performance-guide/)

Подтверждает: Allocation, bandwidth, GPU occupancy. Ограничения: Heap/batch suggestions are vendor recommendations, not constants for every platform.

<a id="S45"></a>
### S45 — Intel Xe-LP guide

HARDWARE/DOC · 2026 read · [Источник](https://www.intel.com/content/www/us/en/developer/articles/guide/lp-api-developer-optimization-guide.html)

Подтверждает: Vertex data layout, depth and submission bottlenecks. Ограничения: Applies to Xe-LP; not every recommendation transfers to tile GPUs.

<a id="S46"></a>
### S46 — LZ4

LIBRARY/BENCH · 2026 read · [Источник](https://lz4.org/)

Подтверждает: Fast block compression/decompression. Ограничения: Published corpus throughput not application ingest or frame latency.

<a id="S47"></a>
### S47 — Zstandard

LIBRARY/BENCH · 2026 read · [Источник](https://facebook.github.io/zstd/)

Подтверждает: Ratio/speed tradeoff and dictionaries. Ограничения: Settings and dataset matter; more compression can worsen update latency.

<a id="S48"></a>
### S48 — SQLite vs filesystem

LIBRARY/BENCH · 2017 · [Источник](https://sqlite.org/fasterthanfs.html)

Подтверждает: Small blob access vs individual files. Ограничения: Not comparison to spatial pack files; platform/cold cache matters.

<a id="S49"></a>
### S49 — SQLite WAL

LIBRARY/DOC · 2026 read · [Источник](https://sqlite.org/wal.html)

Подтверждает: Snapshot readers, single writer, checkpoint behavior. Ограничения: WAL/checkpoint and long readers can produce growth or stalls.

<a id="S50"></a>
### S50 — DirectStorage 1.1 release

API/DOC · 2022 · [Источник](https://devblogs.microsoft.com/directx/directstorage-1-1-now-available/)

Подтверждает: GDeflate GPU decompression, CPU fallback. Ограничения: Windows/D3D12 path, not direct benefit for CPU Minecraft parsing.

<a id="S51"></a>
### S51 — DirectStorage sample comparison

API/BENCH · 2022 · [Источник](https://devblogs.microsoft.com/directx/directstorage-1-1-coming-soon/)

Подтверждает: 0.8s GPU vs2.36s CPU optimized demo. Ограничения: Different codecs, not isolated GPU-vs-CPU apples-to-apples; not frametime.

<a id="S52"></a>
### S52 — DirectStorage1.4 Zstd preview

API/PREVIEW · 2026-03-11 · [Источник](https://devblogs.microsoft.com/directx/directstorage-1-4-release-adds-support-for-zstandard/)

Подтверждает: Zstd CPU/GPU support and GACL transform direction. Ограничения: Public preview: not baseline compatibility commitment.

<a id="S53"></a>
### S53 — Metal resource loading

API/DOC · 2026 read · [Источник](https://developer.apple.com/documentation/metal/resource-loading)

Подтверждает: Native asynchronous resource I/O. Ограничения: Platform-specific; benefits only for suitable payload and integration.

<a id="S54"></a>
### S54 — Voxel Tools region stream

ENGINE/DOC · 2026 read · [Источник](https://voxel-tools.readthedocs.io/en/latest/api/VoxelStreamRegionFiles/)

Подтверждает: Spatial grouping and regional compression. Ограничения: Mutex in implementation can limit concurrent throughput.

<a id="S55"></a>
### S55 — OpenVDS fast slices

LIBRARY/DOC · 2026 read · [Источник](https://osdu.pages.opengroup.org/platform/domain-data-mgmt-services/seismic/open-vds/vds/deepdive/deepdive.html)

Подтверждает: Bricked-volume slice read amplification and oriented copies. Ограничения: Volume data not Minecraft state semantics; use idea not mandatory library.

<a id="S56"></a>
### S56 — OpenVDS LOD dimension configuration

LIBRARY/DOC · 2026 read · [Источник](https://osdu.pages.opengroup.org/platform/domain-data-mgmt-services/seismic/open-vds/vds/specification/JSONObjectDescriptions.html)

Подтверждает: forceFullResolutionDimension and create2DLODs. Ограничения: Normal coordinate must stay exact for a true axis slice.

<a id="S57"></a>
### S57 — GDAL raster overviews

LIBRARY/DOC · 2026 read · [Источник](https://gdal.org/en/stable/user/raster_data_model.html)

Подтверждает: Prepared lower-resolution raster images. Ограничения: Does not solve block picking from colors.

<a id="S58"></a>
### S58 — 0fps texture arrays/atlases

AUTHOR/IMPLEMENTATION · 2013 · [Источник](https://0fps.net/2013/07/09/texture-atlases-wrapping-and-mip-mapping/)

Подтверждает: Repeated UVs, atlas mip bleeding, texture arrays. Ограничения: Fixed array dimensions/material grouping; historical WebGL constraints differ.

<a id="S59"></a>
### S59 — Alpha coverage mipmaps

AUTHOR/ALGORITHM · 2026 read · [Источник](https://www.ludicon.com/castano/blog/articles/computing-alpha-mipmaps/)

Подтверждает: Coverage-preserving alpha test mips. Ограничения: Preserves selected threshold coverage approximately, not topology or all views.

<a id="S60"></a>
### S60 — Voxel ambient occlusion

AUTHOR/ALGORITHM · 2013 · [Источник](https://0fps.net/2013/07/03/ambient-occlusion-for-minecraft-like-worlds/)

Подтверждает: Local AO and compatible greedy merges. Ограничения: Not global illumination or relighting of Minecraft.

<a id="S61"></a>
### S61 — Weighted blended OIT

PAPER · 2013 · [Источник](https://www.jcgt.org/published/0002/02/09/)

Подтверждает: Bounded-memory approximate transparency. Ограничения: Not exact sorted alpha or refraction; distant layered glass may differ.

<a id="S62"></a>
### S62 — Depth precision

HARDWARE/ALGORITHM · 2015 · [Источник](https://developer.nvidia.com/blog/visualizing-depth-precision/)

Подтверждает: Reversed-Z float depth and projection precision. Ограничения: API clip-space, depth format and clears/comparisons must match.

<a id="S63"></a>
### S63 — FidelityFX SPD

LIBRARY/IMPLEMENTATION · 2026 read · [Источник](https://gpuopen.com/manuals/fidelityfx_sdk/techniques/single-pass-downsampler/)

Подтверждает: GPU mip construction, dirty rectangles. Ограничения: Hi-Z requires conservative operator and border handling, not average-color filter.

<a id="S64"></a>
### S64 — Morton/LBVH construction

PAPER/IMPLEMENTATION · 2012 · [Источник](https://developer.nvidia.com/blog/thinking-parallel-part-iii-tree-construction-gpu/)

Подтверждает: Morton ordering, flat tree, parallel construction. Ограничения: Construction/refit tradeoff; old GTX690 timings not modern terrain benchmark.

<a id="S65"></a>
### S65 — Optimised voxel DDA

ENGINE/IMPLEMENTATION · 2026 read · [Источник](https://vercidium.com/blog/optimised-voxel-raymarching/)

Подтверждает: Chunk-local ray traversal. Ограничения: Not replacement for accurate model intersection of partial blocks.

<a id="S66"></a>
### S66 — Python concurrency

API/DOC · 2026 read · [Источник](https://docs.python.org/3/library/concurrent.futures.html)

Подтверждает: Jobs and cancellation behavior. Ограничения: Running future is not necessarily cancellable; native threads/process costs remain.

<a id="S67"></a>
### S67 — NumPy runtime configuration

LIBRARY/DOC · 2026 read · [Источник](https://numpy.org/doc/stable/reference/global_state.html)

Подтверждает: Nested BLAS thread pools. Ограничения: Not all NumPy operations parallel; avoid multiplying worker pools.

<a id="S68"></a>
### S68 — Bazel remote caching

BUILD/DOC · 2026 read · [Источник](https://bazel.build/remote/caching)

Подтверждает: Content-addressed inputs/results. Ограничения: Hashes require complete dependencies and deterministic normalization.

<a id="S69"></a>
### S69 — Perfetto Trace Processor

TOOL/DOC · 2026 read · [Источник](https://perfetto.dev/docs/getting-started/command-line-analysis)

Подтверждает: SQL/CLI trace analysis. Ограничения: Trace wall-time is not GPU execution time.

<a id="S70"></a>
### S70 — VTK GPU render timer

API/DOC · 2026 read · [Источник](https://vtk.org/doc/nightly/html/classvtkOpenGLRenderTimer.html)

Подтверждает: Asynchronous GPU timestamp query. Ограничения: Feature/binding availability; do not block on readiness.

<a id="S71"></a>
### S71 — Hypothesis stateful testing

TOOL/DOC · 2026 read · [Источник](https://hypothesis.readthedocs.io/en/latest/stateful.html)

Подтверждает: State-machine property checking and shrinking. Ограничения: Not proof of all implementations/hardware schedules.

<a id="S72"></a>
### S72 — WorldEdit regions

ENGINE/DOC · 2026 read · [Источник](https://worldedit.enginehub.org/en/latest/usage/regions/selections/)

Подтверждает: Region representation separate from operation. Ограничения: Connected selection still reads connected data.

<a id="S73"></a>
### S73 — WorldEdit edit sessions

ENGINE/DOC · 2026 read · [Источник](https://worldedit.enginehub.org/en/latest/api/concepts/edit-sessions/)

Подтверждает: Common mutation/history boundary. Ограничения: Server API not identical to offline writer.

<a id="S74"></a>
### S74 — Structura writer/user contract

CODE/DOC · 2026 · [Источник](https://github.com/kirimba1024/structura-edit/blob/a302ff6000f1513da89bb8c41d79f4616a9aaa67/docs/workbench.md)

Подтверждает: Unknown is not air; patches and backups; no atomic multi-region write. Ограничения: Metadata recheck cannot lock concurrent Minecraft writer.

<a id="S75"></a>
### S75 — Apple OpenGL on Apple silicon

HARDWARE/DOC · 2020 · [Источник](https://developer.apple.com/videos/play/wwdc2020/10631/)

Подтверждает: Legacy OpenGL4.1 portability boundary. Ограничения: Modern Metal capabilities are separate; query actual device.

<a id="S76"></a>
### S76 — Khronos OpenGL buffer storage / MDI XML reference

API/CODE · 2026 read · [Источник](https://github.com/KhronosGroup/OpenGL-Refpages/blob/main/gl4/glBufferStorage.xml)

Подтверждает: Buffer storage core4.4; coherent visibility != resource lifetime. Ограничения: glMultiDrawElementsIndirect.xml проверен отдельно: version support4.3; wiki403 обходили первичным исходником документации.

<a id="S77"></a>
### S77 — Arm Nanite mobile

HARDWARE/DOC · 2026 · [Источник](https://developer.arm.com/community/arm-community-blogs/b/mobile-graphics-and-gaming-blog/posts/mali-and-unreal-engine-s-nanite-enabling-the-future-of-mobile-graphics)

Подтверждает: Tile GPU geometry/overdraw characteristics. Ограничения: Modern device-specific architecture; desktop tactics not universal.

<a id="S78"></a>
### S78 — Region file format

FORMAT/COMMUNITY · historical · [Источник](https://c4k3.github.io/wiki.vg/Region_Files.html)

Подтверждает: Header locations/timestamps and compressed chunk records. Ограничения: Format reference only; not consistent snapshot protocol; modern external chunks/version variants handled by core.

<a id="S79"></a>
### S79 — Khronos glMultiDrawElementsIndirect reference

API/CODE · 2026 read · [Источник](https://github.com/KhronosGroup/OpenGL-Refpages/blob/main/gl4/glMultiDrawElementsIndirect.xml)

Подтверждает: MDI support table4.3 and draw command structure. Ограничения: Extensions могут добавлять поддержку раньше; функция не объединяет стоимость всех primitives в единицу.
