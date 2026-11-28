# PixelUI

Общее оформление и контролы. Системные шрифты и цвета macOS, английский UI, ячейки 28 pt, шаг 4 pt. Использовать готовые стили. CommandIcon связывает смысл команды с контуром и запасным SF Symbol. ActionIcon и нативные меню показывают векторные PDF как template.
Ресурсы PixelUI лежат в CommandArt, авторские мастера и прежние цветные версии — в Artwork вне Sources. IconActionButton показывает значок в области 24 pt и ячейке 28 pt. Для SF Symbol используется системный шрифт 20 pt Medium.
PixelIntegerField/Stepper и PixelDecimalField показывают цветную ось внутри поля; один hint содержит ось/диапазон и единицы владельца. Integer Stepper всегда меняет значение на единицу в пределах диапазона. Decimal различает закрытый и открытый верхний предел и сохраняет точность Double. PixelAngleFieldAppearance показывает ° вне редактируемого значения.
Integer formatter разбирает текст прямо в Int и возвращает integer NSNumber без округления через Double. explanation доступен также строковому вводу с собственным parser, чтобы диапазон в hint оставался общим.
PixelChoiceToggle показывает имя текущего режима и сохраняет ширину обоих названий. Native popup/segments разделяют название поля и выбранное значение; стрелка списка сохраняется, недоступный выбор не меняет Binding.

Исходники: `Modules/UI/PixelUI/Sources`.
Каноны: [UI](../../../docs/ui.md).

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map PixelUI`; тесты — `./dev test InterfaceTests`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
