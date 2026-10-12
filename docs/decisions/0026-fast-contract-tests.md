# 0026: короткий контур контрактов

`./dev test fast` направляет Minecraft/WorldModel/Concurrency/FileIO/Formats/
Document/WorldFiles/Diagnostics в чистые targets, а DocumentRead/History и
Save/SaveRetry/SaveResponsiveness/AlgorithmCancellation — в headless Xcode bundle.
Прогон 12.10: 119 пакетных + 28 Xcode, 0 skips/failures, 24,30 с с тёплой сборкой.
Каждая из трёх 100-шаговых последовательностей — 1,18–1,39 с.
Команда не расширяет ни один выбранный сценарий до всего GUI.

Save и асинхронный жизненный цикл всё ещё требуют соседних сценариев владельца,
Release и ASan; fast не заменяет GPU, мышь/фокус, native sheets или Minecraft.
Карточка Shell теперь указывает существующие сценарии вместо неизвестной группы Shell.
Корпус T1, карантин T4 и полный R3 остаются отдельными условиями подробного плана.
