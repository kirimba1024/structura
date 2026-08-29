Source: sources/schematics-structpro/Village/MedivalTown/Stone/[Otium]HalfTimberedHouse.schematic

Двор/сад вокруг дома (деревья, дорожка, декор — ~39% блоков natural_terrain по analyze.py) подтверждён пользователем как авторский, оставляем как есть. Не резать до "чистого" дома при envelope/pod.
analyze.py показал 1 disconnected-компонент (1.1%) как debris -- ложная тревога, та же грабля со связностью, что была в largest_component.py: на 26-connectivity дом целиком один компонент (4424 блока), реального мусора нет. analyze.py использует более слабую (вероятно 6-connected) проверку и её тоже стоит поправить отдельно.
