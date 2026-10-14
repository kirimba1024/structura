# 0056 — Native-модели не подменяют чужой namespace

EntityAppearance использует только vanilla namespace; тип minecart должен иметь
свой слой в загруженном native-каталоге. Модовый или неизвестный тип остаётся
видимым маркером с исходным ID и ограничением в результате мешинга.

Armor trim сохраняет namespace pattern/material, включая inline asset_id/asset_name.
Неподдержанный источник не получает совпавшую vanilla-текстуру: броня остаётся,
ограничение содержит исходные идентификаторы. NBT не меняется.
Версия алгоритма в ObjectModels fingerprint повышена, старые меши не переиспользуются.

Гипотезы mod:chicken/mod:diamond_sword не подтвердились: minecraftPath уже сохранял
чужой namespace. Реальные дефекты — suffix minecart и split последнего компонента
у trim. CPU-проверки используют малый независимый атлас/модель: маркер/ID, vanilla
геометрия, отдельные UV-области брони/trim и неизменный typed NBT; клиент не требуется.

[Регрессии и Debug/Release/ASan](../../measurements/block-properties-and-native-identities-2026-10-14.json).
