# Разработка Structura

Правила — [AGENTS.md](AGENTS.md); перед GUI-правкой — [UI.md](UI.md).
Приложение целиком строится в `swiftmetal/`; [план переноса](swiftmetal/PLAN.md)
задаёт M0–M5 и остаток приёмки: [сборка, запуск, проверки и ограничения](swiftmetal/README.md).
Проверены Xcode 27.0 + Metal Toolchain 27A266a, Swift 6.4, macOS SDK 27.0;
актуальный Release проверен на Apple M4 Pro, macOS 27.0.1 (26A434).

`libs/structura-core` и `libs/structura-render` — отдельные Git-репозитории,
Python-библиотеки для сообщества (PyPI). Приложение их не импортирует и не запускает;
`swiftmetal/Tools` использует их только для повторного извлечения таблиц и моделей.
Прежний Python-редактор (`structura-edit`), пакет `structura-geo`, конвейер публикации
и исходники библиотеки схематиков удалены из рабочей папки 30.09.2026: история — в Git
и в их репозиториях на GitHub. `canonical/` остаётся набором тестовых структур.
Работаем в существующей основной ветке `main`; отдельные ветки создаём только по просьбе пользователя.
Перед работой проверить статус корня и затронутой библиотеки; не сбрасывать чужие
изменения и не обновлять submodules вслепую.

## Запуск и проверка

Двойной щелчок по `Structura.command` открывает пакетную версию;
`./swiftmetal/run.sh` собирает и запускает текущие исходники.
`./swiftmetal/package.sh` создаёт app и ZIP с локальной ad-hoc подписью.
Обычный Run схемы Structura в Xcode использует Release: интерактивный полёт должен
работать с оптимизированными числовыми алгоритмами. Test и Analyze остаются Debug;
для пошаговой отладки переменных выбрать Debug в Edit Scheme → Run → Build Configuration.
Xcode XCTest (`xcodebuild … test`, полный набор обычно 2–3 минуты; ASan дольше) — команды и число тестов в README приложения.
После изменений асинхронной загрузки и жизненного цикла документа проверять Debug
и Release: один Release не выявил падение открытия на Swift 6.4. `OpeningTests`
проходит полный EditorSession.open/reopen/error/cancel без окна; переменная
`TEST_RUNNER_STRUCTURA_AUDIT_WORLD` позволяет читать выбранный мир через тот же
маршрут с отдельным временным черновиком. Исходный мир тест не изменяет.
Пользователь 02.10 отключил Computer Use: не захватывать экран/мышь и не заменять
это другой автоматизацией рабочего стола без нового разрешения.
Окна приложения не запускать без разрешения пользователя: панели проверяются
offscreen-снимками InterfaceTests, 3D-вид выделения — офскрин-рендером Metal в тестах.
Приложение пишет журнал действий и проблем в
`~/Library/Application Support/Structura/Logs/actions.jsonl` (JSON Lines, до 4 МиБ
и одна предыдущая часть `actions.1.jsonl`): его читать первым при разборе жалобы.
Там же `performance.json` — последний автоматический образец обычного сеанса
(примерно раз в 30 с). Help → Copy performance report снимает свежий отчёт.
Журнал содержит завершённые/отменённые/ошибочные этапы Open/Save и образцы метрик;
отсутствие кадров обозначается `null`, не нулевым или выдуманным FPS.
`process_memory` содержит RSS, пик RSS за жизнь процесса, физический footprint,
сжатую и виртуальную память из Mach task info; неизвестный снимок обозначается `null`.
Это память процесса, отдельная от CPU/GPU-кэшей и общего объёма RAM машины.

## Python-библиотеки

`.venv` из `requirements-dev.txt` нужен только для `swiftmetal/Tools/*.py`
([происхождение данных](swiftmetal/Tools/README.md)); пересоздать:
`python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt`. Тесты и выпуск библиотек
ведутся в их собственных репозиториях; личный мир можно читать, запись — только на копиях.

Сверка 04.10: core — 417 passed с extras; base и установленный wheel без Amulet —
327 passed / 82 skipped. Render — 501 passed, два Khronos validator checks
оставлены interoperability CI. Проверены Python 3.12, NumPy 1.26.4, Pillow 11.3
и optional dependencies world/hero/USD/mesh. Предупреждения render относятся к
намеренным fallback-моделям тестов. Для прогона из корня нужны `PYTHONPATH` обоих
`src`; наборы запускаются отдельно, чтобы одноимённые тестовые модули не пересекались:

```sh
PYTHONPATH=libs/structura-core/src:libs/structura-render/src .venv/bin/python -m pytest libs/structura-core/tests -q
PYTHONPATH=libs/structura-core/src:libs/structura-render/src .venv/bin/python -m pytest libs/structura-render/tests -q -rs --import-mode=importlib
```

В ограниченном окружении задать `XDG_CACHE_HOME` в доступный временный каталог.
Версии зависимостей брать из `pyproject.toml` библиотек; Pillow 12 вне диапазона render.

## Куда идти

| Задача | Источник |
|---|---|
| Что должен получить человек, верхний уровень | [опыт](EXPERIENCE.md) |
| Следующая работа, владельцы и сверка паритета | [Swift + Metal: M0–M5](swiftmetal/PLAN.md) |
| Команды, форматы, ограничения приложения | [README приложения](swiftmetal/README.md) |
| Контракты форматов и записи мира | [core formats](libs/structura-core/docs/formats.md), [world writing](libs/structura-core/docs/world-writing.md) |
| Модели, ресурсы и выходы render | [render](libs/structura-render/docs/architecture.md) |
| Поток работы и короткие контракты реализации | [F0–F7](theory/flow-contract.txt) |
| Причины решений и альтернативы | [основание движка](theory/voxel-engine-design.md), [аудит гарантий](theory/algorithmic-audit-2026-09-27.txt), [справочник по тегам](theory/overview.txt) |
| Прежний редактор и его численные цели (история) | [roadmap](https://github.com/kirimba1024/structura-edit/blob/124e63114c19507b10cce14202c8ddd2af427a71/docs/structura-edit-roadmap.md), [workbench](https://github.com/kirimba1024/structura-edit/blob/124e63114c19507b10cce14202c8ddd2af427a71/docs/workbench.md) |

Сначала читать выбранный документ и нужные модули; архивы и evidence открывать только
для исторического вопроса.

## Короткий рабочий контекст

Быстрая проверка границ: `python3 swiftmetal/Tools/check-architecture.py`.
Самопроверка правил: `python3 swiftmetal/Tools/test_architecture.py`.
Карта владельцев и интерфейсы замены — в [PLAN: OWNERS](swiftmetal/PLAN.md#owners-одно-приложение-явные-обязанности).
Вложенные каталоги сохраняют владельца верхнего уровня. Execution независим от
остальных частей; нижние владельцы не используют App/Rendering, а данные, форматы,
ресурсы, геометрия и кэш не ссылаются на Streaming. Общие значения карты живут в Geometry.
Обычный EditorSession явно получает persistent preferences; самостоятельные панели
и тесты по умолчанию используют память. Из тестов не менять `UserDefaults.standard`.
После изменения открытия/карт/отмены запускать полный Debug и Release; проверки
отката OBJ и повреждённого overview входят в обычный XCTest-набор.
При изменении async lifetime — также полный AddressSanitizer: короткий набор не
выявил переполнения контекстов длинных XCTest-сценариев на Swift 6.4. Подробности
и принятый обход без отключения проверок — [архив](theory/archive/2026-10-04-verification-history.md).
Выборочный TSan открытия/исполнителей/локальных карт/Save проходит, но не заменяет
полный маршрут. Текущие результаты и команды — README приложения.

- Сначала карта владельцев и одна актуальная очередь; историю и архивы читать только по конкретному вопросу.
- Пути находить через `rg --files`, символы через `rg -n`; читать нужные диапазоны, а не целые деревья файлов.
- Проверять окружение и API установленной версии один раз. Успешную команду сохранять; ошибочную сначала исправлять, не повторять вслепую.
- Независимые чтения объединять; вывод ограничивать. Полные логи хранить в файлах, в контекст возвращать вывод, ошибку и ссылку на доказательство.
- Сначала связный блок изменений, затем один подходящий набор проверок. Повторять после найденной ошибки или новой причины сомневаться, не после каждого файла. Для документации достаточно diff/ссылок, без GUI и runtime-тестов.
- Обновлять существующий документ вместо дубликата. Перед передачей оставлять только результат, незавершённое, ограничения и воспроизводимые команды.
