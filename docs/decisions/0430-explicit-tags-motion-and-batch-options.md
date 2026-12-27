# 0430. Явные данные и границы операций

06.11.2026, первые локальные блоки [SEP06](https://github.com/kirimba1024/structura/blob/v0.3.0/docs/research/2026-11-06-concern-boundaries.md).

ResourceGuide сохраняет теги по виду ресурса. Общий поиск без фильтра видит их
объединение; #tag с выбранным видом и BlockTraits читают свой реестр. Только
блочные теги входят в fingerprint материалов, поскольку влияют на поверхность
карты и погоду; справочный текст и item/entity tags не инвалидируют геометрию.

Вращение камеры, анимация текстур и движение существа имеют независимые флаги.
ModelFrame не выводит animatedEntities из animatedTextures. Текстуры используют
время кадра, клип — отдельное entityTime; пауза/seek клипа не останавливают текстуры.
Автоматический Idle миниатюры сохраняется независимо от Pause rotation;
Reduce Motion останавливает все автоматические движения.

BatchCommand перечисляет допустимые флаги. Неприменимый параметр отклоняется
при разборе до I/O; Analyze с паками требует клиент. Общий BatchRequest остаётся:
отдельные модели всех команд сейчас не оправданы.

Готовая команда Preview сохраняется отдельно от исхода построения/загрузки
геометрии. После отказа показа она остаётся доступна только при прежней ревизии;
Apply запрещён до пригодного показа. Второй кэш CPU-геометрии не добавляется.

Групповой EntityNBTEdit передаёт RegionEntityReplacement с версией и корнями NBT
в документных координатах. Фиктивный массив omitted-клеток не создаётся. Прежняя
атомарная команда сохраняет проверку источника, границы, анонимные записи и историю;
перестройка всех вариантов RegionEdit не требуется.

ResourceGuide различает обязательные вычислительные данные и справочные ошибки.
Повреждённые имена, заметки и статьи попадают в Issues, исправные слои локализации
и блочные теги сохраняются. Повреждённые вычислительные теги по-прежнему дают отказ.

Проверки: ResourceTagIsolationTests/ResourceMeaningTests, ModelMotionIsolationTests,
EntityIdlePreviewTests/NativeIdleRenderingTests/SceneEntityAnimationTests,
BatchOptionTests/NativeOperationsTests, PreviewCommandFailureTests и прежние NBT/handoff
сценарии, EntityRegionReplacementTests и EntityAnchor/Placement/Preservation,
ResourceReferenceFailureTests. Результат и снимок — в компактной записи SEP06.

Итог: первые шесть пунктов реализованы; основной набор 69/69 Debug/Release,
дополнение preview 16/16 и quick checks пройдены. Ограничение общего снимка
и хеши неизменных файлов блока записаны в [SEP06](https://github.com/kirimba1024/structura/blob/v0.3.0/docs/research/2026-11-06-concern-boundaries.md).
