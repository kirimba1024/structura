# 0063 — Готовые ресурсы для проверок отклика команд

CommandAcknowledgementTests переиспользует TestResources.materials через существующий
preparedMaterials. Подготовка вне MainActor; реальные DocumentSession, команды,
временные файлы и все 30 ожиданий 11 тестов сохранены.

Загрузка и актуальность ресурсов остаются в ResourceReuseTests и сценариях Open.
Общий EditorFeedbackFixture и приложение не изменены. Отдельный кэш не добавляется.

Один Debug-прогон класса: 49,4 → 11,5 s, включая сборку; это цена проверки,
не ускорение приложения. Debug fast + ресурсы: 250 passed; Release отклик + ресурсы:
18 passed, без пропусков. Команды, PID и снимки — [результат](../../measurements/developer-feedback-2026-10-14.json).
