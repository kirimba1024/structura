# Рабочая очередь Structura

Здесь только незакрытая работа ИИ: разработка, автоматические проверки и замеры.
Ручные проверки пользователь выбирает сам; они не являются условием закрытия.
Принятые результаты — [реестр](research/2026-10-28-claude-followup.md), [решения](decisions/README.md) и [измерения](../measurements/README.md).

## Как брать работу

1. Продолжать текущую задачу пользователя. Первый доступный незакрытый пункт брать только по поручению работать с очередью. Новый контекст не меняет цель; [порядок чтения](../AGENTS.md#контекст-задачи), [возврат к задаче](dev/verification.md#возврат-к-задаче).
2. По просьбе пользователя: все доступные изменения порученного плана → ревью → неизменный итоговый снимок → один достаточный набор проверок. Промежуточных сборок и тестов нет; Release не запускается автоматически.
3. Сохранить команду, PID, SHA исходников и результат компактно. Общий runner один; во время прогона не менять исходники. Внесённый код закрывается подтверждённым результатом.

Приоритет: порча данных → целый рабочий маршрут → локальное исправление → измеренная задержка/память → структура.
Необходимую защиту добавлять вместе с исправлением. Новые возможности — по выбору пользователя; [IDEA06-01…20](proposals/2026-11-06-deferred-ideas.md) отложены, реализация не выбрана.
Поручение 09.11: проходить открытую очередь без задач, требующих модов и их ресурсов.

## Очередь — уточнено 22.11

**Сначала [отказы 22.11](research/2026-11-22-live-editor-feedback.md):** небо → Isolate. Проверены Select, Place/Move, шаг/ширина кистей, свет Erase, Terrain (вода и перенос), Undo Players, Grow/Trim, первый Save, Envelope, Animations, луч, предупреждения света/heightmap и захват Copy. [BUG23-21 закрыт](decisions/0704-captured-source-version-before-move.md): Move сохраняет версию захваченного источника. [BUG23-25/26 закрыты](decisions/0705-native-entity-versions-in-transfer.md): сохраняются схемы сущностей и количество предметов.
Далее [остаток замечаний 10–14.11](research/2026-11-10-live-editor-fixes.md); принятые исправления повторно не брать.
Приняты [объёмы Isolate](decisions/0576-independent-isolate-volume-publication.md) и [этапы кадра K5](decisions/0577-named-scene-preparation-and-submission.md); живой клик не проверен.
[S2](decisions/0581-owned-tool-restoration-and-flight-transitions.md) и [M3/S3](decisions/0580-workspace-drain-and-independent-editing-tests.md) приняты: инструмент, переходы, завершение документа и независимые операции; UX11 остаётся открытым.
[LGM18](decisions/0622-physical-saved-light-and-unambiguous-models.md) закрыт: физические samples, partial faces, smooth/flat, variants и порядок quads; 105 ASan-сценариев и ограниченный Release-замер.

**UX11 — в работе:** [упрощение инструментов и меню](research/2026-11-11-editor-simplification.md): независимость настроек и границы задач → понятное размещение окон и устойчивые контролы → Replace без формул → кисти и привычки Minecraft → инвентарь/данные → поиск и остальные контексты.
Вариант: [лёгкое управление у 3D](research/2026-11-11-editor-simplification.md#рекомендуемое-устройство-рабочего-места), компактная форма текущей задачи и действия у объекта.
UX11: [0600–0620, 0641–0651](decisions/README.md) приняты; [Extend layer](decisions/0656-extrusion-preview-continuity.md) проверен offscreen; [привязка меню](decisions/0657-selection-actions-follow-presented-preview.md) исправлена. VISUAL14, чёрный лёд, hover и живые диалоги открыты.
В [0553](decisions/0553-persistent-replacement-and-structured-block-input.md) принят Paint/Replace/Paste; [0561](decisions/0561-selection-inventory-menus-and-brush-width.md) — Select/Inventory, меню, кисти и Search. [0565](decisions/0565-catalog-keyboard-and-selection-context.md) — клавиатура и адресат каталога; [0583](decisions/0583-native-text-and-composition-keep-keyboard-input.md) — native-ввод; [0587](decisions/0587-escape-closes-context-before-preview.md) — уровни Escape; [0566](decisions/0566-classic-controls-in-the-3d-workspace.md) — классические контролы. В [0562](decisions/0562-operation-forms-and-stable-context-actions.md) внесены формы операций; два широких ASan-теста компоновки открыты. Незакрытые требования — в связанных карточках. [Требования](decisions/0548-predictable-tool-panels-and-simple-input.md).

1. **CLEAN03 — в работе:** [очистка и надёжность](research/2026-11-03-claude-cleanup-and-strength.md),
   [манёвренный код A1–A7](research/2026-11-03-claude-maneuverable-code.md), [инструмент и цель](debt.md#queue-simplification), [условия 0411](decisions/0411-current-rules-and-targeted-checks.md).
   Каталоги — [0534–0536](debt.md#queue-maintenance); [проверки точки ST4](decisions/0584-optional-world-point-to-cell-conversion.md) и [K3](decisions/0579-checked-region-geometry.md) закрыты. Далее — конкретные отказы и измеренные структурные улучшения; горячий код — по отдельному замеру.
   [ST3](decisions/0625-data-forms-wait-for-owned-content.md): native-панели/toolbar, каталог/preview и Info/Fields/Inventory приняты; остальные загрузки открыты.
   [Стержень 06.11](proposals/2026-11-06-core-strengthening.md): далее — конкретные разрывы двух равноправных маршрутов.
   **PRED18:** [01/02/03/04/05 закрыты](decisions/0623-explicit-nbt-palette-and-visibility-mapping.md): NBT, Bedrock, DDA, bubble column и первый fluid tick 5/10/30; native 1.21.1 на установленном клиенте, без отдельного server JAR и скачиваний.
2. **Запись и игровая семантика — остатки:** непокрытые случаи роста и версии вне 1.21.1. [0589](decisions/0589-native-bone-meal-through-saved-plants.md)/[0590](decisions/0590-native-bone-meal-plant-and-tree-families.md): 54 случая bone meal через диспенсеры и игрока, ещё 8 водных и 8 гигантских через игрока; остальные варианты роста открыты. [0585](decisions/0585-native-trees-and-ecosystem-growth.md): 20 случаев деревьев/распространения/созревания; [0582](decisions/0582-column-fruit-growth-and-explicit-limits.md): 10 случаев роста и пять остановленных состояний. Снятие опор 19 видов и рост восьми культур в темноте проверены после Undo/Redo и Save/reopen — [11.11](../measurements/reliability-semantics-maps-final-2026-11-11.json). Пары, культуры и жидкости — [0530](decisions/0530-paired-plant-supports-and-native-growth.md), [границы](debt.md#owner-work).
3. **Качество:** [кандидаты читаемости](debt.md#queue-readability), [оставшаяся уборка](debt.md#queue-maintenance).
   Сохранять пересечения внутри одного блока; Claude-1 требует отдельного продуктового решения.
4. **R7/S4:** [аудит](research/2026-11-13-remeshing-preview-audit.md); [отмена и крупные Preview](decisions/0618-cancellable-preview-assembly-and-bounded-audit.md), [поворот копий](decisions/0652-cancellable-placement-transforms.md), [рабочий набор R512](decisions/0653-preview-working-set-in-a-loaded-r512-world.md), [принадлежность кадра, отказы выделения и Release/offscreen внутри приложения](decisions/0619-edit-content-in-presented-frame-diagnostics.md) проверены. Live input-to-present ждёт разблокировки экрана; открыты циклы под давлением памяти и полная энергия CPU/GPU.
5. **Работы владельцев:** [UI24/UI25, UX21–23, мир A, данные, ресурсы и прочие admin-пункты](debt.md#owner-work).
   [G6/G9 и остаток G7](research/2026-10-28-claude-followup.md#ownership-findings) — кандидаты, не новая принятая функциональность.
6. **M1/M2/M4:** [offscreen GPU/lifetime и typed round-trip](debt.md#automatic-checks); остаток M5 — macOS 15/Developer ID при доступном окружении.
   Разделять вычисления, кадр и поставку; не запускать полную матрицу без причины.
7. **Ресурсы/Wiki — остатки:** UI28-15/25/26, MAP28-02, [Wiki](proposals/2026-10-28-editorial-wiki.md), экспорт вкладок модлоадеров и нестандартные renderers.
8. **JIG08-05 — живое окно:** [границы проверки](../measurements/jigsaw-live-2026-11-08.json); для приёмки фокуса, мыши и Open нужен щелчок по видимому тестовому окну.
    Широкий JIG27 [отложен](product/jigsaw-structure-packs.md#оставшаяся-игровая-проверка-jig27); доработки COL03 с registry/ресурсами модов исключены пользователем 08.11.
9. **AN1–AN6:** [остаток поз и клипов](research/2026-10-28-claude-entity-animation.md).
    Idle/Walk, экипировка и посадка — [принятые блоки](research/2026-10-28-claude-entity-animation.md); [AN1](decisions/0640-native-named-model-families.md). Остальное открыто.
    Разворот моделей из 0389 ждёт выбора пользователя; AN7/AN8 — отдельные решения. Парящие предметы и выбор клипа — [ITEM04/ANIM04](research/2026-11-04-claude-item-motion.md).
10. **Поверхности:** [пересекающийся BLEND и остальные native-семейства](research/2026-10-28-render-surfaces/README.md).
    Общий путь мира/Preview открыт. OIT и массовое удаление совпадающих граней не приняты.
11. **UX04:** [сводка причин](decisions/0627-bounded-work-failure-reasons.md), [восстановление чтения](decisions/0654-retry-malformed-chunk-reads.md) и [Surface](decisions/0655-recover-surface-after-malformed-input.md) приняты; [исторические отказы чтения открыты](research/2026-11-04-claude-digest.md#порядок).
    **LOG04; ICE04/FPS04-2:** [лёд и 30–60 FPS](research/2026-11-04-claude-ice-blend-fps.md), живые 120 FPS и высотный GPU-сценарий. ITEM04/ANIM04 ведутся в пункте анимаций.

**Замечания 14.11:** [старт, History, Wiki, формы, hover, мерцание и Isolate](research/2026-11-14-workspace-feedback.md).

## Сопровождение и условия принятия

Условия — в связанных сценариях и [карточках блоков](debt.md#актуальные-условия).
План не хранит журнал успешных прогонов; пределы — 60 строк и 12 КиБ.
