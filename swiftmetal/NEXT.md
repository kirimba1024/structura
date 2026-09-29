# Продолжение · 29.09.2026

Работаем в main; большой незакоммиченный перенос сохранять целиком. Начало —
EXPERIENCE, DEVELOPMENT, UI; единственная очередь [PLAN M0–M5/PARITY](PLAN.md).
Пользователь просит завершать широкими блоками и быстро. Mac заблокирован;
пользователь 29.09 явно попросил продолжать код без разблокировки. Не повторять
пустые GUI прогоны и не просить unlock снова без нового основания.

## Текущее приложение

Release0.3.0/build3: один Swift/Metal executable, весь обычный native edit→Save→Undo
путь; Worlds/Open A/saves picker; Take/XYZ handles, формы/brush/Extrude, typed NBT/
inventory/entities/passengers/UUID, fragments/anchors. Java palette/Litematic region
chooser и сохранение остальных вариантов. Growth всех native structure formats,
custom heights, создание/удаление пустых world columns с Save/Undo/Redo/reopen.

Последний проход добавил structure SQLite history/cursor/resize/entities с
Undo/Save/reopen/Redo,18 исторических Bedrock схем,30 Java DataVersions→3955,
legacy signs/entities и common Bedrock container/sign NBT с явным allow-loss.
Карты используют полную SurfaceMesh geometry; red entity-deletion ghost; anchors;
geo components6/26/minimum/maximum и цветовые метрики; biome blend5×5 и сохранённый
SkyLight/BlockLight; font space/Unihex/TTF/legacy_unicode; held items, armor trim
palette permutations, small/invisible stands и48 young layers,42 с hierarchy.

Original-only generate/publish/tree сохраняет original SHA и canonical review
outputs; native PNG/WebP/OBJ/STL/GLB/glTF/USDA/USDZ/VOX. USDC — системный usdcat.
Legacy runtime для приложения не нужен; dev generators ещё используют локальную
Java и части legacy, до финального M5 их не удалять.

## Проверки

163 XCTest passed без skips, все прежние regression tests сохранены. Детали и
точный xcresult — [editor-pass.json](measurements/editor-pass.json).
Проверены16 Java format pairs ×3 cycles,884736 blocks Apply/Undo/Redo,
cancel при позднем I/O, полная reversible Bedrock1.21 matrix8303states,
SQLite history после Save/reopen. Независимый Python decoder сверил1620 состояний
18 исторических Bedrock схем. Young geometry сравнена с реальным Minecraft
renderToBuffer, включая hierarchy и armor-slot filtering.

App/ZIP — build/package, запуск двойным щелчком Structura.command.
Текущие логи/fixtures — /private/tmp/structura-native-final/.
GPU validation не сообщила ошибок, world edit smoke revision6/all checks прошёл.
Показанные кадры0: CUA подтвердил locked Mac. Это не visual/performance acceptance.
Ранее принятые captures/A benchmark сохранены как исторические, не текущие.

Исходный мир A только read-only: в нём есть .structura journal, открытие может
запустить recovery. Runtime/Save — исключительно на /private/tmp/structura-completion/A
или синтетических мирах.683 исходных файла проверяются по path/size/mtime.

## Конкретные границы

Полная очередь и владельцы — PLAN/PARITY. Остались world-project Undo history с
несколькими измерениями, произвольные entity/object NBT version schemas и часть
специальных poses/item display transforms. Внешний vanilla font asset index вне
JAR не подключён, swamp noise и relighting не реализованы. Geo fixtures не
прошли исчерпывающую oracle-матрицу. Не засчитывать это как полный паритет.

Приёмка: unlocked interactive/cold-warm-flight-teleport, реальные power-loss/
disk-full/in-game reopen, macOS15, DeveloperID/notarization. Signing identity на
этом Mac нет. Старые libs удаляются лишь после M5, не ради формальной галочки.
