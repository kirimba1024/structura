---
name: new-format
description: Добавить формат с проверкой typed round-trip и неизвестных данных.
disable-model-invocation: true
---

Прочитать AGENTS.md, Formats/AGENTS.md и контракт записи docs/product/save-and-export.md.
Найти существующий кодек и регистрацию формата. Общие байтовые операции использовать повторно.
Добавить чтение в Formats, запись только для подтверждённой схемы, без изменений исходного файла.
Проверить round-trip на fixtures и временном файле: типы NBT, unknown fields, объекты/сущности, ошибки.
Подключить те же операции к GUI и Batch. Новая версия чтения не расширяет Save world/player.
Обновить карточку/поддержку в docs/product и выполнить целевые тесты, ./dev check --quick.
