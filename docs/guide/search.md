## Поиск предметов, грунт и диагностика

Objects → Find → Inventory items ищет сохранённые стеки по ID/словам внутри
контейнеров, оборудования, пассажиров, вложенных старых tags и новых components.
Область — выбранная форма, структура либо 8 чанков от камеры. Include saved player
profiles явно добавляет playerdata/локальный профиль и EnderItems из всех профилей.
До 10 000 ближайших результатов, страницы по 64; общий счётчик не скрывает остаток.
Результат содержит владельца, Count, Slot при наличии и точный путь. Inspect
открывает этот Count/count в Fields; Set сохраняет исходный NBT-тип и остальные
поля, Preview → Apply принимает изменение. Профиль использует отдельный Save player;
его Inventory и EnderItems выбираются в полном редакторе. Поиск не читает world
при Open/M/zoom/pan. Стек распознаётся по namespaced id и положительному целому
Count/count; иной способ хранения мода требует typed NBT или адаптера.

Blocks → Terrain cleanup даёт Remove ground / Remove foliage. Keep/Remove
выбираются из каталога материалов с поиском; Keep выигрывает у Remove, block NBT защищён. Высоты мировые при
известном origin, иначе локальные. Material layers заменяет/стирает только выбранные
материалы в явном диапазоне Y и выбранной форме, сохраняя block NBT и позиции
существ. Мир получает preview и один Undo; virtual copy меняется отдельно от мира.

World → Inspect crash report принимает UTF-8 текст до 1 MiB. Поддержаны явные
`Entity's Exact location`, `Entity's Block location`, `Block location`, `Block`,
`Location` с XYZ и необязательным `World:`; dimension, entity/block ID и UUID
прикрепляются к своему разделу отчёта. Другие числа не выдаются за координаты.
До 256 находок с исходным фрагментом. Go to/Inspect доступны при совпавшем измерении
либо явно выбранном Use current dimension. Inspect проверяет текущий ID/UUID,
не выбирает случайную сущность с теми же координатами. Дальше доступны обычные
Export structure, редактор NBT, Preview, Apply, Save. Совпадение с отчётом не
считается доказательством причины сбоя и не запускает автоматическое удаление.
