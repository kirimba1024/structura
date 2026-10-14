# Editing

Редактирование и его модели: выбор, Preview, кисть, история, Apply, Save. Получает узкие услуги явно.

Sources компилируется Editing; Composition рядом компилируется Shell.
Числовые операции — в Engine; связывание DocumentSession — в Composition.
Путь первого Save выбирает Shell; Editing получает URL и проверяет источник перед записью.
Import/Export получают явный URL или EditingFileRequest через chooseFile; нативных диалогов здесь нет.
Поздний выбор сверяется с clipboard/выделением; принятая запись завершается после retirement.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Editing`; тесты — `./dev test editing`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
