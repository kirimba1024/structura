# Batch

Разбор batch-запроса и операции без окна. Общие вычисления и запись используются те же, что в GUI.

Sources компилируется Batch; Composition рядом компилируется Shell.
Числовые операции — в Engine; связывание DocumentSession — в Composition.
DocumentContent собирает тот же документ/store, что GUI; batch не получает backing записи исходника.
Все выходы, включая convert/recover-draft и отчёты, публикуются с create; начальная
проверка имени не заменяет атомарный отказ FileIO на занятый путь.
Изменяющие команды получают DocumentContext исходника и общие проверки высоты/схемы; чтение и экспорт не требуют разрешения записи мира.
Analyze передаёт каталог выбранных материалов в тот же SelectionAnalysis, что GUI; отказ сохраняет исходную причину.

Перед изменением: [контракт](../../../docs/product/README.md), [проверки](../../../docs/dev.md).
Из корня: `./dev map Batch`; тесты — `./dev test ComputationPerformanceTests`.
Подробности и открытые находки: [долг](../../../docs/debt.md).
