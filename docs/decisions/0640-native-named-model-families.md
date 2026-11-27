# 0640. Имена и размеры особых моделей

Статус: принято для проверенного блока AN1; 64 Debug/ASan-сценария без пропусков.

20.11.2026. После [0639](0639-native-saved-death-roots.md) пять living-семейств
оставались без переворота Dinnerbone/Grumm: Pufferfish, Slime, MagmaCube, Phantom
и Wither. Одного расширения списка недостаточно: высота переворота зависит
от фактических размеров, а модель и renderer по-разному читают взгляд.

Имена поддержаны для 79 моделей. EntityBounds владеет размерами и standing eye:
Pufferfish масштабирует их по PuffState 0/1/other как 0.5/0.7/1; Slime/MagmaCube
используют Size+1 с Java int overflow и ограничением 1…127; Phantom —
1+0.15*clamp(Size,0,64). Это уточняет прежнюю формулировку 0378 о неизменных
хитбоксах: renderer scale сам их не меняет, собственные dimensions меняются
по этим сохранённым полям. NamedEntityPose получает ту же высоту; отрицательный
ненулевой scale Wither также сохраняет native-переворот.

WorldModel.NBT.javaInt/javaShort — общий владелец native NumberTag-преобразования:
младшие биты long, floor дробей, NaN и переполнение. Exact NBT.integer остаётся
прежним. DeathPose использует общий short; размеры и EntityAppearance читают int.
Поля, UUID и чужие данные не переписываются; fingerprint ObjectModels — 51.

WitherPose задаёт локальные углы боковых голов по native prepareMobModel:
начальные runtime-углы нулевые, локальный yaw вычитает сохранённый body yaw.
Центральная голова принимает аргументы renderer, включая инверсию имени;
Phantom игнорирует эти локальные аргументы и наклоняется всем телом по pitch.
Боковые runtime-углы Wither не сохраняются: мир и Preview показывают причину
в Issues. Ручки головы остаются недоступны для multipleHeads/bodyPitch.
Новые команды, клипы, таймеры и вычисления в цикле кадра не добавляются.

Корпус из установленного подписанного клиента 1.21.1 содержит 384 профиля,
1536 root-матриц, 1152 локальных головы и 19 native int/short-входов.
Имя false/true, пассажир false/true, yaw 0/137, pitch −35/30/80, DeathTime 0/4;
варианты Size/PuffState/Invul включают большие long, дробь и int overflow.
Рендереры созданы настоящими native-фабриками; dimensions и stored-состояния
проверяются native-getters. Мира, окна, скачиваний и копии клиента нет.
Invul 881 проверяет отрицательный scale; нулевой scale 880 вырожден и не входит
в матричный корпус. Прежние базовые puffer fixtures проверяются при PuffState=2;
новый корпус отдельно проверяет concrete small/medium/big.

Проверка: NamedSpecialRootTests, прежние name/sleep/death/head/scale/root/label
сценарии, offscreen GPU Still/Idle/Isolate и CPU-baked сравнение. На итоговом
неизменном снимке прошли 55 пакетных и 9 app-сценариев. Максимальная погрешность
root — 0.00003815 блока, локальной головы — 0.00000006. GPU-сетка содержит
296 состояний: 137 moving и 159 static; новые 22 строки просмотрены в трёх кадрах,
без обрезания, минимальный запас до края — 25 pixels.
Первый прогон нашёл пропущенные базовые размеры Slime/MagmaCube в общем справочнике;
исправлены только они, тот же набор повторён полностью. Native-корпус не менялся.
Уникальные сведения и хеши извлечены; временные native-логи и PNG удалены.
Отчёт: [named-model-families](../../measurements/named-model-families-2026-11-20.json).
Общий разворот 0389 сохранён. Полные сочетания сна дополнены в [0389](0389-native-bed-sleeping-pose.md).
Остальные runtime-ветви и клипы смены поз остаются в AN1–AN6.
