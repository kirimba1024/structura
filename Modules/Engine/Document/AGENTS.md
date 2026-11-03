# Document

Точные правки, ревизии, selection и история в памяти. Не знает файловые реализации, GPU и оболочку.
Ручной Paint/Erase включает углы ступеней, двойные сундуки и коррекции заборов/панелей/решёток/стен/цепей в один PreparedDocumentEdit; источники проверяются перед Apply, история считает каждую изменённую клетку один раз.
DocumentContext задаёт высоту, версию и рост независимо от права Save; отсутствие DocumentBacking не отключает правила источника.
Не зависит от Meshing/MapsCore; результат правок передаётся их потребителям через DocumentView.
DocumentView сохраняет исходные SkyLight/BlockLight для показа после локальных правок; инвалидация Save отделена от показа ([0404](../../../docs/decisions/0404-saved-light-and-complete-move-preview.md)).
Дайджесты страниц, сущностей и карантина обновляются при изменении своей части; общий ключ собирается из них.
EntityCreation задаёт новому известному мобу PersistenceRequired=1b при отсутствии явного значения; Copy и прежний NBT не меняет.

Вход: WorldDocument, DocumentView, EditProposal; DocumentBacking/PreparedDocumentSave — порты.
Исходники — [Sources](Sources); реализации портов принадлежат WorldFiles.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Document`.
Тесты: `./dev test Document DocumentTests DocumentHistoryTests SaveTests SaveRetryTests`.
`Document` включает пакетные тесты, `DocumentTests` — Xcode-класс; пакет один не закрывает Save/Undo.
Дополнительные gates выбираются по затронутому сценарию, не по импорту.
Подробности и открытые находки: [долг](../../../docs/debt.md).
