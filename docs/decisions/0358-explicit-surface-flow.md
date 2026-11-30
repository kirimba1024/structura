# 0358 — материал сохраняется после terrain

30.10.2026, RENDER28-01/C. Принято Debug/Release и quick; фиксация следует за проверками.

SurfaceFace хранит SurfaceMaterial из Assets. Цвет tint не выбирает проход,
сторону, cutoff или фильтр. SelectionModel, Preview, CPU-raster и GLB/USD читают
тот же материал. ObjectQuad использует свободные биты существующих 112 байт:
материал, зависимый слой и ссылку на общую текстуру блока. Предмет-блок сохраняет
sampler и анимацию без копии библиотеки и без помещения в atlas без mipmap.
Преобразования held/carried/frame/embed сохраняют эти поля вместе с геометрией.

Одежда villager, leather overlay и trim сохраняют порядок отдельных слоёв;
совпадающие грани не удаляются. PreviewVertex остаётся 48 байт, TerrainQuad — 20.
ObjectModels fingerprint и terrain recipe отделяют новый результат от старого.
Cache проверяет ссылку ObjectQuad на текстуру перед использованием.

Для одновременно видимых карточки и мини-просмотра RenderModel хранит отдельные
неизменяемые vertex/motion buffers; текстуры и очередь остаются общими.
prepareModel использует существующий graphics worker, отмену и finish-gates.
drawModel(handle) возвращает submitted только после commit; чужой renderer не
принимает handle. Прежний revision API сохранён для совместимости. Прозрачный
фон задаётся ModelFrame явно, обычный фон остаётся прежним. Depth повторно
используется максимум для трёх размеров, чтобы две вращающиеся модели не
создавали новую texture при каждом чередовании кадров.

GLB передаёт OPAQUE/MASK/BLEND, cutoff, sidedness и nearest/mip sampler.
Blend с native discard и прежний предел opacity воды запекаются в альфу только
используемой export-текстуры. USD передаёт opacity/threshold и doubleSided;
режим фильтра и зависимый слой сохраняются дополнительными полями. Фактические
фильтрация и coplanar-порядок стороннего USD/GLB viewer не гарантируются самим
форматом. OBJ сообщает ограничение cutoff, стороны, фильтра и порядка слоёв.

Для decorated pot снят final ModelPart render установленного Java 1.21.1:
28 квадов, верх neck на Y=1.24375; entity_solid, cull=true, без mipmap.
Это заменяет прежние 20 граней. Сохраняются обе native стороны top/bottom;
нежелательная сторона отсекается материалом. Sherds следуют native
back/left/right/front. Единственный компактный вход — Assets/NativePot.json,
4 484 байта, повторный эталон рядом не хранится. Java — только инструмент разработки.

Пройдены каталог/соседство B, материал во всех путях C, синтетические
alpha 0/24/26/127/128/255, пот в пяти ракурсах и обратном порядке, защищённые
листва/снег/освещение/Preview/cache, точечный cutoff End Crystal. Проверка
alpha255 при none→hover→selected→none на cow/dragon и plane защищает найденное
отсутствие destinationAlpha blending у отдельного selection pipeline.
Эту двухстрочную правку внёс владелец UI31 по совместной диагностике.

В Debug `86c14e` прошли новые SurfacePolicyRenderingTests, независимые handles
и полный Leaves → Air: preview, Apply, точный remesh, hover, один Undo/Redo.
В `f7a83d` прошли исправленные direct-Metal lighting fixtures и native leaf-plane;
все pixel/alpha/AO/light assertions сохранены. Helper задаёт ту же лицевую сторону,
что реальный renderer; одиночный native leaf имеет шесть граней, общая плоскость
пары — две противоположные. Суммарное число граней пары не фиксируется из-за QuadMerge.
Release `600768` повторил 20 относящихся к B/C selectors в общем наборе:
35 пакетных и 82 теста приложения прошли, один необязательный замер пропущен.
Пять ракурсов pot и обратный порядок прошли для мира и карточки;
handles сохранили разные модели, прозрачный фон и две depth allocations для двух размеров.

Уточнение для 3D-карточки выделения. Строгая native-сторонность скрывала дальнюю
сторону листвы за прозрачными texel ближней. В карточке добавляются обратные грани
с маской соседей по [0092](0092-direct-building-and-stable-inspector.md). Одиночная
листва в terrain и мировом Preview/Apply использует прежние шесть граней.

Сортировка BLEND и depth write остаются этапом D, новые special renderers — E.
Результаты и происхождение native capture: [компактная запись](../../measurements/render-surfaces-2026-10-30.json).
