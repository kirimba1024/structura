# Structura: локальная текстовая диагностика

Статус: проект контракта, не внедрённая подсистема. Запросы и команды ниже — предлагаемый API.

## Цель

Получать из одного набора данных время этапов, ожидания, историю действий, причины непринятия результатов, состояние ресурсов и подтверждения нарушений инвариантов. Основной потребитель — Python/CLI и ИИ, не графический dashboard.

Диагностика не управляет качеством LOD и не меняет политику планировщика. Она наблюдает. Сбой диагностики не откатывает редактирование и не блокирует кадр.

## Наблюдения по существующему коду

Проверены `src/structura_edit/action_log.py` и `task_runner.py` через GitHub.

ActionLog уже пишет JSONL в отдельном потоке, использует ограниченную очередь и RotatingFileHandler; записывает начало, результат и длительность верхнеуровневых действий. Нужно расширять эту основу, а не создавать конкурирующий журнал пользовательских действий.

TaskRunner уже выдаёт task_id и работает с audit. Идентификатор audit-записи и task_id пока создаются раздельно: нужна явная связь, а не сопоставление по соседним timestamp. Статус завершения верхнеуровневой задачи не заменяет событие появления ресурса в draw-плане.

## Выбранные инструменты

- Журнал: существующий ActionLog и Python logging, ограниченные структурированные записи JSONL.
- Трассы Python: адаптер VizTracer в sparse-режиме, только размеченные этапы. Не включать запись каждой функции и её аргументов по умолчанию.
- Формат обмена трассой: совместимый Chrome Trace Event JSON; анализ — Perfetto Trace Processor через Python/SQL/CLI. Perfetto UI необязателен.
- GPU: адаптер асинхронных таймеров доступного backend; для VTK/OpenGL кандидат vtkOpenGLRenderTimer. Проверка IsSupported в действующем контексте обязательна.
- Неизвестные горячие функции: py-spy по запросу. Это статистическое профилирование, не точный журнал каждого вызова. Native-поддержка и разрешения зависят от платформы.
- Аварии: стандартный faulthandler в каждом процессе, отдельный заранее открытый файл.
- Не нужны обязательные Collector, Prometheus, Grafana, сетевой сервер, облачная телеметрия или новая СУБД в приложении. OpenTelemetry можно добавить через экспортёр при появлении реального требования.

Версии инструментов фиксируются в dev-зависимостях. Trace Processor и его бинарник подготавливаются заранее: первая загрузка диагностического инструмента не должна происходить посреди замера.

## Границы модулей

Логические обязанности можно распределить на несколько существующих/новых файлов, без отдельного framework:

1. `telemetry.py`: ObservationContext, stage/event/counter, перечень имён, no-op режим.
2. `action_log.py`: запись, ротация, ограничение размеров и сообщение о потере логов; сохраняет текущую роль журнала.
3. `trace_capture.py`: адаптер VizTracer, границы захвата, контроль полноты; backend GPU-замеров остаётся рядом с renderer.
4. `diagnostics.py`: чтение сохранённых файлов, SQL-запросы Perfetto, отчёты, CLI, экспорт incident bundle.

Бизнес-код не импортирует Perfetto, не пишет SQL диагностики и не сериализует JSON в каждой функции. Нельзя превращать telemetry в event bus, от которого зависит работа редактора.

## Контекст и идентичность

Общие поля, применимые по ситуации:

- schema_version, run_id;
- producer_instance_id, pid, tid, local_sequence;
- action_id, task_id, span_id;
- view_id, view_instance_id, view_epoch;
- snapshot_id / content_version;
- resource_key;
- request_id (потребность конкретного вида) и load_id (разделяемая работа загрузки).

Один load_id может обслуживать несколько request_id. Связи записываются явно: нельзя приписывать всю общую загрузку только первому окну или считать её несколько раз глобально.

Обновление эпохи вида не делает неизменный ресурс автоматически устаревшим. В диагностику попадает фактический результат проверки: reused, cached_not_visible, cancelled, obsolete_content, wrong_document, wrong_view_instance, failed.

Не вкладывать координаты и UUID в имена метрик/этапов: имя постоянно, идентификаторы — атрибуты ограниченной трассы. Иначе число временных рядов растёт вместе с миром.

## Словарь основных этапов

UI/document:
`input.dispatch`, `view.select`, `edit.prepare`, `edit.validate`, `edit.commit`, `history.write`, `save.prepare`, `save.install`.

Ресурсы:
`cache.lookup`, `cache.read`, `cache.decode`, `packet.validate`, `packet.prepare`, `ipc.encode`, `ipc.send`, `ipc.decode`.

Геометрия:
`mesh.build`, `hlod.build`, `map.build`, `slice.build`, `dependency.propagate`.

Renderer:
`render.plan`, `render.install`, `render.submit`, `render.retire`; отдельно измеренные `gpu.*` проходы.

Ожидания:
`wait.admission`, `wait.worker`, `wait.dependency`, `wait.install`, `wait.publication`.

Имена — контракт смысла операции, а не имя текущей Python-функции. Рефакторинг helper-функций не переименовывает историческую метрику.

## Жизненный цикл запроса

События:

`demand.created -> load.bound -> job.enqueued -> worker.started -> resource.ready -> resource.installed -> coverage.published -> frame.submitted`.

При наличии измеримого presentation-сигнала он записывается отдельно с точной семантикой. Последний не называется физическим моментом появления пикселя на мониторе.

Каждый переход включает ключи связей и, при задержке, машинный reason_code: dependency, memory_reservation, worker_capacity, upload_capacity, incompatible_version и т.п.

Ни один долгий async-запрос не представляется синхронным span, висящим на GUI-thread. На нём лежат только реально выполнявшиеся этапы; длительный запрос — async track/связь событий. Вложенные duration-события одного thread должны иметь корректную вложенность.

## Семантика времени

1. CPU-timeline: monotonic/performance clock в ns; общий идентифицированный clock domain процессов на одном хосте. Часы разных библиотек нормализуются явно, проверяются маркерами калибровки.
2. UTC — удобная отметка начала запуска и событий пользователя, не источник расчёта длительностей.
3. Wall duration включает ожидание и вытеснение потока. Это не чистый расход CPU.
4. thread_time_ns, где доступно, измеряет CPU вызывающего потока. Работа дополнительных native-потоков не попадает туда автоматически. process_time_ns включает все потоки процесса и не годится для точного распределения перекрывающихся задач без дополнительных данных.
5. GPU имеет отдельный clock domain. Без калибровки хранить измеренную длительность и соответствующий frame_id, а не рисовать её с выдуманной CPU timestamp.
6. Внутри JSON-трассы соблюдать единицы конкретного формата (Trace Event обычно us), Perfetto slice timestamps/durations — ns. Конверсия принадлежит адаптеру.

Не складывать inclusive span родителя с его детьми. Не складывать параллельные задачи, выдавая результат за задержку пользователя. Self-time — время вне размеченных дочерних этапов, не автоматически чистый CPU time.

## GPU и кадры

Измерять раздельно:

- время CPU-обработки кадра;
- CPU-время вызова установки данных/Render;
- GPU-время выполненных команд;
- промежуток между событиями кадра;
- задержку event loop;
- время от изменения цели до первого кадра с покрытием и до требуемых деталей.

GPU-запросы опрашиваются позже и только на готовность, без glFinish и ожидания результата. Ограниченный пул query-slots хранит исходный frame_id. Если слот занят, измерение пропускается с учётом пропуска, а не блокирует кадр. Последнее готовое значение нельзя записывать как свежее для каждого нового кадра.

Неподдерживаемый GPU timer — null + capability reason, не 0 ms.

Qt frameSwapped, если доступен в выбранном widget/backend, означает событие возвращения из swap/composition согласно Qt, а не доказанный scanout монитора. Во время нормального on-demand idle длинный промежуток между кадрами не является автоматически фризом. В отчёте отделять active-navigation от idle.

## Метрики качества обслуживания

Плавность и полезность:
- frame interval/CPU frame/GPU frame: count, p50, p95, p99, max;
- UI heartbeat lateness в активном режиме;
- intent-to-first-coverage и intent-to-target-detail;
- map/slice/preview имеют отдельные view-категории;
- pending age и superseded requests (их нельзя исключать так, чтобы отменами искусственно улучшать latency).

Качество/свежесть:
- число видимых coarse/exact узлов;
- возраст fallback и производной версии после edit;
- часть видимого запроса, не достигшая целевой детализации; явно указать способ взвешивания — узлы/тайлы/оценка площади, не выдавать его за pixel-perfect качество;
- число отсутствующих областей из плана покрытия;
- совместимость ресурса с document/view/slice.

Нагрузка:
- bytes read, decoded, uploaded, copied (только в известных точках, с полнотой покрытия);
- hit/miss в каждом уровне кеша; logical read не равен физическому чтению SSD;
- meshes/ancestors rebuilt, reused outputs;
- queued/inflight bytes и jobs, oldest age;
- visible/fallback/staging/retired/reserved bytes;
- RSS отдельно от логических bytes allocator, driver memory только при наличии достоверного счётчика.

Один быстрый cache lookup не означает быструю видимую детализацию. Конечная latency завершается появлением соответствующего пакета в кадре, а не завершением worker.

## Анализ интервала

Запрос задаёт полуоткрытый интервал [a,b) относительно начала запуска. Для span [s,e) его wall-overlap:

`max(0, min(e,b) - max(s,a))`.

Для графика занятости одного track считать объединение интервалов. Для суммы worker-work можно суммировать по потокам, но подписывать worker-ms; результат может превышать wall-ms интервала.

Процентили длительности считаются по завершённым вызовам выбранной когорты, а интервалы на границе и незавершённые запросы выдаются отдельно. Не вычислять точные p99 по средним и не усреднять p99 нескольких окон. Histogram-оценка должна сообщать её разрешение.

Отчёт не объявляет bottleneck только по наибольшему SUM(dur). Он отделяет измеренный путь ожидания, занятость GUI, недостающие данные и гипотезу о конкуренции за ресурсы.

## Текстовый API

Предлагаемый интерфейс анализа файлов:

- `summary(run, start, end, view=None)`;
- `stages(run, interval, group_by, sort, limit)`;
- `timeline(run, interval, filters, limit, cursor)`;
- `explain_request(run, request_id)`;
- `inspect_resource(run, resource_key, at_time)`;
- `compare(before, after, scenario)`;
- `export_incident(run, bookmark, context)`.

CLI вызывает эти же функции. Формат JSON/CSV/Markdown; HTTP-server не требуется. Для автоматического подключения инструментов позже можно сделать тонкий RPC/MCP-адаптер, не менять сбор метрик.

Каждый ответ содержит schema_version, run_id, interval_ns, capture_mode, data_quality, evidence_ids, rows/summary, truncated и cursor. Недоступное поле — null с причиной. Сначала summary и top-K; сырые события извлекаются только нужного интервала.

Perfetto SQL остаётся стандартным низкоуровневым входом. Проектные запросы хранятся в репозитории, а не заново придумываются ИИ при каждом баге.

## Сбор без собственного фриза

Обычный режим: действия, ошибки, ключевые счётчики и ограниченная недавняя история. Detailed capture: выбранные фазовые spans и GPU-pass timing. Sampling: отдельный диагностический запуск py-spy по необходимости.

В VizTracer log_sparse не включает автоматическую запись всех функций. Размер circular buffer измеряется в числе событий, поэтому ограничивать также размер атрибутов. Фактический охват по времени записывается явно: N событий не гарантируют последние 30 секунд при любом потоке.

На горячем пути не сериализовать NBT, массивы, repr всего документа, traceback каждого успешного вызова. Записывать скалярные поля/идентификаторы; payload должен быть независимым от последующего изменения исходных объектов.

ActionLog/logging используют неблокирующий producer и ограниченную очередь. Политика overflow учитывает discarded/overwritten records и максимальную заполненность. Нельзя обещать одновременно ограниченную память, неблокирование и безусловное сохранение бесконечного потока.

Не подключать лог multiprocessing.Queue к тому же QueueHandler/Queue, иначе возможна рекурсия/взаимоблокировка. Не направлять diagnostics SQLite в основной writer мира. Экспорт, сжатие и SQL-анализ — вне GUI; учитывать, что Python-thread всё равно может конкурировать за GIL. Не запускать тяжёлый экспорт на каждом длинном кадре.

Сбой writer приводит к видимому diagnostics status и потере только диагностических данных. Многократные одинаковые события агрегируются; исходные примеры и счётчик сохраняются. В лог не сбрасывается ошибка логирования рекурсивно.

## Журнал инцидента и приватность

В существующую команду/панель журнала добавить «Отметить проблему» и «Экспорт диагностики»; не нужен отдельный dashboard.

Incident bundle:
- manifest.json: версии, backend, разрешение, профиль, clock domains, источники измерений;
- actions/events JSONL;
- релевантный ограниченный trace segment;
- summary.json и summary.md;
- ошибки и faulthandler-файлы;
- repro metadata: seed, view/selection spec, идентификаторы входных версий.

Это не журнал Undo/сохранения мира. Утрата телеметрии не должна терять правки.

По умолчанию не экспортировать абсолютные пути с именем пользователя, весь NBT, содержимое сундуков, тексты/названия сущностей, ключи/скрипты и локальные переменные stack. В исходном ActionLog path/source и values уже могут попадать в запись: нужен явный фильтр экспорта и allowlist полей.

Без точной входной версии мира и ресурсов полный replay не гарантируется. Опциональная repro-fixture собирается отдельно и только с согласием пользователя. Журнал таймингов — свидетельство порядка и состояния, не полная копия мира.

Faulthandler поддерживает ограниченные аварийные traceback, но кольцо несохранённой трассы может потеряться при kill/power loss. В отчёте отмечается clean_shutdown и полнота.

## Приёмка

Функциональные тесты с поддельными часами и исполнителем:
- контекст проходит через IPC; restart процесса не склеивает разные jobs;
- ошибка/отмена закрывает этап с правильным outcome;
- async spans не становятся вложенными GUI duration;
- интервал, пересечение и self-time считаются правильно;
- поздний GPU-result относится к исходному кадру;
- buffer overflow/disk-full не блокируют GUI и отражены в data_quality;
- stale result rejection отличается от stale result publication;
- telemetry off/on сохраняет итог документа и детерминированный Desired; порядок доставки может измениться от накладных расходов;
- fixtures реально импортируются закреплённой версией Perfetto, SQL выдаёт ожидаемые строки;
- экспорт фильтрует чувствительные поля.

Один фиксированный набор производительных сценариев: flight, teleport, быстрый zoom, сдвиг среза, огромный preview/edit, внешний пакет обновлений. Сохранять условия холодного/тёплого кеша по уровням; новый run_id не очищает OS page cache.

Отдельно измерять накладные расходы telemetry off / normal / capture. Нулевой overhead не обещается. Временные пороги валидировать на целевом железе; не делать flaky CI-тест sleep-based на загруженном runner.

## Проверено и не проверено в этом исследовании

- Исходники ActionLog и TaskRunner прочитаны.
- Документация Perfetto, VizTracer, VTK, Python logging/time/faulthandler, Qt и py-spy изучена.
- В локальной среде VTK 9.6.2 проверено наличие Python-методов vtkOpenGLRenderTimer Start/Stop/Ready/GetElapsedNanoseconds.
- В той же среде vtkRenderTimerLog имеет FrameReady, но не предоставляет PopFirstReadyFrame через Python-обёртку. Поэтому нельзя обещать прямое копирование C++-примера этой API в Python.
- Работа GPU timer в реальном контексте, полный импорт трассы Perfetto и накладные расходы в Structura здесь не измерялись.
- Попытка установить Perfetto/VizTracer для интеграционной проверки не удалась: среда выполнения не смогла разрешить адрес PyPI. Это ограничение проверки, не вывод о библиотеках.

## Первичные источники

- Perfetto Python API: https://perfetto.dev/docs/analysis/trace-processor-python
- Chrome Trace Event import и вложенность: https://perfetto.dev/docs/getting-started/other-formats
- Perfetto для coding agents: https://perfetto.dev/docs/getting-started/using-ai
- Clock domains: https://perfetto.dev/docs/concepts/clock-sync
- VizTracer sparse: https://viztracer.readthedocs.io/en/latest/filter.html
- VizTracer custom events: https://viztracer.readthedocs.io/en/latest/custom_event_intro.html
- VizTracer buffer/API: https://viztracer.readthedocs.io/en/latest/viztracer.html
- Python time: https://docs.python.org/3/library/time.html
- Logging QueueHandler: https://docs.python.org/3/library/logging.handlers.html
- faulthandler: https://docs.python.org/3/library/faulthandler.html
- VTK GPU timer: https://vtk.org/doc/nightly/html/classvtkOpenGLRenderTimer.html
- VTK timer log: https://vtk.org/doc/nightly/html/classvtkRenderTimerLog.html
- Qt presentation semantics: https://doc.qt.io/qt-6/qopenglwidget.html
- py-spy source: https://github.com/benfred/py-spy/blob/master/README.md
- OpenTelemetry correlation: https://opentelemetry.io/docs/specs/otel/logs/
- Structura ActionLog: https://github.com/kirimba1024/structura-edit/blob/main/src/structura_edit/action_log.py
- Structura TaskRunner: https://github.com/kirimba1024/structura-edit/blob/main/src/structura_edit/task_runner.py
