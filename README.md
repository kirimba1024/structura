# Structura

**3D-редактор миров Minecraft Java для Mac.** Меняйте рельеф, переносите постройки и редактируйте сущности прямо в мире.

**[Скачать для Mac · ZIP](https://github.com/kirimba1024/structura/releases/latest/download/Structura-macOS-arm64.zip)** · Apple Silicon · macOS 15+ · [Первый запуск](docs/guide/launch.md) · [Кнопки и меню](docs/guide/README.md)

[![Дом выделен жёлтой рамкой. Наверху видна его модель, под компасом блок травы, справа три мини-карты.](docs/guide/images/library.jpg)](docs/guide/editing.md#наведение-и-выделение)

[Два превью](docs/guide/editing.md#наведение-и-выделение) рядом. Дом остаётся выделенным, пока вы наводите указатель на отдельные блоки. Справа — [мини-карта и два вида сбоку](docs/guide/maps.md#три-вида-рядом-со-сценой).

Радиус обзора **512 блоков** (32 чанка) · [**93 FPS** в среднем за 2,1 с полёта в версии 0.3.0](docs/guide/gallery.md#дальность-и-частота-кадров)

## Карты

<a href="docs/guide/maps.md#атлас-мира"><img src="docs/guide/images/atlas-zoom.jpg" width="49%" alt="Участок атласа с реками, озёрами и горными хребтами"></a>
<a href="docs/guide/maps.md#большая-карта"><img src="docs/guide/images/relief.jpg" width="49%" alt="Деревня в долине между горными вершинами. На карте рельефа видны горизонтали"></a>

[Атлас](docs/guide/maps.md#атлас-мира) показывает всё сохранённое измерение. Двойной щелчок переносит камеру на место. Для работы вблизи есть [вид сверху, срез, проекция и изометрия](docs/guide/maps.md#большая-карта).

## Рельеф и блоки

<a href="docs/guide/editing.md#рельеф"><img src="docs/guide/images/slope.jpg" width="49%" alt="Перед подъёмом голубой контур кисти охватывает участок с цветами у дороги"></a>
<a href="docs/guide/editing.md#рельеф"><img src="docs/guide/images/raised.jpg" width="49%" alt="В режиме Preview цветы вместе с землёй поднялись на четыре блока"></a>

Один мазок [Terrain](docs/guide/editing.md#рельеф) поднял землю вместе с цветами на четыре блока. Кисть [Paint](docs/guide/editing.md#кисть) ставит и заменяет блоки. [Erase](docs/guide/editing.md#удаление) удаляет на выбор блоки, сущности или выпавшие предметы.

## Сущности и NBT

[![Выделенная лиса под цветущими деревьями. В карточке видны координаты и здоровье, в сцене — стрелки перемещения и кольцо поворота.](docs/guide/images/fox.jpg)](docs/guide/search.md#выбрать-моба)

[Добавьте моба](docs/guide/search.md#добавить-сущность), поверните его в сцене или откройте [поля NBT](docs/guide/search.md#править-данные-сущности). Через поиск можно даже [найти алмазы в сундуках](docs/guide/search.md#найти-алмазы-в-сундуках).

## Свет, погода и эффекты

<a href="docs/guide/gallery.md#свет-и-погода"><img src="docs/guide/images/showers.jpg" width="49%" alt="Дождь над деревней, у колодца горят факелы"></a>
<a href="docs/guide/search.md#добавить-сущность"><img src="docs/guide/images/effects.jpg" width="49%" alt="На закате в палитре World effects выбрана молния. В сцене виден её предпросмотр"></a>

[Свет, облака, туман и осадки](docs/guide/gallery.md#свет-и-погода) меняют вид сцены. [Молнию, фейерверк и облако эффекта](docs/guide/search.md#добавить-сущность) можно поставить в мир.

## Постройки и форматы

- [Isolate](docs/guide/editing.md#поработать-с-копией) открывает копию постройки отдельно. [Jigsaw](docs/guide/gallery.md#варианты-постройки-в-jigsaw) показывает соединения частей в сборных постройках.
- [Конвертация](docs/guide/batch.md#сменить-формат) между Java NBT, Sponge и Litematica. [Все шесть форматов и ограничения](docs/guide/save.md#сохранить-одну-постройку).
- [Экспорт 3D-моделей](docs/guide/save.md#получить-3d-модель) с текстурами в GLB, USDZ или OBJ.

Для текстур нужна установленная Minecraft Java. Запись миров поддерживается для **1.18–1.21.1**. Перед правкой сделайте копию.

[Попробовать без своего мира](docs/guide/launch.md#попробовать-без-своего-мира) · [Руководство](docs/guide/README.md) · [Сборка и разработка](docs/README.md)
