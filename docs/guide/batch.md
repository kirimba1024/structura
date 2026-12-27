# Командная строка

Готовая сборка Structura может обрабатывать файлы без открытия окна. Скачайте [windmill.nbt](windmill.nbt?raw=true) и откройте Терминал в папке с файлом. Если вы перенесли приложение в «Программы», выполните следующие команды.

```sh
APP="/Applications/Structura.app/Contents/MacOS/Structura"
"$APP" --batch analyze --input windmill.nbt --output windmill.json
```

В отчёте `windmill.json` поле `structure.block_count` должно показать **1388**. Размер постройки в `structure.size` указан по осям X, Y, Z — **29 × 29 × 16**.

Для каждой команды нужен новый путь `--output`. Если файл уже существует, Structura остановится. Исходник останется на месте.

## Заменить материал и получить модель

```sh
"$APP" --batch replace --input windmill.nbt --output blue.nbt \
  --from minecraft:red_concrete --block minecraft:blue_concrete

"$APP" --batch export --input blue.nbt --output blue.glb
```

В `blue.nbt` синими станут 313 блоков бетона на крыше. Красная терракота останется прежней. Для экспорта модели нужен клиент Minecraft Java. Если он не найден автоматически, укажите `--assets` с путём к файлу `.jar`.

## Сменить формат

```sh
"$APP" --batch convert --input windmill.nbt --output windmill.schem
"$APP" --batch convert --input village.litematic --region Mill --output mill.nbt
```

Для Litematic укажите имя региона через `--region`, для Java NBT с несколькими палитрами — номер через `--palette`, начиная с нуля. При обычной правке сохраняйте исходный формат. Для смены формата используйте `convert`.

Если преобразование грозит потерей данных, сначала прочитайте причину отказа. Флаг `--allow-loss` у `convert` и `export` разрешает перечисленные потери. Для `VOX` он обязателен.

## Взять часть мира

```sh
"$APP" --batch analyze --input "/path/to/world" \
  --selection 0,60,0:31,90,31 --output area.json
```

Замените путь и координаты двух противоположных углов. Обе границы входят в выделение. Для мира `--selection` обязателен. Команды правки мира сохраняют выделенную область в отдельный файл структуры.

## Другие команды

| Задача | Команды и параметры |
|---|---|
| Заполнить область или заменить блоки | `fill --block`, `replace --from … --block …` |
| Расширить или сузить форму | `dilate`, `erode` с `--radius` от 1 до 32 |
| Подготовить вставку и обрезать края | `prepare`, `cleanup`, `trim` |
| Выбрать связанные части | `largest`, `components` с `--connectivity 6` или `26`. Для `components` есть `--minimum-part` и `--maximum-parts`. |
| Построить основание или купол | `generate-ground`, `generate-dome` |
| Измерить расстояния | `distance` |
| Изменить поле NBT | `set-nbt --nbt-path Health --nbt-value 20f` |
| Извлечь структуру из старой контрольной точки | `recover-draft` |

В `replace` пропущенные свойства получают стандартные значения. Так, `--from oak_log` выбирает вертикальные брёвна, а `--from 'oak_log[axis=x]'` — горизонтальные вдоль X.

Путь `--nbt-path` соответствует **Fields**. Запись `a.b` означает вложенное поле, а `'["a.b"]'` — ключ с точкой в имени. Значение передаётся в SNBT с типом.

[Форматы и экспорт](save.md) · [Все разделы](README.md)
