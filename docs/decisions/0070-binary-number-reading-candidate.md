# 0070. Прототип чтения чисел не принят

14.10.2026. Проверен ограниченный `loadUnaligned` для u16/u32/u64 вместо обхода
байтов; условия копирования — [Swift](https://developer.apple.com/documentation/swift/unsafemutablerawbufferpointer/loadunaligned%28frombyteoffset%3Aas%3A%29-9iyyx).
Порог: ≥10% или ≥15 мс всей цепочки чтение Anvil → decode → первая локальная карта.
Описательные медианы Release 223,221 → 224,142 мс; по одному процессу и три образца.
Нужная польза не установлена, прототип исключён; production reader совпадает с исходным.

Оставлены независимые проверки всех ширин/byte orders/смещений и усечённых буферов.
По 31 проверке Formats прошли в Debug/Release/ASan без пропусков.
[Fixtures, снимки и прогоны](../../measurements/binary-read-candidate-2026-10-14.json).
