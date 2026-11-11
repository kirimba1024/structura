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
| 0414 | [Порядок BLEND рельефа: расстояние и повторное использование](0414-terrain-blend-order-reuse.md) | — |
| 0415 | [Один владелец масштаба карты](0415-one-map-zoom-owner.md) | принято 04.11.2026 по MAP04-01; заменяет предел отдаления из 0367. |
| 0416 | [Одно место для временного состояния карты](0416-one-place-for-map-status.md) | принято 04.11.2026 по MAP04-04 и MAP04-06. |
| 0422 | [Один контекст маршрутизации команд](0422-workspace-command-context.md) | — |
| 0424 | [Явная публикация показанного Preview](0424-explicit-preview-presentation.md) | — |
| 0425 | [Именованные проходы и источники прозрачности](0425-named-render-passes-and-blend-sources.md) | — |
| 0429 | [игровой каталог и варианты размещённых блоков](0429-shared-resource-catalog.md) | — |
| 0443 | [Доступный старт Jigsaw и команды графа](0443-unobstructed-jigsaw-start.md) | — |
| 0447 | [Ввод принадлежит текущему виду сцены](0447-viewport-input-ownership.md) | — |
| 0452 | [Устойчивая камера боковых карт](0452-stable-map-navigation.md) | — |
| 0502 | [Системные подсказки обычных контролов](0502-native-control-tooltips.md) | принято; \[целевые проверки\](../../measurements/native-help-2026-11-11.json). |
| 0506 | [Общие команды в системном toolbar](0506-native-workspace-toolbar.md) | принято; \[текущие проверки и снимок\](../../measurements/native-toolbar-2026-11-11.json). |
| 0539 | [Компактный Paint и обычная структура Isolate](0539-compact-paint-and-schematic-isolate.md) | целевой контракт принят; реализация и приёмка — в \[очереди исправлений\](../research/2026-11-10-live-editor-fixes.md). |
| 0541 | [Захват Isolate проверяет ввод, а не загрузку чистого инспектора](0541-isolate-captured-input-freshness.md) | принято; проверки — \[отчёт\](../../measurements/isolate-capture-freshness-2026-11-10.json). |
| 0542 | [Принятый Erase сохраняет контур удаления до установки мешей](0542-erase-keeps-removal-feedback-until-mesh-install.md) | принято; целевая CPU/GPU-проверка пройдена; \[результат\](../../measurements/erase-pending-feedback-2026-11-11.json). |
| 0543 | [Terrain следует слою первого попадания](0543-terrain-follows-the-pointed-layer.md) | принято; \[результаты\](../../measurements/terrain-local-layer-2026-11-11.json). |
| 0544 | [Недоступная колонка — состояние наведения](0544-unavailable-hover-is-availability.md) | принято; проверки — \[результат\](../../measurements/unavailable-hover-2026-11-11.json). |
| 0545 | [Граница схематика и показ расширения](0545-schematic-bounds-and-growth-preview.md) | принято; \[проверки и границы охвата\](../../measurements/schematic-boundaries-2026-11-11.json). |
| 0546 | [Начальное рабочее пространство Isolate](0546-minimum-isolate-workspace.md) | принято; \[проверки и границы охвата\](../../measurements/minimum-isolate-workspace-2026-11-11.json). |
| 0547 | [Инкрементальные проверки без обычного Release](0547-incremental-checks-without-routine-release.md) | принято. |
