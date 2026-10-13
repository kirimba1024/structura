# Причины блокировки основных команд

13.10.2026: часть R5. EditorCommand даёт причину только для уже запрещённой команды;
enabled и защита perform остаются прежними. ActionBar использует эту причину в help
у Undo/Redo/Apply/Cancel/Save, включая режим player preview. Тексты английские.

| Команда | Что блокирует |
|---|---|
| Undo/Redo | текущая правка/история, preview, player preview, stroke, чтение clipboard; пустая история |
| Apply | отсутствие preview, stroke, текущая правка; у player preview ещё player operation |
| Save | текущая правка, файловая операция, read-only версия мира |
| Delete | отсутствие выбора, текущая правка, временный preview/stamp/stroke |
| Cancel | отсутствие отменяемой подготовки/preview или неактивный документ |

Файловая операция не становится глобальным запретом Apply; активная подготовка
правки сохраняет Cancel. Тесты удерживают реальные task через gate и проверяют
эти независимые разрешения вместе с причиной отказа. Размеры кнопок не меняются.
CommandAvailabilityTests включён в responsiveness. Полный аудит остальных busy-
гейтов, native menus и Save после текущего Apply остаётся R5; очередь Save не добавлена.
По 38 проверок Debug/Release без пропусков; dev runs 104007-95353b / 104312-c3b6a0.
