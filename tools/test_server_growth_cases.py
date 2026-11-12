import json
from pathlib import Path
import unittest

from server_growth_cases import growth_cases, growth_edits, inspect_growth


class ServerGrowthCasesTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = json.loads((Path(__file__).resolve().parent.parent / "Modules/Engine/Formats/Sources/BlockStates.json").read_text())["blocks"]

    def state(self, name, **properties):
        name = "minecraft:" + name
        values = {**self.catalog[name]["defaults"], **properties}
        return name, tuple(sorted(values.items()))

    def case(self, block):
        return next(case for case in growth_cases() if case["block"] == block)

    def inspect(self, case, board, grown=True):
        return inspect_growth([case], lambda point: board.get(point, self.state("air")), self.catalog, grown)

    def testGrownKelpRequiresNewBodyHeadAgeAndValidProperties(self):
        case = self.case("kelp[age=0]")
        x, y, z = case["point"]
        board = {(x, y, z): self.state("kelp_plant"), (x, y + 1, z): self.state("kelp_plant"),
                 (x, y + 2, z): self.state("kelp", age="2"), (x, y + 3, z): self.state("stone")}
        self.assertEqual(len(self.inspect(case, board)), 4)
        for point, invalid in [((x, y + 1, z), self.state("water")),
                               ((x, y + 2, z), self.state("kelp", age="0")),
                               ((x, y + 2, z), self.state("kelp", age="26"))]:
            with self.subTest(point=point, invalid=invalid), self.assertRaises(ValueError):
                self.inspect(case, {**board, point: invalid})
        with self.assertRaises(ValueError):
            self.inspect(case, {(x, y, z): self.state("kelp", age="0")})

    def testInitialReadbackRejectsAlreadyMatureInput(self):
        case = self.case("cocoa[age=0,facing=east]")
        point = tuple(case["point"])
        self.assertEqual(len(self.inspect(case, {point: self.state("cocoa", facing="east")}, grown=False)), 1)
        with self.assertRaises(ValueError):
            self.inspect(case, {point: self.state("cocoa", age="2", facing="east")}, grown=False)

    def testFruitMustMatchTheAttachedStemDirectionAndBeUnique(self):
        case = self.case("melon_stem[age=0]")
        x, y, z = case["point"]
        board = {(x, y, z): self.state("attached_melon_stem", facing="east"), (x + 1, y, z): self.state("melon")}
        self.assertEqual(len(self.inspect(case, board)), 5)
        for point, invalid in [((x, y, z), self.state("melon_stem", age="7")),
                               ((x, y, z), self.state("attached_melon_stem", facing="west")),
                               ((x + 1, y, z), self.state("pumpkin")),
                               ((x, y, z + 1), self.state("melon"))]:
            with self.subTest(point=point, invalid=invalid), self.assertRaises(ValueError):
                self.inspect(case, {**board, point: invalid})

    def testExplicitStoppedHeadsAndTheirEmptyGrowthSpaceArePreserved(self):
        for case in growth_cases():
            if not case.get("stopped"):
                continue
            name, _, raw = case["block"].partition("[")
            properties = dict(value.split("=") for value in raw.rstrip("]").split(","))
            x, y, z = case["point"]
            direction = case["direction"]
            board = {(x, y, z): self.state(name, **properties)}
            if name == "kelp":
                board.update({(x, y + offset, z): self.state("water") for offset in (1, 2)})
            with self.subTest(block=case["block"]):
                self.assertEqual(len(self.inspect(case, board)), 3)
                with self.assertRaises(ValueError):
                    self.inspect(case, {**board, (x, y + direction, z): self.state(case.get("body", name))})

    def testScenarioEditsAndGrowthStayWithinTheFourKnownColumns(self):
        cases = growth_cases()
        self.assertEqual(len(cases), 15)
        self.assertEqual(sum(bool(case.get("stopped")) for case in cases), 5)
        self.assertEqual(len({tuple(case["point"]) for case in cases}), 15)
        for case in cases:
            for edit in growth_edits(case):
                for point in (edit["lower"], edit["upper"]):
                    self.assertTrue(496 <= point[0] <= 527 and 0 <= point[2] <= 31)
                    self.assertTrue(109 <= point[1] <= 115)
            self.assertTrue(growth_edits(case)[-1]["paint"])


if __name__ == "__main__":
    unittest.main()
