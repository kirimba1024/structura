# Рабочая очередь Structura

Здесь незакрытые разработка, проверки и замеры. Приёмку проводит исполнитель. Результаты — [реестр](research/2026-10-28-claude-followup.md), [решения](decisions/README.md), [измерения](../measurements/README.md).

## Как брать работу

1. Продолжать текущую задачу пользователя. Первый доступный незакрытый пункт брать только по поручению работать с очередью. Новый контекст не меняет цель; [порядок чтения](../AGENTS.md#контекст-задачи), [возврат к задаче](dev/verification.md#возврат-к-задаче).
2. По просьбе пользователя: все доступные изменения порученного плана → ревью → неизменный итоговый снимок → один достаточный набор проверок. Промежуточных сборок и тестов нет; Release не запускается автоматически.
3. Сохранить команду, PID, SHA исходников и результат компактно. Общий runner один; во время прогона не менять исходники. Внесённый код закрывается подтверждённым результатом.

Приоритет: порча данных → целый рабочий маршрут → локальное исправление → измеренная задержка/память → структура.
Необходимую защиту добавлять вместе с исправлением. Новые возможности — по выбору пользователя; [IDEA06-01…20](proposals/2026-11-06-deferred-ideas.md) отложены, реализация не выбрана.
Поручение 09.11: проходить открытую очередь без задач, требующих модов и их ресурсов.

## Очередь — уточнено 22.11

**Isolate, BUG23-04 и ранний Atlas ✓:** [жесты, поворот повторов и цветная карта](../measurements/placement-atlas-acceptance-2026-11-29.json). [BUG23-21](decisions/0704-captured-source-version-before-move.md) и [25/26](decisions/0705-native-entity-versions-in-transfer.md) закрыты. [QUALITY25](research/2026-11-25-code-review.md) ✓. [Bat и подписи гизмы](research/2026-11-28-animation-ui-feedback.md) ✓.
Далее — доступные [задачи 10–14.11](research/2026-11-10-live-editor-fixes.md); принятые исправления повторно не брать.
Приняты [объёмы Isolate](decisions/0576-independent-isolate-volume-publication.md) и [этапы кадра K5](decisions/0577-named-scene-preparation-and-submission.md).
Приняты [S2](decisions/0581-owned-tool-restoration-and-flight-transitions.md) и [M3/S3](decisions/0580-workspace-drain-and-independent-editing-tests.md).
Принят [LGM18](decisions/0622-physical-saved-light-and-unambiguous-models.md).
**UX11:** [инструменты и меню](research/2026-11-11-editor-simplification.md), [UI 0600–0620/0641–0651](decisions/README.md), [Extend layer](decisions/0656-extrusion-preview-continuity.md) и [цель меню](decisions/0657-selection-actions-follow-presented-preview.md) приняты. [FLICKER-15](../measurements/interface-flicker-audit-2026-11-23.json) перепроверен offscreen.
UI: [0553/0561/0565/0583/0587/0566/0562](decisions/README.md) приняты. Два широких ASan-сценария компоновки открыты при конкретном риске. [Требования](decisions/0548-predictable-tool-panels-and-simple-input.md).

1. **CLEAN03 — в работе:** [очистка и надёжность](research/2026-11-03-claude-cleanup-and-strength.md),
   [манёвренный код A1–A7](research/2026-11-03-claude-maneuverable-code.md), [инструмент и цель](debt.md#queue-simplification), [условия 0411](decisions/0411-current-rules-and-targeted-checks.md).
   Каталоги — [0534–0536](debt.md#queue-maintenance); [проверки точки ST4](decisions/0584-optional-world-point-to-cell-conversion.md) и [K3](decisions/0579-checked-region-geometry.md) закрыты. Далее — конкретные отказы и измеренные структурные улучшения; горячий код — по отдельному замеру.
   [ST3](debt.md#queue-maintenance): native-панели, каталог, формы и смена viewport проверены. [Повтор переходов World, Map и Isolate](../measurements/placement-atlas-acceptance-2026-11-29.json) ✓.
   [Стержень 06.11](proposals/2026-11-06-core-strengthening.md): далее — конкретные разрывы двух равноправных маршрутов.
   **PRED18:** [01/02/03/04/05 закрыты](decisions/0623-explicit-nbt-palette-and-visibility-mapping.md): NBT, Bedrock, DDA, bubble column и первый fluid tick 5/10/30; native 1.21.1 на установленном клиенте, без отдельного server JAR и скачиваний.
2. **Запись и игровая семантика.** Открыты непроверенные варианты роста и версии. [Рост на Java 1.20.4 и 1.20.5](../measurements/natural-growth-older-java-2026-11-29.json), [костная мука](decisions/0590-native-bone-meal-plant-and-tree-families.md), [столбцы и плоды](decisions/0582-column-fruit-growth-and-explicit-limits.md), [деревья и распространение](decisions/0585-native-trees-and-ecosystem-growth.md), [опоры и жидкости](decisions/0530-paired-plant-supports-and-native-growth.md). Результаты и условия — [работы владельцев](debt.md#owner-work).
3. **Качество:** [кандидаты читаемости](debt.md#queue-readability), [оставшаяся уборка](debt.md#queue-maintenance).
   Сохранять пересечения внутри одного блока; Claude-1 остаётся кандидатом.
4. **R7/S4/A4:** [аудит](research/2026-11-13-remeshing-preview-audit.md), [R512](decisions/0653-preview-working-set-in-a-loaded-r512-world.md), FLICKER-10/11/20 ✓. [Save с удержанием XY/ZY](decisions/0825-saved-columns-recover-before-slice-publication.md) ✓. [Крупное обновление карты измерено](../measurements/entity-orientation-and-map-updates-2026-11-29.json).
5. **Работы владельцев:** [UI24/UI25, UX21–23, мир A, данные, ресурсы и прочие admin-пункты](debt.md#owner-work).
   [G6/G9 и остаток G7](research/2026-10-28-claude-followup.md#ownership-findings) — кандидаты, не новая принятая функциональность.
6. **M1/M2/M4:** [T12, R512, доставка кадра и typed round-trip offscreen ✓](debt.md#automatic-checks).
7. **Ресурсы/Wiki:** UI28-15, [редактура](proposals/2026-10-28-editorial-wiki.md), [остаток Creative](decisions/0302-native-creative-catalog.md), нестандартные renderers.
8. **Анимации: AN1/AN3/AN4/AN5 ✓** в принятых границах 1.21.1; [результаты и точный остаток](research/2026-10-28-claude-entity-animation.md#текущий-статус). [Ориентация моделей 0831 ✓](decisions/0831-native-living-entity-orientation.md).
    AN6 — кандидат. [AN2 проверен и измерен](decisions/0455-native-creature-animation-clips.md); перестройка — кандидат. Выполненные позы и клипы повторно не брать.
    AN7/AN8 — отдельные решения. Парящие предметы и выбор клипа — [ITEM04/ANIM04](research/2026-11-04-claude-item-motion.md).
9. **Рендер:** [проверенные поверхности](research/2026-11-25-render.md), [BLEND World/Preview и карточки ✓](decisions/0826-fog-through-preview-handoff.md). [Пересекающиеся грани и остальные семейства](research/2026-10-28-render-surfaces/README.md) открыты.
10. **UX04:** [сводка причин](decisions/0627-bounded-work-failure-reasons.md), [восстановление чтения](decisions/0654-retry-malformed-chunk-reads.md) и [Surface](decisions/0655-recover-surface-after-malformed-input.md) приняты.

**Сводка 29.11:** [рендер, карты и общий прогон](../measurements/render-maps-integration-2026-11-29.json), [UI](../measurements/editor-workspace-panels-2026-11-29.json), [операции и данные](../measurements/data-operations-verification-2026-11-29.json).

**Замечания 14.11:** [старт, History, Wiki, формы, hover, мерцание и Isolate](research/2026-11-14-workspace-feedback.md).
## Сопровождение и условия принятия

Условия — в связанных сценариях и [карточках блоков](debt.md#актуальные-условия).
План не хранит журнал успешных прогонов; пределы — 60 строк и 12 КиБ.
