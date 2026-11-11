# Java block report oracle

`NativeLegacyContext.json` — независимый захват 07.11.2026 через chunk DataFixer
1343 → 3955 из того же установленного vanilla 1.21.1 (SHA-1 ниже): 32 состояния
листвы, 120 сочетаний типа/направления/поворота головы и 9 клеток цепочки
log → leaves с расстояниями 1…7. Дополнительно захвачены 133 случая без контекста:
112 половинок дверей, 16 высоких растений и 5 голов без block entity. Последние
native DFU превращает в air; Structura сохраняет numeric-данные и показывает
нейтральную skeleton-модель, не объявляя тип головы восстановленным.
Входы заданы в `ExtractLegacyStates.java`;
NBT ops взяты у native-таблицы, клиент и мир не запускаются. Swift-проверка
сравнивает этот захват с переводом структуры, включая контекст соседей.
Генератор `tools/minecraft/extract-legacy-states.py` проверяет fixture и обновляет
только рабочие таблицы; сборка expected не перегенерирует.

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
