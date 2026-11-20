# Concurrency — ограниченное исполнение

WorkScheduler/WorkPool ограничивают CPU/I/O и удержание входов; LatestTask управляет
свежестью ответа; OperationTicket сохраняет личность запроса и поколение; InputQueue различает движения и упорядоченные клики; LoadingProgress
хранит измеряемый прогресс. Зависимостей от других targets нет.

Данные документа, ресурсы, GPU и UI сюда не входят. WorkPool не создаёт отдельную
очередь: он задаёт квоту общему scheduler. Отмена не означает успешное завершение.
WorkMetrics хранит до восьми доменов/кодов ошибок на категорию и ограниченный последний пример; остаток считается отдельно. Описание вычисляется вне mutex и только при включённой диагностике. Старый отчёт без причин остаётся неизвестным.

`./dev test Concurrency` — InputQueueTests/WorkSchedulerTests и
LatestTaskCoalescingTests (текущий + один последний preview, Cancel), без Launcher. Связанные ExecutionTests/OperationLifecycleTests остаются в общем
наборе: их общий actor ExecutionGate не требует отдельной инфраструктуры.

RequestTiming.resourceSearch — 60 ms для трёх каталогов ресурсов. Это задержка
поискового ввода; ResourceSearchInput отличает его от открытия/кликов/выбора ID.
Не таймер кадра, сохранения или проверки отмены.
LatestTask.waitCancellable отменяет ожидание отдельно от подготовки результата; Cancel самой задачи освобождает всех ожидающих.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Concurrency`; тесты — `./dev test Concurrency`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
