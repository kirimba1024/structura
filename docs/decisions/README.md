# Решения

Индекс генерируется из файлов: `python3 tools/agent-map.py --write` из корня.
Свежесть проверяет `./dev check --quick`. Поиск по всему тексту: `./dev decisions <слова>`.
Статус берётся из строки «Статус:» сразу после заголовка; «—» означает, что поля нет.
Условия, исключения и замены нужно читать в самом решении.

| № | Решение | Явный статус |
|---|---|---|
| 0001 | [Внутренние модули в локальном Swift-пакете](0001-local-swift-package.md) | принято пользователем 11.10.2026. |
| 0002 | [Правки и история только в памяти](0002-session-storage.md) | принято пользователем 11.10.2026; заменяет прежние требования восстановления. |
| 0003 | [Сеансы приложения и документов](0003-session-ownership.md) | — |
| 0004 | [Формы рядом с возможностями](0004-feature-composition.md) | — |
| 0005 | [Выделение и доступные оси жеста](0005-editing-gesture-state.md) | — |
| 0006 | [Цена подготовки точных страниц](0006-edit-preparation-work.md) | — |
| 0007 | [принятые записи перед выходом](0007-accepted-writes-on-exit.md) | — |
| 0008 | [очистка файлов принятого Save](0008-save-file-cleanup.md) | — |
| 0009 | [локальное обновление источников](0009-local-source-invalidation.md) | — |
| 0010 | [отклонённый кандидат независимой доставки карты](0010-independent-map-delivery.md) | — |
| 0011 | [точный ghost кисти без общего кубоида](0011-brush-ghost-and-bounded-preview.md) | — |
| 0012 | [одна цель после размещения сущности](0012-entity-placement-target.md) | — |
| 0013 | [биом новой секции при Save](0013-new-section-biomes.md) | — |
| 0014 | [разворачиваемая миникарта](0014-expandable-minimap.md) | — |
| 0015 | [целевая форма, переход по одному шву](0015-target-shape.md) | — |
| 0016 | [дайджест колонки из готовых дайджестов секций](0016-composed-column-digests.md) | — |
| 0017 | [условия по состоянию блока — один раз на индекс палитры](0017-palette-predicate-results.md) | — |
| 0018 | [одинаковые блоки переиспользуют миниатюру](0018-cursor-content-images.md) | — |
| 0019 | [сложность оптимизации должна оправдываться пользой](0019-optimization-complexity.md) | — |
| 0020 | [Дешёвая свежесть и общие слои объёма](0020-cheap-freshness-and-volume-layers.md) | — |
| 0021 | [одна подготовка Preview/Apply и локальная цена проверки](0021-prepared-edits-and-local-freshness.md) | — |
| 0022 | [Esc отменяет, закрытие окна предлагает сохранение](0022-safe-workspace-exit.md) | — |
| 0023 | [одна готовая библиотека ресурсов у приложения](0023-session-resource-reuse.md) | — |
| 0024 | [измерение из Affected level](0024-crash-report-level-dimension.md) | — |
| 0025 | [сохранность тиков и завершение POI при повторе Save](0025-save-preservation-and-retry.md) | — |
| 0026 | [короткий контур контрактов](0026-fast-contract-tests.md) | — |
| 0027 | [CPU Open и цена Undo/Save](0027-open-and-durability-profile.md) | — |
| 0028 | [Глубокие NBT без рекурсивного стека](0028-bounded-deep-nbt.md) | — |
| 0029 | [Версия каждого записываемого источника](0029-world-write-versions.md) | — |
| 0030 | [Повреждённая колонка остаётся ошибкой](0030-malformed-world-contracts.md) | — |
| 0031 | [Серверные измерения и готовые чанки 1.13](0031-server-world-layouts-and-legacy-status.md) | — |
| 0032 | [Профили игроков читаются по выбору](0032-lazy-player-catalog.md) | — |
| 0033 | [Отклик команды и диагностика главного потока](0033-scoped-main-thread-diagnostics.md) | — |
| 0034 | [Архитектурная проверка по Package.swift](0034-package-target-architecture-check.md) | — |
| 0035 | [Задержка только для поискового ввода каталога](0035-resource-browser-input-delay.md) | — |
| 0036 | [Представление камеры без опроса интерфейса](0036-camera-presentation-events.md) | — |
| 0037 | [Ключ наведения с исходными типами](0037-typed-hover-key.md) | — |
| 0038 | [Запрос terrain при смене колонки](0038-terrain-column-requests.md) | — |
| 0039 | [Имена новых блоков в версии мирового чанка](0039-world-block-name-registry.md) | — |
| 0040 | [Причины блокировки основных команд](0040-primary-command-restrictions.md) | — |
| 0041 | [Общая политика паузы поискового ввода](0041-resource-search-input-policy.md) | — |
| 0042 | [Инвентарь без фиксированной паузы](0042-inventory-read-without-click-delay.md) | — |
| 0043 | [Предупреждение и явная очистка истории](0043-explicit-history-clear.md) | — |
| 0044 | [Границы ожидания наведения и карты](0044-hover-and-map-notice-boundaries.md) | — |
| 0045 | [Save all, пустая история и профиль игрока](0045-save-all-with-cleared-history-and-player.md) | — |
| 0046 | [Причина отказа в нативном меню](0046-native-menu-command-reasons.md) | — |
| 0047 | [Changed files после Save](0047-session-changed-files.md) | — |
| 0048 | [Недавняя запись мира при Open](0048-recent-world-write-notice.md) | — |
| 0049 | [Предпочтения между запусками](0049-persistent-workspace-preferences.md) | — |
| 0050 | [Сырые записи NBT-списков](0050-raw-nbt-list-records.md) | — |
| 0051 | [Карантин записей мира](0051-world-record-quarantine.md) | — |
| 0052 | [Биом новых колонок пользовательского измерения](0052-explicit-biome-for-new-custom-columns.md) | — |
| 0053 | [Отказы Save all и перенос UUID](0053-save-all-failures-and-entity-transfer-publication.md) | — |
| 0054 | [Локальный харнесс игрового oracle](0054-local-server-oracle-harness.md) | — |
| 0055 | [Новые свойства блоков проверяются до мировой правки](0055-world-block-property-validation.md) | — |
| 0056 | [Native-модели не подменяют чужой namespace](0056-native-entity-and-trim-identities.md) | — |
| 0057 | [Точные схемы 1.20.4/1.20.5 из установленной игры](0057-verified-historical-block-schemas.md) | — |
| 0058 | [Одно правило для основных команд](0058-shared-command-rules.md) | — |
| 0059 | [Один выбранный экран](0059-one-workspace-destination.md) | — |
| 0060 | [Модели отдельно от форм и камеры рендера](0060-data-models-without-ui-rendering.md) | — |
| 0061 | [Законченная перестройка не является второй картой](0061-archive-migration-inventory.md) | — |
| 0062 | [Убрать неиспользуемые связи модулей](0062-remove-unused-module-dependencies.md) | — |
| 0063 | [Готовые ресурсы для проверок отклика команд](0063-prepared-assets-for-command-tests.md) | — |
| 0064 | [Изолировать Git-окружение тестовых репозиториев](0064-isolated-git-test-fixtures.md) | — |
| 0065 | [Рабочие документы отдельно от истории аудита](0065-working-documents-and-audit-history.md) | — |
| 0066 | [Один путь подготовки Preview в приложении и тестах](0066-one-preparation-path-for-preview-tests.md) | — |
| 0067 | [Согласованные обещания текущего продукта](0067-current-product-promises.md) | — |
| 0068 | [Выбор пути первого Save принадлежит Shell](0068-first-save-destination-boundary.md) | — |
| 0069 | [Дайджест пересчитывается при изменении своих данных](0069-component-digests-at-change.md) | — |
| 0070 | [Прототип чтения чисел не принят](0070-binary-number-reading-candidate.md) | — |
| 0071 | [Запуск тестов по карте владельцев](0071-test-routing-by-package-owner.md) | — |
| 0072 | [Короткий вход в условия работ](0072-short-work-condition-index.md) | — |
| 0073 | [Явные входы Import и Export](0073-explicit-import-export-boundary.md) | — |
| 0074 | [Данные до подготовки сцены](0074-data-before-scene-preparation.md) | — |
| 0075 | [Ошибки подготовки карты](0075-map-preparation-issues.md) | — |
| 0076 | [Обезличенный текстовый экспорт доказательств](0076-evidence-text-export.md) | — |
| 0077 | [Fill/Replace полной секции через палитру](0077-whole-section-palette-replacement.md) | — |
| 0078 | [хеш страницы без JSON-массива индексов](0078-packed-page-digests.md) | — |
| 0079 | [один Save после текущего Apply](0079-save-after-current-apply.md) | — |
| 0080 | [Неопределённое измерение объекта в crash report](0080-explicit-crash-report-dimensions.md) | — |
| 0081 | [Замена только файлов текстур OBJ](0081-owned-obj-texture-files.md) | — |
| 0082 | [Принятые правки инвентаря до Save](0082-pending-inventory-updates.md) | — |
| 0083 | [Статус тестового отчёта обязателен](0083-test-report-status.md) | — |
| 0084 | [Чужое поле Id в данных сущности Sponge v3](0084-sponge-entity-foreign-id.md) | — |
| 0085 | [Общий обратный индекс legacy-экспорта](0085-reused-legacy-export-index.md) | — |
| 0086 | [Проверка одного блока на копии игрового мира](0086-block-only-world-oracle.md) | — |
| 0087 | [Тип пустого списка записей Anvil](0087-empty-chunk-record-list-types.md) | — |
| 0088 | [Происхождение локального пакета](0088-local-package-provenance.md) | — |
| 0089 | [Известность Surface при повторном показе](0089-surface-history-known-coverage.md) | — |
| 0090 | [Короткий набор контрактов результата](0090-behavior-contract-suite.md) | — |
| 0091 | [Готовность источников и цена открытия мира](0091-world-opening-map-preparation.md) | — |
| 0092 | [Построение из сцены и устойчивый инспектор](0092-direct-building-and-stable-inspector.md) | — |
| 0093 | [Короткие async-этапы измерительного сценария](0093-bounded-async-measurement-stages.md) | — |
| 0094 | [Готовый свет и атмосфера мира](0094-saved-light-and-atmosphere.md) | частично заменено 0404; инвалидация света для показа отменена. |
| 0095 | [Пачки меток использования terrain-кэша](0095-batched-terrain-cache-use.md) | — |
| 0096 | [Доступность света — зависимость меша](0096-saved-light-halo-dependency.md) | — |
| 0097 | [Прямое строительство и понятные свойства объектов](0097-direct-building-and-object-properties.md) | — |
| 0098 | [переиспользовать готовые хеши содержимого](0098-reuse-derived-content-work.md) | — |
| 0099 | [Видимый режим сцены и свойства нового объекта](0099-visible-edit-mode-and-default-properties.md) | — |
| 0100 | [Предметы в инвентаре без знания ID](0100-choose-inventory-items-without-ids.md) | — |
| 0101 | [Место редактора занимает работа](0101-use-editor-space-for-editing.md) | — |
| 0102 | [Компактный редактор поверх сцены](0102-compact-object-editor-over-the-scene.md) | — |
| 0103 | [считать геометрию для текущего запроса](0103-limit-meshing-to-current-work.md) | — |
| 0104 | [кандидат обхода света по секциям отклонён](0104-saved-light-halo-candidate.md) | — |
| 0105 | [Пустой манипулятор не просит перерисовку каждого кадра](0105-idle-gizmo-redraws.md) | — |
| 0106 | [Одна сцена и явная цель правки](0106-one-scene-editing.md) | — |
| 0107 | [Предсказуемая мастерская](0107-predictable-workspace.md) | — |
| 0108 | [Компактный выход обычного кадра](0108-compact-terrain-shaders.md) | — |
| 0109 | [Видимые действия и понятный выбранный объект](0109-workspace-actions-and-object-identity.md) | — |
| 0110 | [Вход правки и устойчивые значения](0110-edit-input-and-stable-storage-values.md) | — |
| 0111 | [Живая карта кода и поиск решений](0111-live-code-map-and-decision-index.md) | реализовано 18.10.2026. |
| 0112 | [Общие навыки Codex и Claude с явным вызовом](0112-shared-explicit-project-skills.md) | реализовано 18.10.2026. |
| 0113 | [Геометрия предметов в каталоге](0113-catalog-item-preview-geometry.md) | реализовано 19.10.2026. |
| 0114 | [Одна область инспектора и быстрые подсказки](0114-inspector-pages-hints-and-flight-hitches.md) | — |
| 0115 | [Поддержка игрока и вкладка Search](0115-player-support-and-search.md) | — |
| 0116 | [Геометрия предметов и отсутствие модели](0116-missing-model-geometry.md) | реализовано 19.10.2026. |
| 0117 | [Остановка поиска и частичный результат](0117-search-stop-and-partial-results.md) | — |
| 0118 | [Улететь от правки и видеть режим применения](0118-edit-flight-cancellation-and-visible-apply-mode.md) | — |
| 0119 | [Палитры предметов и доступные кольца вращения](0119-item-palettes-and-rotation-hit-zones.md) | реализовано 19.10.2026. |
| 0120 | [Снимок превью через async-границы](0120-preview-snapshot-across-await.md) | — |
| 0121 | [Локальный fallback света и яркость лавы](0121-local-light-fallback-and-lava.md) | — |
| 0122 | [Paint учитывает поверхность](0122-surface-aware-paint.md) | — |
| 0123 | [Подгонка рамки и дискретные повороты](0123-selection-handles-and-discrete-turns.md) | — |
| 0124 | [Полезная локальная справка](0124-useful-resource-reference.md) | — |
| 0125 | [Малые контролы отражают состояние](0125-small-controls-follow-state.md) | — |
| 0126 | [Одна форма поиска поблизости и по миру](0126-whole-world-search.md) | — |
| 0127 | [Собственные координаты объекта и ссылки на мир](0127-game-object-coordinates.md) | — |
| 0128 | [Поздний отказ Save и чужие поля палитры](0128-save-receipts-and-palette-preservation.md) | — |
| 0129 | [Клавиши формы и понятные команды](0129-workspace-keyboard-and-command-feedback.md) | — |
| 0130 | [Очевидные действия в текущем контексте](0130-direct-workspace-actions.md) | — |
| 0131 | [Читаемые действия и вторичный текст](0131-readable-selection-actions.md) | — |
| 0132 | [Чужие поля палитры при правке Java-структуры](0132-native-edited-palette-metadata.md) | — |
| 0133 | [Локальный Save после принятой записи](0133-local-save-checkpoint.md) | — |
| 0134 | [Обычная вставка и явные параметры](0134-predictable-paste-options.md) | — |
| 0135 | [Новая структура готовится до закрытия текущей мастерской](0135-workshop-replacement.md) | — |
| 0136 | [Контекст документа и обратная связь контролов](0136-document-context-and-control-feedback.md) | — |
| 0137 | [Безопасный критерий Replace до переноса свойств](0137-safe-replacement-default.md) | — |
| 0138 | [Замена материала сохраняет совместимые свойства и данные](0138-material-replacement.md) | — |
| 0139 | [Новая листва Paint](0139-painted-leaves.md) | — |
| 0140 | [Двери и кровати в Paint](0140-paired-paint-placement.md) | — |
| 0141 | [Вода при ручной правке](0141-retain-water-in-paint.md) | — |
| 0142 | [Сохранение нового моба](0142-new-creature-persistence.md) | — |
| 0143 | [Высокие наземные растения в Paint](0143-paired-plant-paint.md) | — |
| 0144 | [Переходы инструментов и цельные модели](0144-editor-state-and-complete-previews.md) | — |
| 0145 | [Центральные ручки и согласованный показ объектов](0145-central-handles-and-model-consistency.md) | — |
| 0146 | [Связанные размеры данных и показа](0146-shared-terrain-layout.md) | — |
| 0147 | [Неподвижные действия и различимые ручки](0147-stable-inspector-and-clear-gizmos.md) | — |
| 0148 | [Смена типа в палитре завершает прежний инструмент](0148-palette-tab-transitions.md) | — |
| 0149 | [Инспектор получает завершение истории и текущую подпись](0149-inspector-history-completion.md) | — |
| 0150 | [Контекст инвентаря и результат принятия ввода](0150-inventory-context-and-feedback.md) | — |
| 0151 | [Правка NBT не сбрасывает производные данные террейна](0151-inventory-save-preserves-terrain.md) | — |
| 0152 | [Последствие Preview принадлежит подготовленной команде](0152-exact-preview-feedback.md) | — |
| 0153 | [Подписи используют готовые данные видимости и поверхности](0153-scene-label-visibility.md) | — |
| 0154 | [Читаемые ресурсы и единые действия формы](0154-resource-and-data-context.md) | — |
| 0155 | [Paint ставит в заменяемую клетку](0155-replaceable-paint-target.md) | — |
| 0156 | [Маска готовится один раз; Copy отменяется внутри обхода](0156-indexed-masks-and-copy-cancellation.md) | — |
| 0157 | [Подготовленные значения не разворачиваются повторно](0157-reuse-prepared-data.md) | — |
| 0158 | [Отсутствующая область не расширяет действие](0158-no-silent-scope-fallbacks.md) | — |
| 0159 | [Регион нулевого размера считается пустым](0159-zero-length-anvil-regions.md) | — |
| 0160 | [Доступность и результат Save видны в рабочем экране](0160-visible-world-save-feedback.md) | — |
| 0161 | [Сундуки лам соответствуют сохранённому NBT](0161-llama-chest-visibility.md) | — |
| 0162 | [Одежда жителей по сохранённым данным](0162-villager-clothing-layers.md) | — |
| 0163 | [Видимый отказ Apply](0163-visible-apply-rejection.md) | — |
| 0164 | [Завершение загрузки terrain с ошибками](0164-terrain-failure-completion.md) | — |
| 0165 | [Вода после удаления растений](0165-water-after-foliage-removal.md) | — |
| 0166 | [Delete через общий Preview](0166-delete-through-preview.md) | — |
| 0167 | [UUID в поиске сущностей](0167-entity-uuid-search.md) | — |
| 0168 | [Рельефная кисть в основной панели](0168-visible-terrain-brush.md) | — |
| 0169 | [Сообщение действия без снимка dirty](0169-action-status-without-dirty-snapshot.md) | — |
| 0170 | [Преобразование закреплённой вставки](0170-pinned-placement-transform-origin.md) | — |
| 0171 | [Количество предметов по версии](0171-versioned-item-count-limits.md) | — |
| 0172 | [Горизонтальный Mirror и видимый отказ](0172-horizontal-mirror-and-visible-action-errors.md) | — |
| 0173 | [Ошибки поиска по причине и файлу](0173-grouped-search-issues.md) | — |
| 0174 | [Выбор только видимых сущностей](0174-visible-scene-picking.md) | — |
| 0175 | [Go to с поиском ракурса](0175-clear-object-navigation.md) | — |
| 0176 | [Isolated — независимая структура](0176-independent-isolated-structures.md) | — |
| 0177 | [Выбор без преждевременного Move](0177-selection-without-premature-move.md) | — |
| 0178 | [Сохранённый моб внутри спавнера](0178-saved-spawner-model.md) | — |
| 0179 | [Выбор и рисование в независимой структуре](0179-isolated-selection-and-paint.md) | — |
| 0180 | [Один активный режим редактора](0180-explicit-editor-modes.md) | — |
| 0181 | [Размещение принадлежит выбранному контексту](0181-placement-context-isolation.md) | — |
| 0182 | [Источник копии и возврат по текущему шагу](0182-document-context-and-nested-return.md) | — |
| 0183 | [Принятие полей, показ Preview и владелец Save](0183-data-preview-and-save-owner.md) | — |
| 0184 | [Ожидающие изменения и возврат из выхода](0184-pending-owners-and-exit.md) | — |
| 0185 | [Компактные координаты и команды](0185-compact-editor-controls.md) | — |
| 0186 | [Общие входы данных и размещение из формы](0186-shared-data-entry-and-template-placement.md) | — |
| 0187 | [История и инспектор подготовленной правки](0187-readable-history-and-prepared-inspection.md) | — |
| 0188 | [Обычный запуск Metal и локальная маска preview](0188-release-metal-and-local-preview.md) | — |
| 0189 | [Пользовательское ревью и компактная мастерская](0189-user-review-and-compact-workspace.md) | — |
| 0190 | [Цена сетки и скрытия существ в кадре](0190-terrain-feature-pipelines.md) | — |
| 0191 | [Ограниченное объединение поиска и область профилей](0191-bounded-search-accumulation.md) | — |
| 0192 | [Непосредственные соседи мешера](0192-immediate-meshing-neighbors.md) | — |
| 0193 | [Индексированное сопоставление записей сущностей](0193-indexed-entity-records.md) | — |
| 0194 | [самостоятельное завершение редактора](0194-self-contained-editor-finishing.md) | — |
| 0195 | [Изометрическая карта для навигации](0195-navigation-only-isometric-map.md) | — |
| 0196 | [Порядок прозрачности и достоверные метрики кадра](0196-metal-correctness-and-frame-diagnostics.md) | — |
| 0197 | [Явный Save, отклик камеры и завершённость карты](0197-explicit-save-and-camera-response.md) | — |
| 0198 | [Изометрическая навигация готовым изображением](0198-isometric-image-navigation.md) | — |
| 0199 | [Источники сохранённого света выбираются на участок секции](0199-resolved-saved-light-sampling.md) | — |
| 0200 | [Подготовка наведения с частотой осмотра](0200-viewport-hover-cadence.md) | — |
| 0201 | [Общий отклик и объяснение недоступности контролов](0201-common-control-feedback.md) | — |
| 0202 | [Карта не сбрасывает подготовленный свет сцены](0202-unused-atmosphere-preparation.md) | — |
| 0203 | [Луч размещения только для принятого запроса](0203-lazy-placement-ray.md) | — |
| 0204 | [Готовый отпечаток принимает подготовленную команду](0204-prepared-stamp-acceptance.md) | — |
| 0205 | [Подготовка геометрии вне actor кадра](0205-off-frame-geometry-preparation.md) | — |
| 0206 | [Приостановка terrain скрытого документа](0206-inactive-workshop-terrain.md) | — |
| 0207 | [Отмена Apply до готовности Preview](0207-cancellable-preview-acceptance.md) | — |
| 0208 | [NBT-черновик остаётся связан с Preview до снятия](0208-nbt-preview-draft-lifetime.md) | — |
| 0209 | [Общие неизменяемые GPU-материалы](0209-shared-gpu-materials.md) | — |
| 0210 | [Reject проверяет исходный ввод и экран](0210-safe-data-rejection.md) | — |
| 0211 | [Сквозная привязка паузы к кадру](0211-exact-frame-timeline.md) | — |
| 0212 | [No-draft как принятый продуктовый канон](0212-no-draft-product-contract.md) | запрет каталога черновиков действует; правило Isolate заменено \[0259\](0259-independent-isolated-structure.md) от 28.10.2026. |
| 0213 | [Карта и подсказка показывают текущий источник](0213-map-and-hint-presentation.md) | — |
| 0214 | [контекст правки и владельцы показа](0214-editing-context-and-presentation-ownership.md) | — |
| 0215 | [Isolate сохраняет источник, историю и Save](0215-isolation-keeps-its-source.md) | заменено \[0259\](0259-independent-isolated-structure.md) от 28.10.2026. |
| 0216 | [читаемый частичный Save и принадлежность NBT](0216-lossless-save-and-inventory-owners.md) | — |
| 0217 | [видимый NBT-редактор хранит свой адрес](0217-nbt-field-input-identity.md) | — |
| 0218 | [значение меню и источник инвентаря](0218-menu-values-and-inventory-sources.md) | — |
| 0219 | [копия предмета принадлежит активному контексту](0219-item-copy-active-context.md) | — |
| 0220 | [видимый отказ Quantity](0220-visible-inventory-quantity-refusal.md) | — |
| 0221 | [текущая причина отказа](0221-current-action-refusal.md) | — |
| 0222 | [Save player проверяет свой профиль](0222-save-player-requires-own-changes.md) | — |
| 0223 | [Files в рабочих панелях](0223-files-entry-after-save.md) | — |
| 0224 | [отказ курсорного preview](0224-cursor-preview-failure.md) | — |
| 0225 | [ошибка чтения не удаляет выделение сущности](0225-entity-refresh-read-failure.md) | — |
| 0226 | [отказ NBT сообщает владелец действия](0226-nbt-refusal-owner.md) | — |
| 0227 | [отказ точного клика карты](0227-map-point-failure.md) | — |
| 0228 | [источник результата Analyze](0228-selection-analysis-source.md) | — |
| 0229 | [краткий Analyze без полного batch-расчёта](0229-selection-analysis-summary.md) | — |
| 0230 | [подтверждённый снимок и завершённость perf](0230-performance-run-provenance.md) | — |
| 0231 | [отдельные результаты времени, CPU и памяти](0231-independent-performance-resources.md) | — |
| 0232 | [память за время операции](0232-scoped-memory-observation.md) | — |
| 0233 | [компактный HUD камеры и вертикальный наклон](0233-compact-camera-readout-and-pitch-drag.md) | — |
| 0234 | [галочка нативного меню следует выбранному значению](0234-current-native-menu-checkmark.md) | — |
| 0235 | [одинаковый сохранённый свет на общем ребре](0235-continuous-saved-light-at-steps.md) | — |
| 0236 | [список записанных файлов остаётся в File](0236-saved-files-stay-in-file-menu.md) | — |
| 0237 | [углы блока не выдаются за Position](0237-block-rotation-is-not-position.md) | — |
| 0238 | [неподвижное превью и видимый отказ](0238-preview-motion-and-visible-limits.md) | — |
| 0239 | [откуда и куда переносится выделение](0239-move-source-and-selection-refusal.md) | — |
| 0240 | [короткие подписи и настоящая иконка вагонетки](0240-map-names-and-vehicle-icons.md) | — |
| 0241 | [значок профиля принадлежит профилю](0241-player-header-keeps-its-own-icon.md) | — |
| 0242 | [строительство не ограничено прежним размером структуры](0242-structure-building-space.md) | — |
| 0243 | [Shift-click принадлежит выделению](0243-shift-selection-event.md) | — |
| 0244 | [Непрерывный Paint парных блоков](0244-continuous-paired-paint.md) | — |
| 0245 | [Обычный Paste остаётся активным](0245-paste-stays-active.md) | — |
| 0247 | [Сетка видимой плоскости построения](0247-continuous-build-grid.md) | — |
| 0248 | [Атлас сначала проверяется отдельным процессом](0248-headless-world-atlas.md) | — |
| 0250 | [Точные границы вычислений и конвертации](0250-exact-geometry-and-conversion-contracts.md) | — |
| 0251 | [Один маршрут создания и проверки jigsaw пака](0251-jigsaw-pack-authoring-scope.md) | — |
| 0252 | [единый контракт Swift ↔ Metal](0252-shared-render-contract.md) | — |
| 0253 | [Изолированный редактор jigsaw и проверка процесса](0253-isolated-jigsaw-authoring.md) | — |
| 0254 | [Стабильность перекрывающихся маркеров при zoom](0254-marker-screen-overlap.md) | — |
| 0255 | [Предсказуемые инструменты и читаемый анализ](0255-predictable-inspector.md) | — |
| 0256 | [Общая ориентация и признаки палитры](0256-shared-block-orientation.md) | — |
| 0257 | [режимы, границы и действия мастерской](0257-workspace-mode-hierarchy.md) | — |
| 0258 | [Порталы и источники их текстур](0258-portal-models-and-texture-sources.md) | — |
| 0259 | [Isolate — самостоятельная структура](0259-independent-isolated-structure.md) | реализовано; автоматические проверки UI28-13 приняты 29.10.2026. |
| 0260 | [Сборка дракона и цель перед неизвестным чанком](0260-dragon-assembly-and-known-ray-target.md) | — |
| 0261 | [Панели выделения следуют задаче](0261-selection-pages-follow-the-task.md) | — |
| 0262 | [Числовой перенос выбора одной клетки](0262-single-block-coordinate-selection.md) | — |
| 0263 | [Обязательные поля и границы экспорта Jigsaw 1.21.1](0263-jigsaw-export-profile.md) | — |
| 0264 | [Paint: направление новых блоков по профилю 1.21.1](0264-paint-placement-profile.md) | — |
| 0265 | [Возврат Wiki и плотный статичный индекс](0265-wiki-navigation-and-static-grid.md) | — |
| 0266 | [Клик карты требует видимого готового terrain](0266-map-click-requires-visible-terrain.md) | — |
| 0267 | [GZIP шаблонов только при экспорте Jigsaw](0267-jigsaw-gzip-export.md) | — |
| 0268 | [Projection не выдаёт дальний hit через неизвестную колонку за точный](0268-projection-does-not-see-through-unknown-columns.md) | — |
| 0269 | [Стартовый якорь и буквальные имена Jigsaw](0269-jigsaw-start-anchor-and-literal-names.md) | — |
| 0270 | [Шесть сторон всего Isolate](0270-isolate-six-sides.md) | — |
| 0271 | [Статичная иконка и вращающийся обзор в статье Wiki](0271-wiki-icon-and-rotating-overview.md) | — |
| 0272 | [Поверхность блока одинакова в Preview и после Apply](0272-consistent-terrain-preview-surfaces.md) | — |
| 0273 | [Данные новых блоков из клиента Java](0273-java-block-data-defaults.md) | — |
| 0274 | [Соединения заборов в одной ручной правке](0274-painted-fence-connections.md) | — |
| 0275 | [Совместимый свет после правки данных](0275-compatible-light-after-metadata-edits.md) | — |
| 0276 | [Исходные текстуры из справочника](0276-reference-original-textures.md) | — |
| 0277 | [Каталог личной коллекции структур](0277-structure-collection.md) | — |
| 0278 | [Сохранённая поза волка из Minecraft 1.21.1](0278-native-saved-wolf-pose.md) | — |
| 0279 | [отдельная Jigsaw-комната и граф связей](0279-jigsaw-room-and-connection-graph.md) | — |
| 0280 | [Коллекция → часть Jigsaw без потери native-полей](0280-collection-jigsaw-native-fields.md) | — |
| 0281 | [Соединения стеклянных панелей и железных решёток](0281-painted-pane-connections.md) | — |
| 0282 | [Сохранённые позы кошки, попугая и лисы](0282-native-saved-animal-poses.md) | — |
| 0283 | [Сохранённая поза отдыха летучей мыши](0283-native-saved-bat-rest.md) | — |
| 0284 | [Большой мазок без повторного штампования перекрытий](0284-brush-stroke-footprint-frontier.md) | принято по измеренному сценарию 29.10.2026. |
| 0285 | [Сохранённый блок в руках эндермена](0285-native-saved-enderman-carry.md) | — |
| 0286 | [Понятный визуальный старт Jigsaw](0286-jigsaw-visual-start-and-names.md) | — |
| 0287 | [Цветные ручки повторения паттерна](0287-axis-pattern-expansion.md) | — |
| 0288 | [Центрированные компактные группы действий](0288-centered-compact-action-groups.md) | — |
| 0289 | [Возврат в Isolate и локальная камера](0289-isolate-room-resume-and-camera.md) | — |
| 0290 | [Рисование скопированной структурой](0290-continuous-structure-stamping.md) | — |
| 0291 | [жидкость под нависающим блоком](0291-height-aware-fluid-ceilings.md) | — |
| 0292 | [Replace остаётся действием Select](0292-replace-in-select.md) | — |
| 0293 | [подпись рядом с картинкой каталога](0293-compact-named-resource-cells.md) | — |
| 0294 | [собственные пиксельные значки действий](0294-own-pixel-action-symbols.md) | — |
| 0295 | [Проверка точного коммита перед push](0295-exact-commit-verification.md) | заменено 30.10.2026 решением 0343; ниже сохранён исторический подход и его проверка. |
| 0296 | [Сосед меняет только затронутые стороны](0296-neighbour-side-updates.md) | принято 29.10.2026 — REV29-03; по 401 passed и одному optional skip в Debug/Release/ASan. |
| 0297 | [Defaults данных блока учитывают вид документа](0297-structure-block-data-versions.md) | принято 29.10.2026 — REV29-01; Debug/Release по 474 passed и одному optional skip. |
| 0298 | [Сохранённый сон лисы выбирает native-текстуру](0298-native-sleeping-fox-textures.md) | принято 29.10.2026 — REV29-02; Debug/Release по 170 passed и одному optional skip. |
| 0299 | [Большая правка не ищет отсутствующие block data по клеткам](0299-bulk-fill-default-data-work.md) | принято 29.10.2026 — REV29-05; Debug/Release по 476 passed, по 2 skipped; latency Fill/Erase улучшена, общий perf inconclusive. |
| 0300 | [Dripstone на стене учитывает вертикальный взгляд](0300-wall-dripstone-look-direction.md) | принято 29.10.2026 — REV29-06; Debug/Release по 168 passed, по 0 skipped. |
| 0301 | [Поиск ресурсов не скрывает результат прежней категорией](0301-resource-search-scope-and-coverage.md) | принято 29.10.2026 — WIKI29-01; Debug/Release по 210 passed, по 0 skipped. |
| 0302 | [категории из Creative выбранного клиента](0302-native-creative-catalog.md) | принято 29.10.2026 — UI28-25 для 1.21.1/26.3 и входа данных модового профиля. |
| 0303 | [Выбор экземпляра из его заголовка](0303-inspector-instance-source-navigation.md) | принято 29.10.2026 — UI29-01; Debug/Release по 41 passed, 0 skipped; четыре offscreen-кадра 304 pt в 1×/2×. |
| 0304 | [игровые GUI-модели и 2D-значки ресурсов](0304-native-resource-gui-icons.md) | принято 29.10.2026 — общий игровой путь UI29-03; нестандартные модовые renderers открыты. |
| 0305 | [Сохранённая поза шалкера](0305-native-saved-shulker-pose.md) | принято 29.10.2026 — AN1; Debug/Release/ASan по 139 passed, по 2 skipped. |
| 0306 | [Names скрывает фоновые имена, сохраняя активную цель карты](0306-active-map-entity-names.md) | принято 29.10.2026 — UI28-19a / MAP28-01; общий Debug/Release по 696 passed, 4 явных skips. |
| 0307 | [Paint/Erase обновляет стены](0307-painted-wall-connections.md) | принято 29.10.2026 — INTEGRITY28-09; общие Debug/Release по 696 passed, по 4 optional skipped, 0 failed; quick 3/3. |
| 0308 | [Сохранённый HUD сущности в 3D и M](0308-entity-status-in-scene-and-map.md) | принято 29.10.2026 — UI28-19 / MAP28-01; общий Release 471 package/186 hosted, финальные UI/Preview по 104/104 Debug/Release, quick 3/3. |
| 0309 | [Paint/Erase обновляет углы ступеней](0309-painted-stair-corners.md) | принято 29.10.2026 — INTEGRITY28-09; core Debug/Release по 471 passed, 1 optional skipped; Preview/UI по 104/104, quick 3/3. |
| 0310 | [общий пиксельный набор кнопок](0310-complete-pixel-command-icons.md) | принято 29.10.2026 — UI29-03b; 154 имени, 135 рисунков, общий UI Debug/Release принят. |
| 0311 | [Редактируемые копии локальных Minecraft-образцов](0311-local-minecraft-jigsaw-examples.md) | принято 29.10.2026 — CAT28-02; Core по 65 passed/1 optional skip Debug/Release/ASan, 36 hosted сценариев приняты; quick 3/3. |
| 0312 | [Сохранённые имена Dinnerbone и Grumm](0312-saved-upside-down-entity-names.md) | принято 29.10.2026 — AN1; Debug/Release/ASan по 256 passed, по 3 optional skipped; quick 3/3. |
| 0313 | [Paint/Erase соединяет рельсы и redstone wire](0313-painted-rail-redstone-connections.md) | принято 30.10.2026 — INTEGRITY28-09; Debug/Release по 588 core passed, 4 optional skipped и 92 editor passed; quick 3/3. |
| 0314 | [Точная ручка границы важнее XYZ](0314-selection-handle-hit-priority.md) | принято 30.10.2026 — UI28-17; общий Debug/Release и целевой ASan прошли, quick 3/3. |
| 0315 | [Подложка Top view под частичными моделями](0315-top-view-ground-through-partial-models.md) | — |
| 0316 | [Накопленный след Terrain до точного Preview](0316-accumulated-terrain-stroke-outline.md) | принято 30.10.2026 — UI28-16; Debug/Release по 225 passed, 5 optional skips; целевой ASan 60/60, quick 3/3. |
| 0317 | [Paint/Erase соединяет половины сундуков](0317-painted-double-chest-connections.md) | принято 30.10.2026 — INTEGRITY28-09. Debug/Release: по 484 core и 181 editor; ASan: 11; один optional skip/config, quick прошёл. |
| 0318 | [Общие центрированные группы действий](0318-common-compact-action-groups.md) | принято 30.10.2026 — 0288; Debug 665 passed, Release 665 passed, по одному optional skip; quick 3/3. |
| 0319 | [Namespace блоковых ресурсов из пака](0319-namespaced-block-resources.md) | принято 30.10.2026 — Claude G1; Debug/Release и ресурсные пределы проверены. |
| 0320 | [World atlas в приложении](0320-world-atlas-workspace.md) | принято 30.10.2026 — MAP28-02; Debug/Release/ASan, 18 offscreen-кадров и полный read-only A проверены. |
| 0321 | [Один владелец Save и поколение проекта](0321-single-save-owner.md) | принято 30.10.2026 — Claude G5; адреса Save и Debug/Release проверены. |
| 0322 | [Одна правка на границах координат](0322-translated-edit-boundary-contract.md) | принято 30.10.2026 — contracts:C4; Debug/Release по 8 проверок, без пропусков, quick прошёл. |
| 0323 | [Результат конкретной Jigsaw-операции](0323-jigsaw-operation-results.md) | принято 30.10.2026 — Claude G8; Debug/Release/ASan проверены. |
| 0324 | [Поздний ответ после возврата к тому же выбору](0324-latest-profile-and-search-contracts.md) | принято 30.10.2026 — contracts:C5; по 4 profile и 7 search проверок Debug/Release/ASan, без пропусков, quick прошёл. |
| 0325 | [Сохранённые состояния броненосца](0325-native-saved-armadillo-states.md) | принято 30.10.2026 — AN1; Debug 263 passed, Release 263 passed; по 4 необязательных замера пропущено. |
| 0326 | [Карта после правки, истории и вытеснения](0326-map-edit-history-and-eviction-contract.md) | принято 30.10.2026 — contracts:C3; новый контракт и 28 соседних map проверок прошли Debug/Release, без пропусков, quick прошёл. |
| 0327 | [Просмотр сохраняет принятую несохранённую правку](0327-read-only-tools-contract.md) | принято 30.10.2026 — contracts:C7; Debug/Release/ASan, общий неизменный снимок. |
| 0328 | [Смысл правки при перестановке палитры](0328-palette-packing-edit-contract.md) | принято 30.10.2026 — contracts:C8; Debug/Release по 24 проверки, целевой ASan 2/2, без пропусков, quick прошёл. |
| 0329 | [Пустая правка сохраняет Redo](0329-no-op-history-contract.md) | принято 30.10.2026 — contracts:C10; ядро Debug/Release по 139, оболочка по 12, целевой ASan 1/1, без пропусков, quick прошёл. |
| 0330 | [Вид обычного Hurt по overlay клиента](0330-native-hurt-overlay.md) | принято 30.10.2026 — вид Hurt; адресация реакции остаётся открытой. |
| 0331 | [Сохранённое положение хвоста волка](0331-native-saved-wolf-tail.md) | принято 30.10.2026 — AN1; Debug 251 passed, Release 251 passed; по 4 необязательных замера пропущено. |
| 0332 | [Individual и Structure из Jigsaw](0332-jigsaw-individual-structure-navigation.md) | принято 30.10.2026 — G2/G3; Debug/Release/ASan на общем неизменном снимке. |
| 0333 | [Повторяемый offscreen-маршрут R512](0333-repeatable-r512-route.md) | принято 30.10.2026 — первый sanity:R1 baseline; 600 секунд, 8 действий, Save/reopen и исходный A проверены, Debug/Release/ASan драйверов прошли. |
| 0334 | [Память большого рабочего набора](0334-large-world-memory.md) | принято 30.10.2026 — native-map блок R2; большой Open A/B/Cancel повторно прошёл бюджет 02.11, прежний отказ сохранён. |
| 0335 | [Hurt принадлежит выбранной сущности](0335-selected-entity-hurt.md) | принято 30.10.2026 — точный экземпляр Hurt; общий AN4 ещё открыт. |
| 0336 | [Сохранённая сидячая поза верблюда](0336-native-saved-camel-sitting.md) | принято 30.10.2026 — AN1; Debug/Release по 224 passed и 4 необязательных пропуска, целевой ASan 14/14, quick прошёл. |
| 0342 | [самостоятельное суждение и границы тем](0342-context-and-judgment.md) | принято по просьбе пользователя 30.10.2026. |
| 0343 | [компактная история и проверки без копирования](0343-compact-development-history.md) | принято 30.10.2026 по запросу пользователя; заменяет механизм 0295. |
| 0344 | [весь viewport карты и компактные команды](0344-full-map-workspace.md) | — |
| 0345 | [один каталог выбора ресурсов](0345-shared-resource-selection.md) | — |
| 0346 | [устойчивое преобразование размещаемой копии](0346-stable-transformed-placement.md) | — |
| 0347 | [честная доступность наклона головы](0347-entity-head-pitch-capabilities.md) | — |
| 0348 | [готовые значки по смыслу команд](0348-minecraft-command-artwork.md) | — |
| 0349 | [возврат в главное меню без завершения приложения](0349-main-menu-return.md) | — |
| 0350 | [точный инвентарь Wiki и схема v1](0350-wiki-manifest-schema.md) | — |
| 0351 | [Общие инструменты и самостоятельный вход в Isolate](0351-shared-editor-room-tools.md) | — |
| 0352 | [нативная статическая сборка End Crystal](0352-native-static-end-crystal.md) | — |
| 0353 | [Явный список типов на карте](0353-explicit-map-type-list.md) | — |
| 0354 | [инструменты поверх сцены](0354-floating-workspace-tools.md) | — |
| 0355 | [версия материала и отдельное правило соседства](0355-versioned-surface-and-neighbor-rules.md) | — |
| 0356 | [Тип ресурса и устойчивый масштаб preview](0356-typed-resource-previews-and-stable-fit.md) | — |
| 0357 | [Компактный осмотр сохранённой цели](0357-transparent-target-inspection.md) | — |
| 0358 | [материал сохраняется после terrain](0358-explicit-surface-flow.md) | — |
| 0359 | [Select и Isolate без дублирующих разделов](0359-select-and-isolate-workspaces.md) | перенос реализован и отревьюен 31.10.2026; итоговая автоматическая приёмка отложена пользователем на время ручной проверки приложения. |
| 0360 | [ранняя схема чанков и постепенный атлас](0360-progressive-saved-world-overview.md) | — |
| 0361 | [Порядок готовых прозрачных граней](0361-transparent-surface-order.md) | — |
| 0362 | [Нейтральные native-слои сущностей](0362-native-neutral-entity-layers.md) | — |
| 0363 | [Отмена открытия сохраняет текущую работу](0363-cancelled-world-opening-lifetime.md) | код подготовлен 31.10.2026; итоговые проверки и большой замер R2 отложены по указанию пользователя. |
| 0364 | [Системные значки команд](0364-system-command-symbols.md) | код подготовлен 31.10.2026 по UI31-01; сборки и визуальные проверки отложены пользователем. |
| 0365 | [Частичный язык пака дополняет каталог](0365-language-pack-key-overlay.md) | код подготовлен 31.10.2026 по Claude D2; проверки отложены пользователем. |
| 0366 | [Постоянная область выделения в сцене](0366-fixed-selection-overlay.md) | — |
| 0367 | [Координаты и масштаб локальной карты](0367-local-map-pointer-and-zoom.md) | код подготовлен 31.10.2026 по MAP31-01/02; проверки и кадры отложены пользователем. |
| 0368 | [История: просмотр операции и понятные Undo/Redo](0368-history-inspection-and-undo.md) | — |
| 0369 | [Настройки инструментов поверх сцены](0369-floating-tool-settings.md) | — |
| 0370 | [Контролы поверх боковых проекций](0370-side-projection-overlays.md) | — |
| 0371 | [Один свет до и после установки принятой правки](0371-preview-light-invalidation.md) | переключение света на Editor заменено 0404. |
| 0372 | [Срок жизни временного мира R512](0372-owned-route-copy-finalization.md) | — |
| 0373 | [Ранние цвета Atlas из уже прочитанной поверхности](0373-coarse-colors-from-read-atlas-samples.md) | — |
| 0374 | [Осмотр операции и точечная обратная команда](0374-history-operation-inspection-and-inverse.md) | — |
| 0375 | [Двумерные эффекты и видимый Copy to Isolate](0375-effect-artwork-and-visible-isolate-copy.md) | — |
| 0376 | [Цена сортировки прозрачной воды](0376-native-water-sort-cost.md) | — |
| 0377 | [Подготовленные статьи локальной Wiki](0377-prepared-wiki-drafts.md) | — |
| 0378 | [Нативный масштаб renderer живых моделей](0378-native-renderer-scale.md) | принято 01.11.2026 — AN1, размеры renderer; Debug/Release по 167 пакетных и 97 hosted на одном снимке, quick. |
| 0379 | [Собственные setupRotations кальмаров и фантома](0379-native-squid-and-phantom-roots.md) | принято 01.11.2026 — AN1, особые ветки renderer; Debug/Release по 170 пакетных и 105 hosted на одном снимке, quick. |
| 0380 | [Управление выбранной моделью и настройки Select](0380-selection-preview-controls.md) | — |
| 0381 | [Глубина сущности под кронами](0381-terrain-depth-under-canopies.md) | — |
| 0382 | [Полный черновой выпуск локальной Wiki](0382-full-local-wiki-draft.md) | — |
| 0383 | [Чёткие пиксели увеличенной иконки](0383-native-icon-pixel-scaling.md) | — |
| 0384 | [Геометрия и готовность превью без промежуточных сбросов](0384-preview-layout-and-ready-state.md) | — |
| 0385 | [Переходы из рецепта и точные оговорки вариантов Wiki](0385-wiki-recipe-navigation.md) | — |
| 0386 | [Плотная компоновка Wiki](0386-compact-wiki-reading.md) | — |
| 0387 | [Общая компоновка контекстных панелей](0387-shared-context-panel-layout.md) | — |
| 0388 | [Оболочка macOS и Minecraft в содержимом](0388-macos-shell-and-minecraft-content.md) | — |
| 0389 | [Сон по кровати и голова спящих](0389-native-bed-sleeping-pose.md) | принято 01.11.2026 — AN1, сон; Debug/Release по 180 пакетных (3 необязательных пропуска) и 95 hosted на одном снимке, один посторонний отказ; quick. |
| 0390 | [Общее представление локальных рецептов](0390-shared-recipe-presentation.md) | — |
| 0391 | [Инструмент, освобождение документа и подготовка NBT у своих владельцев](0391-session-owned-tools-and-nbt-preparation.md) | принято 02.11.2026 — S2/M3 и первый NBT-путь S3. |
| 0392 | [Слои снега не подменяют грунт карты](0392-snow-cover-and-map-ground-depth.md) | принято 02.11.2026; Debug/Release без пропусков. |
| 0393 | [Конкретные условия в Wiki](0393-concrete-wiki-conditions.md) | принято 02.11.2026; локальный каталог и пакетные проверки прошли. |
| 0394 | [Аллокации большого Open/Cancel](0394-open-cycle-allocation-observation.md) | принято 02.11.2026 — текущий большой Release-сценарий прошёл бюджет; |
| 0395 | [Плавные инструменты с постепенным уточнением](0395-progressive-tool-feedback.md) | принято 02.11.2026 — целевой опыт по прямому уточнению пользователя; |
| 0396 | [Непрерывное покрытие Atlas и масштаб экрана](0396-atlas-coverage-and-retina.md) | принято 02.11.2026; целевые Debug/Release и offscreen 1×/2× прошли. |
| 0397 | [Контекст вкладки Select и ввод в полёте](0397-selection-preview-context-and-input.md) | — |
| 0398 | [Траектория кисти отдельно от точного preview](0398-brush-path-and-preview-cadence.md) | принято 02.11.2026 — первый участок 0395. |
| 0399 | [Тело копии отдельно от позы и точной команды](0399-placement-body-and-pose.md) | принято 02.11.2026 — следующий участок 0395 после траектории кисти. |
| 0400 | [Владельцы показа и ограничение повторной работы](0400-presentation-owners-and-work-budgets.md) | — |
| 0401 | [Путь структуры-кисти и границы принятых правок](0401-structure-path-and-accepted-bounds.md) | принято 02.11.2026; 78 Debug, 78 Release и 19 ASan без пропусков. |
| 0402 | [Временная поза Follow cursor до точного попадания](0402-follow-cursor-surface-prediction.md) | принято 02.11.2026; 80 Debug, 80 Release и 25 ASan без пропусков. |
| 0403 | [Поворот геометрии выделения по всем осям](0403-geometry-first-selection-rotation.md) | принято 03.11.2026; 82 Debug и 82 Release без пропусков. |
| 0404 | [Сохранённый свет и целый контекст Move](0404-saved-light-and-complete-move-preview.md) | принято 03.11.2026; 82 Debug и 82 Release без пропусков; различия пикселей |
| 0405 | [Матрицы частей и первый ванильный Idle](0405-native-idle-matrices.md) | — |
| 0406 | [Вся структура в Six sides и устойчивые подписи](0406-whole-room-projections-and-stable-captions.md) | — |
| 0407 | [Изменения документа доступны при выбранном игроке](0407-independent-save-targets.md) | — |
| 0408 | [Управление рядом с предметом действия](0408-contextual-scene-editing.md) | принцип принят пользователем 03.11.2026; перестройка выделения выполняется в UI03-11. |
| 0409 | [Преобразования Preview от исходного снимка](0409-baseline-transform-preview.md) | реализовано по поручению пользователя 03.11.2026; общий неизменный снимок |
| 0410 | [Здоровье новых существ и исходная поза паука](0410-new-creature-health-and-spider-rest-pose.md) | — |
| 0411 | [Действующие правила и целевые проверки](0411-current-rules-and-targeted-checks.md) | — |
| 0412 | [Общий режим применения рядом с Save](0412-editor-wide-apply-mode.md) | — |
| 0413 | [Анимация выбранного существа в общей 3D-сцене](0413-selected-entity-animation-in-scene.md) | заменено решением 0784. |
| 0414 | [Порядок BLEND рельефа: расстояние и повторное использование](0414-terrain-blend-order-reuse.md) | — |
| 0415 | [Один владелец масштаба карты](0415-one-map-zoom-owner.md) | принято 04.11.2026 по MAP04-01; заменяет предел отдаления из 0367. |
| 0416 | [Одно место для временного состояния карты](0416-one-place-for-map-status.md) | принято 04.11.2026 по MAP04-04 и MAP04-06. |
| 0417 | [Постоянная загрузка сцены и центрированный HUD наведения](0417-persistent-loading-and-centered-target.md) | — |
| 0418 | [Повторное использование тайлов атласа после локального Save](0418-atlas-tile-reuse-after-save.md) | — |
| 0419 | [Неверная форма входных данных не означает пустую структуру](0419-explicit-structure-input-validation.md) | — |
| 0420 | [Установка каталога экспорта и точные ключи карт](0420-export-publication-and-map-cache-identity.md) | — |
| 0421 | [Контекст отказа операции сохраняется до завершения](0421-operation-refusal-context.md) | — |
| 0422 | [Один контекст маршрутизации команд](0422-workspace-command-context.md) | — |
| 0423 | [Ограниченные смеси Paint сохраняют ручные соединения](0423-bounded-paint-mixtures-and-explicit-connections.md) | — |
| 0424 | [Явная публикация показанного Preview](0424-explicit-preview-presentation.md) | — |
| 0425 | [Именованные проходы и источники прозрачности](0425-named-render-passes-and-blend-sources.md) | — |
| 0426 | [Unicode-синтаксис и смещения в NBT-массивах](0426-unicode-syntax-and-array-offsets.md) | — |
| 0427 | [Долговечное ядро продукта](0427-durable-product-core.md) | принято направление работы и равноправие двух назначений 06.11.2026; первый блок выполнен по 0431, остальные изменения остаются кандидатами. |
| 0428 | [локальное устранение подтверждённых дублей](0428-local-duplicate-consolidation.md) | — |
| 0429 | [игровой каталог и варианты размещённых блоков](0429-shared-resource-catalog.md) | — |
| 0430 | [Явные данные и границы операций](0430-explicit-tags-motion-and-batch-options.md) | — |
| 0431 | [Фактический анализ и явная очистка](0431-factual-analysis-and-explicit-cleanup.md) | основной блок реализован и проверен 06.11.2026; дополнительное исправление сохранности NBT ожидает целевой проверки. |
| 0432 | [Точные группы сущностей](0432-exact-entity-groups.md) | — |
| 0433 | [Один путь подготовки и показа модели](0433-explicit-render-models.md) | — |
| 0434 | [Нативные механизмы платформы](0434-native-platform-mechanisms.md) | направление принято; текущие состояния блоков — в \[RAILS06\](../proposals/2026-11-06-platform-rails.md). |
| 0435 | [Legacy-правка сохраняет свой формат](0435-native-legacy-edit-output.md) | — |
| 0436 | [Подготовка панелей использует подтверждённые соединения](0436-verified-placement-connections.md) | — |
| 0437 | [Точная текстовая идентичность NBT](0437-exact-nbt-text.md) | — |
| 0438 | [общая проверка PNG и запуск Java-извлечений](0438-shared-png-and-java-capture.md) | — |
| 0439 | [явный выход и сгруппированная справка](0439-clear-exit-and-grouped-controls.md) | — |
| 0440 | [общий ввод и запуск извлечений профилей блоков](0440-shared-block-profile-capture.md) | — |
| 0441 | [Только действующие маршруты рабочих документов](0441-current-workspace-routes.md) | — |
| 0442 | [Состояние взаимодействия редактора](0442-editor-interaction-state.md) | — |
| 0443 | [Доступный старт Jigsaw и команды графа](0443-unobstructed-jigsaw-start.md) | — |
| 0444 | [Видимый полёт и доступные подробности](0444-visible-flight-and-accessible-details.md) | — |
| 0445 | [Непрозрачные и выровненные параметры инструментов](0445-opaque-and-aligned-tool-contexts.md) | — |
| 0446 | [Дискретные действия редактора в общей истории](0446-discrete-editor-actions-in-history.md) | широкая история UI и восстановление Preview заменены \[0610\](0610-history-records-document-changes.md). Ниже — прежнее решение и его проверки. |
| 0447 | [Ввод принадлежит текущему виду сцены](0447-viewport-input-ownership.md) | — |
| 0448 | [Jigsaw открывает готовую сборку](0448-jigsaw-result-first-workflow.md) | JIG07 реализован и проверен headless; редакторский маршрут заменён решением 0481 от 08.11.2026. |
| 0449 | [Компактный выбор из двух состояний](0449-compact-binary-mode-controls.md) | — |
| 0450 | [Одна панель на инструмент](0450-one-panel-per-tool.md) | — |
| 0451 | [Один список внутри типа ресурса](0451-flat-resource-catalog.md) | — |
| 0452 | [Устойчивая камера боковых карт](0452-stable-map-navigation.md) | — |
| 0453 | [Тройной клик в сцене и крупное превью наведения](0453-scene-triple-click-and-hover-preview.md) | — |
| 0454 | [Общая обвязка задач History](0454-shared-history-task.md) | — |
| 0455 | [Игровые клипы существ и общий проигрыватель](0455-native-creature-animation-clips.md) | проигрыватель и клипы удалены решением 0784. |
| 0456 | [Воксельные слои в основной сцене](0456-spatial-volume-layers.md) | — |
| 0457 | [Пространственные маркеры и отмена незавершённого жеста](0457-entity-markers-and-cancellable-gestures.md) | — |
| 0458 | [Полное NBT-дерево и явные результаты подготовки иконок](0458-native-nbt-outline-and-icon-admission.md) | — |
| 0459 | [Парные legacy-блоки и пофайловая проверка коллекции](0459-legacy-pairs-and-recorded-corpus.md) | — |
| 0460 | [Прозрачность по пространству и общей глубине](0460-column-partitions-and-mixed-blend.md) | — |
| 0461 | [Чтение колонки без подготовки карты](0461-column-read-without-map-preparation.md) | — |
| 0462 | [Явное копирование защищённого пространства](0462-explicit-protected-space-copy.md) | — |
| 0463 | [Цветное заполнение воксельных объёмов](0463-uniform-volume-fog.md) | — |
| 0464 | [грунт и облегающий купол отдельным крупным блоком](0464-terrain-and-fitted-bubble-plan.md) | — |
| 0465 | [Границы редактирования, карты и GPU](0465-explicit-feature-and-map-boundaries.md) | — |
| 0466 | [открытие legacy без потери неизвестных данных](0466-legacy-opening-with-preserved-unknowns.md) | — |
| 0467 | [Меню выделения рядом с целью](0467-selection-actions-at-target.md) | реализовано; автоматическая приёмка завершена 08.11.2026 после поручения пользователя продолжить работу. |
| 0468 | [Один владелец версии исходника чанка](0468-single-document-source-digest.md) | — |
| 0469 | [модели неполных legacy-блоков и порядок расширенных ID](0469-legacy-model-preview-and-id-order.md) | — |
| 0470 | [Переходы preview и результат Save player](0470-preview-transitions-and-player-save-results.md) | — |
| 0471 | [Проверки оформления из Xcode](0471-xcode-native-format-checks.md) | — |
| 0472 | [Явный вызов смены Preview](0472-explicit-preview-calls.md) | — |
| 0473 | [Сохранённая геометрия display и ошибки превью](0473-display-geometry-and-preview-errors.md) | — |
| 0474 | [Штатные предупреждения и аудит безопасности](0474-native-warning-and-safety-audit.md) | — |
| 0476 | [Отдельное создание полной замены сущностей](0476-entity-replacement-construction.md) | — |
| 0477 | [Удаление прежних входов и неиспользуемого шрифта](0477-retired-entry-points-and-system-fonts.md) | — |
| 0478 | [Непрерывный zoom локальных карт](0478-continuous-map-zoom.md) | — |
| 0479 | [Частота показа и FPS по режимам](0479-frame-cadence-and-fps.md) | — |
| 0480 | [Приоритет экрана и ранний переход в Atlas](0480-atlas-viewport-priority-and-early-navigation.md) | — |
| 0481 | [Jigsaw — просмотр и генерация вариантов](0481-jigsaw-viewer-and-variations.md) | продуктовая граница принята пользователем 08.11.2026; JIG08-01…04 приняты в Debug/Release. Игровая часть JIG08-05 проверена отдельно, приёмка живого окна остаётся открытой. |
| 0482 | [Контекст задачи и действующие UI-каноны](0482-task-context-and-ui-canons.md) | принято 08.11.2026 по просьбе пользователя уменьшить повторение предпочтений в новых контекстах. |
| 0483 | [Содержимое Paint и законченный жест](0483-paint-content-and-completed-gestures.md) | реализовано; принято пользователем 08.11.2026. |
| 0484 | [Единые команды боковых миникарт](0484-sidebar-map-control-alignment.md) | — |
| 0485 | [Постоянные боковые карты как часть рабочего места](0485-persistent-immersive-side-maps.md) | принято пользователем 08.11.2026. |
| 0486 | [Быстрое освоение и практическая польза](0486-easy-to-learn-and-useful.md) | принято пользователем 08.11.2026. |
| 0487 | [Компактные рабочие контексты](0487-compact-workspace-contexts.md) | реализовано; автоматическая приёмка завершена 08.11.2026. |
| 0488 | [генераторы грунта и облегающего купола](0488-ground-and-fitted-dome.md) | — |
| 0489 | [Закрепление и подгонка копии в Preview](0489-pinned-copy-preview.md) | — |
| 0490 | [Точная цель NBT и форма удаления сущностей](0490-exact-nbt-target-and-entity-removal-shape.md) | — |
| 0491 | [Apply без ожидания GPU-preview и следующие мазки](0491-apply-independent-of-preview-and-queued-gestures.md) | принято 09.11.2026 — R1 закрыт в автоматическом headless/offscreen-охвате. |
| 0492 | [NBT принадлежит сеансу, постоянные разделы — Section](0492-session-owned-nbt-and-native-sections.md) | — |
| 0494 | [Понятный отказ открытия и различимые команды](0494-readable-open-failures-and-command-symbols.md) | — |
| 0495 | [Свет соседей, тики жидкости и движение выбранных объектов](0495-game-updates-and-object-motion.md) | воспроизведение движения в редакторе закрыто решением 0784. |
| 0496 | [Граница точного разбиения прозрачных поверхностей](0496-bounded-transparent-partition-experiment.md) | — |
| 0497 | [Устойчивые ссылки на файлы в настройках](0497-persistent-file-bookmarks.md) | — |
| 0498 | [Согласованные колонки у DocumentView](0498-document-column-state-owner.md) | — |
| 0499 | [Лава и текущие жидкости: готовность серверной сверки](0499-fluid-oracle-readiness.md) | — |
| 0500 | [Общий plain text и форматированный display](0500-plain-and-styled-text-components.md) | — |
| 0501 | [Проверяемое построение Material Replace](0501-validated-material-replacement-input.md) | — |
| 0502 | [Системные подсказки обычных контролов](0502-native-control-tooltips.md) | принято; \[целевые проверки\](../../measurements/native-help-2026-11-11.json). |
| 0503 | [Все уровни воды и лавы в ограниченном corpus](0503-complete-fluid-level-corpus.md) | — |
| 0504 | [Серверная сверка Nether и End](0504-native-dimension-semantics.md) | — |
| 0505 | [Предупреждения эталона входят в общий результат](0505-reference-server-warning-status.md) | — |
| 0506 | [Общие команды в системном toolbar](0506-native-workspace-toolbar.md) | принято; \[текущие проверки и снимок\](../../measurements/native-toolbar-2026-11-11.json). |
| 0507 | [Постоянная правая колонка в системном split view](0507-native-workspace-pane.md) | принято и закрыто в автоматическом охвате выбранного \[0434\](0434-native-platform-mechanisms.md), RAILS06-08. |
| 0508 | [Цена переполнения кэшей на горячем наборе](0508-measured-cache-overflow.md) | исходный замер RAILS06-11 закрыт без изменения кэшей; Release и общий quick пройдены. |
| 0509 | [Цена вращающегося превью и изменение Reduce Motion](0509-catalog-preview-cost-and-motion.md) | RAILS06-10 закрыт сравнением без GPU-миграции; Reduce Motion исправлен и проверен. |
| 0510 | [Vanilla-растения на известных опорах](0510-native-plants-on-known-supports.md) | закрыт автоматический охват 32 случаев на допустимых опорах 1.21.1; native-сравнение и общий quick пройдены. |
| 0511 | [Paint культур требует известную farmland](0511-paint-crops-on-known-farmland.md) | исправлено; Debug/Release, целевой ASan и native-регрессия прошли. |
| 0512 | [Конфликтующие источники правки отклоняются до I/O](0512-conflicting-edit-sources-before-io.md) | исправлено; целевые Debug/Release прошли по 38 проверок. |
| 0513 | [Именованные этапы выделения и направляющих](0513-selection-and-guide-encoding-stages.md) | перенос принят; Debug — 5/5, Release — 8/8, все 24 кадра побайтно одинаковы. |
| 0514 | [Сборкой тайлов карты владеет MapsCore](0514-map-tile-assembly-owner.md) | перенос выполнен; Debug/Release — по 56 успешных проверок из 58, |
| 0515 | [Цена обновления карты и объединение соседних областей](0515-bounded-map-tile-update-cost.md) | принято; синтетический и нативный R32 Surface проверены с ASan и Release. |
| 0516 | [Градиент карты вычисляется только для Slope и Relief](0516-map-colors-only-compute-needed-gradient.md) | исправление принято; Debug — 10/10, Release — 11/11 и отдельный замер 1/1. |
| 0517 | [Ручной Paint nether wart требует известную soul sand](0517-nether-wart-needs-known-soul-sand.md) | принято; Debug/Release и native-регрессия пройдены. |
| 0518 | [Один источник патчей сущностей в RegionEdit](0518-one-scope-for-entity-patches.md) | принято; Debug/Release прошли по 30 проверок без пропусков. |
| 0519 | [Показ превью запрашивает одно обновление](0519-one-refresh-when-revealing-preview.md) | принято; Debug/Release — по 21 успешной проверке без пропусков. |
| 0520 | [Перенос подготовки GPU-маркеров отклонён](0520-stroke-geometry-preparation-stage.md) | эксперимент отклонён; renderer восстановлен, Release-контроль прошёл 3/3. |
| 0521 | [Готовое содержимое ожидает событие layout](0521-ready-layout-uses-event-before-callback.md) | принято в указанной области; Debug/Release прошли по 8 проверок. |
| 0522 | [Неверный запрос автосвязей отклоняется до чтения мира](0522-automatic-connections-before-source-reads.md) | принято; Debug/Release прошли по 59 проверок без пропусков. |
| 0523 | [Адреса патчей сущностей входят в область правки](0523-entity-patch-columns-inside-edit-bounds.md) | принято; Debug/Release — по 82 пакетных и 13 интеграционных проверок. |
| 0524 | [Почвы sweet berry bush проверены vanilla 1.21.1](0524-native-sweet-berry-soils.md) | принято в указанной области; native-проверка и общий quick пройдены. |
| 0525 | [Ручной Paint sweet berry bush требует известную почву](0525-sweet-berry-paint-on-known-soil.md) | принято; Debug/Release и native-регрессия пройдены. |
| 0526 | [Ручной Paint наземных растений требует известную почву](0526-ground-plants-need-known-soil.md) | принято; Debug/Release и оба native-сценария пройдены. |
| 0527 | [Idle спящей лисы следует клиенту 1.21.1](0527-native-sleeping-fox-idle.md) | принято; native, Debug/Release, offscreen и ограниченный замер пройдены. |
| 0528 | [Почва стеблей, dead bush и wither rose проверяется перед Paint](0528-known-soil-for-stems-and-special-flowers.md) | принято; Debug/Release и оба native-сценария пройдены. |
| 0529 | [Снятие почвы удаляет зависимое одно-клеточное растение тем же Undo](0529-remove-unsupported-single-cell-plants.md) | native 45/45 и узкий Debug 4/4 пройдены; итоговые проверки выполняются. |
| 0530 | [Зависимые пары растений, propagule и игровая проверка роста](0530-paired-plant-supports-and-native-growth.md) | принято в указанной области; Debug/Release, native и узкий ASan пройдены. |
| 0531 | [Изменённые тайлы проходят через сборку карты до GPU](0531-versioned-map-tiles-through-gpu.md) | принято; целевые Debug/Release, GPU-readback и узкий ASan пройдены. |
| 0532 | [Уточнения RegionEdit проверяются до I/O, Move игрока принадлежит сеансу](0532-edit-inputs-and-player-operation-owner.md) | принято; целевые Debug/Release и узкий ASan lifetime пройдены. |
| 0533 | [Погода и захват кадра имеют явные этапы](0533-weather-and-capture-frame-stages.md) | принято; Debug/Release и ASan пройдены, 24 кадра побайтно одинаковы. |
| 0534 | [Геометрия блока получает проверенный каталог материалов](0534-prepared-block-catalog-for-geometry.md) | принято в указанной области; целевые Debug/Release и узкий ASan пройдены. |
| 0535 | [Analyze и Surface используют проверенный каталог](0535-prepared-catalog-for-analysis-and-surface.md) | принято в указанной области; целевые Debug/Release и узкий ASan пройдены. |
| 0536 | [Шаблон блока сохраняет причину отказа каталога](0536-prepared-catalog-for-individual-templates.md) | принято в указанной области; целевые Debug/Release и узкий ASan пройдены. |
| 0537 | [Подготовка входов правки до чтения источников](0537-edit-input-preparation-before-source-reads.md) | принято в указанной области; целевые Debug/Release и узкий ASan пройдены. |
| 0538 | [Shutdown дожидается принятого Save игрока](0538-shutdown-waits-for-accepted-player-saves.md) | принято; итог проверки — \[отчёт\](../../measurements/document-shutdown-2026-11-10.json). |
| 0539 | [Компактный Paint и обычная структура Isolate](0539-compact-paint-and-schematic-isolate.md) | целевой контракт принят; реализация и приёмка — в \[очереди исправлений\](../research/2026-11-10-live-editor-fixes.md). |
| 0540 | [Перенос сущности расширяет схематик вместе с данными](0540-entity-transforms-grow-schematic-extents.md) | принято; итог проверки — \[отчёт\](../../measurements/isolate-entity-growth-2026-11-10.json). |
| 0541 | [Захват Isolate проверяет ввод, а не загрузку чистого инспектора](0541-isolate-captured-input-freshness.md) | принято; проверки — \[отчёт\](../../measurements/isolate-capture-freshness-2026-11-10.json). |
| 0542 | [Принятый Erase сохраняет контур удаления до установки мешей](0542-erase-keeps-removal-feedback-until-mesh-install.md) | принято; целевая CPU/GPU-проверка пройдена; \[результат\](../../measurements/erase-pending-feedback-2026-11-11.json). |
| 0543 | [Terrain следует слою первого попадания](0543-terrain-follows-the-pointed-layer.md) | принято; \[результаты\](../../measurements/terrain-local-layer-2026-11-11.json). |
| 0544 | [Недоступная колонка — состояние наведения](0544-unavailable-hover-is-availability.md) | принято; проверки — \[результат\](../../measurements/unavailable-hover-2026-11-11.json). |
| 0545 | [Граница схематика и показ расширения](0545-schematic-bounds-and-growth-preview.md) | принято; \[проверки и границы охвата\](../../measurements/schematic-boundaries-2026-11-11.json). |
| 0546 | [Начальное рабочее пространство Isolate](0546-minimum-isolate-workspace.md) | принято; \[проверки и границы охвата\](../../measurements/minimum-isolate-workspace-2026-11-11.json). |
| 0547 | [Инкрементальные проверки без обычного Release](0547-incremental-checks-without-routine-release.md) | принято. |
| 0548 | [Предсказуемые панели и простой ввод](0548-predictable-tool-panels-and-simple-input.md) | требования пользователя приняты; аудит не означает завершённую реализацию. |
| 0549 | [Значения NBT-команды отделены от живого ввода](0549-value-snapshots-for-nbt-commands.md) | принято; целевые Debug/ASan-регрессии прошли, \[охват и снимки\](../../measurements/reliability-semantics-maps-final-2026-11-11.json). |
| 0550 | [Подготовленная классификация сохраняет текущего владельца](0550-prepared-classification-keeps-current-owner.md) | оценка AUD11-12 завершена; перенос не выбран. |
| 0551 | [Принадлежность экспорта и новые batch-выходы](0551-export-ownership-and-new-batch-outputs.md) | принято; целевые Debug/ASan 38 + 35 прошли, \[охват и замер\](../../measurements/export-search-batch-2026-11-11.json). |
| 0552 | [Проверенные входы и независимые настройки инструментов](0552-shared-validated-inputs-and-independent-tools.md) | принято; 154 пакетных и 120 hosted Debug/ASan, один opt-in Release-замер не включался. \[Проверки, повторы и границы\](../../measurements/validated-inputs-tools-2026-11-11.json). |
| 0553 | [Постоянная форма Replace и наглядные условия](0553-persistent-replacement-and-structured-block-input.md) | принято в описанном маршруте; 9 пакетных и 68 уникальных hosted Debug/ASan. \[Результаты, повторы и границы\](../../measurements/structured-replacement-2026-11-11.json). |
| 0555 | [Один файловый вход и создание новых файлов Save](0555-descriptor-owned-input-and-save-creation.md) | реализовано; итог проверки — в \[компактном отчёте\](../../measurements/storage-boundaries-2026-11-11.json). |
| 0556 | [Причины отказа Open и состояние файловой операции](0556-typed-open-failures-and-file-operation-state.md) | — |
| 0557 | [Состояние принадлежит запросу открытия](0557-opening-request-owns-its-state.md) | — |
| 0558 | [Повреждённый регион не становится отсутствующим](0558-anvil-region-input-and-catalog-failures.md) | реализовано; проверка — в \[отчёте\](../../measurements/anvil-region-boundaries-2026-11-11.json). |
| 0559 | [Принадлежность операции сохранения игрока](0559-player-save-operation-ownership.md) | — |
| 0560 | [Проверенный session.lock и порядок освобождения SaveLease](0560-save-lease-input-and-release-order.md) | реализовано; проверка — в \[отчёте\](../../measurements/save-lease-boundaries-2026-11-11.json). |
| 0561 | [Цель данных, прямой инвентарь и ширина кистей](0561-selection-inventory-menus-and-brush-width.md) | выбранный охват принят после повторной проверки на неизменном снимке 0562. |
| 0562 | [Формы операций и устойчивые команды контекста](0562-operation-forms-and-stable-context-actions.md) | код внесён; общая приёмка UI открыта из-за двух падений широких тестов ASan. |
| 0563 | [Точный ввод шаблона и тип пустого blocks](0563-exact-template-input-and-empty-block-lists.md) | исправлено и проверено 11.11.2026; 39 пакетных и 27 hosted Debug/ASan. |
| 0564 | [Тип формата структуры и владелец проверок игрока](0564-typed-structure-formats-and-player-test-owner.md) | принято; AUD11-43/44 закрыты. |
| 0565 | [Клавиатура каталога и адресат выбора](0565-catalog-keyboard-and-selection-context.md) | принято в автоматическом охвате; весь UX11 остаётся в работе. |
| 0566 | [Классические контролы в 3D-мастерской](0566-classic-controls-in-the-3d-workspace.md) | реализовано; автоматические проверки пройдены, приёмка в окне отдельно. |
| 0567 | [Блокировка копии мира и ранний бюджет USDZ](0567-world-copy-lock-and-usdz-budget.md) | реализовано; AUD11-49–51 закрыты. \[Проверка\](../../measurements/world-copy-usdz-budget-2026-11-11.json), 11.11.2026. |
| 0568 | [Проверенный ключ атласа и границы коллекции](0568-atlas-key-and-collection-boundaries.md) | принято; AUD11-46–48 закрыты. \[Проверка\](../../measurements/atlas-collection-boundaries-2026-11-11.json), 11.11.2026. |
| 0570 | [Разрешение ссылок при импорте Jigsaw](0570-jigsaw-import-resource-references.md) | принято; AUD11-52 закрыт. Исправлено 11.11, проверено 12.11.2026. |
| 0571 | [Читаемые формы операций](0571-readable-operation-forms.md) | реализовано; целевые offscreen-проверки пройдены. |
| 0572 | [Устойчивые контролы инструмента и актуальные подсказки](0572-stable-tool-controls-and-current-hints.md) | код готов; тесты и сборка не запускались по просьбе пользователя. |
| 0573 | [Прямая запись компактных блоков Java NBT](0573-compact-java-structure-writing.md) | принято; AUD11-45 закрыт в сценарии native-конверсии Java NBT. \[Проверка\](../../measurements/structure-encoding-2026-11-12.json), 12.11.2026. |
| 0574 | [Общий NBT предмета для Quantity, Preview и Place](0574-shared-item-preparation.md) | принято; AUD11-41 закрыт. \[Проверки и замер\](../../measurements/individual-preparation-2026-11-12.json), 12.11.2026. |
| 0575 | [Локальная геометрия Isolate и замеры подготовки](0575-local-isolation-reuse-and-preparation-measurements.md) | принято; AUD11-09–11 закрыты в указанных сценариях. \[Результаты\](../../measurements/local-preparation-2026-11-12.json), 12.11.2026. |
| 0576 | [Объём Isolate готов до шести изображений](0576-independent-isolate-volume-publication.md) | принято; 18 целевых ASan-сценариев, 12.11.2026. |
| 0577 | [Подготовка сцены и отправка кадра имеют явные этапы](0577-named-scene-preparation-and-submission.md) | принято; read:K5 закрыт, 18 ASan и 8 целевых Release-проверок, 12.11.2026. |
| 0578 | [Уточнения источника RegionEdit проверяются до публикации](0578-checked-region-refinements.md) | принято; 94 ASan-проверки и 12 запретов компилятора, 12.11.2026. |
| 0579 | [Геометрия RegionEdit уточняется одной проверяемой величиной](0579-checked-region-geometry.md) | принято; 87 уникальных Debug/ASan-проверок и шесть запретов компилятора, 12.11.2026. |
| 0580 | [Полное завершение workspace после быстрого и независимые тесты Editing](0580-workspace-drain-and-independent-editing-tests.md) | принято; 44 уникальных Debug/ASan-сценария, 12.11.2026. |
| 0581 | [Восстановление инструмента у Editing и явный переход из Fly](0581-owned-tool-restoration-and-flight-transitions.md) | принято; S2, 49 Debug/ASan-сценариев и три API-проверки, 12.11.2026. |
| 0582 | [Игровой рост столбцов и плодов с явными пределами](0582-column-fruit-growth-and-explicit-limits.md) | принято; 15 игровых сценариев vanilla 1.21.1, 12.11.2026. |
| 0583 | [Текст и составление символа сохраняют клавиатурный ввод](0583-native-text-and-composition-keep-keyboard-input.md) | принято; 37 уникальных Debug/ASan-сценариев, 12.11.2026. |
| 0584 | [Явное необязательное преобразование точки в клетку](0584-optional-world-point-to-cell-conversion.md) | принято; 30 целевых Debug/ASan-сценариев, 12.11.2026. |
| 0585 | [Деревья и распространение после сохранения](0585-native-trees-and-ecosystem-growth.md) | принято; 20 игровых случаев vanilla 1.21.1, 12.11.2026. |
| 0586 | [Готовность нативного ввода вместо фиксированных пауз](0586-native-input-waits-for-layout-and-history.md) | принято в указанной области CLEAN03/ST3, 12.11.2026. |
| 0587 | [Escape закрывает контекст раньше готового Preview](0587-escape-closes-context-before-preview.md) | принято; подпункт уровней Escape в UX11-00, 12.11.2026. |
| 0588 | [Смена показанного Preview явно ждёт новый результат](0588-replacing-preview-waits-for-current-presentation.md) | принято в указанной области UX11-00, 12.11.2026. |
| 0589 | [Костная мука для сохранённых растений](0589-native-bone-meal-through-saved-plants.md) | принято; 19 случаев vanilla 1.21.1 через диспенсеры, 12.11.2026. |
| 0590 | [Костная мука: остальные растения и деревья](0590-native-bone-meal-plant-and-tree-families.md) | принято; 70 случаев vanilla 1.21.1 через игрока, 54 также через диспенсеры, дополнено 21.11.2026. |
| 0591 | [Подсказки нативных меню сохраняются при валидации](0591-native-menu-hints-survive-validation.md) | принято для main menu и меню Select; 27 целевых ASan-сценариев, 12.11.2026. |
| 0592 | [Отказ трансформации принадлежит текущему вводу](0592-transform-failures-keep-current-input-owner.md) | принято для Drag/Turn/Look at/Apply player; 12.11.2026. |
| 0593 | [Пустой Preview — результат, а не ошибка](0593-empty-preview-is-a-result-not-a-failure.md) | принято для подготовленного Preview; 28 ASan-сценариев, 12.11.2026. |
| 0594 | [Локальный Undo сохраняет текущую группу ввода](0594-native-text-undo-keeps-the-current-history-group.md) | принято для общей History и native Undo/Redo; 34 ASan-сценария, 12.11.2026. |
| 0595 | [Точная граница среза и числа у параметров вида](0595-exact-cutaway-and-view-parameter-readouts.md) | принято для точного Cutaway и readout вида; 15 ASan-тестов, 12.11.2026. |
| 0596 | [Владельцы параметров и одна ширина кисти](0596-document-parameters-and-one-brush-width.md) | принято для владельцев параметров UX11-00; 28 ASan-тестов, 12.11.2026. |
| 0597 | [Несохранённое видно у текущего адресата Save](0597-visible-unsaved-state-follows-save-owner.md) | — |
| 0598 | [Immediate Replace показывает результат текущего запроса](0598-immediate-replacement-keeps-current-result.md) | — |
| 0599 | [Режимы подписаны, native-выбор имеет имя и значение](0599-named-modes-and-native-choice-semantics.md) | — |
| 0600 | [Природные материалы Terrain и устойчивое управление](0600-natural-terrain-and-stable-editing-controls.md) | — |
| 0601 | [Объёмный контур мазка Paint и Erase](0601-volumetric-brush-stroke-outlines.md) | принято; 41 Debug-сценарий. |
| 0602 | [Свежесть генерации следует потребляемым параметрам](0602-generation-freshness-follows-effective-inputs.md) | принято; 12 Debug-сценариев. |
| 0603 | [Один цикл Duplicate и состав новой цели](0603-one-duplicate-cycle-and-owned-transfer-contents.md) | принято; 35 Debug-сценариев. |
| 0604 | [Координатные поля, пределы и видимые единицы](0604-bounded-coordinate-fields-and-visible-units.md) | принято; 18 Debug-сценариев. |
| 0605 | [Каталог Paint перед изменяемыми параметрами](0605-paint-catalog-before-variable-controls.md) | — |
| 0606 | [Назначение чисел и ограничения владельца](0606-numeric-purpose-and-owned-property-ranges.md) | принято; 24 Debug-сценария. |
| 0607 | [Отмена масок Preview и повторный показ положения](0607-cancellable-preview-masks-and-placement-reuse.md) | принято; 37 Debug-сценариев, общий аудит продолжается. |
| 0609 | [Главный экран, общий toolbar и непрерывный Paint](0609-home-toolbar-and-paint-default.md) | старт, исходный Place, toolbar и первый меш проверены offscreen; остальные вспышки открыты. |
| 0610 | [History содержит принятые правки документа](0610-history-records-document-changes.md) | реализовано; целевые Debug и 54/54 ASan пройдены. |
| 0611 | [Точная цель Wiki и одна оболочка справки](0611-resource-centered-wiki-and-single-reference-shell.md) | оболочка, точные цели и общий 3D проверены Debug/ASan/Release; редактура и справочные картинки остаются открыты. |
| 0612 | [Единое Info показывает выбранный экземпляр и его анализ](0612-selection-information-is-world-instance-data.md) | принято; реализация и целевые Debug/ASan-проверки завершены. \[Результаты\](../../measurements/selection-information-and-data-2026-11-18.json). |
| 0613 | [Одна цель Select для единичной и массовой правки сущностей](0613-one-selection-scope-for-entity-editing.md) | принято; реализация и целевые Debug/ASan-проверки завершены. \[Результаты\](../../measurements/selection-information-and-data-2026-11-18.json). |
| 0614 | [Компактный Replace, понятные условия и устойчивые hints](0614-compact-replace-and-reliable-control-hints.md) | Replace и условия проверены; причина физического hover остаётся открытой. |
| 0615 | [Один материал и законченные действия над выделением](0615-simple-materials-and-complete-selection-actions.md) | принято; один материал и Extend layer проверены 18.11.2026. |
| 0616 | [Простой перенос выделения в Isolate](0616-lightweight-selection-copy-to-isolate.md) | перенос и общий clipboard проверены Debug ASan; живые диалоги не проверены. |
| 0617 | [Выбор без побочного движения и имя над головой](0617-passive-selection-and-head-anchored-names.md) | принято; выбор и подписи проверены Debug/ASan и целевым Release; наблюдавшийся живой рывок не воспроизведён. |
| 0618 | [Отменяемая сборка Preview и проверка цены локального ремешинга](0618-cancellable-preview-assembly-and-bounded-audit.md) | принято; 33 целевые Debug-проверки и 15 соседних проверок передачи Preview. Общий R7/S4 остаётся открытым. |
| 0619 | [Принадлежность правки фактически показанному кадру](0619-edit-content-in-presented-frame-diagnostics.md) | диагностика и Release/offscreen проверены; live заблокирован экраном, полная энергия и давление памяти открыты. |
| 0620 | [Непрерывная передача hover-превью в мазок](0620-continuous-brush-preview-handoff.md) | принято; 64 разных Debug/ASan-сценария и целевой Release-замер проверены. |
| 0621 | [Native solid жидкости и единое окружение света Preview](0621-native-fluid-solidity-and-preview-light-context.md) | принято; LGM18-01/02 закрыты в проверенных сценариях — 43 native-случая, 72 различных Debug/ASan-сценария и ограниченный Release-замер. |
| 0622 | [Физическая точка света и однозначные модели](0622-physical-saved-light-and-unambiguous-models.md) | принято; LGM18-03/04/05/06/07 закрыты — 105 Debug/ASan-сценариев, 12 native-эталонов и ограниченный Release-замер. |
| 0623 | [Явное соответствие NBT, палитры и клеток луча](0623-explicit-nbt-palette-and-visibility-mapping.md) | принято; PRED18-01/02/03/04/05 закрыты, включая native первого обновления жидкости в 1.21.1. |
| 0624 | [Готовность нативных видов и освобождение контроллеров](0624-native-layout-with-explicit-readiness.md) | принято в указанной области CLEAN03/ST3; 28 Debug-сценариев без пропусков. |
| 0625 | [Формы данных ожидают свой результат](0625-data-forms-wait-for-owned-content.md) | принято в указанной области CLEAN03/ST3; 16 разных Debug-сценариев без пропусков. |
| 0626 | [Неизвестное покрытие карты остаётся видимым](0626-unknown-map-coverage-stays-visible.md) | принято; визуальный остаток UX04/MAP04-07 закрыт, 32 Debug/ASan-сценария без пропусков. |
| 0627 | [Ограниченные причины отказов фоновой работы](0627-bounded-work-failure-reasons.md) | принято; новая диагностика UX04 проверена 25 Debug/ASan-сценариями без пропусков. |
| 0628 | [Приблизительный Idle кальмаров](0628-approximate-squid-idle.md) | принято в области AN3; 27 разных Debug/ASan-сценариев без пропусков. |
| 0629 | [Уши пиглинов и нос ведьмы](0629-piglin-ears-and-witch-nose.md) | принято в области AN3; 30 разных Debug/ASan-сценариев и ограниченный Release-замер. |
| 0630 | [Доступность Idle и готовая геометрия](0630-idle-availability-and-ready-geometry.md) | принято в области AN3; 16 Debug/ASan-сценариев без отказов и пропусков. |
| 0631 | [Native-приёмка семейств Idle](0631-native-idle-family-acceptance.md) | принято для перечисленных семейств и обычных поз; 24 разных Debug/ASan-сценария и Release-замер. |
| 0632 | [Idle сохранённых Bee и Enderman с блоком](0632-idle-for-saved-bee-and-carrying-enderman.md) | принято для перечисленных состояний AN3; 17 разных Debug/ASan-сценариев без отказов и пропусков. |
| 0633 | [Native Idle Camel в сохранённой позе](0633-native-camel-idle-in-saved-pose.md) | принято для сохранённых поз Camel в AN3; 10 Debug/ASan-сценариев без отказов и пропусков. |
| 0634 | [Crouching и одновременные флаги Idle лисы](0634-native-fox-crouching-and-combined-idle.md) | принято для состояний Fox в AN3; 24 Debug/ASan-сценария и один ограниченный Release-замер без пропусков. |
| 0635 | [Native Idle/Walk с экипировкой и наклоном головы](0635-native-equipped-humanoid-idle-and-walk.md) | принято для проверенных конфигураций AN3; 30 Debug/ASan-сценариев без пропусков. |
| 0636 | [Native-посадка и контекст пассажира](0636-native-passenger-model-context.md) | принято для проверенного блока AN1; 54 уникальных Debug/ASan-сценария без пропусков. |
| 0637 | [Native-взгляд в сохранённых позах пассажира](0637-native-saved-passenger-look.md) | принято для проверенного блока AN1; 41 уникальный Debug/ASan-сценарий без пропусков. |
| 0638 | [Особые корни Camel и Shulker-пассажира](0638-native-camel-and-passenger-shulker-roots.md) | принято для проверенного блока AN1; 48 уникальных Debug/ASan-сценариев без пропусков. |
| 0639 | [Сохранённое падение по DeathTime](0639-native-saved-death-roots.md) | принято для проверенного блока AN1; 69 Debug/ASan-сценариев без пропусков. |
| 0640 | [Имена и размеры особых моделей](0640-native-named-model-families.md) | принято для проверенного блока AN1; 64 Debug/ASan-сценария без пропусков. |
| 0641 | [Нулевые samples в углах света](0641-native-zero-light-corners.md) | принято для проверенного блока света Erase; 48 Debug/ASan-сценариев без пропусков. |
| 0642 | [Причины недоступности полей и действий](0642-tool-form-disabled-reasons.md) | принято для объяснений в 11 формах; 22 Debug/ASan-сценария без пропусков. |
| 0643 | [Рамка группы следует показанному телу](0643-presented-entity-group-bounds.md) | принято для переходов группы существ; 21 Debug/ASan-сценарий без пропусков. |
| 0644 | [World-свет плавного поворота](0644-trackpad-world-light.md) | принято для света тела трекпада; 30 Debug/ASan-сценариев без пропусков. |
| 0645 | [World-свет движущейся копии](0645-placement-body-world-light.md) | принято для тела одиночной блоковой копии; 61 Debug/ASan-сценарий без пропусков. |
| 0646 | [Локальные ссылки и теги добычи](0646-local-loot-table-and-tag-references.md) | принято для локального обхода loot-ссылок и tags; 28 Debug/ASan-сценариев без пропусков. |
| 0647 | [Условная добыча и общая карточка](0647-conditional-loot-and-shared-reference-card.md) | принято для преобразований ID и общей карточки; 38 Debug/ASan-сценариев без пропусков. |
| 0648 | [Книга справочника открывает точный локальный ресурс](0648-reference-book-opens-the-typed-local-resource.md) | принято для перехода из справочника; 15 Debug/ASan-сценариев без пропусков. |
| 0649 | [Тело и привязка преобразуемой копии](0649-transform-body-and-placement-continuity.md) | принято для одиночных блочных преобразований и позы копий; 63 Debug/ASan-сценария без пропусков. |
| 0650 | [Форма выделения сохраняется при очистке исходника](0650-selection-shape-survives-source-removal.md) | принято; 52 уникальных Debug/ASan-сценария проверены на неизменном production-коде. |
| 0651 | [Подписи углов следуют опубликованной копии](0651-corner-labels-follow-the-published-placement.md) | принято для A/B блокового Preview; 29 уникальных Debug/ASan-сценариев без пропусков. |
| 0652 | [Отменяемый поворот и отражение копий](0652-cancellable-placement-transforms.md) | принято; 30 целевых Debug/ASan-проверок без пропусков. Общий R7/S4 открыт. |
| 0653 | [Рабочий набор Preview в загруженном мире R512](0653-preview-working-set-in-a-loaded-r512-world.md) | принято для headless R512 с Java 1.21.1. Прошли восемь Debug/ASan-проверок и Release-замеры 21 и 29 ноября. Открыты работа под давлением памяти, живой ввод и энергия GPU и системы. |
| 0654 | [Повтор чтения после повреждённого чанка](0654-retry-malformed-chunk-reads.md) | принято; 35 уникальных Debug/ASan-проверок без пропусков. Причины исторических 4943 отказов остаются открытыми. |
| 0655 | [Восстановление Surface после повреждённого источника](0655-recover-surface-after-malformed-input.md) | принято; 43 Debug/ASan-проверки без окон и пропусков. |
| 0656 | [Непрерывный показ Extend layer](0656-extrusion-preview-continuity.md) | проверено; 26 Debug/ASan-сценариев без окон и пропусков. Production не менялся. |
| 0657 | [Меню действий следует показанному Preview](0657-selection-actions-follow-presented-preview.md) | принято; 9 Debug/ASan-проверок без окон и пропусков. |
| 0658 | [Удаление между Preview и установкой мешей](0658-deletion-preview-and-mesh-handoff.md) | проверено; 18 Debug/ASan-сценариев. Native-слой уточнён и повторён в 0661; без окон и пропусков. |
| 0659 | [Replace без пустого перехода при смене параметров](0659-continuous-replacement-preview-refresh.md) | принято; 20 Debug/ASan-проверок без окон и пропусков. |
| 0660 | [Ground/Dome между расчётом, загрузкой и заменой мешей](0660-generation-preview-continuity.md) | проверено; 20 Debug/ASan-сценариев без окон и пропусков. Production не менялся. |
| 0661 | [Автопревью данных без пустого перехода](0661-continuous-data-preview-refresh.md) | принято; 21 уникальная Debug/ASan-проверка без окон и пропусков. |
| 0662 | [Повтор исходного ледяного участка без окон](0662-reported-ice-offscreen-replay.md) | проверено; ограниченный повтор ICE1. Исходный дефект остаётся открытым. |
| 0663 | [Базовое количество добычи и кратность бросков](0663-loot-base-amounts-and-rolls.md) | принято для базовых диапазонов и rolls; 34 Debug/ASan-проверки без окон и пропусков. |
| 0664 | [Границы бонусов добычи по уровням зачарования](0664-loot-enchantment-bounds.md) | принято для границ бонусов I–III и cap; 41 Debug/ASan-проверка без окон и пропусков. |
| 0665 | [Конкретные условия ветвления добычи](0665-explicit-loot-branch-conditions.md) | принято для условий ветвления; 50 Debug/ASan-проверок без окон и пропусков. |
| 0666 | [Численные шансы отдельных loot-условий](0666-loot-condition-chances.md) | принято для шансов отдельных условий; 59 Debug/ASan-проверок без окон и пропусков. |
| 0667 | [Область и исходное место подготовленной копии](0667-prepared-copy-scope-and-origin.md) | принято; 26 Debug/ASan-сценариев без окон и пропусков. |
| 0668 | [Очистка соблюдает область выделения](0668-cleanup-respects-selection-scope.md) | принято; 17 Debug/ASan-сценариев без окон и пропусков. |
| 0669 | [Собственный источник копирования и экспорта виртуальной структуры](0669-virtual-copy-and-export-source.md) | принято; 14 Debug/ASan-сценариев без окон и пропусков. |
| 0670 | [Подготовленный импорт сохраняет прежнее рабочее место](0670-prepared-import-keeps-current-workspace.md) | принято; 41 уникальный Debug/ASan-сценарий без окон и пропусков. |
| 0671 | [Постепенный переход на авторские пиксельные значки](0671-gradual-author-pixel-command-icons.md) | принято; подготовка 256 → 16/32 px и компактные кнопки проверены. |
| 0672 | [Прямой вход в управление анимацией существа](0672-direct-scene-animation-controls.md) | заменено решением 0784. |
| 0673 | [Envelope защищает помещение, а не захваченный ландшафт](0673-building-envelope-without-captured-landscape.md) | принято; расчёт и общие потребители маски проверены без окон. |
| 0674 | [Смысловые границы и соразмерный минимализм](0674-semantic-boundaries-and-minimalism.md) | принято по просьбе пользователя 22.11.2026; BOUND22-01–12 и VERIFY27 завершены и проверены. |
| 0675 | [Параметры атмосферы после прозрачной геометрии](0675-atmosphere-bindings-after-blended-geometry.md) | конфликт привязки исправлен; 16 Debug/offscreen-проверок без ошибок и пропусков. |
| 0676 | [Полупрозрачные меши клеток Envelope, Aura и Cavern](0676-translucent-voxel-volume-meshes.md) | принято; 21 уникальный Debug-сценарий пройден без окон и пропусков. |
| 0677 | [Местный свет после изменения геометрии](0677-local-light-after-geometry-edits.md) | принято 23.11.2026; 39 Debug и те же 39 ASan-проверок без ошибок и пропусков. |
| 0678 | [Terrain работает с дном под жидкостью](0678-terrain-below-fluids.md) | принято 23.11.2026; 36 Debug и 36 ASan-сценариев без ошибок и пропусков. |
| 0679 | [Единичный шаг чисел и точная ширина кисти](0679-unit-integer-steps-and-exact-brush-width.md) | принято 23.11.2026; 36 уникальных Debug и 36 ASan-сценариев без окон и пропусков. |
| 0680 | [Place сохраняет выбранную ориентацию](0680-stable-selected-paint-orientation.md) | принято 23.11.2026; 49 уникальных Debug и 49 ASan-сценариев без окон и пропусков. |
| 0681 | [Известное пространство структуры для Select и hover](0681-known-structure-space-for-selection.md) | принято 23.11.2026; 32 Debug и 32 ASan-сценария без окон и пропусков. |
| 0682 | [Утверждённая иконка Select из IMG GEN](0682-approved-select-command-artwork.md) | принято 23.11.2026; три целевые Debug/offscreen-проверки без ошибок и пропусков. |
| 0683 | [Причины предупреждения о свете моделей](0683-model-lighting-issue-causes.md) | принято 23.11.2026; 23 целевые Debug-проверки без ошибок и пропусков. |
| 0684 | [Поворот статичного Isolate поддерживает кадры](0684-static-isolate-orbit-keeps-frames-active.md) | принято; 18 целевых Debug-проверок без ошибок и пропусков. |
| 0685 | [Собственный состав преобразования и луч перетаскивания](0685-owned-transform-contents-and-finite-drag-rays.md) | принято; 19 целевых Debug-проверок без ошибок и пропусков. |
| 0686 | [Сущности целой структуры и принадлежность регионам](0686-whole-structure-entities-and-region-ownership.md) | принято; 28 Debug и 28 ASan проверок прошли; общий ASan-прогон — changed из-за посторонних тестов. |
| 0687 | [Текущий ввод владеет отложенной навигацией](0687-current-input-owns-deferred-navigation.md) | принято; 15 целевых Debug-проверок без ошибок и пропусков. |
| 0688 | [Сохранность данных альтернативных Java-палитр](0688-java-alternate-palette-data-preservation.md) | принято; 42 Debug и 42 ASan проверки без ошибок и пропусков. |
| 0689 | [Неудачная замена сохраняет текущую работу](0689-open-replacement-keeps-current-work.md) | принято; 31 Debug проверка без ошибок и пропусков, quick прошёл. |
| 0690 | [Явные предметы заменяют отложенную добычу](0690-explicit-inventory-replaces-deferred-loot.md) | принято; 53 Debug и 36 нативных проверок без ошибок и пропусков, quick прошёл. |
| 0691 | [Полный документ на выходе batch-генерации](0691-whole-document-batch-generation.md) | принято; 13 Debug проверок без ошибок и пропусков, quick прошёл. |
| 0692 | [Свободное место для существ, переносимых Terrain](0692-terrain-entity-destination-clearance.md) | принято; 32 Debug и 32 ASan проверки без ошибок и пропусков. |
| 0693 | [История игрока переживает вытеснение из кэша](0693-player-history-survives-cache-eviction.md) | принято; 41 Debug и 41 ASan проверка без ошибок и пропусков. |
| 0694 | [Scoped-правки сущностей допускают отсутствующие UUID](0694-scoped-entity-patches-allow-missing-uuids.md) | принято; 28 Debug и 28 ASan проверок без ошибок и пропусков. |
| 0695 | [История расширения Litematic сохраняется после Save](0695-litematic-growth-history-survives-save.md) | принято; 28 Debug и 28 ASan проверок без ошибок и пропусков. |
| 0696 | [Первый Save сохраняет условие создания нового файла](0696-first-save-keeps-exclusive-publication.md) | принято; 19 Debug и 19 ASan проверок без ошибок и пропусков. |
| 0697 | [Один маршрут повторного использования блока](0697-one-copy-workflow.md) | принято; PICK25 выполнен. Прежний отказ инспектора закрыт в \[0699\](0699-unified-editing-commands.md). |
| 0698 | [Повреждённая карта высот не завершает чтение колонки](0698-validate-saved-heightmap-origins.md) | принято; 17 Debug и 17 ASan проверок без ошибок и пропусков. |
| 0699 | [Единые команды копирования, вставки и данных](0699-unified-editing-commands.md) | принято; UNIFY25 выполнен, 53/53 Debug-проверки без ошибок и пропусков. |
| 0700 | [Биомы Sponge следуют рамке структуры](0700-sponge-biomes-follow-structure-frame.md) | принято; 17 Debug и 17 ASan проверок без ошибок и пропусков. |
| 0701 | [Явные границы самостоятельной структуры](0701-explicit-structure-bounds.md) | принято пользователем 25.11.2026; ISOLATE25 реализован, Debug/offscreen проверен. |
| 0702 | [Paste и Properties без параллельных команд](0702-paste-and-properties-entrypoints.md) | — |
| 0703 | [Неполные данные не становятся готовой копией](0703-quarantine-aware-selection-capture.md) | принято; 27 Debug и 27 ASan проверок без ошибок и пропусков. |
| 0704 | [Версия захваченного источника до Move](0704-captured-source-version-before-move.md) | принято; 38 Debug и 38 ASan проверок без ошибок и пропусков. |
| 0705 | [Фактическая версия сущностей при переносе](0705-native-entity-versions-in-transfer.md) | принято; 95 Debug и 95 ASan проверок, 21 native-контейнер без потери количества. |
| 0706 | [Источники соседей после Save](0706-refresh-saved-neighbor-sources.md) | принято; 62 Debug и 62 ASan проверки без ошибок и пропусков. |
| 0707 | [Предметы Inventory принадлежат игре назначения](0707-inventory-items-follow-destination-game.md) | реализовано и проверено для установленных версий; BUG23-29 открыт для старых реестров. |
| 0708 | [Единые Copy, Shell и библиотека Structures](0708-one-copy-shell-and-structure-library.md) | — |
| 0709 | [Локальные координаты составного Preview](0709-local-preview-coordinate-spaces.md) | принято; 452 успешные проверки Debug и 452 с ASan, по пять явных |
| 0710 | [Inventory использует настоящие слоты груза животного](0710-pack-animal-inventory-slots.md) | реализовано; 97 Debug, 97 ASan, 180 native-профилей и 225 сохранённых состояний прошли. |
| 0711 | [Выборочная Undo учитывает позднюю рамку структуры](0711-selective-undo-respects-later-bounds.md) | реализовано; 43 Debug и 43 ASan прошли на неизменном рабочем дереве. |
| 0712 | [Версия POI между планом и записью Save](0712-poi-source-version-during-save.md) | реализовано; 38 Debug и 38 ASan прошли без ошибок и пропусков. |
| 0713 | [Ожидающий тик сохраняется по типу блока или жидкости](0713-native-scheduled-tick-identity.md) | реализовано; 30 Debug и 30 ASan прошли без ошибок и пропусков. |
| 0714 | [Общие вставка структур, границы, выбор и Properties](0714-one-structure-paste-bounds-selection-and-properties.md) | — |
| 0715 | [Массовый NBT учитывает владельца и принимает одно значение](0715-bulk-nbt-owner-and-one-value.md) | реализовано; 23 Debug и 23 ASan прошли без ошибок и пропусков. |
| 0716 | [Явные селекторы структуры и проверка нативной копии Litematic](0716-explicit-structure-selectors-and-litematic-validation.md) | реализовано; 33 Debug и 33 ASan прошли без ошибок и пропусков. |
| 0717 | [Envelope, Aura и Cavern не являются вариантами Copy](0717-space-modes-are-independent-of-copy.md) | — |
| 0718 | [Однозначная печать и разбор пути NBT](0718-unambiguous-nbt-paths.md) | реализовано; 30 Debug и 30 ASan прошли без ошибок и пропусков. |
| 0719 | [Привязки жителя сохраняют систему координат и измерение](0719-dimension-qualified-villager-references.md) | принято; BUG23-30 исправлен. |
| 0720 | [Раздельные области данных, настроек и подготовки структуры](0720-separate-data-selection-and-structure-tasks.md) | — |
| 0721 | [Copy, ввод Paste и адресаты Save сохраняют свои границы](0721-independent-copy-paste-input-and-save-targets.md) | — |
| 0722 | [Вложенное состояние движущегося поршня следует преобразованию](0722-moving-piston-state-transform.md) | принято; BUG23-31 исправлен. |
| 0723 | [Позиция игрока читается по нативному NBT-типу](0723-native-player-position-type.md) | принято; BUG23-32 исправлен. |
| 0724 | [Save структуры удерживает физическую цель Open](0724-structure-save-keeps-opened-file-target.md) | принято; QUALITY25-01 исправлен. |
| 0725 | [Move player завершает сохранённый сон](0725-player-move-ends-saved-sleep.md) | принято; BUG23-19 исправлен. |
| 0726 | [Сохранённому свету нужен родной флаг готовности](0726-saved-light-needs-native-ready-flag.md) | принято; BUG23-14 исправлен. |
| 0727 | [Контейнер структуры определяется согласованным заголовком](0727-structure-container-uses-coherent-headers.md) | принято; BUG23-15 исправлен. |
| 0728 | [Paste сохраняет корни сущностей за рамкой блоков](0728-paste-keeps-outside-entity-roots.md) | принято; BUG23-16 исправлен. |
| 0729 | [Mirror сохраняет native-центр картины](0729-painting-mirror-keeps-native-center.md) | принято; BUG23-18 исправлен. |
| 0730 | [Отметки поиска принадлежат UUID сущностей](0730-search-marks-belong-to-entity-identity.md) | принято; QUALITY25-04 исправлен. |
| 0731 | [USDZ сообщает потерю углового затенения](0731-usdz-reports-corner-shading-loss.md) | принято; QUALITY25-02 исправлен. |
| 0732 | [Save проверяет байты структуры без повторного разбора](0732-structure-save-checks-bytes-without-reparse.md) | принято; SAVE25 выполнен. |
| 0733 | [Одно точное сравнение блоков для Save и legacy](0733-one-exact-block-comparison-for-save-and-legacy.md) | принято; VERIFY25 выполнен. |
| 0734 | [Не пересобирать ключи неизменного вида atlas](0734-reuse-the-selected-atlas-viewport.md) | принято; ATLAS25 выполнен. |
| 0735 | [Связи готовятся вместе со сценой Jigsaw](0735-prepared-connections-belong-to-the-jigsaw-scene.md) | принято; JIGSAW25 выполнен. |
| 0736 | [Два ряда Paint и проверки действующего интерфейса](0736-paint-keeps-two-catalog-rows-and-current-ui-tests.md) | принято; пять отказов chrome закрыты. |
| 0737 | [Ограниченный вывод массивов SNBT](0737-bounded-snbt-array-output.md) | принято; SNBT25-A выполнен, двоичная копия затем устранена в \[0738\](0738-snbt-validates-without-binary-output.md). |
| 0738 | [SNBT проверяет дерево без двоичной копии](0738-snbt-validates-without-binary-output.md) | принято; SNBT25 завершён. |
| 0739 | [Порядок тайлов сохраняется до смены вида атласа](0739-atlas-order-follows-viewport-revision.md) | принято; ATLAS25-B выполнен. |
| 0740 | [Apply использует готовую команду до загрузки контекста тела](0740-ready-placement-command-before-context-upload.md) | принято; PREVIEW23 выполнен. |
| 0741 | [Бюджет Preview учитывает показываемые блочные грани](0741-preview-budget-counts-displayed-block-faces.md) | принято; MESH23 выполнен. |
| 0742 | [Одна проверка шаблона и явные параметры операций](0742-one-template-validation-and-explicit-operation-inputs.md) | — |
| 0743 | [Генерация повторно использует совпавший исходный снимок](0743-reuse-matching-generation-source-capture.md) | принято; REUSE23 выполнен. |
| 0744 | [Один кэш описаний блоков на расчёт геометрии](0744-task-local-render-block-reuse.md) | принято; BLOCK25 выполнен. |
| 0745 | [Маска размещения ждёт готовых открывшихся поверхностей](0745-placement-masks-wait-for-complete-surfaces.md) | принято; FLICKER-10 выполнен, текущий снимок FLICKER-11/20 проверен. |
| 0746 | [Среда камеры обновляется без пустого кадра](0746-camera-environment-keeps-ready-fog.md) | принято; FLICKER-04 выполнен. |
| 0747 | [Контролы следуют камере во время подготовки](0747-busy-controls-follow-the-camera.md) | принято; FLICKER-05 выполнен. |
| 0748 | [Эффекты участвуют в показе и сохраняют выбранные источники](0748-effect-cadence-and-selected-sources.md) | принято; FLICKER-06 и FLICKER-17 выполнены. |
| 0749 | [Модель осмотра сохраняется при переносе копии](0749-local-model-content-survives-pose-changes.md) | принято; FLICKER-16 выполнен. |
| 0750 | [Вода waterlogged не зависит от лишних состояний палитры](0750-waterlogged-sections-keep-fluids.md) | принято; RENDER25-01 выполнен. |
| 0751 | [Пустые столбцы сохраняют осадки после правки блоков](0751-empty-columns-keep-weather-after-edits.md) | принято; RENDER25-02 выполнен. |
| 0752 | [Face shading и AO переключаются на готовом Preview](0752-preview-shading-switches-without-remeshing.md) | принято; RENDER25-03 выполнен. |
| 0753 | [Mipmap сохраняет альфу BLEND отдельно от покрытия cutout](0753-material-specific-alpha-mipmaps.md) | принято; RENDER25-04 выполнен. |
| 0754 | [Вода не перекрашивает камень при равной глубине CPU-проекции](0754-transparent-depth-matches-solid-surface.md) | принято; RENDER25-05, перекрытие waterlogged-полуплит в проекциях выполнено. |
| 0755 | [Погружение в лаву учитывает ближнюю плоскость камеры](0755-native-lava-camera-probes.md) | принято; RENDER25-06, граница тумана лавы исправлена. |
| 0756 | [Текстура жидкости следует native-течению во всех путях показа](0756-native-fluid-flow-textures.md) | принято; RENDER25-07, still/flow и развёртка жидкости исправлены. |
| 0757 | [Разбиение поверхности не меняет туман](0757-fog-is-independent-of-surface-subdivision.md) | принято; RENDER25-08, туман terrain и объектов исправлен. |
| 0758 | [Стыки и цвет прозрачных CPU-поверхностей](0758-cpu-surface-transparency-and-linear-color.md) | принято; RENDER25-09, растеризация геометрии. |
| 0759 | [Готовые тайлы карты смешиваются в линейном цвете](0759-linear-map-tile-composition.md) | принято; RENDER25-10, смешивание тайлов. |
| 0760 | [Move, библиотечная запись, From и фильтр карты](0760-independent-move-library-save-and-source-conditions.md) | — |
| 0761 | [Сетка границ не закрашивает стену](0761-surface-grid-does-not-fill-walls.md) | принято; RENDER25-11, surface grid. |
| 0762 | [Пунктир следует экранной длине ребра](0762-dashes-follow-screen-edge-length.md) | принято; RENDER25-12, пунктир контуров и направляющих. |
| 0763 | [Воспроизводимый смысловой аудит](0763-repeatable-semantic-audit.md) | — |
| 0764 | [Подписи показывают полный literal CustomName](0764-complete-literal-entity-labels.md) | принято; BOUND22-08, исправление подписей. |
| 0765 | [Проверенный файловый вход архивов и атласа](0765-verified-file-input-for-archives-and-atlas.md) | принято; BOUND22-09 выполнен. |
| 0766 | [Независимые ресурсы, данные и продолжаемая диагностика](0766-independent-resources-data-and-diagnostics.md) | — |
| 0767 | [Общий обход текста сохраняет политику native-имён](0767-one-text-walk-with-owned-native-name-policy.md) | принято; BOUND22-08 выполнен. |
| 0768 | [текущие данные и Preview без отдельных черновиков](0768-no-separate-drafts.md) | принято пользователем и реализовано 27.11.2026; Debug, ASan и общий контроль пройдены. |
| 0769 | [Явный Terrain и вычисление грунта в Voxel](0769-explicit-terrain-tool-and-voxel-operation.md) | принято; BOUND22-02 выполнен. |
| 0770 | [Общая подготовка ресурса принадлежит Analysis](0770-resource-preview-preparation-in-analysis.md) | принято; BOUND22-03 выполнен. |
| 0771 | [Готовая модель без фиктивного документа](0771-ready-model-presentation-without-a-document.md) | принято; BOUND22-04 и VERIFY27 выполнены. |
| 0772 | [Состояние самостоятельного шаблона принадлежит DataEditing](0772-independent-template-input-in-data-editing.md) | принято; BOUND22-07 выполнен. |
| 0773 | [Каталог сохранённых структур читает метаданные](0773-saved-structure-catalog-reads-metadata.md) | принято; BOUND22-06 выполнен. |
| 0774 | [Общая сцена Jigsaw без редакторского сеанса](0774-read-only-jigsaw-scene-without-editing-session.md) | принято; BOUND22-05 выполнен. |
| 0775 | [Спокойные подложки и читаемые сведения](0775-quiet-surfaces-and-readable-metadata.md) | принято. |
| 0776 | [Общие операции и явные области без массового объединения](0776-owned-operations-and-explicit-scopes.md) | — |
| 0777 | [Справка, единый ввод данных и явная цель Paste options](0777-wiki-fields-and-paste-option-ownership.md) | SEM35 и доведение clipboard выполнены. |
| 0778 | [Локальная подготовка кадра без повторных выделений](0778-local-frame-preparation-cost.md) | — |
| 0779 | [Единый Clipboard, параметры вставки и полный состав Isolate](0779-single-clipboard-and-whole-room-projections.md) | SEM36 выполнен. |
| 0780 | [Удаление неиспользуемых интерфейсов и артефактов](0780-remove-unused-interfaces-and-artifacts.md) | принято; 28 Debug-сценариев и quick пройдены. |
| 0781 | [Выбор профиля, приостановка ввода и варианты структуры](0781-owned-profile-selection-and-auxiliary-actions.md) | — |
| 0782 | [Размер и подсветка кнопок с иконками](0782-readable-command-icons-and-hover.md) | — |
| 0783 | [Монохромные контурные значки команд](0783-monochrome-command-symbols.md) | — |
| 0784 | [Сохранённые позы существ в редакторе](0784-static-creature-models-in-editor.md) | принято пользователем 28.11.2026. |
| 0785 | [Ручка наклона и закреплённые подписи](0785-stable-scene-and-map-labels.md) | — |
| 0786 | [Стабильное положение и явное закрытие разделов](0786-stable-workspace-sections.md) | — |
| 0787 | [Поиск и свойства у текущей цели](0787-direct-search-and-properties-actions.md) | принято пользователем 28.11.2026. |
| 0788 | [Пространственные подсказки поверх сцены](0788-depth-independent-scene-guides.md) | — |
| 0789 | [Устойчивые строки и ввод в рабочих формах](0789-stable-history-and-inline-editing.md) | — |
| 0790 | [Актуальные действия карты и Search](0790-current-map-and-search-requests.md) | — |
| 0791 | [Закреплённая вставка переживает Search](0791-pinned-placement-through-search.md) | принято пользователем 28.11.2026. |
| 0792 | [Инструменты под общей верхней панелью](0792-toolbar-anchored-workspace-controls.md) | — |
| 0793 | [Первое размещение копии в Isolate](0793-place-in-new-isolate.md) | — |
| 0794 | [Границы открытого измерения при отсутствии level.dat](0794-opened-dimension-edit-height.md) | — |
| 0795 | [Вставка файла, отметки и обновление Structures](0795-structures-paste-marks-and-refresh.md) | — |
| 0796 | [Ошибки миниатюр и выбор по готовому кадру карты](0796-structures-issues-and-map-hits.md) | — |
| 0797 | [Приёмка профиля и проверка бэкапа игрока](0797-player-input-and-restore.md) | — |
| 0798 | [Очистка кэша Atlas и обновление тайлов](0798-atlas-cache-clearing-and-tile-updates.md) | — |
| 0800 | [Подслой, доступность опор и высота Level](0800-terrain-subsoil-coverage-and-level-bounds.md) | — |
| 0801 | [Нечитаемые записи и импорт crash reports](0801-issues-records-and-crash-reports.md) | — |
| 0802 | [Перемещение сущностей и групп](0802-entity-and-group-movement.md) | — |
| 0803 | [Trim, маски Space и запросы Structures](0803-structure-trim-space-and-library-requests.md) | — |
| 0808 | [Open, Resources, камера и выход](0808-open-resources-camera-and-exit.md) | — |
| 0814 | [Точный выбор и подготовка преобразований](0814-selection-and-transform-scope.md) | — |
| 0815 | [Общие контролы Atlas и принятые ресурсы](0815-shared-atlas-controls-and-accepted-resources.md) | — |
| 0816 | [Пробы кисти и прогноз Terrain](0816-brush-samples-and-terrain-forecast.md) | — |
| 0817 | [Старт в редакторе и явный выбор рабочей области](0817-editor-first-and-explicit-workspaces.md) | принято пользователем 29.11.2026. |
| 0818 | [Ограниченный поиск миров, структур и Jigsaw](0818-local-file-discovery.md) | принят 29.11.2026. Реализация использует File и системный индекс Spotlight. |
| 0819 | [Игровая форма опоры для перемещения сущностей](0819-minecraft-collision-support-for-entities.md) | принято поведение. Реализация в плане 29.11.2026. |
| 0820 | [Глубина сетки пола Isolate](0820-isolate-floor-uses-scene-depth.md) | — |
| 0821 | [Подсветка по силуэту сущности](0821-entity-selection-silhouette.md) | — |
| 0822 | [Страницы длинных списков и исходные действия History](0822-paged-lists-and-original-history-actions.md) | — |
| 0823 | [Компактные панели редактора](0823-compact-editor-panels.md) | — |
| 0824 | [Рабочая сцена Jigsaw и устойчивый показ выделения](0824-stable-jigsaw-and-selection-views.md) | — |
| 0825 | [Боковые срезы восстанавливают известные колонки после Save](0825-saved-columns-recover-before-slice-publication.md) | — |
| 0826 | [Туман непрерывен при установке меша](0826-fog-through-preview-handoff.md) | — |
| 0827 | [Atlas разрешает путь после создания каталога кэша](0827-atlas-cache-resolves-existing-root.md) | — |
| 0828 | [Общий Apply готовит данные над одним типизированным корнем](0828-apply-data-on-one-typed-root.md) | — |
| 0829 | [Трекпад сохраняет полный показ при повороте](0829-trackpad-retains-complete-placement.md) | — |
| 0830 | [Ранние цвета Atlas приходят из разных частей мира](0830-atlas-first-colors-from-distributed-columns.md) | — |
| 0831 | [Живые модели смотрят по сохранённому направлению Java](0831-native-living-entity-orientation.md) | — |
| 0832 | [Кадр и точный результат при частом вводе](0832-current-scene-and-map-input.md) | — |
| 0840 | [Осмотр готовой вставки и зум в кадрированную цель](0840-camera-navigation-keeps-placement-and-framing.md) | — |
| 0841 | [Переиспользование и генерация из выделения](0841-reuse-and-selection-generation.md) | правило принято 30.11.2026. Генерация и привязка меню в очереди. |
| 0842 | [Показ кистей, доступ к Bounds и общие команды File](0842-brush-bounds-and-file-entrypoints.md) | — |
| 0843 | [Согласованная публикация правки и сцены](0843-consistent-scene-publication.md) | — |
| 0844 | [Владение вводом указателя и повторное использование попадания](0844-pointer-input-ownership.md) | — |
| 0845 | [Срок жизни захвата указателя](0845-pointer-gesture-lifetime.md) | — |
| 0846 | [Первый Fly, возврат с карты и захват сущности](0846-fly-map-and-entity-drag.md) | — |
| 0847 | [Ввод и показ текущего кадра](0847-current-frame-and-input-continuity.md) | — |
| 0848 | [Готовность кадра изометрии и проекций](0848-projection-presentation-continuity.md) | — |
| 0849 | [Общие контракты сохранения, копирования и кадра](0849-shared-operation-contracts.md) | — |
| 0850 | [Контекст Preview, свет и локальная пересборка](0850-exact-preview-light-and-local-remeshing.md) | выполнено, внеэкранный Release проверен. |
| 0851 | [Подтверждённая позиция и покрытие карты](0851-ready-placement-and-map-coverage.md) | принято 03.12.2026, целевой Debug пройден. |
| 0852 | [Подготовка размещения, щелчки карты и поиск файлов](0852-prepared-placement-and-map-clicks.md) | — |
| 0853 | [Снимки редактора и руководство](0853-editor-guide.md) | — |
| 0854 | [Адресат вставки в Structures](0854-structures-paste-destination.md) | — |
| 0855 | [Проверки правок, границ стекла и покрытия карты](0855-offscreen-regressions.md) | — |
