# 0454. Общая обвязка задач History

07.11.2026. `EditingSession.clearHistory` и `navigateHistory` используют один
приватный `runHistory`: ID операции, диагностика, обработка ошибки/отмены,
освобождение задачи, обновление статуса и baseline общей истории.
Проверки доступности и конкретные операции остаются у вызывающих методов;
порядок завершения и тексты сообщений сохраняются. Нового исполнителя нет.

Регрессионный тест отменяет Undo и Clear до исполнения, проверяет сохранность
содержимого и истории, снятие busy и последующие Undo/Redo. Соседнему тесту
карты потребовались явные `CGFloat.infinity`/`CGFloat.nan` для компиляции.

Проверка: `./dev test DocumentHistoryTests EditorInteractionHistoryTests SelectivePlayerHistoryTests EditingCancellationTests HistoryInspectionTests MapMiniViewportTests/testInvalidOrEmptyMiniNavigationDoesNotPinOrPoisonTheViewport --configuration Debug`
и та же команда с `--configuration Release`: по 30 тестов, без ошибок и пропусков.
Оба прогона сохранили неизменный SHA-256 исходников
`d0b481f166c399f94d8c45e5c803be42ef9779b9f1f60471f98e8406e4c0095a`, HEAD `137c7124`.
Debug: `20261107T095700.478839Z-7cfb25`, PID 67761; Release:
`20261107T095731.741252Z-f2bdf8`, PID 67958. Команды, хеши и ограниченные логи —
в штатных отчётах `build/dev/runs`; копий исходников и успешных xcresult нет.

Общий `./dev check --quick` остановился на форматировании `Modules/Package.swift`.
Формат трёх затронутых Swift-файлов, архитектура, карта модулей и 226 тестов
инструментов пройдены отдельно: `20261107T100819.947077Z-dde191`, PID 70323,
с неизменным снимком. Файлы History и его регрессионного теста сохранили
проверенные в Debug/Release хеши; manifest в этот блок не менялся.
