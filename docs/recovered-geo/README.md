# Исторические исходники, найденные 2026-09-07

- `envelope.py`: точная копия `85faa30^:tools/datapack/envelope.py` из истории
  основного репозитория, непосредственно перед выделением `structura-geo`.
  Содержит `layered_hull`, `compute_masks`, envelope, interior_air, aura,
  cavern_aura, определение уровня земли и другие прежние функции.
- `render_projections_historical.py`: точная копия из `structura-render`,
  `71ce51e7ef0cdb556bb946c659cd5bfbd39f4229:src/structura_render/projections.py`.
  Здесь есть цветные overlays envelope/aura/cavern_aura и полупрозрачный
  пунктир уровня здания (`fe2089c`).
- `logic.md`: краткая выжимка логики оболочек, визуализации и истории капли
  из сохранённых `info.txt` и `notes/`; полные тексты не дублируются.

Это архив для восстановления, а не подключённый runtime-код. Импорты старых
модулей не адаптированы. Полнота последней версии `structura-geo` не подтверждена:
в основном репозитории после выделения сохранялись только ссылки на её коммиты.
