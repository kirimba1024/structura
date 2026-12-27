# Платформенные механизмы и упрощение Structura

RAILS06, 06.11.2026. Цель — уменьшить число собственных механизмов там, где SDK
покрывает пользовательский сценарий, и исправить неоднозначные контракты доставки
и данных. Пользователь поручил включить результаты двух проходов в план доработок.
Направление и внедрение пяти платформенных опор приняты пользователем в
[0434](../decisions/0434-native-platform-mechanisms.md). RAILS06-01…05 закрыты
в автоматическом охвате: доставка/I/O атласа, готовность иконок, постоянные разделы
и полное NBT-дерево. Результат 02/04/05 — [0492](../decisions/0492-session-owned-nbt-and-native-sections.md)
и [проверки Debug/Release/ASan и final quick](../../measurements/nbt-session-and-sections-2026-11-08.json).
RAILS06-06 закрыт 09.11 по [0497](../decisions/0497-persistent-file-bookmarks.md).
RAILS06-09 закрыт 09.11 по [0502](../decisions/0502-native-control-tooltips.md)
в автоматическом offscreen-охвате. RAILS06-07 закрыт 10.11 по
[0506](../decisions/0506-native-workspace-toolbar.md), RAILS06-08 — по
[0507](../decisions/0507-native-workspace-pane.md). RAILS06-11 закрыт исходным
замером без изменения кэшей по [0508](../decisions/0508-measured-cache-overflow.md).
RAILS06-10 закрыт сравнением CPU/GPU и исправлением Reduce Motion по
[0509](../decisions/0509-catalog-preview-cost-and-motion.md), без GPU-миграции.
Все конечные блоки этого прохода закрыты в указанном автоматическом охвате;
новый GPU UI и новая политика кэшей по этим замерам не приняты.

Воспроизведение теряло индекс и 33 из 160 уведомлений о тайлах. Финальный неизменный
снимок прошёл по 59 Atlas/AtlasCore в Debug/Release, 9 сценариев процесса под ASan
и общий quick без пропусков. Сохранены все 160/1024 уведомления при медленном
потребителе; проверены отмена, замена и освобождение процесса.
[Команды, PID и SHA](../../measurements/platform-rails-2026-11-06.json).

## Надёжность и данные

| Порядок | Основание в коде | Конечный блок | Проверка результата |
|---|---|---|---|
| RAILS06-01 — доставка событий атласа; закрыто | [WorldAtlasProcess](../../Modules/Features/Atlas/Sources/WorldAtlasProcess.swift) отбрасывал старые события через `bufferingNewest(128)`. [WorldAtlasSession](../../Modules/Features/Atlas/Sources/WorldAtlasSession.swift) требует индекс и уведомления о тайлах для согласованного покрытия. | Событие читается по запросу потребителя; pipe ограничивает удержание без потери порядка и завершения. | Проверено в Debug/Release/ASan: ранний индекс и все 160 тайлов при медленном потребителе, 1024 уведомления с заполнением pipe, завершение и освобождение при Cancel. |
| RAILS06-02 — готовность иконок; закрыто | Прежний [ResourceIcon](../../Modules/UI/DataUI/Sources/ResourceIcon.swift) ждал слоты опросом через 16 мс; ошибка подготовки попадала в кэш как отсутствие модели. | Событийное ожидание сохраняет объединение запросов и квоты WorkPool. Ошибка не кэшируется; uncached-запрос не получает случайное кэшированное значение после ожидания. | Debug/Release/ASan: отказ → успешный повтор, отмена одного общего потребителя, отмена ожидающего слота. Debug/Release также проверяют пиксели и быстрые запросы каталога. |
| RAILS06-03 — I/O процесса атласа; закрыто | В [WorldAtlasProcess](../../Modules/Features/Atlas/Sources/WorldAtlasProcess.swift) два `Task.detached` блокировались на pipe; `detached` не выделяет отдельный блокирующий поток. | stdout читает один GCD-мост, stderr обслуживает FileHandle.readabilityHandler, выход сообщает Process.terminationHandler. Один владелец закрывает процесс, файлы и допуск также при отмене между чтениями. | Проверено в Debug/Release/ASan: тишина, большой stderr с пределом 16 KiB, сообщение свыше 2 MiB, EOF, ошибочный exit, Cancel, SIGKILL и замена при удерживаемом старом stream. |
| RAILS06-04 — семантика разделов; закрыто | Удалённый PixelDisclosureStyle всегда показывал content и игнорировал isExpanded; стиль задавался всему [WorkspaceView](../../Modules/Shell/Sources/App/WorkspaceView.swift). | Постоянные разделы используют Section; настоящие DisclosureGroup — штатное раскрытие. Лишнее состояние постоянных разделов удалено. | Debug/Release: вложенные формы и Properties/Inventory/Fields/Raw NBT доступны одновременно; false скрывает содержимое штатной группы, binding сохраняет состояние. Проверены ControlContractTests и затронутые InterfaceTests. |
| RAILS06-05 — полное NBT-дерево; закрыто | Плоский [NBTOutline](../../Modules/Engine/Document/Sources/NBTOutline.swift) ограничивал доступ 5 000 строками; обновление поля повторно разбирало полученный SNBT. Состояние [NBTTreePanel](../../Modules/UI/DataUI/Sources/NBTTreePanel.swift) принадлежало View. | NSOutlineView получает дочерние ветви по запросу. Черновик цели владеет typed-снимком, раскрытием, поиском, путём и вводом. Raw NBT валидируется явно; pending-поле входит в Apply/Save и историю. | Debug/Release/ASan: поздний сосед после 6001 элементов, точный long, типы, чужие поля, Cancel/late result. Debug/Release также проверяют смену вкладки/цели, один Undo и Save/reopen. Cancel field сохраняет более новый Raw и позволяет выбрать другую строку. |
| RAILS06-06 — устойчивые ссылки на файлы; закрыто | WorkspacePreferences хранит URL и bookmark; WorldLocations сохраняет недоступные recent-ярлыки. | Stale-ссылка обновляется; старый формат совместим. Locate предлагает выбрать новый путь. Явное открытие и проверка исходника Save сохранены. | [Debug/Release и границы](../../measurements/file-bookmarks-2026-11-09.json): два переноса, миграция, повреждение, Cancel и 128 паков. Отметки коллекции не переносятся. |

Формы проверены offscreen. У Cancel field подтверждены наличие, размер 28 pt,
сохранность Raw операцией отмены и привязка действия по коду; живые pointer/фокус
и синтетический AX press не заявлены проверенными. Нативная клавиатура DisclosureGroup
остаётся штатной; отдельной живой приёмки клавиатуры этот блок не включает.

Семантика отбрасывания старых событий определена в [BufferingPolicy Swift](https://docs.swift.org/main/documentation/swift/asyncstream/continuation/bufferingpolicy/).
Ожидание готовности должно опираться на события по [рекомендациям Apple для Mac](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/Timers.html).
Блокирующий I/O следует выносить из cooperative executor по [Swift concurrency WWDC22](https://developer.apple.com/videos/play/wwdc2022/110350/);
SDK предоставляет [FileHandle.readabilityHandler](https://developer.apple.com/documentation/foundation/filehandle/readabilityhandler)
и [Process.terminationHandler](https://developer.apple.com/documentation/foundation/process/terminationhandler).
Контракты UI: [isExpanded](https://developer.apple.com/documentation/swiftui/disclosuregroupstyleconfiguration/isexpanded)
и [NSOutlineView](https://developer.apple.com/documentation/appkit/nsoutlineview).
[URL bookmarks](https://developer.apple.com/documentation/foundation/nsurl/bookmarkdata(options:includingresourcevaluesforkeys:relativeto:))
могут находить перенесённые файлы при поддержке файловой системой; это не гарантия
поиска любой копии на любом диске.

## Оболочка после выбора поведения

По [0434](../decisions/0434-native-platform-mechanisms.md) выбраны системная задержка
обычных подсказок, overflow toolbar и изменяемые постоянные панели. Конкретные
требования [канонов UI](../ui.md) обновляются вместе с соответствующим блоком кода;
функции инструментов и пространственные манипуляторы сохраняются.

| Порядок | Основание в коде | Предлагаемый блок | Условие принятия |
|---|---|---|---|
| RAILS06-07 — общие команды окна; закрыто | [WorkspaceWindowToolbar](../../Modules/Shell/Sources/App/WorkspaceWindowToolbar.swift) размещает PixelUI-команды в NSToolbar; loading/Issues/Lighting/info/FPS — в правом titlebar accessory. Расчёт рядов и ширины toolbar в сцене удалён. | Системный overflow, словесный Save и прежние EditorCommand/ApplicationMenu; старые действия отвергаются после смены документа, комнаты или цели Save. [0506](../decisions/0506-native-workspace-toolbar.md). | [Отчёт](../../measurements/native-toolbar-2026-11-10.json): полный Release — 135 и 1 opt-in skip; Debug — широкий проход и 12 целевых после исправлений; ASan — 10; quick. Offscreen 1040/1280/1440, реальный Save/reopen, lifetime и overflow. Живые мышь/фокус/VoiceOver не заявлены. |
| RAILS06-08 — постоянные панели; закрыто | [WorkspaceSplitView](../../Modules/Shell/Sources/App/WorkspaceSplitView.swift) размещает правую колонку в NSSplitViewController; Surface и два среза, либо шесть проекций Isolate получают фактическую ширину 240–480 pt. | Ширина сохраняется; Map/Atlas занимают всю область, возврат восстанавливает колонку. Левые формы и пространственные ручки остаются в сцене. 3D, framing и ввод используют реальный viewport без повторного отсечения. [0507](../decisions/0507-native-workspace-pane.md). | [Отчёт](../../measurements/native-pane-2026-11-10.json): Release — 180 и один opt-in skip; широкий Debug и целевые повторы; ASan — 8; quick. Offscreen 1040/1440 и высота 480, window-coordinate pick, prefs, Map/Isolate/return, environment и освобождение. Живой drag/фокус/VoiceOver не заявлены. |
| RAILS06-09 — штатная помощь; закрыто | [HoverHint](../../Modules/UI/PixelUI/Sources/HoverHint.swift) использует NSView.toolTip и сохраняет геометрию и accessibilityHelp; собственные реестр, tracking areas, таймер, монитор и карточка удалены. | Системные задержка, размещение и закрытие; текст действия и причина отказа сохранены. Перекрытие снимает tooltip, удаление — также accessibilityHelp. | [Offscreen-результат](../../measurements/native-help-2026-11-09.json): Debug 143, Release 141 и 2 после исправления тестового async helper, ASan 9. Одна opt-in съёмка пропущена. Живые pointer/VoiceOver/фокус и показ в popover не заявлены проверенными. |

Опоры SDK: [toolbar и overflow](https://developer.apple.com/design/human-interface-guidelines/toolbars),
[размеры и сворачивание панелей](https://developer.apple.com/documentation/appkit/nssplitviewitem),
[inspector](https://developer.apple.com/videos/play/wwdc2023/10161/),
[help и accessibility hint](https://developer.apple.com/documentation/SwiftUI/View/help%28_%3A%29-6oiyb).
Для новых или неоднозначных действий [Apple рекомендует понятные подписи](https://developer.apple.com/design/human-interface-guidelines/buttons);
наличие SF Symbol само по себе не делает действие узнаваемым.
Списки без стрелок — явное пожелание из [MAP04-09](https://github.com/kirimba1024/structura/blob/v0.3.0/docs/research/2026-11-04-claude-maps-feedback.md#map04-09--уточнение-стрелки-и-все-выпадающие-списки--дословно),
а PixelChoiceMenu уже использует NSPopUpButton. Возвращать стрелки или переписывать
этот контрол по одному имени Pixel не требуется.

## Производительность после исходного замера

| Порядок | Основание в коде | Кандидат изменения | Сравнение и граница |
|---|---|---|---|
| RAILS06-10 — вращающееся превью; сравнение закрыто без GPU-миграции | [CatalogPreview](../../Modules/UI/DataUI/Sources/CatalogPreview.swift) сохраняет растры; [ResourceBrowser](../../Modules/UI/DataUI/Sources/ResourceBrowser.swift) теперь перезапрашивает один кадр при изменении Reduce Motion. Текущая Wiki уже статична. | [0509](../decisions/0509-catalog-preview-cost-and-motion.md): 128 px — около 172 мс/42 мс CPU и 4 МиБ; готовый GPU renderer — около 133 мс, отдельный — ещё 19 мс/37 МиБ. Выигрыш целого виджета и энергии не доказан. | [Все образцы, Debug/Release и quick](../../measurements/catalog-preview-2026-11-10.json). Девять CPU и семь GPU сценариев, без новых runtime-зависимостей/lifetime. Проба offscreen, кадры GPU без pacing; энергосбережение и новый скрытый GPU UI не заявлены проверенными. |
| RAILS06-11 — сброс горячих кэшей; замер закрыт без изменения | [RenderBlockCache](../../Modules/Engine/Assets/Sources/RenderBlockCache.swift) и [MaterialLibrary](../../Modules/Engine/Assets/Sources/Materials.swift) сохраняют пределы 4096/8192 и прежнюю политику. | [0508](../decisions/0508-measured-cache-overflow.md): на 256 горячих vanilla-состояниях восстановление после переполнения стоит 1,01/1,71 мс; полный terrain-пакет — 3,14 мс. Новый LRU не оправдан этим масштабом. | [Release и quick, все образцы](../../measurements/material-cache-2026-11-10.json): девять сценариев по три образца, точное совпадение terrain. RSS относится ко всему процессу. Большая палитра и полный R512 остаются в R1/R7/R2; ускорение не заявлено. |

Основа кадров уже штатная: [CAMetalDisplayLink](https://developer.apple.com/documentation/quartzcore/cametaldisplaylink)
используется MetalSurface. Ограничения [NSCache](https://developer.apple.com/documentation/foundation/nscache/totalcostlimit)
не равнозначны нашим бюджетам. Для WorldDocument, точного NBT, файлового Save и
общих квот WorkPool сохраняются нынешние обязанности; миграция на NSDocument,
SwiftData или новый executor не следует из этого плана.

Перед каждым блоком сверить текущий код и смежные UI03/SEP06/R1/R7, чтобы не повторять
чужую завершённую работу. Сначала доказать конкретный отказ или снять исходный замер,
затем менять одну обязанность. Нужные сценарии, ревью и неизменный снимок выбираются
по [правилам разработки](../dev.md). Новые внешние зависимости этим блокам не нужны.
