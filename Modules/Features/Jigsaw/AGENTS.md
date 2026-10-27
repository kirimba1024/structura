# Jigsaw

Текущий проект jigsaw, выбранная часть, история metadata и фоновый файловый workflow.
Схемы, NBT, проверки и экспорт принадлежат JigsawCore; здесь нет GUI и Metal.
Composition собирается Shell и связывает текущий Document/Isolate с проектом.
Один активный запрос; отмена и поздние ответы проверяют поколение проекта.
Save проекта явный и сохраняет ошибки/конфликты; исходный мир не записывается.

Контракт: [JIG27](../../../docs/product/jigsaw-structure-packs.md).
Проверки: `./dev test Jigsaw`; затем связанные Shell-сценарии, Debug/Release.
