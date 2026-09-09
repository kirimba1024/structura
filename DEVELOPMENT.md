# Быстрый старт разработки

Команды выполнять из корня `structura`. Правила — [AGENTS.md](AGENTS.md).
`libs/structura-core`, `libs/structura-render`, `libs/structura-edit` — отдельные Git-репозитории.
Каноны интерфейса — [UI.md](UI.md); прочитать перед изменением GUI.
Сначала проверить `git status --short` в корне и затронутых библиотеках: там может идти другая работа.
Не обновлять submodules и не сбрасывать изменения вслепую.

## Окружение и запуск

Использовать готовую `.venv-edit` для редактора, Qt/VTK и тестов; `.venv` — для инструментов workspace.
Запускать через явный Python, активация окружения не нужна:

```bash
.venv-edit/bin/python -m structura_edit
.venv-edit/bin/python -m structura_edit libs/structura-render/src/structura_render/data/examples/demo.nbt
.venv-edit/bin/python -m structura_edit "$HOME/Library/Application Support/minecraft/saves/A"
```

Open принимает все форматы core и папку Java-мира / `level.dat`.
После изменения Python-кода перезапускать редактор целиком: GUI и worker не используют hot reload.
Иначе старый процесс может загрузить новый модуль с несовместимыми импортами. Новый worker
проверяет версии файлов перед задачей и просит перезапуск, если код изменился.
Ресурсы Minecraft находятся локально; при необходимости добавить `--assets /path/to/client.jar`.
Для нового окружения: Python 3.9–3.13, затем:

```bash
python3 -m venv .venv-edit
.venv-edit/bin/python -m pip install -e 'libs/structura-core[world,legacy,bedrock]' -e 'libs/structura-render[hero]' -e 'libs/structura-edit[gui,test]'
```

## Где искать проблему

- Данные, форматы и запись мира: `core`; транзакции и интерфейс: `edit`; геометрия, материалы и ресурсы: `render`.
- Карта модулей: [edit](libs/structura-edit/docs/structura-edit-architecture.md), [core](libs/structura-core/docs/architecture.md), [render](libs/structura-render/docs/architecture.md).
- Следующие возможности и порядок реализации: [план редактора](libs/structura-edit/docs/product-plan-2026-09.md).
- Ввод: `navigation.py`, `mouse_look.py`, `cocoa_mouse.py`; перерисовка: `viewport.py`; очередь геометрии: `view_pipeline.py`, `sections.py`.
- Срез: `height_slice.py` / `height_slice_ui.py`; единый фильтр сцены, picking и карт — `render_source.py`.
- Размещение: `placement_*`; оси — `axis_drag.py` / `axis_gizmo.py`; Paste/Stack — `clipboard_placement.py`, панель повторов — `repeat_*`.
- Условия назначения: `destination_rule.py` / `destination_ui.py`; точный preview и возврат к духу — `placement_review.py`.
- Общий буфер блоков/сущностей: `clipboard.py` / `clipboard_entities.py`; состав Paste/Repeat — `clipboard_content_ui.py`.
- Поиск объектов: `object_search.py` — индекс и API; `object_search_ui.py` / `object_search_panel.py` — запросы и компактная панель.
- Инспектор: `nbt_values.py` — типы и независимые правки; `nbt_search.py` / `nbt_search_ui.py` — фоновый поиск; [устройство и проверки](libs/structura-edit/docs/object-inspector.md).
- Файловые действия GUI: `source_ui.py`, `window.sources.open_path` / `save_path`; диалоги находятся там же.
- Открытие и снимки: `source_loading.py`, `document.py`; обработчики фоновых операций: `tasks.py`, их жизненный цикл: `task_runner.py`, процесс и обмен: `jobs.py`; применение/Undo: `session.py`.
- Состояние редактора и актуальность preview: `editor_document.py`; общий путь preview, Apply, истории и Save: `edit_workflow.py`. GUI читает `window.document`, сессии заменяются через модель.
- Срезы миникарты от камеры: `camera_maps.py`; изображения и их повторное использование: `map_images.py`; атлас: `map_cache.py`.
- Ошибки работника выводятся в статус и в вывод Python recipe; **Error… → Copy error** копирует полный текст. Для падений Python запускать с `-X faulthandler`, сохранять stderr в файл.

## Проверки

Сначала воспроизвести конкретный баг и проверить затронутое поведение. Основные команды:

```bash
.venv-edit/bin/python -m pytest -q libs/structura-edit/tests
.venv/bin/ruff check libs/structura-core/src libs/structura-render/src libs/structura-edit/src libs/structura-edit/tests
.venv-edit/bin/python libs/structura-edit/tests/smoke_gui.py libs/structura-render/src/structura_render/data/examples/demo.nbt
.venv-edit/bin/python libs/structura-edit/tests/smoke_placement.py
.venv-edit/bin/python libs/structura-edit/tests/smoke_placement_tools.py
.venv-edit/bin/python libs/structura-edit/tests/smoke_destination_rules.py
.venv-edit/bin/python libs/structura-edit/tests/smoke_clipboard_entities.py
.venv-edit/bin/python libs/structura-edit/tests/smoke_camera_maps.py
.venv-edit/bin/python libs/structura-edit/tests/smoke_objects.py
.venv-edit/bin/python libs/structura-edit/tests/smoke_inspector.py
.venv-edit/bin/python libs/structura-edit/tests/smoke_object_search.py
.venv-edit/bin/python libs/structura-edit/tests/smoke_formats.py
.venv-edit/bin/python libs/structura-edit/tests/smoke_height_slice.py
```

В Codex на этом Mac запуск native Qt из sandbox может падать ещё при инициализации CPU/Neon.
Для GUI и Qt-тестов использовать запуск с разрешённым доступом вне sandbox; `QT_QPA_PLATFORM=offscreen`
не проверяет настоящий захват мыши и не заменяет native-прогон.
Для API-проверок Amulet внутри sandbox задать `AMULET_LEVEL_CACHE_DIR=/private/tmp/structura-amulet-cache`,
иначе библиотека пытается создать временный кэш в `~/Library/Caches`.
Smoke-тесты пишут результаты в `/private/tmp/structura-*`. Личный мир использовать для чтения;
запись проверять на временных мирах (`test_world_entity_write.py`, `smoke_world_edit.py`).
`smoke_height_slice.py /path/to/world` дополнительно проверяет срез, F5 и атлас мира без записи.

## Камера и производительность

Freelook включается после загрузки: один палец без кнопок; Esc освобождает курсор,
Shift+` снова включает; WASD — полёт, Q/E — вниз/вверх. M — карта.
После изменения ввода вручную проверить переключение приложений, меню, M и возвращение фокуса.
Автотесты событий не доказывают качество физического тачпада.

Сцена перерисовывается по необходимости. Счётчик FPS в интерфейсе убран: простой не является торможением.
Измерять активный полёт в видимом окне, сравнивать одинаковый мир, размер окна, ресурсы и положение камеры:

```bash
.venv-edit/bin/python libs/structura-edit/tests/benchmark_flight.py "$HOME/Library/Application Support/minecraft/saves/A" --visible --close --output /private/tmp/structura-flight.json
.venv-edit/bin/python libs/structura-edit/tests/benchmark_object_search.py "$HOME/Library/Application Support/minecraft/saves/A"
```

Замер 08.09.2026: 76 526 блоков, 56 акторов, 2760×1600; около 62 FPS в полёте,
11 мс средняя отрисовка. Это ориентир для этой сцены и машины, не гарантия для всех миров.
После добавления срезов от камеры: около 62 FPS, 11,9 мс средняя отрисовка на той же сцене.
Миникарта строит только изменившиеся пары проекций в отдельном потоке; движение внутри
блока сдвигает готовые изображения. Очередь хранит одну текущую задачу и последнюю цель.
Рендер-запросы объединяются одним Qt-таймером; не возвращать поток на каждый кадр,
I/O в GUI, бесконечную перерисовку или неограниченные кэши.
