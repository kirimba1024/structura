# Maps

Состояние карт, навигация, подготовка изображения и Metal-показ. WorldStore и источники доставки — в Streaming.
Свой MapMetalRenderer не зависит от Rendering сцены; получает готовый MapFrame.
Автоматический центр XY/ZY следует камере в границах высоты документа; высоты и покрытие нового кадра не меняют навигацию. Явные pan/zoom/Center сохраняют собственные центры и смещения.

Sources компилируется Maps; Composition рядом компилируется Shell.
Числовые операции — в Engine; связывание DocumentSession — в Composition.
WorldAtlasWorkspace получает готовые изображения от Atlas; локальный радиус и WorldStore не расширяются.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Maps`; тесты — `./dev test maps`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
