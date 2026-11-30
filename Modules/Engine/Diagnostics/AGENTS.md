# Diagnostics

Ограниченные окна измерений, память процесса, отчёты и разбор crash hints. Не меняет документ и спрос.
ProcessMemory.observing держит агрегаты только на время операции; пробы вне GUI,
отмена останавливает сбор, максимум выборки не объявляется точным пиком.
RuntimeFrame сохраняет подготовленный Preview и ревизии terrain вместе с frame ID; поздние GPU/present callbacks меняют только свой кадр. recordedFrames читает ограниченное окно без заимствования соседнего результата.

Исходники — [Modules/Engine/Diagnostics/Sources](Sources).
Доступ package, зависимости заданы в Package.swift; внешний вход только Launcher.
Контракты — [архитектура](../../../docs/architecture.md), проверки — [разработка](../../../docs/dev.md).

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Diagnostics`; тесты — `./dev test Diagnostics`.
Подробности и открытые находки: [долг](../../../docs/debt.md).

CrashReportHint сохраняет класс player/entity/block отдельно от resource ID; Shell направляет профиль в Players, не в колонку (SEM34).
