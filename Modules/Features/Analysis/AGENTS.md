# Analysis

Проекции, орбита модели, анализ и экспорт готовых результатов. Не знает DocumentSession.
Не зависит от Rendering; ModelOrbit получает параметр проекции явно от вызывающего кода.

Sources компилируется Analysis; Composition рядом компилируется Shell.
Числовые операции — в Engine; связывание DocumentSession — в Composition.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Analysis`; тесты — `./dev test Analysis ProjectionTests ModelInspectionTests`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
