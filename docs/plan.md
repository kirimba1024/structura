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

## Очередь — уточнено 14.11

Сначала открытые отказы данных и ввода из [замечаний живого редактора 10.11](research/2026-11-10-live-editor-fixes.md); остальные UI-замечания входят в связанные этапы UX11.
Приняты [объёмы Isolate](decisions/0576-independent-isolate-volume-publication.md) и [этапы кадра K5](decisions/0577-named-scene-preparation-and-submission.md); живой клик не проверен.
[S2](decisions/0581-owned-tool-restoration-and-flight-transitions.md) и [M3/S3](decisions/0580-workspace-drain-and-independent-editing-tests.md) приняты: инструмент, переходы, завершение документа и независимые операции; UX11 остаётся открытым.

**UX11 — в работе:** [упрощение инструментов и меню](research/2026-11-11-editor-simplification.md): независимость настроек и границы задач → понятное размещение окон и устойчивые контролы → Replace без формул → кисти и привычки Minecraft → инвентарь/данные → поиск и остальные контексты.
Вариант: [лёгкое управление у 3D](research/2026-11-11-editor-simplification.md#рекомендуемое-устройство-рабочего-места), компактная форма текущей задачи и действия у объекта.
[Terrain](decisions/0600-natural-terrain-and-stable-editing-controls.md); [объём кисти](decisions/0601-volumetric-brush-stroke-outlines.md); [seed](decisions/0602-generation-freshness-follows-effective-inputs.md); [Move](decisions/0603-one-duplicate-cycle-and-owned-transfer-contents.md); [старт](decisions/0609-home-toolbar-and-paint-default.md); [History](decisions/0610-history-records-document-changes.md); [Extend](decisions/0615-simple-materials-and-complete-selection-actions.md); [Isolate](decisions/0616-lightweight-selection-copy-to-isolate.md); [Wiki](decisions/0611-resource-centered-wiki-and-single-reference-shell.md); [Info](decisions/0612-selection-information-is-world-instance-data.md); [Data](decisions/0613-one-selection-scope-for-entity-editing.md). [имя](decisions/0617-passive-selection-and-head-anchored-names.md). [Paint](decisions/0620-continuous-brush-preview-handoff.md). VISUAL14, свет Erase, hover и живые диалоги открыты.
В [0553](decisions/0553-persistent-replacement-and-structured-block-input.md) принят Paint/Replace/Paste; [0561](decisions/0561-selection-inventory-menus-and-brush-width.md) — Select/Inventory, меню, кисти и Search. [0565](decisions/0565-catalog-keyboard-and-selection-context.md) — клавиатура и адресат каталога; [0583](decisions/0583-native-text-and-composition-keep-keyboard-input.md) — native-ввод; [0587](decisions/0587-escape-closes-context-before-preview.md) — уровни Escape; [0566](decisions/0566-classic-controls-in-the-3d-workspace.md) — классические контролы. В [0562](decisions/0562-operation-forms-and-stable-context-actions.md) внесены формы операций; два широких ASan-теста компоновки открыты. Незакрытые требования — в связанных карточках. [Требования](decisions/0548-predictable-tool-panels-and-simple-input.md).

1. **CLEAN03 — в работе:** [очистка и надёжность](research/2026-11-03-claude-cleanup-and-strength.md),
   [манёвренный код A1–A7](research/2026-11-03-claude-maneuverable-code.md), [инструмент и цель](debt.md#queue-simplification), [условия 0411](decisions/0411-current-rules-and-targeted-checks.md).
   Каталоги — [0534–0536](debt.md#queue-maintenance); [проверки точки ST4](decisions/0584-optional-world-point-to-cell-conversion.md) и [K3](decisions/0579-checked-region-geometry.md) закрыты. Далее — конкретные отказы и измеренные структурные улучшения; горячий код — по отдельному замеру.
   [ST3: native UI](decisions/0586-native-input-waits-for-layout-and-history.md): три паузы заменены ожиданием готовности; остальные загрузки открыты.
   [Стержень 06.11](proposals/2026-11-06-core-strengthening.md): далее — конкретные разрывы двух равноправных маршрутов.
2. **Запись и игровая семантика — остатки:** непокрытые случаи роста и версии вне 1.21.1. [0589](decisions/0589-native-bone-meal-through-saved-plants.md)/[0590](decisions/0590-native-bone-meal-plant-and-tree-families.md): 54 случая bone meal через диспенсеры; применение игроком, остальные варианты и кораллы открыты. [0585](decisions/0585-native-trees-and-ecosystem-growth.md): 20 случаев деревьев/распространения/созревания; [0582](decisions/0582-column-fruit-growth-and-explicit-limits.md): 10 случаев роста и пять остановленных состояний. Снятие опор 19 видов и рост восьми культур в темноте проверены после Undo/Redo и Save/reopen — [11.11](../measurements/reliability-semantics-maps-final-2026-11-11.json). Пары, культуры и жидкости — [0530](decisions/0530-paired-plant-supports-and-native-growth.md), [границы](debt.md#owner-work).
3. **Качество:** [кандидаты читаемости](debt.md#queue-readability), [оставшаяся уборка](debt.md#queue-maintenance).
   Сохранять пересечения внутри одного блока; Claude-1 требует отдельного продуктового решения.
4. **R7/S4:** [аудит](research/2026-11-13-remeshing-preview-audit.md); [отмена и крупные Preview](decisions/0618-cancellable-preview-assembly-and-bounded-audit.md), [принадлежность кадра, отказы выделения и Release/offscreen внутри приложения](decisions/0619-edit-content-in-presented-frame-diagnostics.md) проверены. Live input-to-present ждёт разблокировки экрана; открыты полный рабочий набор/давление памяти и полная энергия CPU/GPU.
5. **Работы владельцев:** [UI24/UI25, UX21–23, мир A, данные, ресурсы и прочие admin-пункты](debt.md#owner-work).
   [G6/G9 и остаток G7](research/2026-10-28-claude-followup.md#ownership-findings) — кандидаты, не новая принятая функциональность.
6. **M1/M2/M4:** [offscreen GPU/lifetime и typed round-trip](debt.md#automatic-checks); остаток M5 — macOS 15/Developer ID при доступном окружении.
   Разделять вычисления, кадр и поставку; не запускать полную матрицу без причины.
7. **Ресурсы/Wiki — остатки:** UI28-15/25/26, MAP28-02, [Wiki](proposals/2026-10-28-editorial-wiki.md), экспорт вкладок модлоадеров и нестандартные renderers.
8. **JIG08-05 — живое окно:** [границы проверки](../measurements/jigsaw-live-2026-11-08.json); для приёмки фокуса, мыши и Open нужен щелчок по видимому тестовому окну.
    Широкий JIG27 [отложен](product/jigsaw-structure-packs.md#оставшаяся-игровая-проверка-jig27); доработки COL03 с registry/ресурсами модов исключены пользователем 08.11.
9. **AN1–AN6:** [остаток поз и клипов](research/2026-10-28-claude-entity-animation.md).
    Остальные виды, студия и живые объекты открыты.
    Разворот моделей из 0389 ждёт выбора пользователя; AN7/AN8 — отдельные решения. Парящие предметы и выбор клипа — [ITEM04/ANIM04](research/2026-11-04-claude-item-motion.md).
10. **Поверхности:** [пересекающийся BLEND и остальные native-семейства](research/2026-10-28-render-surfaces/README.md).
    Общий путь мира/Preview открыт. OIT и массовое удаление совпадающих граней не приняты.
11. **UX04 — остатки:** [неизвестное покрытие проекций и диагностика чтения](research/2026-11-04-claude-digest.md#порядок).
    **LOG04; ICE04/FPS04-2:** [лёд и 30–60 FPS](research/2026-11-04-claude-ice-blend-fps.md), живые 120 FPS и высотный GPU-сценарий. ITEM04/ANIM04 ведутся в пункте анимаций.

**Замечания 14.11:** [старт, History, Wiki, формы, hover, мерцание и Isolate](research/2026-11-14-workspace-feedback.md).

## Сопровождение и условия принятия

Условия — в связанных сценариях и [карточках блоков](debt.md#актуальные-условия).
План не хранит журнал успешных прогонов; пределы — 60 строк и 12 КиБ.
