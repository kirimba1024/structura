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

## Очередь — уточнено 11.11

Сначала открытые отказы данных и ввода из [замечаний живого редактора 10.11](research/2026-11-10-live-editor-fixes.md); остальные UI-замечания входят в связанные этапы UX11.

**AUD11 — остатки:** [05 — точность шаблона](research/2026-10-26-code-readability.md#audit-2026-11-11-template-identity); [40–41](research/2026-10-26-code-readability.md#audit-2026-11-11-field-work) — строки Fields и подготовка копии предмета; [42–45](research/2026-10-26-code-readability.md#audit-2026-11-11-formats-and-tests) — тип пустого NBT-списка, тесты и форматы; [09–11](research/2026-10-26-code-readability.md#audit-2026-11-11) — замеры и повторное использование. [21–25](decisions/0551-export-ownership-and-new-batch-outputs.md), [26–32](decisions/0552-shared-validated-inputs-and-independent-tools.md), [33](decisions/0556-typed-open-failures-and-file-operation-state.md), [34](decisions/0557-opening-request-owns-its-state.md), [35](research/2026-10-26-code-readability.md#audit-2026-11-11-native-history-result) в headless-охвате и [36–39](research/2026-10-26-code-readability.md#audit-2026-11-11-history-result) закрыты; результаты — в аудите. Горячие циклы — по конкретному сценарию.

**Результаты 11.11:** [RegionEdit/NBT/lifetime/растения/локальные карты](../measurements/reliability-semantics-maps-final-2026-11-11.json), [экспорт/batch/поиск](../measurements/export-search-batch-2026-11-11.json), [Jigsaw/коллекция/фрагменты/общий NBT/инвентарь/сущности](../measurements/validated-inputs-tools-2026-11-11.json) приняты в своих границах. CLEAN03 целиком остаётся в работе.

**UX11 — в работе:** [упрощение инструментов и меню](research/2026-11-11-editor-simplification.md): независимость настроек и границы задач → понятное размещение окон и устойчивые контролы → Replace без формул → кисти и привычки Minecraft → инвентарь/данные → поиск и остальные контексты.
Вариант: [лёгкое управление у 3D](research/2026-11-11-editor-simplification.md#рекомендуемое-устройство-рабочего-места), компактная форма текущей задачи и действия у объекта. Первый конечный блок — Paint ↔ Replace; затем Select/данные, остальные кисти и вспомогательные контексты.
В [0553](decisions/0553-persistent-replacement-and-structured-block-input.md) принят Paint/Replace/Paste; [0561](decisions/0561-selection-inventory-menus-and-brush-width.md) — Select/Inventory, меню, кисти и Search. В [0562](decisions/0562-operation-forms-and-stable-context-actions.md) внесены формы операций и прочих контекстов; два широких ASan-теста компоновки падают. В UX11 открыты 22 подпункта, шесть из них реализованы и ждут приёмки. [Требования](decisions/0548-predictable-tool-panels-and-simple-input.md).

1. **CLEAN03 — в работе:** [очистка и надёжность](research/2026-11-03-claude-cleanup-and-strength.md),
   [манёвренный код A1–A7](research/2026-11-03-claude-maneuverable-code.md), [оставшиеся K3 и lifetime](research/2026-10-26-code-readability.md#plan-2026-11-07), [условия 0411](decisions/0411-current-rules-and-targeted-checks.md).
   Каталоги геометрии, света/terrain и шаблонов — [0534](decisions/0534-prepared-block-catalog-for-geometry.md), [0535](decisions/0535-prepared-catalog-for-analysis-and-surface.md), [0536](decisions/0536-prepared-catalog-for-individual-templates.md). Далее — конкретные оставшиеся отказы и ожидания, K3/lifetime. Горячий код — отдельный замеренный блок.
   [Стержень 06.11](proposals/2026-11-06-core-strengthening.md): далее — конкретные разрывы двух равноправных маршрутов.
2. **Запись и игровая семантика — остатки:** другой рост и серверные версии вне установленной 1.21.1. Снятие опор 19 видов и рост восьми культур в темноте проверены после Undo/Redo и Save/reopen — [результат 11.11](../measurements/reliability-semantics-maps-final-2026-11-11.json). Наземные пары/propagule, восемь культур и пять реакций жидкостей — [результат 10.11](decisions/0530-paired-plant-supports-and-native-growth.md), [границы](debt.md#owner-work).
3. **S2/M3/S3:** [цель/инструмент → lifetime → операция и показ](debt.md#queue-simplification).
   [Move/Restore игрока принят сеансом](decisions/0532-edit-inputs-and-player-operation-owner.md); следующие обязанности переносить после проверки поведения.
   Shutdown дожидается принятого Save игрока при обеих политиках рендера — [0538](decisions/0538-shutdown-waits-for-accepted-player-saves.md); остальные lifetime открыты.
4. **Качество:** [остатки K3/K5](debt.md#queue-readability), [оставшаяся уборка](debt.md#queue-maintenance).
   Сохранять пересечения внутри одного блока; Claude-1 требует отдельного продуктового решения.
5. **R7/S4 — остатки измерений:** live input-to-present, общий пик памяти и энергия. Зависимости вне viewport, повторное использование неизменных массивов и [передача локальных тайлов до GPU](decisions/0531-versioned-map-tiles-through-gpu.md) проверены в [блоке 11.11](../measurements/reliability-semantics-maps-final-2026-11-11.json).
   Depth/known/клик сохранены; live input-to-present, общий пик памяти и энергия остаются отдельными измерениями.
6. **Работы владельцев:** [UI24/UI25, UX21–23, мир A, данные, ресурсы и прочие admin-пункты](debt.md#owner-work).
   [G6/G9 и остаток G7](research/2026-10-28-claude-followup.md#ownership-findings) — кандидаты, не новая принятая функциональность.
7. **M1/M2/M4:** [offscreen GPU/lifetime и typed round-trip](debt.md#automatic-checks); остаток M5 — macOS 15/Developer ID при доступном окружении.
   Разделять вычисления, кадр и поставку; не запускать полную матрицу без причины.
8. **Ресурсы/Wiki — остатки:** UI28-15/25/26, MAP28-02, [Wiki](proposals/2026-10-28-editorial-wiki.md), экспорт вкладок модлоадеров и нестандартные renderers.
9. **JIG08-05 — живое окно:** [границы проверки](../measurements/jigsaw-live-2026-11-08.json); для приёмки фокуса, мыши и Open нужен щелчок по видимому тестовому окну.
    Широкий JIG27 [отложен](product/jigsaw-structure-packs.md#оставшаяся-игровая-проверка-jig27); доработки COL03 с registry/ресурсами модов исключены пользователем 08.11.
10. **AN1–AN6:** [остаток поз и клипов](research/2026-10-28-claude-entity-animation.md).
    Остальные виды, студия и живые объекты открыты.
    Разворот моделей из 0389 ждёт выбора пользователя; AN7/AN8 — отдельные решения. Парящие предметы и выбор клипа — [ITEM04/ANIM04](research/2026-11-04-claude-item-motion.md).
11. **Поверхности:** [пересекающийся BLEND и остальные native-семейства](research/2026-10-28-render-surfaces/README.md).
    Общий путь мира/Preview открыт. OIT и массовое удаление совпадающих граней не приняты.
12. **UX04 — остатки:** [неизвестное покрытие проекций и диагностика чтения](research/2026-11-04-claude-digest.md#порядок).
    **LOG04; ICE04/FPS04-2:** [лёд и 30–60 FPS](research/2026-11-04-claude-ice-blend-fps.md), живые 120 FPS и высотный GPU-сценарий. ITEM04/ANIM04 ведутся в пункте анимаций.

## Сопровождение и условия принятия

Условия — в связанных сценариях и [карточках блоков](debt.md#актуальные-условия).
План не хранит журнал успешных прогонов; пределы — 60 строк и 12 КиБ.
