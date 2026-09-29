# Продолжение · 29.09.2026

Работаем в main. Начало — EXPERIENCE, DEVELOPMENT, UI; единственная очередь
[PLAN M0–M5/PARITY](PLAN.md). Пользователь просит сначала перенести всё широкими
блоками аккуратно и без ошибок, затем ограниченная полировка. Mac заблокирован,
GUI не запускать; интерфейс проверять offscreen-снимками InterfaceTests.

## Состояние

Codex оставил Release0.3.0 незакоммиченным; он зафиксирован как checkpoint 272767c.
Следующий проход (Claude, 13 коммитов после checkpoint) перенёс недостающие части
старого workbench и исправил блокирующие сценарии открытия:

- History (Now/Saved, переход к любой строке одной командой), Find objects,
  NBT Fields (дерево с поиском и typed Set), Backups… (нативные и Python
  `.structura/backups`: Verify/Restore через журнал, restore сам откатываемый).
- View: fullbright/face shading/AO/animation/creatures, detail/view distance без
  переоткрытия, Structure bounds, Go to coordinates, Controls and keys.
- Прицел, белая рамка и строка Pointing at; захват курсора при взгляде, колесо —
  скорость, Option — временный курсор; M/F/I/Return/средняя кнопка.
- Карта: клик в большой карте выбирает углы, маркер существа — его блок.
- Apply/Cancel/Undo/Save закреплены над панелью; во время preview на месте Undo
  стоит Cancel. Общий Appearance, панели без обрезанных кнопок.
- Открытие больше не блокируется: мир, изменённый в Minecraft, повреждённый draft
  и конфликтный журнал Save переносятся в Drafts/Preserved с notice. Клиент
  Minecraft ищется автоматически или выбирается в Resources.
- Swamp grass noise сверен с клиентом 1.21.1 бит-в-бит; vine/sugar cane/pink
  petals/water cauldron берут цвет биома (recipe12). A/B мешей: без регрессии.

## Проверки

186 XCTest passed без skips (`xcodebuild … test`, ~30 с). Снимки панелей:
`TEST_RUNNER_STRUCTURA_INTERFACE_SNAPSHOTS=/tmp/ui` + `-only-testing:StructuraTests/InterfaceTests`.
Показанные кадры и интерактивная приёмка по-прежнему не выполнены (Mac заблокирован).

Исходный мир A только read-only (его Python-копии в `.structura/backups` лишь
перечислялись и проверялись по хешам). Runtime/Save — на /private/tmp/structura-completion/A
или синтетических мирах.

## Конкретные границы

Не перенесены: восстановление Preserved draft поверх изменённых чанков, переключатели
Blocks/Entities при вставке, режимы маркеров карты (Icons/Dots/Off) и сетка чанков,
вращающийся preview выделения, пиксельные иконки инструментов, журнал Issues.
Из прежнего списка остаются world-project history с несколькими измерениями,
произвольные entity/object NBT schemas, special poses/display transforms, relighting,
внешний vanilla font index. Приёмка: unlocked interactive/cold-warm-flight-teleport,
power-loss/disk-full/in-game reopen, macOS15, DeveloperID/notarization.
