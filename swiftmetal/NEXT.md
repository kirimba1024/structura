# Следующий сеанс · 28.09.2026

## Где продолжать

Реальный checkout: `<PROJECT>`, ветка `main`.
Путь `Projects/dev/mc/structura` из окружения отсутствует. Читать AGENTS.md,
EXPERIENCE.md, DEVELOPMENT.md, затем [STATE и PARITY](PLAN.md#state-реализовано-и-оставшиеся-условия).
Единственная очередь — M0–M5 в PLAN.md; весь перенос ещё не завершён.

## Что сделано в продолжении

- Mesher выбирает палитры/секции до voxel loops; greedy использует битовые строки.
- Terrain/objects в Metal идут непрерывным vertex draw вместо instance на грань.
- `--stationary` даёт фиксированную камеру; `presented_fps` учитывает длинные паузы
  и весь запуск после ограничения массива interval samples.
- Аудит Python-контрактов выявил жёстко заданный DataVersion=3955 в structure writer.
  Исправлено: clipboard сохраняет версию, import требует её, смешанный Copy и
  несовместимый Paste/Move отклоняются без принятия правки.
- В PARITY явно перечислены ранее слишком общо записанные обязательства: structure
  documents, Rotate/Mirror/Repeat, conditions/mixes/planar, entities/NBT, карты,
  форматы/strict-loss, Save/recovery, geo/export/batch/original-only pipeline.

## Широкий проход после изменения приоритета

- Open/Save as NBT/SNBT/Sponge, общий Store/Document/Undo/draft, metadata/offset.
- Формы, Connected/Plane, условия, weighted mix/seed/gradient, пипетка/nudges.
- Rotate/Mirror XYZ (непредставимое отклоняется), Repeat, include air, destination
  conditions, keep placing; Move и Repeat — одна команда.
- Inspect/typed block NBT → Preview/Apply/Undo; запрет устаревшего Inspect.
- Фраза пользователя дословно дописана в конец theory/i_ask.txt.

## Проверки и ограничения

94 XCTest, 0 failures/skips; финальные 25 затронутых тестов также прошли.
Release/ad-hoc пакет: `build/package/Structura.app`, codesign проверен.
В новой `.app` из `/private/tmp` с Metal API/GPU Validation оба сценария (world и
structure) дошли до ревизии 6, pending=0; Save as→reopen структуры прошёл.
Но оба запуска дали 0 presented callbacks и после разового пробуждения дисплея.
Render PNG и основной UI проверены; показ на дисплее/раскрытые панели остаются
неподтверждёнными. Не выдавать эти запуски за полный visual gate или performance.
У 683 файлов исходного A прежние size/mtime. Подробности: [editor pass](measurements/editor-pass.json).

[A/B и полные условия](measurements/m2-throughput.json): статичный cold R1024
25,52→18,48 с; точный 1,55→1,06 с; GPU p95 20,03→9,79 мс. Все 13 149 пакетов
и все пиксели 2400×1314 совпали. Объём геометрии не уменьшен; recipe 8 совместим.
Но warm 5,73/5,82→6,80/6,56 с и итоговый cold flight 25,29→28,97 с. Не обещать
ускорение всех маршрутов. Средние ~119 FPS не закрывают GPU ≤8,3 мс/полный gate.
Сравнения с Python/Minecraft и полного паритета нет. Python-библиотеки не удалять.

## Следующая работа

По последнему указанию пользователя идти крупными проходами: сначала рабочее
покрытие главных сценариев M3/M4 из PARITY до конца, затем равномерная доводка
всех слоёв. Не застревать на одном месте, микрозадачах и повторных профилях M1/M2.
Следующие крупные блоки: Save/journal/recovery и жизненный цикл документа; остальные
форматы и ordinary entities; общий экспорт/geo/batch и карты. Уже добавленные
инструменты не полировать перед рабочим покрытием этих основных сценариев.
Сохранность данных обязательна и на первом проходе; полировка не предшествует
основным функциям. Производительность/визуальная приёмка остаются конечными gates.
Требования не считаются выполненными по наличию одноимённой кнопки или 94 тестам.

Тестовые миры: `/private/tmp/structura-native-world-A` и
`/private/tmp/structura-editing-gallery`. Логи/PNG/кэши/контрольная сборка и sample:
`/private/tmp/structura-m2-session/`. Они временные; результаты сохранены в JSON.
Артефакты широкого прохода: /private/tmp/structura-editor-pass/; существенная
приёмка сохранена в measurements/editor-pass.json.
Работать связными блоками, затем общий прогон; без веток вместо main.
