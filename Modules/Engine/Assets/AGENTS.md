# Assets

BlockTextureLoader передаёт согласованные отказы PNG/mcmeta в объектный atlas через готовые blockFallbacks. PixelImage проверяет metadata и пиксельный бюджет до decode; ObjectAtlas и PaletteTextures ограничивают суммарные исходники.

Материалы, модели/квады, текстуры, каталоги клиента и ресурсные заметки. Не хранит атлас у каждого меша. GPU-ресурсы принадлежат Rendering.
MaterialLibrary.identity сохраняется у копий одного значения; загрузка нового набора создаёт новую identity независимо от fingerprint.
MaterialLibrary хранит результат загрузки BlockCatalog; ошибка входит в resourceIssues, данные каталога участвуют в ключах кэша. Геометрия предметов читает эту готовую версию.
BlockTraits классифицирует категории без каталога; свет и terrain получают готовый каталог явно. terrainSurface и terrainMaterial используют одни природные категории/теги; кисть исключает bedrock. Неизвестные потребляемые свойства не превращаются в нулевой свет или грунт.
WikiLibrary читает типизированные статьи Bundle вне GUI, проверяет профиль/хеши и держит два пакета; drafted не означает accepted. Точный summary отделён от family overview; одно редакторское familyID не создаёт UI-варианты. ResourceRecipes разрешает локальные loot-ссылки и item tags с исходными условиями; отсутствие/цикл остаются unresolved, корректная таблица без pools — пустой. Обход отменяемый и ограниченный; используется прежний кэш 32 результатов ([0646](../../../docs/decisions/0646-local-loot-table-and-tag-references.md)).
Loot-функции применяются от entry через pool/table к внешней ссылке; furnace_smelt использует один ограниченный индекс рецептов выбранных архивов. Условный исход сохраняет прямое/обратное условие; неизвестная функция не выдаёт выдуманный предмет ([0647](../../../docs/decisions/0647-conditional-loot-and-shared-reference-card.md)).
LootCondition сохраняет составное условие входа в ветку и native-результат expand отдельно от количества предметов. Alternatives/sequence/group не подменяются общей надписью; недостижимые ветви не читаются. Условия/текст входят в общий ограниченный отменяемый обход; AST живёт только внутри запроса.
LootCount вычисляет базовые диапазоны отдельно от rolls и контекстных бонусов. Известные enchantment-правила передают отдельные add/multiply bounds для уровней I–III и условный cap; неизвестный provider остаётся неизвестным. Нулевой stack не выплавляется; поздний set_count может восстановить исходный ID и заменяет прежние поправки. Числовой обход ограничен внутри запроса.

Исходники — [Modules/Engine/Assets/Sources](Sources).
Доступ package, зависимости заданы в Package.swift; внешний вход только Launcher.
Ресурсы читаются из Bundle.module своего target; hosted-тесты используют bundle владельца.
Контракты — [архитектура](../../../docs/architecture.md), проверки — [разработка](../../../docs/dev.md).

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Assets`; тесты — `./dev test Assets`.
Подробности и открытые находки: [долг](../../../docs/debt.md).

RenderBlock хранит native solid для жидкости отдельно от occlusion, включая блоки без обычного terrain-меша; RenderBlockCache переиспользует готовое значение. Неподтверждённый sample отмечает потребляющий TerrainPacket, исходные данные сохраняются.
Тот же lookup JavaBlockSupport готовит luminance; ambientocclusion наследуется по model parent. Координаты света частичных осевых граней готовятся из геометрии, без зависимости от UV. Пересекающиеся variants дают approximate-результат с явной причиной; weighted choices и multipart сохраняются.
