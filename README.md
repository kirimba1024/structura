# Structura

**[Скачать Structura для Mac (ZIP)](https://github.com/kirimba1024/structura/releases/latest/download/Structura-macOS-arm64.zip)** · Apple Silicon · macOS 15+ · [Первый запуск](docs/guide/launch.md)

Structura — 3D-редактор миров Minecraft Java. Выберите бухту на карте, поставьте корабль у причала и посмотрите с другого берега, как он вписался в пейзаж.

![Бухта в Structura. У причала стоит парусник, за ним видны мельницы, островной замок и башня на дальнем хребте.](docs/guide/images/harbour.jpg)

**Радиус обзора — 512 блоков.** До башни с цветным куполом отсюда около 400 блоков. В открытом тестовом мире на M4 Pro подгрузка и отрисовка после перемещения на 112 блоков заняли **166 мс**, на обратном пути — **81 мс**. [Оба ракурса и условия замера](docs/guide/gallery.md#бухта-с-двух-точек)

<a href="docs/guide/editing.md#поработать-с-копией"><img src="docs/guide/images/ship.jpg" width="49%" alt="Корабль из бухты открыт отдельно, видны границы постройки и стрелки перемещения"></a>
<a href="docs/guide/search.md#выбрать-моба"><img src="docs/guide/images/fox.jpg" width="49%" alt="В стаде выделена лиса. Слева видны её координаты, поворот и здоровье"></a>

[Откройте постройку отдельно](docs/guide/editing.md#поработать-с-копией), чтобы переделать её перед вставкой. В мире можно [выбрать одного моба](docs/guide/search.md#выбрать-моба), повернуть его и проверить свойства.

<a href="docs/guide/gallery.md#нижний-мир-и-край"><img src="docs/guide/images/nether.jpg" width="49%" alt="Нижний мир. Мост над лавой между багровым и искажённым лесами"></a>
<a href="docs/guide/gallery.md#нижний-мир-и-край"><img src="docs/guide/images/end.jpg" width="49%" alt="Край. Башня из бухты и ещё две постройки на соседних островах"></a>

[Нижний мир и Край](docs/guide/gallery.md#нижний-мир-и-край) · [Галерея и файлы построек](docs/guide/gallery.md#постройки-по-отдельности)

## От карты до отдельного блока

<a href="docs/guide/maps.md"><img src="docs/guide/images/isometric.jpg" width="49%" alt="Изометрическая карта с рекой, мостом и мельницей под красной крышей"></a>
<a href="docs/guide/editing.md#пройтись-кистью"><img src="docs/guide/images/paint.jpg" width="49%" alt="Та же мельница в 3D. Слева открыты палитра блоков и настройки кисти"></a>

Дважды щёлкните [на карте](docs/guide/maps.md), чтобы подлететь к постройке. [Кистью](docs/guide/editing.md#пройтись-кистью) можно заменить один блок или целый участок стены.

**Попробуйте без своего мира.** [Скачайте мельницу с красной крышей](docs/guide/windmill.nbt?raw=true) (39 КиБ) и [перекрасьте крышу](docs/guide/editing.md#заменить-блоки-крыши). **⌘Z** вернёт прежний цвет.

Для текстур и моделей нужна установленная Minecraft Java. Редактор сохраняет миры **Java 1.18–1.21.1**. Перед первой правкой сделайте копию мира.

[Руководство](docs/guide/README.md) · [Форматы и экспорт](docs/guide/save.md) · [Сборка и разработка](docs/README.md)
