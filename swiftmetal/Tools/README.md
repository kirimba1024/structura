# Инструменты разработки

`python3 swiftmetal/Tools/check-architecture.py` проверяет границы одного app target:
данные, вычисления, доставка, кэш, форматы и ресурсы не импортируют UI/Metal и
не используют типы из App. Скрипт требует только стандартный Python; генераторы
ниже имеют собственные зависимости. [Карта владельцев](../PLAN.md#owners-одно-приложение-явные-обязанности).

## Object model provenance

`Sources/Resources/ObjectModels.json` содержит числовые модели Minecraft 1.21.1:
213 слоёв `LayerDefinitions`, 48 дополнительных young layers, 84 сопоставления существ и 134 типа особых блоков.
PNG не включены: приложение читает текстуры из установленного client JAR.

Геометрия существ получена отражением `ModelPart` из 1.21.1. Имена полей сверены
с официальным client mapping SHA-1 `2244b6f072256667bcd9a73df124d6c58de77992`.
Иерархические преобразования запечены, UV сохранены. Особые блоки перенесены из
`libs/structura-render/.../entity_shapes.py`, `shape_geometry.py` и `signs.py`:
геометрические варианты сохранены, общий поворот выполняет Swift.

Перегенерация — инструмент разработки, не часть запуска или сборки `.app`.
`check-architecture.py` проверяет границы владельцев Swift-исходников, в том числе
вложенных каталогов и независимость Execution. `test_architecture.py` проверяет
запрет обратных зависимостей и UI/GPU-импортов на небольших входах.
Нужны локальная установка Minecraft 1.21.1, её официальный `client.txt`, Java 21+
и `.venv` из `requirements-dev.txt` (библиотеки core и render):

```sh
.venv/bin/python swiftmetal/Tools/extract-object-models.py --mappings /path/to/client.txt
python3 swiftmetal/Tools/extract-young-models.py --mappings /path/to/client.txt
```

Инструмент проверяет SHA-1 JAR и mapping по установленному version metadata,
запускает Java в отдельном временном каталоге; миры не читает и не изменяет.
Генератор зависит только от библиотеки render, которая остаётся для сообщества.
Каталог фиксирует исходную позу, не анимацию и не все runtime-позы/слои игры.
Young generator перехватывает вершины реального `renderToBuffer` с `young=true`
через Java reflection/VertexConsumer без окна/OpenGL. 42 Ageable иерархии
сохраняют head/body transforms для Swift poses/equipment; XCTest сравнивает
их вершины с независимо захваченным рендером. Java нужна только генератору.

Синтетическая галерея (только новый каталог, существующий мир отклоняется):

```sh
python3 swiftmetal/Tools/object-gallery.py --output /tmp/structura-object-gallery-new
./swiftmetal/run.sh --world /tmp/structura-object-gallery-new --no-cache --smoke --duration 3 --screenshot /tmp/structura-objects.png
```

## Block states и новые ресурсы

`extract-block-states.py` запускает официальный `net.minecraft.data.Main --reports`
из проверенного по SHA-1 локального client JAR. `BlockStates.json` содержит 1060
блоков Minecraft1.21.1, их допустимые properties и default states. Генератор нужен
только разработчику:

```sh
python3 swiftmetal/Tools/extract-block-states.py
```

Biome JSON/colormaps и bitmap font providers читаются из установленного JAR и
resource packs. Текстуры игры не распространяются. USDC конвертируется
системным `/usr/bin/usdcat`: ModelIO exporter не прошёл usdchecker по типам shader
inputs и metadata. В приложение не добавлен Python или внешний USD runtime.

`extract-legacy-states.py` запускает `ExtractLegacyStates.java` по SHA-1-проверенному
локальному client JAR. `LegacyStates.json` получен из BlockStateData и DataFixer Minecraft1.21.1 (до
DataVersion3955), затем проверен по каталогу свойств. 4016 numeric ID/metadata
записей; неподдержанные sentinel/старые leaves не подменяются воздухом.
`extract-bedrock-states.py` воспроизводит `BedrockStates.json.gz` — 14215 состояний Bedrock1.21.0 (version18153475), полученных
из установленного PyMCTranslate367 через прежний bridge. 1504 записей требуют
контекста или меняют состояния: strict их отклоняет, allow-loss перечисляет
причины. Strict reverse использует только записи без потерь; allow-loss допускает
контекстные записи с диагностикой. Waterlogging хранится во втором слое.
Условия исходных переводных данных сохранены в Resources/Licenses/Amulet.txt
(Amulet Team License1.0.0, Required Notice: Copyright Amulet Team).

`extract-bedrock-history.py` строит `BedrockHistorical.json.gz`: 18 отдельных
схем 1.10–1.20.80 как deltas относительно 1.21.0, включая исчезнувшие состояния.
`extract-java-history.py` строит `JavaHistorical.json.gz`: 30 DataVersions
1.13–1.20.5, 14 deduplicated schemas, defaults/valid properties и перевод в3955.
Оба используют установленный PyMCTranslate367 через legacy bridge только при
разработке; runtime Swift читает собственные bounded gzip/JSON таблицы.
`LegacyEntityNames.json` хранит старые Java entity aliases. Объектное NBT
нормализуется кодом `LegacyObjectNBT`/`BedrockObjectNBT`, произвольные schemas
не объявляются переведёнными без потерь.
