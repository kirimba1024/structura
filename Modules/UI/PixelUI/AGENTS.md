# PixelUI

Общее оформление и контролы. Системные шрифты/цвета macOS, английский UI, ячейки 28 pt, шаг 4 pt; использовать готовые стили перед новым контролом. Minecraft-графика остаётся в содержимом, не в оболочке.
Ресурсы PixelUI — каталог CommandArt. CustomActionArtwork загружает утверждённый Select из PNG и Retina; ActionIcon сохраняет цвет, nearest и общую область 20 pt в ячейке 28 pt.
PixelIntegerField/Stepper и PixelDecimalField показывают цветную ось внутри поля; один hint содержит ось/диапазон и единицы владельца. Integer Stepper всегда меняет значение на единицу в пределах диапазона. Decimal различает закрытый и открытый верхний предел и сохраняет точность Double. PixelAngleFieldAppearance показывает ° вне редактируемого значения.
Integer formatter разбирает текст прямо в Int и возвращает integer NSNumber без округления через Double. explanation доступен также строковому вводу с собственным parser, чтобы диапазон в hint оставался общим.
PixelChoiceToggle показывает имя текущего режима и сохраняет ширину обоих названий. Native popup/segments разделяют название поля и выбранное значение; стрелка списка сохраняется, недоступный выбор не меняет Binding.

Исходники: `Modules/UI/PixelUI/Sources`.
Каноны: [UI](../../../docs/ui.md).

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map PixelUI`; тесты — `./dev test InterfaceTests`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
