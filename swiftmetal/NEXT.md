# Продолжение · 30.09.2026

Работаем в main. Начало — EXPERIENCE, DEVELOPMENT, UI; единственная очередь
[PLAN M0–M5/PARITY](PLAN.md). Mac заблокирован, окна не запускать; интерфейс
проверять offscreen-снимками InterfaceTests, 3D-вид — офскрин-рендером в тестах.

## Состояние

Функции прежнего редактора перенесены, кроме карты всего измерения (ниже). Проход 30.09
добавил оставшееся из workbench и закрыл хвосты данных:

- Пиксельные иконки инструментов (8 SVG прежнего редактора в `ToolIcon`).
- Issues… в строке состояния с Copy details и Clear reviewed issues; журнал действий
  и проблем `~/Library/Application Support/Structura/Logs/actions.jsonl` (ротация 4 МиБ).
- Place: Blocks / Creatures при вставке, переносе и Take.
- View → Chunk columns и Section grid; жёлтая рамка будущего выделения от угла A.
- Существа в сцене: рамка и подпись при наведении, клик выделяет и открывает данные;
  hitbox по таблице Minecraft, срез 3D учитывается.
- Карта: Creatures Auto/Icons/Dots/Off, иконки голов мобов (порт `entity_icons.py`).
- Selection view: вкладка 3D вращает выделение (пауза при наведении, поворот мышью),
  вкладка Six sides как раньше. Clip 3D стал All / Cut / Layer; исправлен сдвиг Cut
  на один слой для видов сверху/юга/востока.
- Формы: Interior, Layers 1…16 у Shell/Hollow/Walls/Interior/Floor/Ceiling; Above и
  Exposed рядом с Surface.
- Reapply отложенных правок поблочный: `PagePatch.changedCells` помнит клетки правки.

Удалены из рабочей папки (история в Git и на GitHub): `libs/structura-edit`,
`libs/structura-geo`, `tools/`, `sources/`, `notes/`, `docs/audit`,
`docs/recovered-geo`, CI старого редактора, `.venv-edit`. Остаются
`libs/structura-core` и `libs/structura-render` (библиотеки для сообщества) и
`canonical/` (тестовые структуры).

## Проверки

204 XCTest passed без skips (`xcodebuild … test`, ~40 с). Снимки панелей и иконок:
`TEST_RUNNER_STRUCTURA_INTERFACE_SNAPSHOTS=/tmp/ui` + `-only-testing:StructuraTests/InterfaceTests`
`-only-testing:StructuraTests/WorkbenchParityTests`. Показанные кадры и интерактивная
приёмка по-прежнему не выполнены (Mac заблокирован). Исходный мир A только read-only.

## Не сделано по сверке с удалённой theory (30.09)

Подробности — PLAN PARITY. По важности:

1. Карта и срезы до всего мира: сейчас до 33×33 чанков (528 блоков), прежний
   overview держал zoom levels всего измерения; нужна тайловая пирамида (i_ask 142/673).
2. Крышка 3D Cut/Layer: GPU clip не создаёт граней на плоскости среза (A AND B).
3. Профиль этапов обычной работы с текстовым доступом (i_ask 530–535); сейчас
   метрики только в `--smoke`.
4. HD resource packs приводятся к 16×16.

## Сознательно не сделано

Расчёт света (решение пользователя: только сохранённый свет, Fullbright и AO).
Multi-dimension history старых SQLite world projects (таких проектов нет, проверить
не на чем), Unifont из asset index (атлас 34 → 128 МиБ), особые позы и display
transforms, автоматический перевод неизвестных NBT-схем и поворот неизвестных схем
существ — последних трёх не было и в прежнем редакторе.

## Приёмка

Разблокированный Mac: живой маршрут всех панелей и жестов (3D-вид, иконки на карте,
выбор существ, сетка, Cut/Layer), cold/warm/flight/teleport, power-loss/disk-full/
in-game reopen, macOS 15, Developer ID/notarization.
