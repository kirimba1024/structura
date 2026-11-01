# DataUI

Повторно используемые формы. Данные, Binding и действия передаются явно; нет зависимостей на оболочку.

Исходники: `Modules/UI/DataUI/Sources`.
InventoryWorkspace/InventoryGridPanel — формы; состояние ввода принадлежит DataEditing.
WikiArticleCard/WikiRecipeView получают проверенные Assets-значения и действия; адрес/история принадлежат Shell, чтение — Assets.
Каноны: [UI](../../../docs/ui.md).

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map DataUI`; тесты — `./dev test ResourceBrowserWorkflowTests ResourceSearchTests DataEditing InterfaceTests`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
