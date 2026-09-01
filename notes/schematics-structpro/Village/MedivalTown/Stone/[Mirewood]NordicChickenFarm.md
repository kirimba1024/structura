Source: sources/schematics-structpro/Village/MedivalTown/Stone/[Mirewood]NordicChickenFarm.schematic

## Auto-cleanup (2026-09-01, batch, not human-reviewed)
removed=2 blocks=[minecraft:cobweb x1, minecraft:enchanting_table x1]
Each fragment was <=6 blocks and disconnected from the main structure
(largest_component.py --mode tiny). Confidently noise by size, but
nobody has looked -- flag here if this turns out to have removed
something intentional.
