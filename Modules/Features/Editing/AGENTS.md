# Editing

Редактирование и его модели: выбор, Preview, кисть, история, Apply, Save. Получает узкие услуги явно.

Sources компилируется Editing; Composition рядом компилируется Shell.
Числовые операции — в Engine; связывание DocumentSession — в Composition.
Путь первого Save выбирает Shell; Editing получает URL и проверяет источник перед записью.
Import/Export получают явный URL или EditingFileRequest через chooseFile; нативных диалогов здесь нет.
Поздний выбор сверяется с clipboard/выделением; принятая запись завершается после retirement.
Replace mode добавляет явный Material; исходный target сохраняет явные свойства до defaults, Exact state остаётся начальным режимом.
Hover и мазок готовят пару двери/кровати в существующем previewPool; после ожидания проверяется тот же ticket ввода.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Editing`; тесты — `./dev test editing`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
