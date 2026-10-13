# Рабочая очередь Structura

Единственная очередь — этот файл; подробные условия — [план администрирования](codex-plan-2026-10-11.md).
Результаты хранятся в коммитах, build/dev/runs и [замерах](../measurements/README.md).
Завершённая перестройка — [архив](archive/2026-10-11/restructure-completed.md).
Внешние ссылки на пункты: admin:R7 — подробный план; debt:B4 — [долг](debt.md);
perf:П24 — [исследование скорости](research/structura-performance-2026-10-11.md).

## Ближайшие блоки

1. admin:U1/U2 готовы headless — [0022](decisions/0022-safe-workspace-exit.md); живая приёмка M3 открыта.
   U3 Changed files/предупреждение сервера — [0047](decisions/0047-session-changed-files.md)/[0048](decisions/0048-recent-world-write-notice.md); U4 — [0049](decisions/0049-persistent-workspace-preferences.md).
2. Ресурсы: reuse обычного Open — [0023](decisions/0023-session-resource-reuse.md), CPU A/B 685 → 25 ms — [0027](decisions/0027-open-and-durability-profile.md);
   остались физически cold чтение, первый GPU-кадр и пик памяти. Миниатюры готовы — [0018](decisions/0018-cursor-content-images.md).
3. Document/Voxel/Preview: [0016](decisions/0016-composed-column-digests.md)/[0017](decisions/0017-palette-predicate-results.md)/[0020](decisions/0020-cheap-freshness-and-volume-layers.md) готовы;
   Preview → Apply/локальная цена — [0021](decisions/0021-prepared-edits-and-local-freshness.md), Undo/Redo/Save измерены — [0027](decisions/0027-open-and-durability-profile.md); остался палитровый путь по [остаточному профилю](codex-plan-2026-10-11.md#85-разбор-алгоритмических-советов).
4. Кисть/геометрия: M3/M1 большой сферой издалека, input-to-present/RSS — [0011](decisions/0011-brush-ghost-and-bounded-preview.md);
   посчитать ремеш секций; прототип локальных замен без умножения draws. Adoption готовых мешей — после совместимого формата.
5. Сущности: аудит всего каталога (sprites, ноги/слои/UV, невидимые типы).
   Размещение, цель/preview, 6 sides и выделение на Isometric — [0012](decisions/0012-entity-placement-target.md);
   headless-сценарий есть, живая приёмка остаётся M3.
6. admin:R7: независимая доставка карты отклонена — [0010](decisions/0010-independent-map-delivery.md); общий decode уже есть.
   Миникарта — [0014](decisions/0014-expandable-minimap.md); общий материал/проекции проверять отдельно от точного voxel Slice — [границы](codex-plan-2026-10-11.md#85-разбор-алгоритмических-советов).
7. admin:R7/M1: насыщенный мир R512 cold/warm, отклик, CPU/GPU, память и Save;
   Metal lifetime — отдельно. [Синтетические замеры локального Save](../measurements/streaming-save-2026-10-11.json).
   Замерить каталог после Save, encode/install и submitted quads; opaque/cutout — первый GPU-кандидат, arenas/ICB — по профилю.
8. admin:B3 готов, реальные фрагменты T6 — [0024](decisions/0024-crash-report-level-dimension.md); T2/T3/T5 синтетически — [0025](decisions/0025-save-preservation-and-retry.md).
   T3 Save all/UUID/циклы/отказ профиля — [0053](decisions/0053-save-all-failures-and-entity-transfer-publication.md)/[279 проверок и A/B](../measurements/save-failure-2026-10-13.json); остались T1/полный T6, харнесс T1/T8 — [0054](decisions/0054-local-server-oracle-harness.md).
9. admin:B7/B12 — [0029](decisions/0029-world-write-versions.md), B10 — [0028](decisions/0028-bounded-deep-nbt.md); T4 — [0030](decisions/0030-malformed-world-contracts.md), T7 1.21.1 — [1060 блоков](../measurements/java-block-report-2026-10-14.json).
   B13/B15 — [0031](decisions/0031-server-world-layouts-and-legacy-status.md), B5/T9 — [0032](decisions/0032-lazy-player-catalog.md), R2/R3 — [0033](decisions/0033-scoped-main-thread-diagnostics.md), R6/П53 — [0036](decisions/0036-camera-presentation-events.md), B8 имена — [0039](decisions/0039-world-block-name-registry.md), B6 — [0043](decisions/0043-explicit-history-clear.md); B2 готов headless — [0051](decisions/0051-world-record-quarantine.md)/[gate и A/B](../measurements/world-quarantine-2026-10-13.json); свойства/версии и R4–R6 открыты.
10. admin:T11: текущий fast — [208 проверок, 85,25 s и top-20](../measurements/fast-current-contracts-2026-10-13.json); ещё нужны T1 и остаток медленных сценариев.
   Граф/пути architecture-check готовы — [0034](decisions/0034-package-target-architecture-check.md); остались команды/Destination и наборы владельцев — [границы](codex-plan-2026-10-11.md#81-контекст-граф-и-проверки), [0015](decisions/0015-target-shape.md).

## Приёмка M1–M5

- M1/M2: R512 cold/warm/flight/teleport, стыки, первый/точный GPU-кадр и память.
- M3: мышь/тачпад, выбор/жесты/Apply/Undo, Esc/Tab, формы, native sheets, узкое окно.
  Окна требуют разрешения; offscreen не закрывает живую приёмку.
- M4: расширять запись item components только после typed round-trip, конфликтов
  и сохранения чужих полей. Новая поддержка чтения не разрешает запись.
- M5: .app, Developer ID/notarization, macOS 15, права данных bundle и Minecraft на копиях.

## После стабилизации

- admin:F1/F4/F6: диагностика мира, поиск проблем и остаток серверного цикла.
- admin:F9/F10/V9/F11: экипировка, общий skin, сохранённые позы, клипы типа и эффекты в 3D.
- admin:F8: явное перечитывание сущностей рядом с защитой несохранённых правок.
- admin:V1/F12/F13: только сохранённый свет; небо измерений → облака → осадки;
  выбранный звук → opt-in звук погоды. admin:F14 — сохранённый декор, пока кандидат.
- Остальные идеи и вопросы — в подробном плане; они не расширяют текущий блок.

## Условия принятия

Упрощение не допускает регрессии корректности или скорости: прежние дальность и качество,
сравнимые fixtures/кэш, независимые процессы; CPU/GPU, отклик, готовый результат, RSS
и цена Save отдельно. Шум и inconclusive не закрывают проверку.
Сложный механизм ради малого выигрыша отклоняется — [0019](decisions/0019-optimization-complexity.md); новое по явному запросу.
Off не добавляет работы в Open/terrain. Записи — только на временных мирах/копиях.
Для GPU-кандидатов сначала определить ограничение профилем; дополнительный Metal
render pass требует обоснования цены attachments. [Правила исполнения](dev/verification.md).
