import json
from pathlib import Path
import unittest

from server_ecosystem_growth import ecosystem_cases, ecosystem_edits, inspect_ecosystem


class ServerEcosystemGrowthTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = json.loads((Path(__file__).resolve().parent.parent / "Modules/Engine/Formats/Sources/BlockStates.json").read_text())["blocks"]

    def state(self, name, **properties):
        name = "minecraft:" + name
        return name, tuple(sorted({**self.catalog[name]["defaults"], **properties}.items()))

    def case(self, identifier):
        return next(case for case in ecosystem_cases() if case["id"] == identifier)

    def inspect(self, case, board, grown=True):
        return inspect_ecosystem([case], lambda point: board.get(point, self.state("air")), self.catalog, grown)

    def testTreeRequiresNewTrunkLeavesAndRemovalOfItsSapling(self):
        case = {**self.case("oak"), "bounds": [510, -48, 16, 511, -47, 17]}
        point = tuple(case["point"])
        original = {point: self.state("oak_sapling")}
        self.inspect(case, original, grown=False)
        with self.assertRaises(ValueError): self.inspect(case, original)
        board = {(x, y, z): self.state("oak_log" if x == 510 else "oak_leaves") for x in (510, 511) for y in (-48, -47) for z in (16, 17)}
        self.inspect(case, board)
        with self.assertRaises(ValueError): self.inspect(case, {**board, point: self.state("oak_sapling")})
        with self.assertRaises(ValueError): self.inspect(case, {**board, (511, -48, 16): self.state("oak_leaves", distance="99")})
        with self.assertRaises(ValueError): self.inspect(case, {**original, (511, -48, 16): self.state("oak_log")}, grown=False)

    def testMushroomSpreadMustCreateNewCellsWithoutLosingItsSources(self):
        case = self.case("red_mushroom")
        board = {tuple(point): self.state("red_mushroom") for point in case["seeds"]}
        self.inspect(case, board, grown=False)
        with self.assertRaises(ValueError): self.inspect(case, board)
        x, y, z = case["point"]
        grown = {**board, (x - 2, y, z - 2): self.state("red_mushroom")}
        self.inspect(case, grown)
        with self.assertRaises(ValueError): self.inspect(case, grown, grown=False)

    def testAmethystRequiresAllSixCorrectlyFacingClustersAndItsOriginalSource(self):
        case = self.case("amethyst")
        x, y, z = case["point"]
        board = {(x, y, z): self.state("budding_amethyst")}
        self.inspect(case, board, grown=False)
        for side, dx, dy, dz in (("east", 1, 0, 0), ("west", -1, 0, 0), ("up", 0, 1, 0), ("down", 0, -1, 0), ("south", 0, 0, 1), ("north", 0, 0, -1)):
            board[(x + dx, y + dy, z + dz)] = self.state("amethyst_cluster", facing=side)
        self.inspect(case, board)
        for value in (self.state("air"), self.state("small_amethyst_bud", facing="east"), self.state("amethyst_cluster", facing="west")):
            with self.subTest(value=value), self.assertRaises(ValueError): self.inspect(case, {**board, (x + 1, y, z): value})

    def testChorusNeedsNewBranchesAndMatureFlowers(self):
        case = {**self.case("chorus"), "bounds": [510, 286, 16, 510, 288, 16]}
        x, y, z = case["point"]
        original = {(x, y, z): self.state("chorus_flower")}
        self.inspect(case, original, grown=False)
        with self.assertRaises(ValueError): self.inspect(case, original)
        board = {(x, y, z): self.state("chorus_plant"), (x, y + 1, z): self.state("chorus_plant"), (x, y + 2, z): self.state("chorus_flower", age="5")}
        self.inspect(case, board)
        with self.assertRaises(ValueError): self.inspect(case, {**board, (x, y + 2, z): self.state("chorus_flower", age="4")})

    def testAllManagedEditsKeepKnownColumnsAndTheCeilingPrecedesTheSeedBeds(self):
        cases = ecosystem_cases()
        self.assertEqual(len(cases), 20)
        self.assertEqual(cases[0]["id"], "chorus")
        self.assertEqual(len({case["id"] for case in cases}), 20)
        for case in cases:
            x0, y0, z0, x1, y1, z1 = case["bounds"]
            self.assertTrue(496 <= x0 <= x1 <= 527 and 0 <= z0 <= z1 <= 31 and -64 <= y0 <= y1 <= 319)
            for edit in ecosystem_edits(case):
                for point in (edit["lower"], edit["upper"]): self.assertTrue(496 <= point[0] <= 527 and -64 <= point[1] <= 319 and 0 <= point[2] <= 31)
                self.assertTrue(all(0 <= upper - lower < 32 for lower, upper in zip(edit["lower"], edit["upper"])))
                if edit["paint"]: self.assertEqual(edit["lower"], edit["upper"])

    def testHangingPropaguleMustMatureWithoutChangingItsAttachment(self):
        case = self.case("hanging_propagule")
        point = tuple(case["point"])
        original = {point: self.state("mangrove_propagule", age="0", hanging="true")}
        self.inspect(case, original, grown=False)
        with self.assertRaises(ValueError): self.inspect(case, original)
        self.inspect(case, {point: self.state("mangrove_propagule", age="4", hanging="true")})
        with self.assertRaises(ValueError): self.inspect(case, {point: self.state("mangrove_propagule", age="4", hanging="false")})

    def testDripstoneNeedsDownwardGrowthAndCannotUseAnUnrelatedStalagmite(self):
        case = self.case("dripstone")
        x, y, z = case["point"]
        original = {(x, y, z): self.state("pointed_dripstone", vertical_direction="down")}
        self.inspect(case, original, grown=False)
        with self.assertRaises(ValueError): self.inspect(case, original)
        self.inspect(case, {**original, (x, y - 1, z): self.state("pointed_dripstone", vertical_direction="down")})
        with self.assertRaises(ValueError): self.inspect(case, {**original, (x, y - 1, z): self.state("pointed_dripstone", vertical_direction="up")})


if __name__ == "__main__":
    unittest.main()
