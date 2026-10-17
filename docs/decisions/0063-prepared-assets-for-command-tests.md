# 0063 — Готовые ресурсы для проверок отклика команд

CommandAcknowledgementTests переиспользует TestResources.materials через существующий
preparedMaterials. Подготовка вне MainActor; реальные DocumentSession, команды,
временные файлы и все 30 ожиданий 11 тестов сохранены.

Загрузка и актуальность ресурсов остаются в ResourceReuseTests и сценариях Open.
14.10 общий EditorFeedbackFixture не менялся. Отдельный кэш не добавляется.

Один Debug-прогон класса: 49,4 → 11,5 s, включая сборку; это цена проверки,
не ускорение приложения. Debug fast + ресурсы: 250 passed; Release отклик + ресурсы:
18 passed, без пропусков. Команды, PID и снимки — [результат](../../measurements/developer-feedback-2026-10-14.json).

17.10 общий EditorFeedbackFixture.open также получает готовые TestResources.materials
через preparedMaterials. Первая подготовка идёт вне MainActor; ошибка отмечается
XCTFail. Документы, renderer, операции и assertions прежние. ResourceReuseTests и
OpeningTests продолжают загружать ресурсы обычным путём; код приложения не меняется.
Восемь EditorFeedbackTests под ASan: сумма времени тестов 101,020 → 17,025 s,
8/8 passed в обоих процессах. Это один контроль до/после, не статистическая оценка
и не ускорение приложения. [Проверки и пределы](../../measurements/developer-feedback-2026-10-17.json).
Расширенная проверка воспроизвела три ошибки и со старым fixture: сценарии Preview
не включали его явно после перехода структур к прямому применению. В них задан
setApplyImmediately(false); ожидания результата и проверки Cancel/Undo сохранены.
Итоговый снимок f3c573094017: Debug, Release и ASan — в каждом 24 пакетных теста
и 308 сценариев приложения passed; пять дополнительных perf-тестов пропущены.
