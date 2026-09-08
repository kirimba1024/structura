# Совместный выпуск core 0.6.1 и render 0.8.1

Проверка 8 сентября 2026 года объединяет ранее подготовленные изменения обеих
библиотек. Core отвечает за данные, форматы и конвертацию; render использует
единый набор геометрии для изображений и моделей. Анализ вынесен в отдельный geo.

## Согласование

- Render требует core >=0.6.1,<0.7, включая extras legacy и bedrock.
- Диагностика render больше не требует SciPy. Она учитывает SVG, VOX и все USD
  форматы. Базовый CI проверяет реальные операции без SciPy, geo и 3D-бэкендов.
- Сохранены публичные операции данных, конвертации, проекций и экспорта.
  Перенос анализа из core и новые defaults legacy-конвертации описаны в миграции.
- В render sdist включены документация, changelog и инструменты проверки.

## Проверки

| Проверка | Результат |
|---|---|
| Общие тесты core/render из исходников | 598 прошли; две проверки валидатора отдельно |
| Общие тесты установленных wheels вне исходников | 598 прошли; две проверки валидатора отдельно |
| Khronos Validator для GLB и glTF | 2 прошли |
| Чистая базовая установка двух wheels | 290 прошли, 51 пропущен без optional translation |
| Edit: session, formats, selection, spatial, sections, preview | 52 прошли |
| Pyright для обоих установленных публичных API | 0 ошибок и предупреждений |
| Ruff, git diff --check, сборка wheel/sdist, Twine | Прошли |
| pip check в чистом окружении | Прошёл |
| CLI: примеры, PNG-проекции, SVG, VOX и Sponge | Файлы созданы и проверены |
| NBT → Sponge → PNG | Пиксели совпали с прямым PNG |
| Настоящий Hero PNG с текстурами | Создан и просмотрен, сцена целиком в кадре |

В чистом окружении отсутствуют SciPy, geo, Amulet Core, PyVista, VTK, trimesh
и OpenUSD. VOX сообщает ожидаемые приближения формы и прозрачности. Строгая
конвертация разреженного demo в Sponge корректно отказывается превращать
отсутствующие клетки в воздух; обычная конвертация предупреждает об этом.

Релизные коммиты:

- Core: `ee8b726d8dcabd2ef392d3f10837d7a37be12473`.
- Render: `983503265d2d06f9d4af77ee2c49417842df829d`.

## Публикация

Обе версии опубликованы в PyPI с wheel и sdist:

- [Core 0.6.1](https://pypi.org/project/structura-core/0.6.1/),
  [GitHub Release](https://github.com/kirimba1024/structura-core/releases/tag/v0.6.1).
- [Render 0.8.1](https://pypi.org/project/structura-render/0.8.1/),
  [GitHub Release](https://github.com/kirimba1024/structura-render/releases/tag/v0.8.1).

[Релизный CI core](https://github.com/kirimba1024/structura-core/actions/runs/34204466185)
и [релизный CI render](https://github.com/kirimba1024/structura-render/actions/runs/34204817199)
завершились успешно. Проверены Linux с Python 3.9/3.11, macOS и Windows,
отдельные extras, типы публичного API и glTF interoperability.

Оба пакета установлены обычным pip из PyPI в новое окружение Python 3.9.
`pip check` прошёл. Проекции из NBT, SNBT, Litematic и Sponge совпали по
пикселям; SVG и VOX созданы. Проверены SHA-256 всех четырёх опубликованных
артефактов. Результаты сохранены в `core-render-release-2026-09-08.evidence.json`.
Локальные релизные коммиты, origin/main и теги совпали после публикации.

```bash
python -m pip install --upgrade 'structura-core==0.6.1' 'structura-render==0.8.1'
```

Независимые незакоммиченные изменения основного проекта, geo и edit не входят
в этот выпуск. Geo публикуется отдельно; пользователям прежних анализаторов
нужна [миграция](https://github.com/kirimba1024/structura-core/blob/v0.6.1/docs/migration-0.6.1.md).
После публикации в render появилась отдельная правка `docs/guide.md` про
секционный рендер. Она сохранена в рабочем дереве и не включена в релизный тег.
