# 0488 — генераторы грунта и облегающего купола

08.11.2026. Пользователь поручил выполнить GEO07. Отложенный статус
[0464](0464-terrain-and-fitted-bubble-plan.md) заменён реализацией по
[действующему сценарию](../product/terrain-and-bubble.md).

Грунт сохраняет исторический плавный профиль и 3D-почву, но получает переменную
карту высот, защиту данных и 3D-окружение. Купол строится по сглаженному полю
расстояний Envelope: это сохраняет выемки и уменьшает лишний объём вокруг длинных
и Г-образных структур. Суперэллипсоид степени 4 остаётся численным ориентиром,
а не единственной разрешённой формой. Почва замыкает низ без стеклянного пола.

Оба генератора возвращают явную разреженную правку. GUI и batch принимают её
через Document, используя прежние Preview, Undo/Redo и сохранение NBT.
Отдельной истории, файлового хранилища и фонового кэша генератора нет.
Для генерации Preview обязателен и при Immediate: вырезание окружения и воды
нужно увидеть до Apply. Предел контекста проверяется до тяжёлых выделений памяти.

[Приёмка и измерения](../../measurements/terrain-and-dome-2026-11-08.json):
чистая матрица, редакторский маршрут, batch и сохранность NBT прошли Debug/Release;
поздняя цель A→B→A и ранний Apply проверены управляемой задержкой.

По просьбе пользователя о художественной доводке реальные offscreen-кадры
показали земляной подиум с зелёными полосами, длинный нижний гребень и стекло,
почти параллельное крыше. Равномерная почвенная кожа заменена верхним слоем
с открытым каменным низом; сужение поля расстояний дополнено стягиванием обеих
осей к внутреннему корню. Перед расчётом зазора купола локально приподнимается
и округляется верх Envelope. Это сохраняет облегание и выемки без нового
набора настроек. Критерии формы и сравнение реальных кадров входят в
[действующий сценарий](../product/terrain-and-bubble.md).

[Итог доводки](../../measurements/terrain-and-dome-polish-2026-11-08.json):
виды до/после, численные условия формы и прежние гарантии данных проверены;
девять чистых и четыре редакторских сценария прошли Debug/Release на одном снимке.

## Пропуски в окружении Isolate

Прежняя подготовка заполняла воздухом пространство за рамкой и подменяла
пропуски внутри неё. Теперь общая подготовка для Editing и batch сохраняет
состояния каждой захваченной клетки. Пересечение с пропуском отклоняет генерацию.
В редакторской проверке та же клетка с известным воздухом дала и грунт, и стекло.
Apply расширил рамку, Undo вернул исходные границы и блоки.

`./dev test GenerationCaptureReuseTests StructureGenerationTests/testUnknownContextCancellationInvalidProfilesAndOversizedDomainsFailExplicitly StructureGenerationTests/testAuthoredWaterBlockEntitiesEntitiesAndTypedForeignFieldsSurviveOverlayAndRoundTrip --package-build-system native`
прошёл 6/6, PID 89346, прогон `20261128T165022.406576Z-3553a3`, неизменный снимок
`27417d76dfb192d941716a22311b99971b9a48553e92782cbf8e0260f006579d`.
Сценарий `BatchGenerationPreservationTests/testGroundAndDomeRejectAnOmittedSurfaceCellAndGrowThroughKnownAir`
также прошёл в [пакете Batch](#повторное-использование-захвата-в-batch).

## Позиции пассажиров

Ground/Dome использует позиции всех узлов принятого дерева. Пассажир внутри
выделения защищён вместе с авторскими данными. Пассажир выбранного корня за
рамкой выделения участвует в проверке пересечения. В захваченном окружении
столкновение с пассажиром отклоняет грунт и стекло. Генерация рядом сохранила
дробные координаты дерева, long, short и тип пустого списка.

`./dev test GenerationCaptureReuseTests StructureGenerationTests/testUnknownContextCancellationInvalidProfilesAndOversizedDomainsFailExplicitly StructureGenerationTests/testAuthoredWaterBlockEntitiesEntitiesAndTypedForeignFieldsSurviveOverlayAndRoundTrip StructureGenerationTests/testExistingBoatAndInnRemainIntactWithBothGenerators --package-build-system native`
прошёл 9/9, PID 90672, прогон `20261128T165613.786699Z-46ac40`, неизменный снимок
`c106bc2a93000ea21c0e8f7e6124d17701d54263001b04c6d3ba6968ddf4c5c8`.

## Общий Envelope и проверка лимита

Общая геометрия Envelope теперь доступна Ground/Dome до вычисления радиуса,
полей и обрезки Aura/Cavern. Полный набор слоёв готовится для Space и видов.
На комнате 8×6×8 шесть слоёв и объёмное замыкание дают 14 вызовов
`squaredDistances`. Прежний вызов для Aura/Cavern давал пятнадцатый.
Отдельные процессы показали одинаковый исходный пик 29 982 720 байт.
Пик после подготовки составил 31 539 200 и 31 440 896 байт соответственно.

Координаты защиты совпали с результатом Space. При seed 17 совпали смещения
Ground (−9, −15, −9), Dome (−4, −2, −4) и хеши SHA-256.

- Защита `bb6fdebdd13af3dbc909c8ea7e192410e310ee03e6d033e22c73bab35867f320`.
- Ground `a0929e7bef76c22455d1f1d4e679e46206bf1c33dccd2ca8541e4ab2bf28c672`.
- Dome `16246494ae85f61c970daf4ad8cd52d05f185d06741f7adbbfa469502c59a1c2`.

`./dev test StructureGenerationTests/testGenerationUsesTheSameEnvelopeProtectionAsSpace --package-build-system native`
прошёл до и после правки, по 1/1 на неизменных снимках.

- PID 92236, `20261128T170141.328432Z-84ccf6`, `62a979a8184553775ec46a1fff94aabe60ac58518d51ee4ce5d5c56e81969ece`.
- PID 92727, `20261128T170326.745416Z-489aab`, `8c6bf1afc9fd1b150d50c2b4975a7b3324d3fa75238831118bfcc5270c0aabc7`.

Редактор и batch проверяют габариты контекста до захвата по одному расчёту.
Для Isolate бюджет чтения относится к части внутри структуры. В редакторском
сценарии на 128×32×128 превышение дало ноль вызовов чтения после завершения
фоновых задач выделения. С глубиной 4 на том же выделении стал доступен Apply.

`./dev test StructureEnvelopeTests PlacementSpaceTests ProjectionVolumeTests GenerationCaptureReuseTests StructureGenerationTests/testSeedsRepeatAndChangeCoherentShapesWithTightBounds StructureGenerationTests/testFittedDomeKeepsTheLRecessAndBeatsTheHistoricalSuperellipsoidVolume StructureGenerationTests/testUnknownContextCancellationInvalidProfilesAndOversizedDomainsFailExplicitly StructureGenerationTests/testAuthoredWaterBlockEntitiesEntitiesAndTypedForeignFieldsSurviveOverlayAndRoundTrip StructureGenerationTests/testExistingBoatAndInnRemainIntactWithBothGenerators --package-build-system native`
дал 31/32, PID 93922, `20261128T170722.753504Z-a529c7`, неизменный снимок
`18980f004ff19a105b3a777bdca810e8b368ca83fdb190c77891f99ad1491e24`.
Счётчик в одном тесте захватил ещё работающие задачи выделения. После ожидания
этих задач `./dev test GenerationCaptureReuseTests/testOversizedGenerationDoesNotCaptureAndReducingDepthPreviewsTheSameSelection --package-build-system native`
прошёл 1/1, PID 94235, `20261128T170854.849407Z-c2e266`, неизменный снимок
`6c1068796debefa4469f97bb096686c5bfd19ea445f884352fa0c26a32b95f80`.
Между этими прогонами изменился только тест ожидания.

## Повторное использование захвата в batch

Раньше Ground/Dome повторно захватывал всю рамку структуры как окружение.
Теперь команда передаёт первый захват в подготовку окружения, если запросы
совпадают. Проверка измерила для Ground и Dome по одному захвату целой рамки и
по два при частичном выборе. Экспорт всех блоков и внешних деревьев по-прежнему
идёт через StructureSource.capture.

`./dev test Batch --package-build-system native` прошёл 6/6, PID 95812,
`20261128T171506.452983Z-b6b9b9`, неизменный снимок
`d6adf4071daf21d5d3b66a69d1f008c7451d54ace4032aab115c1d060a4c7591`.
В пакет Batch перенесены проверки реального экспорта NBT, SNBT, Sponge и Litematic.
Сохранены блоки, внешние деревья, дробные координаты, типы чужих полей, другие
регионы Litematic и байты исходников. Отдельно проверены отказ batch при пропуске
без создания файла, рост при явном воздухе и ноль захватов выше предела.
