# WorldOracle

Headless-инструмент T1/T8: читает ограниченный мир, правит временную копию теми же
Document/WorldFiles и проверяет блок/UUID после перезаписи сервером.
Не запускает Java, окна и скачивания; серверным процессом владеет tools/server-check.py.

Sources компилируется WorldOracle; приложение и Engine от инструмента не зависят.
Только копия с маркером `.structura-oracle-copy` допускает Edit. Verify ничего не пишет в мир.
NBT и сохранение принадлежат существующим владельцам; oracle не задаёт новую схему.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev test WorldOracle`; сборка — `swift build --package-path Modules --product structura-world-oracle`.
Настоящий сервер требует путей и принятой пользователем EULA; синтетические проверки не закрывают T1/T8.
