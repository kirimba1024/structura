# Проверяемый долг

Очередь и приоритеты — [plan.md](plan.md). `debt:` обозначает ID исходного ревью;
`admin:` — отдельные условия работ. ID и прежние статусы сохранены в
[снимке реестра](archive/2026-10-14/debt-reviewed-state.md), исходный аудит —
[ревью 10.10](research/reviews/structura-code-smells-2026-10-10.md).
Архивные предположения проверяются по текущему сценарию перед изменением.

Одинаковые номера из разных источников не объединяются: `debt:G5` ниже относится
к очереди draw, а Claude G5 — к владельцу Save. Текущие находки сохраняют свой
источник и ID в [реестре Claude G1–G11 и AN](research/2026-10-28-claude-followup.md#ownership-findings),
[ревью рабочего места UI/MAP/RENDER](research/2026-10-28-workspace-review.md),
[дополнении INTEGRITY/CAT](research/2026-10-28-missing-workflows-review.md) и
[контракте поверхностей RENDER28-01](research/2026-10-28-render-surfaces/README.md).
У них свои состояния и следующие шаги; эта короткая таблица их не заменяет.

| ID | Наблюдаемый механизм / оставшееся условие | Граница следующего изменения |
|---|---|---|
| debt:A3 — закрыто | [0400](decisions/0400-presentation-owners-and-work-budgets.md): ProjectionSession и CursorPreview перенесены на Observation | Публикация, ввод, кэш, поздние ответы и отмена приняты целевыми Debug/Release/ASan; чужие ObservableObject не переписываются по одному признаку |
| debt:B4 | DocumentSave выполняет prepare/install через detached Task и ограниченный WorkPool | Сохранить завершение принятой записи, частичный отказ и retry по [0007](decisions/0007-accepted-writes-on-exit.md) |
| debt:G5 | MetalViewport отправляет draw через Task | Цена очереди draw/install и input-to-present измеряются по R7; наличие Task не доказывает лишнюю работу |
| debt:I5 | Исходные raw ZIP содержат локальные пути; [0076](decisions/0076-evidence-text-export.md) создаёт отдельный обезличенный текстовый экспорт с перечнем пропусков | Перед M5 отдельно проверить содержимое текста и непроверенные вложения; исходные доказательства остаются локальными |

`test:effects-ASan` исправлен 22.10: [0120](decisions/0120-preview-snapshot-across-await.md),
[полные проверки](../measurements/plan-fixes-2026-10-22.json). Отдельный `--asan`
прогон `20261025T141228.781601Z-4566a3`: 1 passed, 0 skipped, снимок неизменен.
Эта историческая проверка не заменяет приёмку нового изменения.

Закрытые блоки сверяются по решениям и коммитам. Остатки Save/NBT, GPU, каталогов,
legacy и проверок не объявляются закрытыми переносом текста: условия остаются в
[плане работ](codex-plan-2026-10-11.md), несверенные детали — в снимке реестра.
