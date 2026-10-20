# Java block report oracle

`java-1.21.1-blocks.json` — имена, свойства и default-state из настоящего
`net.minecraft.data.Main --reports`, установленный vanilla client 1.21.1:
SHA-1 `30c73b1c5da787909b2f73340419fdf13b9def88`, world_version 3955, Java 21.0.10.
Создан 14.10.2026 по Москве; 1060 блоков, без данных мира и state IDs.
Сборка Structura не перегенерирует expected и не вызывает Java.

Полные reports остаются в build/dev/reviews/block-registry-20261014/generated.
Команда/classpath, SHA-256 report/fixture и локальных библиотек —
build/dev/reviews/block-registry-20261014/fixture-provenance.json;
прогон — build/dev/runs/20261013T210316.052679Z-b54073.
Существующий tools/minecraft/extract-block-states.py показывает тот же DataMain-вызов.
Ожидание не извлечено из BlockStates.json; сравнение с ним выполнено после генерации.
20.10 добавлен `java-1.21.1-block-types.json`: сырые `definition.type` из повторного
DataMain того же проверенного локального клиента. Варианты крепления выводятся
отдельно по типам и полям семейства; fixture не содержит этих производных связей.
1.20.1 и экспериментальные flags требуют отдельного oracle и остаются открытыми.
