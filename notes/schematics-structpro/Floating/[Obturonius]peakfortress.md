Source: sources/schematics-structpro/Floating/[Obturonius]peakfortress.schematic

Среда: sky-only, по дефолту для Floating/ (см. info.txt). Никакого terrain_pod — уже есть собственная скала/остров в схематике, envelope+aura=1.0 прямо поверх canonical, без pod-шага.
Убрано 6 блоков мусора (2x vine, 2x stone, 1x oak_planks, изолированные) через largest_component.py -- заодно нашли и починили баг связности этого инструмента (см. git log), т.к. первый прогон снёс 16228 легитимных блоков (две башни на диагональных швах).
max_distance_from_center=128 (потолок при terrain_adaptation=none) -- впритык к половине footprint'а (~126x79), не проверено вживую, может обрезать структуру при генерации.
check_leaks.py находит один подозрительный карман (59 cells, y=51, x[185,198] z[109,115]) -- не расследовано, не критично для aura=1.0 (не interior_air), но стоит проверить если появятся жалобы на протечки.
terrain_pod-баг с длинными "каплями" на несвязных footprint-кусках (spoke-концах) больше не актуален для этого ассета -- pod вообще не строится.
