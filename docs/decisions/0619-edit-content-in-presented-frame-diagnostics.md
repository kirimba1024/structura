# 0619. Принадлежность правки фактически показанному кадру

Статус: диагностика и Release/offscreen проверены; live заблокирован экраном, полная энергия и давление памяти открыты.

18.11.2026. Продолжение R7/S4: отклик камеры и GPU completion не доказывали,
что конкретная правка уже показана. В Profile RuntimeFrame получает generation
и наличие подготовленной команды именно переданного тела Preview, принятую
ревизию и число ожидающих retained-колонок. Учитываются и ещё не загруженные
колонки. History/trackpad-поворот не наследуют чужую generation.

Метки остаются при своём frame ID при перестановке callbacks. Ревизии не входят
в FrameContext и не дробят агрегаты. Журнал по-прежнему ограничен 1200 кадрами;
Normal/Off не выполняют дополнительный обход terrain. Показ измеряется по
presentedTime, готовность CPU и загрузка GPU наблюдаются отдельно от него.

Opt-in стенд использует обычный видимый MetalViewport, синтетическую структуру,
AppKit-события кисти и Return, Preview/Immediate, Apply/Cancel и Undo, смешанную
вставку. Физическая мышь, большой пользовательский мир и искусственное давление
на память ОС этим не покрываются. [Команда и условия](../dev/performance.md).
[Компактный результат](../../measurements/live-preview-2026-11-18.json).

Пройдены 18 RuntimeMetrics и две проверки реального offscreen renderer. Соседний
EditorFeedback-набор имеет четыре отказа; общий набор не объявлен зелёным.
В Release внутри Structura.app пройдены девять циклов крупных тел и 27 сравнений
с новым upload. RSS high-water — 569,56 МиБ; максимум выборки footprint — 582,89 МиБ,
интервал 10 мс, максимальный разрыв 12,06 мс. Приложение, материалы и два renderer
входят в процесс; эталонный renderer добавляет стоимость проверки. Удерживаемые
Preview handles/body/mask-буферы после каждого цикла отсутствуют. Это не доказательство
нулевого общего удержания памяти или работы большого мира под давлением ОС.

Три live-попытки не дали образцов: CGSession сообщает заблокированный экран,
frontmost — loginwindow; окно неактивно и полностью occluded. Запуск внутри
приложения выбирается явным `--app-host`, обычные тесты остаются standalone.
Без разблокировки показ не подменяется GPU completion. Административный запуск
powermetrics ожидает ответа пользователя; измерена только CPU-энергия процесса.

[Apple: presentedTime](https://developer.apple.com/documentation/metal/mtldrawable/presentedtime)
задаёт границу показа, а [Test Host](https://developer.apple.com/documentation/xcode/build-settings-reference)
— приложение для внедрения тестового bundle. Запрос NSApplication.activate не
гарантирует активацию: [AppKit macOS 14](https://developer.apple.com/documentation/macos-release-notes/appkit-release-notes-for-macos-14).
