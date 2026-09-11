# Разработка Structura

Правила — [AGENTS.md](AGENTS.md); перед GUI-правкой — [UI.md](UI.md).
`core`, `render`, `edit`, `geo` в `libs/` — отдельные Git-репозитории.
Перед работой проверить статус корня и затронутой библиотеки; не сбрасывать чужие
изменения и не обновлять submodules вслепую.

## Окружение

Готовая `.venv-edit` — Python, редактор и тесты; `.venv` — инструменты workspace.
[Установка нового окружения](libs/structura-edit/README.md#install-and-launch).

```bash
.venv-edit/bin/python -m structura_edit
.venv-edit/bin/python -m structura_edit libs/structura-render/src/structura_render/data/examples/demo.nbt
.venv-edit/bin/python tools/check_edit.py fast
```

После изменения Python-кода перезапускать GUI и worker целиком. Не править исходники,
из которых пользователь сейчас тестирует редактор: дождаться сохранения/закрытия
или работать в отдельной копии. Hot reload отсутствует; CodeVersion обнаруживает
обычную смену файлов по mtime/size, а не доказывает целостность содержимого.

## Куда идти

| Задача | Источник |
|---|---|
| Данные, форматы, запись | [core](libs/structura-core/docs/architecture.md) |
| Геометрия, модели, ресурсы | [render](libs/structura-render/docs/architecture.md) |
| Редактор: владельцы и инварианты | [edit](libs/structura-edit/docs/structura-edit-architecture.md) |
| Следующая работа | [один актуальный план](libs/structura-edit/docs/structura-edit-roadmap.md) |
| Проверки, профили и диагностика | [verification](libs/structura-edit/docs/verification.md) |

Сначала читать выбранный документ и нужные модули. Архивы и evidence не входят
в обычный поиск `rg`; для исторического вопроса открыть конкретный файл или
использовать `rg --no-ignore` внутри нужного архива. Политика поиска не меняет Git.

## Минимальная проверка

`check_edit.py fast` выполняет ссылки документации, Ruff, mypy и pytest;
`native` — обязательные Qt smoke; `full` — оба профиля. Состав и команды по
подсистемам — в verification. Отсутствующий инструмент или ошибка дают ненулевой
код; итог и логи сохраняются во временном каталоге. Сборка приложения проверяется
отдельно [packaging](libs/structura-edit/packaging/README.md).

На этом Mac native Qt требует запуска вне sandbox; offscreen не проверяет реальный
фокус и захват мыши. Скрипт изолирует draft/recent/cache тестов. Личный мир читать
можно; запись и восстановление проверять только на временных мирах. Производительность
измерять без параллельных проверок, профилирование запускать отдельным проходом.
