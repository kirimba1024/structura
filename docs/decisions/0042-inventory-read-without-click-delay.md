# Инвентарь без фиксированной паузы

13.10.2026: кандидат 35 ms из R6. InventoryGridPanel больше не ждёт перед
чтением NBT: открытие, смена списка, Set slot и Empty запускают существующий
worker сразу. Правка ID/Count до принятия не меняет SNBT и не вызывает refresh.

Разбор, подбор видимых слотов и подготовка иконок остаются вне MainActor.
WorkPool.inventory допускает одну операцию; смена task отменяет очередь/разбор,
проверка отмены и исходного текста защищает установку результата. Нового кэша,
таймера и отдельного исполнителя нет. Сырые правки SNBT также не задерживаются
искусственно; ошибочный текст по-прежнему показывает ошибку.

Проверки: InventorySlotSessionTests, InventoryItemWorkflowTests,
InventoryItemCopySessionTests, UserScenarioRepairTests, InventoryPreservationTests
и offscreen InterfaceTests. Сохранность typed NBT и чужих полей проверяется
отдельно от раскладки. Устранение паузы не доказывает input-to-present.

Debug и Release: по 50 проверок, без пропусков, снимок `576aa8cd88bc`.
Прогоны: `20261013T112527.447392Z-26a025`, `20261013T112729.084618Z-04eb65`.
