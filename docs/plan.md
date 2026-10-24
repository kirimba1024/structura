# Рабочая очередь Structura

Единственная очередь — этот файл; [подробные условия](codex-plan-2026-10-11.md) читаются по пункту. Глобальные приоритеты — [целостный план](research/structura-improvement-plan-2026-10-14.md) и [полный UX/UI-аудит 20.10](research/structura-product-ux-audit-2026-10-20.md), [сверка Клода и следующий порядок](research/structura-ux-followup-2026-10-20.md); новые возможности остаются предложениями.
Завершённое — [админские блоки](archive/2026-10-14/admin-completed.md), [перестройка](archive/2026-10-11/restructure-completed.md), [Search Nearby / Whole world](decisions/0126-whole-world-search.md), [Save/NBT audit:F1–F4](decisions/0128-save-receipts-and-palette-preservation.md), [native palette F5](decisions/0132-native-edited-palette-metadata.md), [подписи действий, контраст и руководство](decisions/0131-readable-selection-actions.md), [Save/Paste/Workshop/контекст 0133–0137](research/structura-ux-followup-2026-10-20.md), [Material Replace в редакторе](decisions/0138-material-replacement.md), [связанные размеры](decisions/0146-shared-terrain-layout.md), [стабильный инспектор, исходные текстуры и ручки](decisions/0147-stable-inspector-and-clear-gizmos.md).
Доказательства — коммиты, build/dev/runs и [замеры](../measurements/README.md). ID: admin:R7 — условия; debt:B4 — [долг](debt.md); perf:П24 — [исследование](research/structura-performance-2026-10-11.md).

## Ближайшие блоки

0. UI24 — [полный обзор 24.10 с кадрами и приёмкой](research/2026-10-24-user-review/README.md): компактная оболочка → щели/изоляция/Esc/отмена Save → запись каждого принятого действия и Apply/Reject → Save и Quit → поза/текстуры/портрет → мастерская сущности. Эталон — ux/gizmo-approved-2026-10-24. Код UI24-01–35 реализован: компактные панели, общий ввод/шрифт, иконки, прямой инвентарь, группы карты и рамки истории. Целевые Debug/Release/ASan прошли; результаты и оставшаяся живая приёмка — в обзоре. Эталон гизмо сохранён.
1. Мир A: код [R12/Q1–Q3](research/claude-world-a-deep-2026-10-22/README.md#четвёртый-заход-r12) готов: [вставка](decisions/0170-pinned-placement-transform-origin.md), [количество](decisions/0171-versioned-item-count-limits.md), [Mirror/отказ](decisions/0172-horizontal-mirror-and-visible-action-errors.md); повтор на копии A открыт. [приёмка R9/R11 и остаток](research/claude-world-a-deep-2026-10-22/README.md#третий-заход-r10r11). Приняты пустые регионы, World diagnostics, N1/ламы и N4/Save; N2/тайгу и nitwit переснять. Код N6/N7, F и T1–T5 готов, повтор на копии A открыт; [0163–0169](decisions/README.md). Код K/[Issues](decisions/0173-grouped-search-issues.md), B/[выбора](decisions/0174-visible-scene-picking.md), C/[Go to](decisions/0175-clear-object-navigation.md) готов. Код [N8/спавнера](decisions/0178-saved-spawner-model.md) готов. Код [G/истории, H/Replace и J2/Rotate](decisions/0187-readable-history-and-prepared-inspection.md) готов; повтор на копии A открыт. Далее E и стоимость поиска. N5 — [экспорт](decisions/0160-visible-world-save-feedback.md), без переприменения. R512/Search приняты; правка/Save на границе и проверка мобов/Effects сервером 1.21.1 остаются.
2. UX/целостность: переходы/изоляция — [0144](decisions/0144-editor-state-and-complete-previews.md), центральные ручки, Compass и согласованные слои — [0145](decisions/0145-central-handles-and-model-consistency.md); остаётся живая приёмка ввода. Свет — проверка двух чанков сервером 1.21.1 по 0094; далее соединения, водные/возрастные растения, течение/соседи Paste; [сверка с игрой](research/structura-game-semantics-2026-10-20.md). Default мобов — [0142](decisions/0142-new-creature-persistence.md), наземные пары — [0143](decisions/0143-paired-plant-paint.md); игровая приёмка открыта.
   Перенос свойств/NBT — 0138, листва — [0139](decisions/0139-painted-leaves.md), дверь/кровать — [0140](decisions/0140-paired-paint-placement.md), удержание воды Paint/Erase — [0141](decisions/0141-retain-water-in-paint.md); игровая приёмка открыта. Навигация — [следующий UX-порядок](research/structura-ux-followup-2026-10-20.md). Один конечный блок за раз.
   UX21: 0147–0150 и [0151–0158](decisions/README.md) — кодовые исправления Save/NBT, Preview/Apply, размещения, подписей/карты, каталога и форм; остаются живая приёмка, плотные маркеры на одном X/Z, внешний вид моделей и контраст ghost. [Тур и условия](research/structura-editor-tour-followup-2026-10-21.md), [зрелость редактора](research/structura-editor-maturity-2026-10-21.md). Смена Immediate/Preview, «Места», хотбар и применение по порогу — предложения, не автоматические правки.
   UI22: [находки и пользовательские кадры](research/structura-visual-audit-2026-10-22.md): R11/R12 — [независимый Isolated](decisions/0176-independent-isolated-structures.md), R13 — [выбор без раннего Move](decisions/0177-selection-without-premature-move.md), [выбор/кисть структуры](decisions/0179-isolated-selection-and-paint.md); код готов, живой повтор открыт. Режимы и подсказки — [0180](decisions/0180-explicit-editor-modes.md), категории и контекст размещения — [0181](decisions/0181-placement-context-isolation.md); живой повтор открыт. Далее R1/R4 — отсутствие NBT и подсказки Replace; R2/R7/R9 — Apply/Save и режим размещения; компактные XYZ — 0185 ниже.
   UI22:R3 — XYZ, чёткие иконки, одна подпись поля и широкая Individual: [0185](decisions/0185-compact-editor-controls.md), код готов; функциональная основа — Debug 512 + Export 1, Release 513 и ASan 40; финальные контролы — Debug 157 + Name 1, Release 158. Живой повтор открыт. Каталог в 1040×480 уплотнён в 0180; живой повтор открыт. Далее R5/R6/R8/R10 — иерархия, спокойная миникарта и читаемые координаты. Условия и кадры — в сводке; offscreen не закрывает живую приёмку.
   UX23: [границы S01–S14](research/structura-scenario-audit-2026-10-23.md), [ручной разбор кадров](research/structura-workspace-review-2026-10-23/README.md) и [разбиение задач/панелей](proposals/task-based-workspace.md); контекст/возврат/Preview/Save/выход и общие входы данных — код 0182–0186 и итоговый кодовый QA готовы. Открыты S06 — роли вкладок/инструмента/каталога и место сцены, S07 — ревью старого isolation; затем живые цепочки мира/копии/структуры/профиля/шаблона с историей и файлами назначения в 1040×480 и 1440×900. Компоновка Selection/Add/Find и закрепляемые карты — предложение; все S01–S14 закрытыми не считать.
   Константы: после 0146 сверить оставшиеся размеры секций/света и общие контракты Region/NBT; зависимые величины выводить у владельца, разные лимиты не склеивать. Инвентарь литералов — указатель для чтения, не доказательство полного аудита.
3. Document/Voxel/Preview: кодовая часть A2/A7–A9 — [0156](decisions/0156-indexed-masks-and-copy-cancellation.md)/[0157](decisions/0157-reuse-prepared-data.md); остаются сопоставимые Release CPU/RSS и готовность Preview/Apply, остаточная JSON-кодировка/цена Apply — [границы](codex-plan-2026-10-11.md#85-разбор-алгоритмических-советов), [0021](decisions/0021-prepared-edits-and-local-freshness.md); ускорение по структурным счётчикам не объявлять.
4. Ресурсы: физически cold чтение, первый GPU-кадр и пик памяти при Open; content reuse специальных NBT-моделей — [условия](codex-plan-2026-10-11.md#82-аудит-1210-добавления-и-уточнения).
5. Кисть/геометрия: M3/M1 большой сферой издалека, input-to-present/RSS по [0011](decisions/0011-brush-ghost-and-bounded-preview.md);
   точные изменения и зависимости вместо общего affected, ремеш секций без умножения draws — [A3](codex-plan-2026-10-11.md#a3-точные-изменения-и-ремеш); adoption мешей после совместимого формата.
6. Сущности: аудит каталога (sprites, ноги/слои/UV, невидимые типы); живая приёмка размещения/preview/текстур/Isometric по [0012](decisions/0012-entity-placement-target.md).
7. admin:R7/карты: общий материал/проекции отдельно от точного voxel Slice; изменения плиток до GPU без полной пересборки/сравнения — [A4](codex-plan-2026-10-11.md#a4-локальное-обновление-карты),
   сохранить depth/known/точный клик — [границы](codex-plan-2026-10-11.md#85-разбор-алгоритмических-советов).
8. admin:R4–R7/M1: насыщенный R512 cold/warm, отклик, CPU/GPU, память, Save и latest-only камера;
   первая доставка плиток/живой простой, остальные busy-гейты/очередь Save — [условия](codex-plan-2026-10-11.md#отклик-и-прогрузка-r1-r4r7).
   Каталог после Save, encode/install/submitted quads; подготовка GPU-буферов вне актора кадра — [A5](codex-plan-2026-10-11.md#a5-подготовка-gpu-ресурсов-и-кадр), бюджет пика — [A6](codex-plan-2026-10-11.md#a6-пик-памяти-при-замене); opaque/cutout первым, arenas/ICB только по профилю.
9. admin:T1/T2/T6/T8/T9: настоящие игровые миры/отчёты и серверная перезапись — [0054](decisions/0054-local-server-oracle-harness.md), [условия](codex-plan-2026-10-11.md#настоящие-входы-и-независимая-проверка-t1t2t6t7t8t9).
   Block entity, Material Replace и версии: [новый отчёт и остаток](research/structura-game-semantics-2026-10-20.md#дополнение-от-2110-вывод-в-игру).
   Нужны пути/версии серверов; скачивания только с явным разрешением, EULA — решение пользователя.
10. admin:B8/T7: реестр 1.20.1, свойства остальных версий/experimental flags; точные схемы — [0055](decisions/0055-world-block-property-validation.md)/[0057](decisions/0057-verified-historical-block-schemas.md);
   admin:B16: сравнение сжатия на настоящих чанках — [условия](codex-plan-2026-10-11.md#данные-и-удобство-оставшиеся-условия).
11. Алгоритмы данных: кодовая часть A10–A12 — [0157](decisions/0157-reuse-prepared-data.md); остаются межпроцессные CPU/RSS и 1 MiB NBT, общий typed-снимок черновика только по измеренной пользе. Trim/Cleanup сохраняет документ или отказывает — [0158](decisions/0158-no-silent-scope-fallbacks.md).
12. admin:T11: добавить T1 в fast и разобрать оставшиеся медленные сценарии по top-20.

## Приёмка M1–M5

- M1/M2: R512 cold/warm/flight/teleport, стыки, первый/точный GPU-кадр и память; Metal lifetime отдельно.
- M3: мышь/тачпад, выбор/жесты/Apply/Undo, Esc/Tab/выход, карантин, формы, native sheets, узкое окно, перезапуск.
  Окна требуют разрешения; offscreen не закрывает живую приёмку.
- M4: расширять запись item components после typed round-trip, конфликтов и сохранения чужих полей.
  Новая поддержка чтения не разрешает запись.
- M5: .app, Developer ID/notarization, macOS 15, provenance/права bundle и Minecraft на копиях.

## После стабилизации

- UX: остаток [U4/U6–U8/U10 и живой приёмки](codex-plan-2026-10-11.md#88-удобство-по-сценариям); [порядок после текущих исправлений](research/structura-product-ux-audit-2026-10-20.md#ux20-order): понятность/контраст → повторные операции → данные/контекст → [С1–С18](proposals/fairy-convenience.md). Кандидаты по выбору пользователя; свет и сетевой помощник требуют отдельного решения.
- admin:F1/F4/F6: диагностика мира, поиск проблем и остаток серверного цикла; F2/F3/F5 по выбранному сценарию.
- admin:F9/F10/V9/F11: экипировка, общий skin, сохранённые позы, клипы типа и эффекты в 3D.
- admin:F8: явное перечитывание сущностей с защитой несохранённых правок.
- admin:V1/F12/F13: сохранённый свет без расчёта; небо → облака → осадки; выбранный звук → opt-in weather audio.
- Остальные U/V-кандидаты, F7, декор F14 и вопросы — [в условиях](codex-plan-2026-10-11.md); текущий блок не расширяют.

## Условия принятия

Сохранять корректность, дальность и качество; одинаковые fixtures/кэш, независимые процессы.
Отклик, готовый результат, CPU/GPU, RSS и цена Save измеряются отдельно; шум/inconclusive не закрывает проверку.
Новый сложный механизм требует заметной пользы по [0019](decisions/0019-optimization-complexity.md).
Off не добавляет работы в Open/terrain; запись только на временных мирах/копиях.
Дополнительный Metal pass обосновывается ценой attachments. [Правила исполнения](dev/verification.md). [Веб-основания аудита](codex-plan-2026-10-11.md#веб-основания-аудита).
