import copy
import json
from pathlib import Path
import unittest

from server_bone_meal import bone_meal_cases, bone_meal_edits, bone_meal_commands, inspect_bone_meal
from probe_plant_soils import paint_batches


class ServerBoneMealTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = json.loads((Path(__file__).resolve().parent.parent / "Modules/Engine/Formats/Sources/BlockStates.json").read_text())["blocks"]

    def state(self, block):
        name, _, raw = block.partition("[")
        name = "minecraft:" + name
        values = dict(self.catalog[name]["defaults"])
        if raw: values.update(item.split("=") for item in raw.rstrip("]").split(","))
        return name, tuple(sorted(values.items()))

    def case(self, name):
        return next(case for case in bone_meal_cases() if case["id"] == name)

    def board(self, case, grown=True):
        x, y, z = case["point"]
        board = {tuple(point): self.state(case["block"]) for point in case["seeds"]}
        if grown and "stem" in case:
            board = {tuple(point): self.state(case["stem"].removeprefix("minecraft:")) for point in case["seeds"]}
            for dy in range(4): board[(x, y + dy, z)] = self.state(case["stem"].removeprefix("minecraft:"))
            for dz in range(4): board[(x + 4, y + 4, z + dz)] = self.state(case["crown"].removeprefix("minecraft:"))
        elif grown:
            for dy, block in enumerate(case["result"]): board[(x, y + dy, z)] = self.state(block)
        board[(x - 3, y, z)] = self.state("observer[facing=east,powered=false]")
        board[(x - 2, y, z)] = self.state("observer[facing=west,powered=" + ("true" if grown else "false") + "]")
        board[(x - 1, y, z)] = self.state("dispenser[facing=east,triggered=" + ("true" if grown else "false") + "]")
        return board

    def terrain(self, case, count=60):
        x, y, z = case["point"]
        container = {"id": (8, "minecraft:dispenser"), "x": (3, x - 1), "y": (3, y), "z": (3, z),
                     "Items": (9, (10, [{"Slot": (1, 0), "id": (8, "minecraft:bone_meal"), "count": (3, count)}]))}
        tick = {"i": (8, "minecraft:observer"), "x": (3, x - 2), "y": (3, y), "z": (3, z), "t": (3, 2)}
        return {(31, 1): {"block_entities": (9, (10, [container])), "block_ticks": (9, (10, [tick]))}}

    def inspect(self, case, board=None, terrain=None, grown=True):
        board = self.board(case, grown) if board is None else board
        return inspect_bone_meal([case], lambda point: board.get(point, self.state("air")), self.catalog,
                                 self.terrain(case) if terrain is None else terrain, grown)

    def testAllCasesAndEditsStayInsideTheKnownFourColumns(self):
        cases = bone_meal_cases()
        self.assertEqual(len(cases), 19)
        self.assertEqual(len({case["id"] for case in cases}), len(cases))
        self.assertEqual(sum(case["stopped"] for case in cases), 3)
        for case in cases:
            self.inspect(case, grown=False)
            for edit in bone_meal_edits(case):
                lower, upper = edit["lower"], edit["upper"]
                self.assertTrue(496 <= lower[0] <= upper[0] <= 527 and 0 <= lower[2] <= upper[2] <= 31)
                self.assertTrue(-64 <= lower[1] <= upper[1] <= 319)
                self.assertTrue(all(b - a < 32 for a, b in zip(lower, upper)))
                self.assertTrue(not edit["paint"] or lower == upper)
                self.state(edit["block"].removeprefix("minecraft:"))
            if "bounds" in case:
                x0, y0, z0, x1, y1, z1 = case["bounds"]
                self.assertTrue(496 <= x0 <= x1 <= 527 and 0 <= z0 <= z1 <= 31 and -64 <= y0 <= y1 <= 319)

    def testNativePreparationChecksTheSavedInputsAndFullBoneMealStack(self):
        setup, ready, pulse = bone_meal_commands(bone_meal_cases())
        self.assertEqual(len(pulse), 19)
        self.assertEqual(sum("item replace block" in value for value in setup), 19)
        self.assertEqual(sum('count:64' in value for value in ready), 19)
        self.assertFalse(any("randomTickSpeed" in value for value in setup + pulse))
        self.assertTrue(any("light:{min:9}" in value for value in ready))

    def testGravitySoilAndItsWaterHaveASolidFoundation(self):
        case = self.case("sugar_cane")
        x, y, z = case["point"]
        edits = bone_meal_edits(case)
        self.assertTrue(any(edit["lower"] == [x - 2, y - 2, z - 2] and edit["upper"] == [x + 2, y - 2, z + 2]
                            and edit["block"] == "minecraft:stone" for edit in edits))
        self.assertTrue(any(edit["lower"] == [x + 1, y - 1, z] and edit["block"] == "minecraft:water[level=0]" for edit in edits))

    def testLargeSavedScenarioKeepsEveryEditAndItsMetadataInsideBoundedBatches(self):
        edits = [{"ordinal": index} for index in range(300)]
        scenario = {"columns": [[31, 0]], "parentTag": "retained", "edits": edits}
        batches = paint_batches(scenario)
        self.assertEqual([len(batch["edits"]) for batch in batches], [128, 128, 44])
        self.assertEqual([edit for batch in batches for edit in batch["edits"]], edits)
        self.assertTrue(all(batch["columns"] == scenario["columns"] and batch["parentTag"] == "retained" for batch in batches))
        self.assertEqual(scenario["edits"], edits)
        self.assertEqual(paint_batches({**scenario, "edits": edits[:4]}), [{**scenario, "edits": edits[:4]}])

    def testMatureResultsNeedBothHalvesAndValidProperties(self):
        for case in bone_meal_cases():
            if "stem" in case or case["stopped"]: continue
            self.inspect(case)
            with self.subTest(case=case["id"]), self.assertRaises(ValueError): self.inspect(case, self.board(case, grown=False))
        case = self.case("pitcher")
        board = self.board(case)
        x, y, z = case["point"]
        del board[(x, y + 1, z)]
        with self.assertRaises(ValueError): self.inspect(case, board)
        case = self.case("wheat")
        board = self.board(case)
        board[tuple(case["point"])] = self.state("wheat[age=99]")
        with self.assertRaises(ValueError): self.inspect(case, board)

    def testStoppedTargetsStayUnchangedUnderAnActiveClock(self):
        for case in bone_meal_cases():
            if not case["stopped"]: continue
            result = self.inspect(case, terrain=self.terrain(case, count=64))[0]
            self.assertTrue(result["stopped"])
            board = self.board(case)
            board[tuple(case["point"])] = self.state("air")
            with self.assertRaises(ValueError): self.inspect(case, board)

    def testStructuresRequireNewStemsCrownsAndAllTheirOriginalSeedPositions(self):
        for case in bone_meal_cases():
            if "stem" not in case: continue
            self.inspect(case)
            with self.subTest(case=case["id"]), self.assertRaises(ValueError): self.inspect(case, self.board(case, grown=False))
            board = self.board(case)
            board[tuple(case["seeds"][-1])] = self.state(case["block"])
            with self.assertRaises(ValueError): self.inspect(case, board)
            with self.assertRaises(ValueError): self.inspect(case, self.board(case), grown=False)

    def testAQuietClockCannotStandInForAttemptedBoneMealUse(self):
        case = self.case("wheat")
        terrain = self.terrain(case)
        terrain[(31, 1)]["block_ticks"] = (9, (10, []))
        with self.assertRaises(ValueError): self.inspect(case, terrain=terrain)
        terrain = self.terrain(case)
        terrain[(31, 1)]["block_ticks"][1][1][0]["t"] = (3, 100)
        with self.assertRaises(ValueError): self.inspect(case, terrain=terrain)
        board = self.board(case)
        x, y, z = case["point"]
        board[(x - 2, y, z)] = self.state("observer[facing=east,powered=true]")
        with self.assertRaises(ValueError): self.inspect(case, board)
        board = self.board(case)
        board[(x - 1, y, z)] = self.state("dispenser[facing=east,triggered=false]")
        with self.assertRaises(ValueError): self.inspect(case, board)

    def testGrowthRequiresConsumedItemsAndRetainsExactItemTypes(self):
        case = self.case("wheat")
        with self.assertRaises(ValueError): self.inspect(case, terrain=self.terrain(case, count=64))
        original = self.terrain(case)
        for key, value in (("count", (1, 60)), ("count", (3, 65)), ("Slot", (1, 1)), ("id", (8, "minecraft:stone"))):
            terrain = copy.deepcopy(original)
            terrain[(31, 1)]["block_entities"][1][1][0]["Items"][1][1][0][key] = value
            with self.subTest(key=key, value=value), self.assertRaises(ValueError): self.inspect(case, terrain=terrain)


if __name__ == "__main__":
    unittest.main()
