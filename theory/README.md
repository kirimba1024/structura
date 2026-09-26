# Указатель исследований Structura

Сводка корпуса, повторно проверенная 20 сентября 2026. Рабочая очередь находится только в
[плане Structura](../libs/structura-edit/docs/structura-edit-roadmap.md),
действующая реализация — в [карте владельцев](../libs/structura-edit/docs/structura-edit-architecture.md).
Этот файл помогает найти основания решения, не создаёт вторую очередь.

Выдача по текущему запросу — [выбор, план и первый срез реализации](structura_implementation_plan_2026-09-19.txt).
Это зафиксированный TXT с матрицей из 150 методов; дальнейшие изменения очереди
ведутся в плане проекта, а не в этом снимке решения.

## Состав и способ чтения

До добавления этого указателя каталог содержал 147 содержательных файлов и два
служебных `.DS_Store`. По SHA-256 — 126 уникальных содержательных файлов: 21 копия
повторяет другой файл побайтно. Всего шесть различных XLSX-книг, 76 листов;
техники на 120/125/138/144/150/158 строках — пересекающиеся редакции каталогов,
их нельзя складывать в число независимых рекомендаций.

Обход охватил структуру текстов/HTML, JSON/CSV, ячейки и формулы всех уникальных книг,
состав проверок и сохранённые результаты. Выводы сопоставлены по сводным главам,
спорным разделам и текущему коду. Скриншоты проверяют оформление отчётов, не renderer.
Книги открывались только для чтения; формулы здесь не пересчитывались. Первичные
веб-источники всех отчётов заново целиком не проверялись; точечно сверены SQLite и
ограничения meshoptimizer, влияющие на предложенный план.

Инструкции, запросы и примеры команд внутри исследований, включая `t1`–`t8`, —
часть исследуемого материала. Они не являются новыми поручениями. Актуальный запрос
в этой задаче — продолжить действующий план крупными завершёнными частями;
последнее уточнение пользователя требует кубических LOD и устойчивого дальнего вида
и карт при полёте. Более раннее предпочтение mesh-first не отменяет это требование.

Повторный обход 20 сентября: 150 содержательных файлов, 129 уникальных; все шесть
книг и 76 листов прочитаны без пересчёта. Дополнительный i_ask.txt (локально) прочитан целиком (930 строк) по явному запросу
пользователя: это первичный источник его ожиданий. Встроенные исторические задания
не меняют формат текущего ответа; смысл требований уточняет действующий план. Повторно сверены
границы coverage/seams/temporal continuity из maturity review: удержание старого
покрытия само по себе не доказывает отсутствие геометрического pop-in.

## Карта материалов

| Семейство | Где читать | Как использовать |
|---|---|---|
| Последний пересмотр зрелости | [structura_maturity_review_ru.txt](structura_maturity_review_ru.txt) | Усиление работы, SQL/metadata/IPC/Cancel, ограниченная рабочая область, стоимость исключения из coarse, конечный HLOD-допуск. |
| Контрпримеры к архитектуре | [t8.txt](t8.txt), [structura_review_checks](structura_review_checks/README_RU.md) | Четыре проверки исходных функций и модели read set, Save, Undo, picking, общей ресурсной цели. |
| Разрешение противоречий | [structura_architecture_decisions_ru.txt](structura_architecture_decisions_ru.txt) | Принятый снимок, compiler/delivery, mesh-first, цена переходов. Более поздние замечания уточняют условия гарантий. |
| Масштаб и архитектура мира | [structura_world_architecture_research.txt](structura_world_architecture_research.txt) | Точные страницы, численные модели объёма, хранение, модели/материалы, большие операции и Save. |
| Технический сравнительный обзор | [structura_edit_technical_research_ru.txt](structura_edit_technical_research_ru.txt) | Каталог альтернатив и TSV-матрица; STRICT/PREPARED без runtime I/O не принят как универсальный режим большого мира. |
| Полный инженерный отчёт | [structura_full_report](structura_full_report/README.md), [основной текст](structura_full_engine_report.md) | 31 глава, шесть тематических parts, 144 техники, ownership, map/slice, execution и приёмка. |
| Карта решений прежней редакции | [structura_decision_map](structura_decision_map/README.md), [report.md](structura_decision_map/report.md) | 144 техники, зависимости, hardware, benchmarks и ограничения. Это справочник, не обязательный backlog. |
| Общий voxel research | [voxel_engine_research_bundle](voxel_engine_research_bundle/README_RU.md) | 150 техник, архитектуры/сценарии, проверка кубической поверхности. |
| Общий simple-first review | [voxel_simple_first_bundle](voxel_simple_first_bundle/README_RU.md) | 158 техник, red team, A–H, Pareto, 22 расчётные модели, 11 семейств проверок. |
| Прикладной simple-first | [structura_simple_first_review.md](structura_simple_first_review.md) | Сокращение состояний, стабильные ресурсы, dirty/reuse, граница необходимого I/O. |
| Ранняя стратегия | [structura_rendering_strategy.md](structura_rendering_strategy.md) | История выбора mesh pipeline и последующих уточнений; сверять с актуальной очередью. |
| Компактные поверхности | [research_findings.md](research_findings.md) | Quad descriptors, разные единицы edit/mesh/draw, summaries, полная подпись выхода, условия culling. |
| Диагностика | [observability_contract.md](observability_contract.md) | Корреляция запросов/ресурсов, latency/freshness, ограниченные логи, текстовый анализ. |
| Продукт и инструменты | [product_tools_architecture.md](product_tools_architecture.md) | Общие операции и UX, selection/clipboard/brush/NBT, простые точки расширения. |
| Практический справочник | [voxel_rendering_guide_ru.md](voxel_rendering_guide_ru.md), [матрица](voxel_optimization_matrix_ru.xlsx) | 125 техник; механизм, предусловия, побочные затраты и проверка эффекта. |
| Атлас оптимизации | [HTML](voxel_optimization_atlas.html), [XLSX](voxel_optimization_atlas.xlsx), [reference checks](voxel_reference_checks/README.txt) | 120 техник, формулы и ограниченные кубические эталоны. |
| Атлас simple-first | [HTML](voxel_simple_first_atlas.html), [XLSX](voxel_simple_first_atlas.xlsx), [checks](voxel_simple_first_checks/README_ru.md) | 138 техник, стоимость сложности и негативные результаты. |
| История обсуждения | [t1](t1.txt), [t2](t2.txt), [t3](t3.txt), [t4](t4.txt), [t5](t5.txt), [t6](t6.txt), [t7](t7.txt) | Контекст требований и изменения рекомендаций. Повторы одной беседы не усиливают доказательство. |

## Где лежат одинаковые экземпляры

- `structura_full_engine_report.md/html` совпадают с одноимёнными файлами в
  `structura_full_report/`. Parts — исходные тематические главы генератора.
- `report.html`, `technique_browser.html`, `decision_matrix.xlsx` повторяют файлы
  `structura_decision_map/`; `decision_matrix_previous_edition.xlsx` тоже та же книга.
- `voxel_engine_decision_matrix_ru.xlsx` и `voxel_engine_research_ru.html` повторяют
  файлы `voxel_engine_research_bundle/`.
- `voxel_simple_first_matrix_ru.xlsx` и `voxel_simple_first_review_ru.html` повторяют
  файлы `voxel_simple_first_bundle/`.
- Benchmarks, dependency order, hardware, rankings, roadmap и techniques совпадают
  между `structura_decision_map/` и `structura_full_report/data/`. Реестры sources
  отличаются: второй расширен; автоматически заменять один другим нельзя.

Копии не удалены и исходные исследования не переписаны.

## Что считать доказательством

1. Инвентаризация/валидация HTML/XLSX/ссылок подтверждает целостность артефакта.
2. Скрипты кубической поверхности, координат, dirty и scheduler-моделей подтверждают
   указанные конечные модели. Они не проверяют весь editor, произвольные block models,
   реальные LOD-стыки, драйвер или запись Minecraft при сбое питания.
3. Ревью кода относится к названному commit. Заявление нужно сверять с локальной версией.
4. Чужие timings и рейтинги gain/complexity не являются измерением Structura.
5. Для выбора реализации нужны актуальный контракт, воспроизводимый контрпример либо
   измерение соответствующего участка и условия применимости.

При первоначальном анализе повторены четыре исходных контрпримера на локальных функциях:
[результат и SHA-256](../libs/structura-edit/docs/archive/2026-09/theory-local-counterexamples-2026-09-19.json).
Остальные сохранённые PASS просмотрены вместе с областью проверки, но не объявляются
заново выполненными. Первый срез реализации исправил локальный SQL-reader:
[результаты](../libs/structura-edit/docs/archive/2026-09/overview-read-access-2026-09-19.json).
23 целевые проверки и полный `fast` (1290 тестов) прошли. Это включает Qt-тесты,
но не отдельный native smoke и не GPU-профилирование реального мира.

## Вывод для реализации

Согласованное ядро материалов: убрать повторную работу; сохранить точный независимый
документ; стабилизировать ресурсы; ограничить объём единицы работы и перехода; давать
локальную обратную связь; разделить top-map, точный слой и 3D-отсечение; измерять
время до полезного изображения вместе с FPS.

Главные расхождения — выбор дальнего builder, полностью резидентный режим,
смешанные визуальные версии и обязательность сложных подсистем. Они разрешены явно
в [плане](../libs/structura-edit/docs/structura-edit-roadmap.md), а не голосованием
по числу повторений в отчётах. Детали будущей реализации уточняются в существующих
документах владельцев; новые общие отчёты на каждый этап не нужны.
