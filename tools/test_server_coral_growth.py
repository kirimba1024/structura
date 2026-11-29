import json
from pathlib import Path
import unittest

from server_coral_growth import COLUMNS, FAMILIES, coral_cases, inspect_corals
from server_growth_client import FACE_OFFSETS


class CoralGrowthTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = json.loads((Path(__file__).resolve().parent.parent / "Modules/Engine/Formats/Sources/BlockStates.json").read_text())["blocks"]

    def state(self, name, **properties):
        name = "minecraft:" + name
        return name, tuple(sorted({**self.catalog[name]["defaults"], **properties}.items()))

    def test_native_biome_sampling_neighbours_stay_inside_the_prepared_height_layer(self):
        for case in coral_cases():
            for y in (case["water_y"], case["water_y"] + 4):
                quart = (y - 2) // 4
                self.assertEqual({quart // 4, (quart + 1) // 4}, {case["water_y"] // 16})

    def fixture(self, case, corals=True):
        y = case["water_y"]
        changed = {}
        if corals:
            for index, family in enumerate(FAMILIES):
                changed[(500 + index * 2, y, 5)] = self.state(family + "_coral", waterlogged="true")
                changed[(500 + index * 2, y, 8)] = self.state(family + "_coral_fan", waterlogged="true")
            changed[(498, y + 1, 15)] = self.state("tube_coral_wall_fan", facing="east", waterlogged="true")
            if case["face"] >= 2:
                direction = FACE_OFFSETS[case["face"]]
                facing = {2: "north", 3: "south", 4: "west", 5: "east"}[case["face"]]
                for target in case["targets"]:
                    changed[tuple(v + d for v, d in zip(target, direction))] = self.state("tube_coral_wall_fan", facing=facing, waterlogged="true")
        terrain = {tuple(column): {"sections": (9, (10, [{"Y": (1, y // 16), "biomes": (10, {"palette": (9, (8, [case["biome"]]))})}]))} for column in COLUMNS}
        hands = {case["id"]: (10, {"complete": (1, 1), "before": (10, {"id": (8, "minecraft:bone_meal"), "count": (3, 64)}),
                                  "after": (10, {"id": (8, "minecraft:bone_meal"), "count": (3, 64 if case["stopped"] else 63)})})}
        def read(point):
            if point in changed:
                return changed[point]
            if point[0] in (497, 525) or point[1] in (y - 1, y + 5) or point[2] in (1, 29):
                return self.state("stone")
            return self.state("air") if case["fluid"] == "minecraft:air" else self.state("water", level="1" if case["id"] == "flowing" else "0")
        return terrain, hands, read, changed

    def inspect(self, case, fixture, grown=True, version="1.21.1"):
        terrain, hands, read, _ = fixture
        return inspect_corals([case], terrain, read, self.catalog, grown, hands, version)

    def test_water_growth_requires_new_coral_as_well_as_item_consumption(self):
        case = coral_cases()[0]
        fixture = self.fixture(case)
        self.assertEqual(self.inspect(case, fixture)[0]["coral_families"], sorted(FAMILIES))
        with self.assertRaisesRegex(ValueError, "did not produce coral"):
            self.inspect(case, self.fixture(case, corals=False))

    def test_plain_biome_can_grow_seagrass_but_cannot_pass_with_tropical_coral(self):
        case = coral_cases()[5]
        with self.assertRaisesRegex(ValueError, "outside warm source water"):
            self.inspect(case, self.fixture(case))
        fixture = self.fixture(case, corals=False)
        fixture[3][(503, case["water_y"], 15)] = self.state("seagrass")
        self.assertEqual(self.inspect(case, fixture)[0]["coral_families"], [])

    def test_wall_fans_need_the_clicked_face_and_its_actual_support(self):
        case = coral_cases()[1]
        fixture = self.fixture(case)
        self.inspect(case, fixture)
        point = tuple(v + d for v, d in zip(case["targets"][0], FACE_OFFSETS[case["face"]]))
        fixture[3][point] = self.state("tube_coral_wall_fan", facing="south", waterlogged="true")
        with self.assertRaisesRegex(ValueError, "saved support|clicked face"):
            self.inspect(case, fixture)

    def test_coral_must_stay_waterlogged_and_the_saved_biome_cannot_be_guessed(self):
        case = coral_cases()[0]
        fixture = self.fixture(case)
        fixture[3][(500, case["water_y"], 5)] = self.state("tube_coral", waterlogged="false")
        with self.assertRaisesRegex(ValueError, "outside warm source water"):
            self.inspect(case, fixture)
        fixture = self.fixture(case)
        fixture[0][(31, 0)]["sections"][1][1][0]["biomes"] = (10, {"palette": (9, (8, ["minecraft:plains"]))})
        with self.assertRaisesRegex(ValueError, "Saved coral biome differs"):
            self.inspect(case, fixture)

    def test_flowing_water_is_not_source_water_and_keeps_the_full_hand(self):
        case = coral_cases()[6]
        fixture = self.fixture(case, corals=False)
        self.inspect(case, fixture, grown=False)
        self.assertEqual(self.inspect(case, fixture)[0]["bone_meal_remaining"], 64)
        fixture[1][case["id"]][1]["after"][1]["count"] = (3, 63)
        with self.assertRaisesRegex(ValueError, "Unsupported bone meal input consumed"):
            self.inspect(case, fixture)

    def test_legacy_coral_route_requires_byte_counts_for_growth_and_untouched_controls(self):
        for case, remaining in ((coral_cases()[0], 63), (coral_cases()[6], 64)):
            fixture = self.fixture(case, corals=not case["stopped"])
            hands = fixture[1][case["id"]][1]
            for label in ("before", "after"):
                item = hands[label][1]
                item["Count"] = (1, item.pop("count")[1])
            result = self.inspect(case, fixture, version="1.20.4")[0]
            self.assertEqual(result["bone_meal_remaining"], remaining)
            hands["after"][1]["Count"] = (3, remaining)
            with self.assertRaisesRegex(ValueError, "invalid typed remaining count"):
                self.inspect(case, fixture, version="1.20.4")

    def test_the_dry_control_cannot_silently_turn_into_water(self):
        case = coral_cases()[7]
        fixture = self.fixture(case, corals=False)
        self.inspect(case, fixture)
        fixture[3][(503, case["water_y"], 15)] = self.state("water", level="0")
        with self.assertRaisesRegex(ValueError, "dry coral control changed"):
            self.inspect(case, fixture)
