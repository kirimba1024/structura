# От команды в интерфейсе к коду

В названии файла или типа может сохраниться прежний термин. Например, библиотека **Structures** хранит записи через `FragmentLibrary`. Чтобы найти исходники, выполните `./dev map` с именем модуля.

| В редакторе | Назначение | Основные типы | Модуль |
|---|---|---|---|
| Structures | Открыть файл или вставить постройку | `StructureWorkshop`, `FragmentLibrary` | Workshop, WorldFiles |
| Isolate | Открыть копию выделения отдельным документом | `StructureWorkshop`, `WorldDocument` | Workshop, Document |
| Copy и Paste | Разместить копию или повторить вставку | `StampPlacement`, `PlacementSession` | Editing |
| Preview, Apply, Cancel | Показать, принять или отменить предварительную правку | `EditProposal`, `PreviewPresentation` | Document, Editing |
| Properties | Изменить поля NBT выбранного объекта | `NBTFieldSession`, `NBTRootSession` | DataEditing |
| Шаблон объекта | Подготовить отдельный блок, предмет или сущность | `IndividualSession`, `IndividualInput` | DataEditing |
| Surface | Рассмотреть местность сверху | `MapSession`, `MapFrame` | Maps, MapsCore |
| Slice | Показать один слой | `MapGeometry` | MapsCore |
| Projection | Найти первые видимые блоки вдоль лучей | `MapProjectionCache` | Streaming |
| Isometric | Рассмотреть карту под углом | `MapViewRegion` | MapsCore |
| Issues | Посмотреть сообщения об ошибках | `IssueLog` | Shell |

За окно отвечает `AppSession`, за открытый документ в интерфейсе — `DocumentSession` и `DocumentWorkspace`. Действиями в сцене управляет `EditingSession`. Принятые правки хранит `WorldDocument`.

[Карта модулей](architecture.md) · [Сценарии редактора](product/README.md)
