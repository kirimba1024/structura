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

Из одного [файла мельницы](windmill.nbt?raw=true) можно получить и схему Sponge для WorldEdit, и постройку для Litematica. Откройте Терминал в папке с файлом.

```sh
APP="/Applications/Structura.app/Contents/MacOS/Structura"
"$APP" --batch convert --input windmill.nbt --output windmill.schem
"$APP" --batch convert --input windmill.nbt --output windmill.litematic
```

### Вернуть мельницу в NBT

В файле `windmill.litematic` мельница занимает один регион `Selection`. При возврате в NBT Structura предупредит, что изменятся данные о расположении региона и другие служебные поля. По умолчанию команда остановится.

Если вам нужна сама постройка, для этого примера можно разрешить преобразование. У мельницы сохранятся все **1 388 блоков** и их расположение относительно друг друга.

```sh
"$APP" --batch convert --input windmill.litematic --region Selection \
  --output restored.nbt --allow-loss
```

В других файлах Litematica укажите имя нужного региона через `--region`. В Java NBT с несколькими палитрами выберите номер через `--palette`, начиная с нуля.

Для своих файлов сначала запускайте `convert` и `export` без `--allow-loss`. Этот флаг разрешает все перечисленные потери. Для `VOX` он обязателен.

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
