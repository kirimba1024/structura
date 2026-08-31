Source: sources/schematics-structpro/Village/MedivalTown/Stone/[DaveGR]FantasyMedieval.schematic

Среды: surface, underwater, sky (pipelines/davegr_house_sky.sh, 2026-08-30) — да, задеплоены. Underground (cave/buried, pipelines/davegr_house_cave.sh) — генерируется всегда (рендер+collage+usdz, 2026-09-01), но намеренно не задеплоен (не вызывает house_pool/worldgen).
Причина невыдачи в мир: технически pod/envelope-конвейер прекрасно закапывает этот дом (проверено вживую через structure_set), но стилистически фэнтези-каменный дом со скатной крышей и окнами совершенно не читается как пещерное жильё — не тот силуэт и не тот материал для подземной подачи.
Метод закапывания сам по себе рабочий и годный для других ассетов — не отказываться от него в принципе, просто не для этого дома.
West-дверь (11, 0, 18/19) — основной вход.

pipelines/davegr_house.sh (surface, 2026-08-30) перешёл на round-2 pod (build_terrain_pod.py напрямую, те же флаги, что у half_timbered_house.sh: top-radius 2, bulge 1.8, max-depth 13, curve-amount 11, curve-angle 25, curve-twist 65, rounding 2.2, roundness 0.12, torch-density 0.08) — автор посмотрел оба варианта вживую и выбрал round-2 как более компактный, несмотря на чуть более скромный хвостик. Старый pod (build_terrain_pod.py тех времён, сами флаги потеряны) архивирован как есть в archive/schematics-structpro/Village/MedivalTown/Stone/[DaveGR]FantasyMedieval_old_pod.nbt — enveloped+pod вместе, готовый NBT, а не рецепт; если понадобится вернуть старый вид, это единственная сохранившаяся копия.
