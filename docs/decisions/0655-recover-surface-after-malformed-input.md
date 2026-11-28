# 0655. Восстановление Surface после повреждённого источника

Статус: принято; 43 Debug/ASan-проверки без окон и пропусков.

21.11.2026. [0654](0654-retry-malformed-chunk-reads.md) исправил обычное чтение
и боковые проекции. Surface готовится отдельно: ошибка NBT оставляла receipt,
а повтор подготовки снова декодировал те же байты и добавлял тот же Issue.
Исправление файла не помогало следующему чтению того же WorldStore.

Подготовка запоминает только стадию отказа: terrain или entities. Ошибка передаётся
исходным значением через прежний WorkPool и MapIssue; результат и причина не
оборачиваются. WorldError при разборе удаляет receipt совпавшего terrain digest,
а для entities дополнительно проверяется их digest. Отказавшая сигнатура остаётся
неизвестной и unavailable: повтор Surface не создаёт новый decode/чтение/Issue.
Отказ каталога материалов не означает повреждение bytes и receipt не удаляет.
notGenerated, отмена и отказ планировщика сохраняют прежние отдельные исходы.

Новый запрос source/inputs после ремонта получает свежие bytes. Уточнение к 0654:
WorldCartographySources сбрасывает unavailable при смене terrain **или entities**;
прежняя проверка только terrain блокировала ремонт отдельного контейнера сущностей.
Поздний отказ старых entities не отключает новый снимок при том же terrain.
После actor-переходов проверяется актуальность Surface-сигнатуры и отмена.
Новых очередей, бюджетов, дискового кэша и сохранённых исключений нет.

Расширенный тест Surface проверяет три запроса, один Issue/отказ, удалённый receipt,
одно чтение до ремонта и готовый тайл после нового чтения. Новый тест повторяет
маршрут с повреждённым entities, неизменным terrain и запоздалой отметкой отказа.
Отказ каталога отдельно подтверждает сохранение исправного receipt.

Первый набор: 36/37, три assertion у нового entity-сценария выявили сохранённый
unavailable. Изменена только его проверка в WorldCartographySources; повторный
набор прошёл 40 пакетных и 3 проверки доставки Issues приложением. Проверены
reuse, вытеснение, отмена, смена конфигурации и исходные ошибки чтения.
[Команды, PID, SHA и итоги](../../measurements/surface-read-recovery-2026-11-21.json).

Маленькие временные регионы; World A, окна, загрузки и Release не использовались.
Причины исторических 4943 отказов по прежнему счётчику не восстанавливаются.

28.11.2026. Surface передаёт статус незавершённой генерации как результат
из `WorkPool`. В отчёте `Local surface` проверка учитывается как завершённая;
Surface увеличивает отдельный `notGenerated`, сохраняет неизвестное покрытие и
пропускает повторную подготовку того же снимка. Повреждённый NBT увеличивает
счётчик отказов и сохраняет исходный текст в диагностике и Issues.

Проверки `MapIssueTests`, `MapCachedTerrainTests`, `MapNoticeTests` и
`WorldStoreInvalidationTests/testUnfinishedGenerationKeepsItsReceiptWithoutRecordingAReadFailure`
прошли 21/21 без пропусков. Runner выполнил `swift test --jobs 2 --package-path
Modules --scratch-path build/dev/derived/swift-debug --configuration debug
--build-system native --filter <выбранные тесты>`. Прогон
`20261128T100726.712489Z-1461c2`, PID 25058, неизменный SHA-256
`2b0da8783aaaa89cdc569771ee9bbef3996d9b2a586c016533463997fb7af81d`,
лог `package-tests.log`. Проверены нулевой счётчик без готового тайла, реальный
отказ с одним Issue и успешный ремонт, отмена и смена источника.

Дополнительный фильтр `MapIssueTests/testSurfaceAfterGenerationDistinguishesKnownAirFromMissingCoverage`
прошёл 1/1 в `20261128T101144.187772Z-875e08`, PID 27957, неизменный SHA-256
`afa8f342edc22a6f21cd8d58baa3d34dcb65e44c5faac1a4c893e97e37808cc4`,
лог `package-tests.log`. После повторного чтения того же чанка Surface показывает
известный воздух без высоты. Участок без сохранённого чанка остаётся неизвестным,
соседний готовый тайл сохраняется. Хеши production-файлов совпали между прогонами.

28.11.2026. Сборка кадра Surface из готовых плиток передаёт отказ через общий
MapIssue. Запрос удерживает обработчик своей конфигурации. Если очередь
заполнена, Issues показывает исходную причину расчёта, а карта сохраняет
последний кадр. Следующий запрос после освобождения очереди может опубликовать
новую область. Отмена проходит через существующий фильтр MapIssue.

Тест `MapIssueTests/testSurfaceFrameQueueRefusalReportsItsCauseAndKeepsTheLastFrameUntilRetry`
подтверждает один Issue, отсутствие нового кадра до освобождения очереди и
успешную публикацию при повторе. Прогон
`20261128T105431.722326Z-be4a14` дал 22/22 в Debug без пропусков. Команда
`swift test --jobs 2 --package-path Modules --scratch-path build/dev/derived/swift-debug --configuration debug --filter 'MapCachedTerrainTests|MapIssueTests|MapNoticeTests' --build-system native`.
PID runner 56005, журнал `package-tests.log`, SHA-256 неизменного снимка
`630e3addaf9807590308414b70ff89beba05cc6100bd10ac26423f1720e20b94`.
