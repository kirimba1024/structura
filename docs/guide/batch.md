## Анализ, экспорт и batch

Analyze: материалы/faces/components/enclosed air, doors/approaches и замкнутые
omitted pockets, а также сводка прежнего geo analyze (размер, этажи, воздушные полости,
семейства материалов, поворот footprint, двери, близость света) с наблюдениями
о связности, геометрической опоре, заполненности, грунтовых материалах и bedrock.
Название, величина и пояснение общие для GUI и JSON warnings; числа и ключи отчёта
сохраняются. Отдельные части, воздух, omitted-клетки и bedrock могут быть намеренными;
анализ не выбирает их удаление. Опора по 26 соседям до нижнего занятого слоя
не симулирует физику Minecraft. Анализ учитывает форму выделения.
Expand/Shrink — общая морфология; Distance — signed Manhattan.
Largest part, Remove small parts и Prepare placement готовят проверяемый preview.
Component filters поддерживают 6/26 соседей, minimum size и maximum parts;
Largest part использует 26, общий spatial report считает 6. Copy placement-ready
заменяет bedrock на cobblestone, сохраняет внутренний воздух/оконные проёмы и
подходы к дверям, убирает наружный воздух; изменения описаны до копирования,
Paste позволяет посмотреть результат перед Apply. Число spatial parts подписано
как соединённые гранями, отдельно от 26-связных structure components.
Copy trimmed сокращает bounds. Cleanup/trim общие с batch. Aesthetic report включает
roof runs, стены, bbox fill, компоненты, материалы, floating/whiskers/cut faces,
среднюю яркость/p10/p90/warm share по цветам загруженных текстур.
`room_count`/`room_sizes` сохраняют прежние имена JSON, но теперь считают только
замкнутый известный воздух с шестью соседями: край выделения и соседняя omitted-клетка
открывают полость. Это совпадает с spatial `enclosedAirVolumes`, не распознаёт комнаты
по назначению; structure components сохраняет 26 соседей, spatial/aesthetics — шесть.
Грунт/terrain profile используют `BlockTraits.ground`, листья и стволы — свои признаки
и доступные теги. Bedrock учитывается отдельно; похожий модовый ID без тега не доказывает
природное происхождение. Остальные water/nether/stone family остаются эвристиками состава.
`light_source_count` учитывает активные известные vanilla-источники, включая lit/level
состояния. `light_coverage` — доля известного воздуха в Euclidean-радиусе 7 блоков
без препятствий; это не Minecraft light level. Поля `connectivity` и
`light_coverage_metric` описывают смысл результата. Полный каталог игровых источников
и неизвестные схемы модового света этим анализом не обещаются.

Selection view в левой форме: вкладка 3D вращает выделение (до 2 097 152 клеток и
131 072 граней, тот же mesher и текстуры, что сцена), удержание кнопки останавливает
вращение, перетаскивание поворачивает. Pause/Play сохраняет остановку после отпускания;
наведение не мешает вращению. Колёсико приближает/отдаляет, положение сохраняется при
переключении вкладок. Смена цели сразу убирает прежнюю модель. Вкладка Six
sides показывает выделение сверху, снизу и с четырёх сторон в ориентации карты, цветом
блоков или семейств материалов. По умолчанию Six sides / Families / Ground;
Envelope, Aura и Cavern выключены. Объёмная морфология считается только по
включению одного из этих слоёв; Ground её не запускает. Готовые 3D и шесть сторон,
а также снятые данные выделения переиспользуются по зависимостям выбранных страниц.
Правка в другом чанке или на другом этаже не включает повторную загрузку. Начальный
расчёт запускается без прежних 120 мс ожидания; последний запрос отменяет устаревший.
Кэш хранит до четырёх наборов шести сторон/слоёв, до 32 MiB плюс текущий показанный
набор, если он сам больше лимита. Возврат к нему не запускает морфологию заново.
Для сущности и предмета стороны выровнены независимо от мировых yaw/pitch.
Карточка содержит 3D / 6 sides; подписи снаружи текстуры добавляют направление
взгляда: Top Y-, Bottom Y+, North Z+, South Z-, East X-, West X+. Исходный NBT не меняется.
Пул общий, ключ сохраняет конкретный NBT: текстуру, вариант и экипировку.
Nearest-копия для текущего размера кэшируется и сохраняется при возврате к тем же
изображениям. Прямое растягивание малого CGImage в SwiftUI отклонено по offscreen-снимку:
оно размывало пиксели. Первый масштаб пока готовится в UI; его отдельный профиль открыт.
Наложения envelope (с контуром), aura, cavern и
тонкая линия по верхней границе ground; сами маски — порт исторического `envelope.py` (сохранён в Git:
`git show 99f1132:docs/recovered-geo/envelope.py`): closing 1,5 и
заполнение полостей в 3D и по слоям, aura 1, адаптивный cavern 3…6,5, земля по
ground markers и сглаженному height field. Маски, уровень земли и радиус совпали
бит-в-бит на 215 структурах canonical; исправлена историческая ошибка: height field
не учитывал margin и опускал aura/cavern под землю. Проекции строятся в фоне, до
16,8 млн блоков (241×250×238 с наложениями — 1,9 с). Клик раскрывает отдельную
проекцию с pan/zoom; двойной клик ставит камеру с той же стороны. Для блока 1³
шесть сторон показывают настоящие текстуры без диагностических слоёв.
View → Study selection раскрывает полную область изучения активной структуры.

```sh
APP=build/package/Structura.app/Contents/MacOS/Structura
"$APP" --batch analyze --input structure.nbt --output analysis.json
"$APP" --batch generate-ground --input structure.nbt --output island.nbt --seed 17 --depth 18 --rim 2 --bulge 3 --soil 3
"$APP" --batch generate-dome --input structure.nbt --output dome.nbt --seed 17 --clearance 3 --glass-layers 2 --glass-gap 1
"$APP" --batch export --input structure.nbt --output house.usdz --allow-loss
"$APP" --batch export --input world --selection 0,60,0:31,90,31 --output house.obj
"$APP" --batch convert --input source.litematic --output house.nbt --region House --allow-loss
"$APP" --batch convert --input old.nbt --output upgraded.nbt --target-data-version 3955
"$APP" --batch components --input structure.nbt --output filtered.nbt --minimum-part 8 --connectivity 26
"$APP" --batch fill --input structure.nbt --output filled.nbt --block stone
"$APP" --batch set-nbt --input house.nbt --output changed.nbt --nbt-path Health --nbt-value 20f
"$APP" --batch recover-draft --input /path/to/checkpoint-bundle --output recovered.nbt
```

Команды: convert/analyze/distance/fill/replace/dilate/erode/export/set-nbt/
recover-draft/prepare/largest/cleanup/trim/components. Вход сохраняется; выход новый.
Правки мира в batch экспортируют выбранную область в структуру; клон мира не создаётся.
World требует --selection x,y,z:x,y,z. --palette/--region выбирают рабочий вариант;
--source-data-version применяется только к convert. --assets/--pack доступны analyze/export;
analyze с паками требует --assets, --pack повторяется до восьми раз. Чужие команде
флаги отклоняются до работы с файлами. --radius относится к dilate/erode,
--from — к replace, --minimum-part/--maximum-parts — к components.
Strict conversion сообщает о
нормализации; --allow-loss принимает указанные потери, неизвестные схемы не угадываются.
Правки самостоятельных структур сохраняют исходный формат. Для legacy-входа выход
имеет расширение .schematic; смена формата выполняется отдельным convert с проверкой потерь.
Analyze пишет JSON с двумя отчётами: `spatial` и `structure` (сводка прежнего analyze).

Export structure сохраняет выделение в выбранный в окне формат структуры; неполная
форма выделения предлагает .nbt. Export 3D model и batch export пишут один файл,
включая выделение только существ в USDZ/OBJ/GLB/STL. VOX требует блоки.
Формат задаёт расширение: USDZ (корень USDC через системный /usr/bin/usdcat, без него
USDA; цвет биома — постоянный scale текстуры, файл проходит usdchecker и рендер
usdrecord), OBJ с `<имя>.mtl` и папкой `<имя>-textures`, GLB, STL (только форма)
и VOX (цветные кубы, без форм блоков и существ). Пробелы в имени OBJ-спутников
заменяются дефисами; чужие файлы, вложенные папки и ссылки в папке текстур
отклоняют замену до записи модели. Допустимы только обычные файлы с точными именами
текстур экспорта и .DS_Store — [границы](../decisions/0081-owned-obj-texture-files.md). Файлы
собираются рядом во временной папке и ставятся на место целиком. OBJ/STL/USDA
пишутся потоком, до 8 млн граней; USDZ и GLB ограничены 512 МиБ. Упрощённые модели
блоков перечисляются после экспорта; batch без --allow-loss отказывает при них и для VOX.
Игровое NBT остаётся в форматах структур. Картинки, пакетные каталоги и прогон
библиотек удалены по решению 29.09; прежний Python-конвейер удалён из рабочей папки 30.09.
