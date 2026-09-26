# Voxel renderer: техническое исследование

Дата исследования: 15 сентября 2026.

## Файлы

- voxel_engine_decision_matrix_ru.xlsx — 150 техник × 44 столбца, 14 листов. Начните с «Навигация» / «Быстрый выбор». Оценки gain — условный потенциал, а не benchmark. На «Веса» можно изменить scoring; в «Матрица» — Applicable и Status. Проверяйте Dependencies до сортировки по score.
- voxel_engine_research_ru.html — самостоятельный отчёт без внешних скриптов/шрифтов. Откройте браузером; в конце есть поиск по 150 карточкам.
- voxel_engine_research_ru.md — полный текстовый вариант.
- data/ — машиночитаемый каталог техник, источников, архитектур и тест-плана.
- verify_voxel_algorithms.py — воспроизводимые структурные тесты; требуется Python 3.10+ и только standard library.
- validation/ — результаты выполненных проверок.

## Повторение проверки

```sh
python verify_voxel_algorithms.py --output validation_repeated
```

Результат: 247 структурных объёмов с фиксированным seed. Сравниваются scalar face extraction, bitset masks и exact greedy coverage для непрозрачных единичных кубов. Не тестируются GPU, AO, прозрачность, неполные блоки, LOD seams или FPS. Чужие published timing benchmarks здесь не воспроизводились.

## Ограничения

Архитектуры и ранжирование — инженерный синтез. Численные профили CPU/GPU зависят от hardware и workload. HIGH confidence не означает гарантированного ускорения. Ссылки на moving branches/latest docs следует фиксировать на commit/version перед реализацией. Показатель score — screening, не прибыль в процентах; корректность и prerequisites выше рейтинга.
