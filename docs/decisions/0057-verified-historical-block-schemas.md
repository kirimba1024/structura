# 0057 — Точные схемы 1.20.4/1.20.5 из установленной игры

Headless DataMain дал 1058/1060 блоков с defaults и допустимыми properties.
Client JAR и библиотеки проверены по SHA-1 manifest; скачиваний нет.
338/339 определений прежнего JavaHistorical отличаются от игры, главным образом
из-за отсутствующего waterlogged. Эта таблица остаётся переводной, не строгой схемой.

JavaBlockSchemas.json.gz хранит 17,1 KiB подготовленных схем у Formats.
JavaBlockRegistry владеет готовыми именами/свойствами для точных DataVersion
3700/3837; 3955 использует проверенный текущий каталог. Общая подготовка мира и
JavaTranslation.upgrade используют эти же определения: wet stairs/leaves больше
не отклоняются, вода и соседние клетки сохраняются. Переводы и предупреждения
остаются у JavaTranslation; источник не изменяется.

Компактные fixtures сохраняют только исходные default state records и properties;
тест отдельно сравнивает каждое имя/default/value с runtime-схемой. Большие reports
остаются в build с provenance. Непроверенные DataVersion не получают строгие
свойства по близости номера. 1.20.1, experimental flags и серверная приёмка открыты.

[Проверка](../../measurements/verified-historical-block-schemas-2026-10-14.json):
193 Debug, без пропусков; Release/ASan этого блока ещё не выполнялись.
