Эталонные проверки к атласу оптимизации воксельного мира
Дата: 2026-09-15

ЗАПУСК
Python 3.10 или новее, только стандартная библиотека.
Распакуйте архив и выполните:
  python voxel_reference_checks.py --json results.json
Не используйте python -O: проверки используют assert.

СОСТАВ
voxel_reference_checks.py — исполняемая собственная эталонная реализация.
test_results.json — фактический результат выполненных проверок.
calculator_validation.json — 19 независимо пересчитанных default outputs XLSX.
README.txt — этот файл.

ЧТО ПРОВЕРЯЕТСЯ
1. Scalar exposed faces и bitwise exposed faces совпадают с учетом материалов
   и одноклеточного halo. X-bitline вариант рассчитан на n <= 62.
2. Greedy rectangles при разложении точно дают те же unit faces без overlap.
3. Исчерпывающие 3^8 конфигурации interior 2x2x2; 400 seeded random volumes;
   solid, checkerboard и completely occluded canonical cases.
4. 1 000 случайных линий с длинами вокруг границ 64-bit слов — перенос
   соседнего бита, включая внешний halo.
5. Packed component-wise max восьми 4-bit channels: 12 048 сравнений
   со скалярным эталоном. Это не проверка полного распространения света.
6. Контрпример неассоциативности mode-of-modes без ничьих.
7. Для 32 896 пар 0 <= lo <= hi <= 255:
   первый k с (lo >> k) == (hi >> k) равен bit_length(lo XOR hi).
   Это проверка конкретного helper, не всех POP buffers.
8. Аналитические counts solid/checkerboard при n=32.

ПРЕДЕЛЫ
Это НЕ запуск binary-greedy-meshing, Sodium, Voxy, Distant Horizons или
другого production renderer. Не выполнялись GPU benchmarks, driver tests
или визуальная проверка LOD seams.
Модель: только полные непрозрачные кубы. Не проверены arbitrary AO/light
interpolation, прозрачность, жидкости, partial block models.
Многословные проверки охватывают 1D carry; интеграцию в произвольный 3D
layout проверяйте отдельно.
Время Python-теста не является производительностью meshing на вашем CPU.
Успешный тест доказывает охваченные конечные случаи, не универсальную
корректность любой реализации. Обобщающие доказательства приведены в
листе «Математика» атласа с условиями применимости.

КАЛЬКУЛЯТОР
JSON фиксирует независимые арифметические проверки текущих defaults.
Для его сверки с измененными inputs нужен новый расчет. Формула очереди
отделяет lambda > mu от равенства: равенство не дает запаса, но не во всех
детерминированных случаях означает расходимость.
