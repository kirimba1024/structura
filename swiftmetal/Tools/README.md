# Object model provenance

`Sources/Resources/ObjectModels.json` содержит числовые модели Minecraft 1.21.1:
213 слоёв `LayerDefinitions`, 84 сопоставления существ и 134 типа особых блоков.
PNG не включены: приложение читает текстуры из установленного client JAR.

Геометрия существ получена отражением `ModelPart` из 1.21.1. Имена полей сверены
с официальным client mapping SHA-1 `2244b6f072256667bcd9a73df124d6c58de77992`.
Иерархические преобразования запечены, UV сохранены. Особые блоки перенесены из
`libs/structura-render/.../entity_shapes.py`, `shape_geometry.py` и `signs.py`:
геометрические варианты сохранены, общий поворот выполняет Swift.

Перегенерация — инструмент разработки, не часть запуска или сборки `.app`.
Нужны локальная установка Minecraft 1.21.1, её официальный `client.txt`, Java 21+
и прежнее `.venv-edit` до удаления legacy на M5:

```sh
.venv-edit/bin/python swiftmetal/Tools/extract-object-models.py --mappings /path/to/client.txt
```

Инструмент проверяет SHA-1 JAR и mapping по установленному version metadata,
запускает Java в отдельном временном каталоге; миры не читает и не изменяет.
При M5 генератор и числовые правила должны перестать зависеть от legacy-модулей.
Каталог фиксирует исходную позу, не анимацию и не все runtime-позы/слои игры.

Синтетическая галерея (только новый каталог, существующий мир отклоняется):

```sh
python3 swiftmetal/Tools/object-gallery.py --output /tmp/structura-object-gallery-new
./swiftmetal/run.sh --world /tmp/structura-object-gallery-new --radius 64 --no-cache --smoke --duration 3 --screenshot /tmp/structura-objects.png
```
