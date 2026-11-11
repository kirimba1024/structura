# 0437 — Точная текстовая идентичность NBT

06.11.2026. Java различает ключи `U+00E9` и `U+0065 U+0301`, а Swift String
считает их канонически равными. Dictionary<String, NBT> не мог хранить оба ключа;
обычное равенство строк также скрывало точные изменения NBT-значений.

NBTCompound хранит поля с точным UTF-8-равенством и обычным строковым доступом.
То же равенство используется для NBT-строк, хешей и компонентов NBTPath.
Парсеры, восстановление типов и потребители сохраняют этот контейнер при правках.

Codable сохраняет прежний объект полей, если его имена различимы для Swift String.
Для ранее непредставимой пары имён используются записи key/value в том же payload;
декодер принимает обе формы. Binary NBT и SNBT сохраняют собственные форматы.

Literal NBT, SNBT, Codable, пути, быстрый reader, typed empty lists, named Litematic
и Save/Undo проверяются NBTUnicodeIdentityTests, NBTUnicodeRoundTripTests и
NBTUnicodeSaveTests. Глубина и рабочий поток — прежними NBTDepthTests/DeepNBTSaveTests.
