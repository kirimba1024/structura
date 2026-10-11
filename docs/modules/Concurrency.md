# Concurrency — ограниченное исполнение

WorkScheduler/WorkPool ограничивают CPU/I/O и удержание входов; LatestTask управляет
свежестью ответа; OperationTicket сохраняет личность запроса и поколение; InputQueue различает движения и упорядоченные клики; LoadingProgress
хранит измеряемый прогресс. Зависимостей от других targets нет.

Данные документа, ресурсы, GPU и UI сюда не входят. WorkPool не создаёт отдельную
очередь: он задаёт квоту общему scheduler. Отмена не означает успешное завершение.

`./dev test Concurrency` — 10 прежних InputQueueTests/WorkSchedulerTests
без app host. Связанные ExecutionTests/OperationLifecycleTests остаются в общем
наборе: их общий actor ExecutionGate не требует отдельной инфраструктуры.
`./dev map` сохраняет семантическое имя Execution для прежних контрактов.

RequestTiming.resourceSearch — 60 ms для трёх каталогов ресурсов. Это задержка
поискового ввода; не таймер кадра, сохранения или проверки отмены.
