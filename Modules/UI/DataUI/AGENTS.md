# DataUI

Повторно используемые формы. Данные, Binding и действия передаются явно; нет зависимостей на оболочку.

Исходники: `Modules/UI/DataUI/Sources`.
InventoryWorkspace при selectedObject держит одного владельца без пассажирского выбора; NBTPropertiesPanel показывает общие действия и Mixed без индивидуальной агрегации.
InventoryWorkspace/InventoryGridPanel — формы; состояние ввода принадлежит DataEditing.
Иконки и геометрия ресурсов готовятся общим Analysis.ResourcePreview; CatalogPreview владеет только запросом, свежестью и доставкой изображений. ResourcePicker использует общий ResourceIcon после готовности поиска; ошибка отличима от отсутствия модели, видна у иконки и в Issues. Имя/ошибка поиска принимаются только для текущих ID, kind и identity материалов. Версия входит в ключ кадров, SF Symbols пустого просмотра остаются у CatalogThumbnail.
NBTOutlineView получает полный root и раскрывает ветви по запросу; NBTFieldSession.rows передаётся только для непустого поиска.
SaveFormat сохраняет порядок и названия пунктов UI; расширения структур берёт из StructureFileFormat владельца Formats.
ResourceBrowser хранит выбор карточки отдельно от native field editor; ResourceBrowserKeyInput принимает события только своего окна и контрола внутри каталога, оставляет marked text нативному вводу и снимает монитор при отсоединении. onClose возвращает закрытие полю/слоту. ResourcePicker отклоняет callback старого экземпляра, Inventory связывает его с владельцем и слотом.
ResourceBrowserSession публикует картинки и ошибки одной страницы вместе; сбой отдельного ресурса виден через CatalogThumbnail и Issues, без блокировки остальных карточек. Отсутствие модели и отмена нейтральны; поздние страницы отклоняются.
Выбранный слот имеет прямые предмет/Quantity/Remove; Item data раскрывается в той же форме. Принятые операции живут в InventoryInputSession независимо от показа; Update item не нужен перед общим Apply/Save.
Слоты доступны после InventoryGridData; InventoryImages выдаёт по две иконки через прежний worker, между порциями доступен ввод. Ошибка отдельного ID не скрывает другие значки, видна у слота и не кэшируется как готовая; подтверждённое отсутствие кэшируется. Выбранный непринятый предмет использует ResourceIcon. Смена материалов не перечитывает NBT и не сбрасывает готовность слотов; общий кэш картинок/ошибок не больше 256 ID.
WikiArticleCard/WikiRecipeView получают проверенные Assets-значения, готовый просмотр и действия; адрес/история принадлежат Shell, чтение — Assets. Карточка показывает все разделы и рецепты в одной статье; источники раскрываются на месте.
ResourceLootCard — общий показ loading/missing/error/ready/partial для Wiki и ResourceReference, с условиями и переданным предметным переходом. ResourceReference связывает чтение с identity материалов и ticket; поздний ответ не заменяет новую цель ([0647](../../../docs/decisions/0647-conditional-loot-and-shared-reference-card.md)).
Base amount и Rolls остаются отдельными. With Looting/Fortune показывает готовые границы одного результата I–III до explosion losses; исходные add/multiply-правила доступны в hint, cap/limit сохраняются. Неизвестные/смешанные контексты показывают прежние явные правила без общего числа. Condition chance относится к одному условию, без зачарования/I–III. Числа готовит Assets; форма не складывает независимые исходы или rolls. Item data rules идут в исходном порядке, копируемые значения зависят от источника.
ResourceReference/ResourceGuidePanel передают книге точные ID и kind через openResource; добыча использует тот же callback с item. Переход и закрытие поверхности принадлежат Shell ([0648](../../../docs/decisions/0648-reference-book-opens-the-typed-local-resource.md)).
Каноны: [UI](../../../docs/ui.md).
BlockConditionsPanel получает независимый Binding операции; простая форма использует выражения Voxel, непредставимый или неверный текст сохраняется только для чтения. Высоту задаёт Select; прежний height требует явного Use selected area или Clear, полей Y и входа формул нет. BlockStateFields меняет только явно выбранное свойство. ResourceBrowser удерживает точный offset первой карточки при смене размера страницы.
ResourceBrowserGeometry задаёт размеры карточек, ёмкость страницы и высоту целых рядов; Paint использует тот же расчёт для устойчивой компактной сетки.
PositionTextFields показывает строковые XYZ с метками осей и blocks, сохраняя незаконченный ввод; диапазон передаёт владелец. Properties получает единицы/ограничения из NBTProperty, RotationValuesPanel — описание угла от владельца позы.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map DataUI`; тесты — `./dev test ResourceBrowserWorkflowTests ResourceSearchTests DataEditing InterfaceTests`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
