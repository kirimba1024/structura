Source: sources/schematics-structpro/Village/MedivalTown/Stone/[DaveGR]FantasyMedieval.schematic

Среды: surface, underwater, sky (pipelines/davegr_house_sky.sh, 2026-08-30) — да. Underground (cave/buried) — намеренно нет.
Причина: технически pod/envelope-конвейер прекрасно закапывает этот дом (проверено вживую через structure_set), но стилистически фэнтези-каменный дом со скатной крышей и окнами совершенно не читается как пещерное жильё — не тот силуэт и не тот материал для подземной подачи.
Метод закапывания сам по себе рабочий и годный для других ассетов — не отказываться от него в принципе, просто не для этого дома.
West-дверь (11, 0, 18/19) — основной вход, к ней уже привязан route_port (add_house_port.py).

pipelines/davegr_house.sh (surface) всё ещё использует старый замороженный pod (build/debug/final_surface.nbt, флаги потеряны) — не build_terrain_pod.py напрямую.
Экспериментально собран round-2 pod (тот же профиль/флаги, что у half_timbered_house.sh) поверх этого дома: structura:davegr_house_pod2, тестовый пул через make_house_pool.py, не подключён к продовому пайплайну/structure_set. Ждёт визуального вердикта — принять как замену старому pod или оставить старый.
