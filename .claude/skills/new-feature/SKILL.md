---
name: new-feature
description: Добавить или расширить возможность Structura без лишних уровней.
disable-model-invocation: true
---

Определить конечный сценарий, результат и проверку. Прочитать AGENTS.md и карточку владельца.
Найти существующее состояние/операцию. Продолжить её при совпадении обязанности.
Числовое вычисление идёт в Engine, модель в Features/X/Sources, связывание в Composition.
Новый target нужен только для отдельной обязанности с односторонними зависимостями.
Обновить Package.swift, карточку, docs/product и python3 tools/agent-map.py --write.
Проверить затронутый сценарий через ./dev test, затем ./dev check --quick.
Не добавлять Host-протокол, повторяющий DocumentSession, и новые внешние зависимости.
