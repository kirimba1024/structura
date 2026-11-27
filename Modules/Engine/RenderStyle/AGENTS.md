# RenderStyle

Общий C/Metal ABI render-style. Значения и layout синхронны между Swift и шейдерами.
RenderPreviewVertex остаётся 48 байт: pointShade, uv, packed style/reference и точный RGBA. Native shade и двухбитный AO отделены от цвета; position/texture в Swift сохраняют смысл метаданных.
Texture animation metadata хранит native-kind в младших двух битах; оставшиеся задают BLEND-mipmap layer + 1. Нулевой layer использует основную texture array.
TerrainQuad остаётся 20 байт: flow-флаг в shape и восьмибитный угол в неиспользуемом AO жидкости. RenderFluidUV общий для CPU/Metal; угол не влияет на AO или saved light.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map RenderStyle`; тесты — `./dev test LightingRegressionTests`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
