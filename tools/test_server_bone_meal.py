import copy
import gzip
import json
from itertools import product
from pathlib import Path
import struct
import tempfile
import unittest
from unittest import mock

from server_bone_meal import (bone_meal_cases, bone_meal_edits, bone_meal_commands, inspect_bone_meal,
                              apply_player_bone_meal, light_predicate, prepare_seed_light)
from probe_plant_soils import paint_batches
from world_contracts import decode, encode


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
        board = {}
        for edit in bone_meal_edits(case):
            lower, upper = edit["lower"], edit["upper"]
            for point in product(*(range(a, b + 1) for a, b in zip(lower, upper))):
                board[point] = self.state(edit["block"].removeprefix("minecraft:"))
        for dy, block in enumerate(case.get("initial", [])):
            board[(x, y + dy, z)] = self.state(block)
        if grown and "stem" in case:
            board.update({tuple(point): self.state(case["stem"].removeprefix("minecraft:")) for point in case["seeds"]})
            for dy in range(4): board[(x, y + dy, z)] = self.state(case["stem"].removeprefix("minecraft:"))
            for dz in range(4): board[(x + 4, y + 4, z + dz)] = self.state(case["crown"].removeprefix("minecraft:"))
        elif grown and "column" in case:
            column = case["column"]
            for offset in range(5):
                board[(x, y + column["step"] * offset, z)] = self.state(column["head" if offset == 4 else "stem"])
        elif grown and "spread" in case:
            if case.get("source_result"):
                board[(x, y, z)] = self.state(case["source_result"])
            board[(x, y + (0 if case.get("minimum") == 2 else 1), z + 1)] = self.state(case["spread"][0])
        elif grown and "fruit" in case:
            board[(x, y, z)] = self.state(case["fruit"] + "_stem[age=7]")
        elif grown:
            for dy, block in enumerate(case["result"]): board[(x, y + dy * case.get("result_step", 1), z)] = self.state(block)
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

    def flower_entities(self, case):
        return {(31, 1): {"Entities": (9, (10, [{"id": (8, "minecraft:item"),
                "Pos": (9, (6, [struct.pack(">d", value + 0.5) for value in case["point"]])),
                "Item": (10, {"id": (8, case["drops"]), "count": (3, 12)})}]))}}

    def inspect(self, case, board=None, terrain=None, grown=True, entities=None):
        board = self.board(case, grown) if board is None else board
        if entities is None and grown and case.get("drops"):
            entities = self.flower_entities(case)
        return inspect_bone_meal([case], lambda point: board.get(point, self.state("air")), self.catalog,
                                 self.terrain(case, count=64 if case["stopped"] else 60) if terrain is None else terrain, grown, entities)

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

    def player_hand(self, case, remaining):
        return {case["id"]: (10, {"complete": (1, 1),
                "before": (10, {"id": (8, "minecraft:bone_meal"), "count": (3, 64)}),
                "after": (10, {"id": (8, "minecraft:bone_meal"), "count": (3, remaining)})})}

    def inspect_player(self, case, hand, version="1.21.1"):
        board = self.board(case)
        x, y, z = case["point"]
        for dx in (-3, -2, -1):
            board.pop((x + dx, y, z), None)
        return inspect_bone_meal([case], lambda point: board.get(point, self.state("air")), self.catalog,
                                 {}, grown=True, player_items=hand, version=version)

    def test_player_growth_requires_the_native_typed_hand_and_actual_item_consumption(self):
        case = self.case("wheat")
        result = self.inspect_player(case, self.player_hand(case, 60))[0]
        self.assertEqual(result["bone_meal_remaining"], 60)
        self.assertEqual(result["clock_ticks"], [])
        self.assertEqual(result["route"], "player")
        with self.assertRaisesRegex(ValueError, "did not consume"):
            self.inspect_player(case, self.player_hand(case, 64))
        with self.assertRaisesRegex(ValueError, "no completed hand record"):
            self.inspect_player(case, {})
        hand = self.player_hand(case, 60)
        hand[case["id"]][1]["after"][1]["count"] = (1, 60)
        with self.assertRaisesRegex(ValueError, "invalid typed remaining count"):
            self.inspect_player(case, hand)

    def test_an_unsupported_player_target_keeps_the_full_stack(self):
        case = self.case("nether_wart")
        self.assertEqual(self.inspect_player(case, self.player_hand(case, 64))[0]["bone_meal_remaining"], 64)
        with self.assertRaisesRegex(ValueError, "Unsupported bone meal input consumed"):
            self.inspect_player(case, self.player_hand(case, 63))

    def test_legacy_player_stack_requires_native_byte_count_for_both_hands(self):
        case = self.case("wheat")
        hand = self.player_hand(case, 60)
        for label in ("before", "after"):
            stack = hand[case["id"]][1][label][1]
            stack["Count"] = (1, stack.pop("count")[1])
        self.assertEqual(self.inspect_player(case, hand, "1.20.4")[0]["bone_meal_remaining"], 60)
        hand[case["id"]][1]["after"][1]["Count"] = (3, 60)
        with self.assertRaisesRegex(ValueError, "invalid typed remaining count"):
            self.inspect_player(case, hand, "1.20.4")

    def test_player_stem_must_face_its_one_fruit_on_either_free_side(self):
        for name in ("melon", "pumpkin"):
            case = next(case for case in bone_meal_cases("bone-meal-plants") if case["id"] == name + "_stem")
            center = x, y, z = tuple(case["point"])
            hand = self.player_hand(case, 60)
            for facing, offset, opposite in (("east", 1, "west"), ("west", -1, "east")):
                board = self.board(case)
                west, east = (x - 1, y, z), (x + 1, y, z)
                board.pop(west)
                board[center] = self.state(f"attached_{name}_stem[facing={facing}]")
                board[x + offset, y, z] = self.state(name)
                def inspect():
                    return inspect_bone_meal([case], lambda point: board.get(point, self.state("air")), self.catalog,
                                             {}, grown=True, player_items=hand)[0]
                self.assertEqual(inspect()["fruit_side"], facing)
                board[center] = self.state(f"attached_{name}_stem[facing={opposite}]")
                with self.assertRaisesRegex(ValueError, "stem/fruit relation"):
                    inspect()
                board[center] = self.state(f"attached_{name}_stem[facing={facing}]")
                board[west] = board[east] = self.state(name)
                with self.assertRaisesRegex(ValueError, "stem/fruit relation"):
                    inspect()

    def test_player_cases_have_no_dispenser_or_clock_that_could_cause_the_observed_growth(self):
        cases = [case for profile in ("bone-meal", "bone-meal-plants", "bone-meal-trees") for case in bone_meal_cases(profile)]
        self.assertEqual(len(cases), 54)
        for case in cases:
            for edit in bone_meal_edits(case, dispenser=False):
                self.assertNotIn(edit["block"].split("[")[0], ("minecraft:observer", "minecraft:dispenser"))
        setup, ready, pulse = bone_meal_commands(cases, dispenser=False)
        self.assertEqual(setup, [])
        self.assertEqual(pulse, [])
        self.assertGreaterEqual(len(ready), 54)

    def test_existing_player_cases_keep_one_teleport_and_three_explicit_bursts(self):
        client = mock.Mock(name="player")
        client.name, client.teleports = "StructuraGrowth", 1
        sequence = 0
        def use(point, count, face):
            nonlocal sequence
            sequence += count
            return {"sent": count, "sequence": sequence, "acknowledged": sequence}
        client.use_on.side_effect = use
        commands = []
        def send(command):
            commands.append(command)
            if command.startswith("tp "):
                client.teleports += 1
        case = self.case("wheat")
        with tempfile.TemporaryDirectory() as directory:
            record = Path(directory) / "player.json"
            apply_player_bone_meal(client, [case], send, mock.Mock(), record)
            self.assertEqual(json.loads(record.read_text())["status"], "passed")
        self.assertEqual(client.use_on.call_args_list, [mock.call(case["point"], count=11, face=1)] * 3)
        self.assertEqual(len([c for c in commands if c.startswith("tp ")]), 1)
        self.assertEqual(sequence, 33)

    def giant_fixture(self, case, grown=True, thin=False, flat=False, decorated=True, vines=True, trunk_height=None):
        x, y, z = case["point"]
        seeds = {tuple(point) for point in case["seeds"]}
        columns = {(point[0], point[2]) for point in case["seeds"]}
        dark_oak = case["stem"] == "minecraft:dark_oak_log"
        height = trunk_height if trunk_height is not None else 6 if dark_oak else case["minimum_trunk_layers"]
        def read(point):
            px, py, pz = point
            if not grown and point in seeds:
                return self.state(case["block"])
            stem_x = px - 1 if dark_oak and py >= y + 3 else px
            if grown and (stem_x, pz) in columns and y <= py < y + height:
                if not thin or py == y or (px, pz) == (x, z):
                    return self.state(case["stem"].removeprefix("minecraft:"))
            crown_y = (y + height,) if flat else range(y + height - 2, y + height + 1)
            if grown and 506 <= px <= 517 and 10 <= pz <= 21 and py in crown_y:
                return self.state(case["crown"].removeprefix("minecraft:"))
            if py == y - 1 and abs(px - x) <= 7 and abs(pz - z) <= 7:
                return self.state("podzol" if grown and decorated and case.get("ground_decoration") else "dirt")
            if grown and vines and case.get("vines") and point == (510, y + 1, 15):
                return self.state("vine[east=true]")
            return self.state("air")
        return read

    def test_giant_inputs_cover_four_clicked_corners_without_losing_a_cross_region_sapling(self):
        for kind in ("spruce", "jungle", "dark-oak"):
            cases = bone_meal_cases("bone-meal-giant-" + kind)
            self.assertEqual({(c["point"][0], c["point"][2]) for c in cases}, {(511, 15), (512, 15), (511, 16), (512, 16)})
            for case in cases:
                self.assertEqual({(p[0] // 16, p[2] // 16) for p in case["seeds"]}, {(31, 0), (32, 0), (31, 1), (32, 1)})
                inspect_bone_meal([case], self.giant_fixture(case, grown=False), self.catalog, {}, player_items={})
                for edit in bone_meal_edits(case, dispenser=False):
                    self.assertTrue(all(b - a < 32 for a, b in zip(edit["lower"], edit["upper"])))

    def test_four_base_logs_and_one_tall_column_cannot_pass_as_a_giant_trunk(self):
        for kind in ("spruce", "jungle", "dark-oak"):
            case = bone_meal_cases("bone-meal-giant-" + kind)[0]
            hand = self.player_hand(case, 60)
            result = inspect_bone_meal([case], self.giant_fixture(case), self.catalog, {}, grown=True, player_items=hand)[0]
            self.assertEqual(result["trunk_layers"], case["minimum_trunk_layers"])
            self.assertEqual(result["trunk_columns"], 4)
            with self.assertRaisesRegex(ValueError, "common 2x2 trunk"):
                inspect_bone_meal([case], self.giant_fixture(case, thin=True), self.catalog, {}, grown=True, player_items=hand)

    def test_dark_oak_requires_a_complete_bent_trunk(self):
        case = bone_meal_cases("bone-meal-giant-dark-oak")[0]
        hand = self.player_hand(case, 60)
        result = inspect_bone_meal([case], self.giant_fixture(case), self.catalog, {}, grown=True, player_items=hand)[0]
        self.assertEqual(result["complete_trunk_layers"], 6)
        with self.assertRaisesRegex(ValueError, "complete 2x2 trunk"):
            inspect_bone_meal([case], self.giant_fixture(case, trunk_height=5), self.catalog, {}, grown=True, player_items=hand)

    def test_giant_trees_require_a_layered_crown_and_their_own_ground_or_vines(self):
        spruce = bone_meal_cases("bone-meal-giant-spruce")[0]
        for fixture, message in [(self.giant_fixture(spruce, flat=True), "layered crown"),
                                 (self.giant_fixture(spruce, decorated=False), "decorate its ground")]:
            with self.assertRaisesRegex(ValueError, message):
                inspect_bone_meal([spruce], fixture, self.catalog, {}, grown=True, player_items=self.player_hand(spruce, 60))
        jungle = bone_meal_cases("bone-meal-giant-jungle")[0]
        with self.assertRaisesRegex(ValueError, "produce vines"):
            inspect_bone_meal([jungle], self.giant_fixture(jungle, vines=False), self.catalog, {}, grown=True, player_items=self.player_hand(jungle, 60))

    def test_a_missing_saved_sapling_fails_before_giant_growth(self):
        case = bone_meal_cases("bone-meal-giant-jungle")[0]
        read = self.giant_fixture(case, grown=False)
        missing = tuple(case["seeds"][-1])
        with self.assertRaisesRegex(ValueError, "Bone meal input changed"):
            inspect_bone_meal([case], lambda p: self.state("air") if p == missing else read(p), self.catalog, {}, player_items={})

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
        case = self.case("nether_wart")
        with self.assertRaises(ValueError): self.inspect(case, terrain=self.terrain(case, count=63))

    def test_dispenser_and_flower_drop_use_the_versioned_count_field_and_tag(self):
        case = next(case for case in bone_meal_cases("bone-meal-plants") if case["id"] == "sunflower")
        board = self.board(case)
        read = lambda point: board.get(point, self.state("air"))
        for version, key, tag, full in (("1.20.4", "Count", 1, "Count:64b"), ("1.20.5", "count", 3, "count:64")):
            terrain = self.terrain(case)
            entities = self.flower_entities(case)
            stack = terrain[(31, 1)]["block_entities"][1][1][0]["Items"][1][1][0]
            drop = entities[(31, 1)]["Entities"][1][1][0]["Item"][1]
            stack.pop("count")
            drop.pop("count")
            stack[key], drop[key] = (tag, 60), (tag, 12)
            result = inspect_bone_meal([case], read, self.catalog, terrain, grown=True, entities=entities, version=version)[0]
            self.assertEqual((result["bone_meal_remaining"], result["flower_drops"]), (60, 12))
            self.assertTrue(any(full in call for call in bone_meal_commands([case], version=version)[1]))
            drop[key] = (3 if tag == 1 else 1, 12)
            with self.assertRaisesRegex(ValueError, "flower drop has an invalid typed count"):
                inspect_bone_meal([case], read, self.catalog, terrain, grown=True, entities=entities, version=version)

    def test_older_seed_light_is_enabled_without_changing_the_world_version(self):
        case = self.case("wheat")
        for version, number, pack_format in (("1.20.4", 3700, 26), ("1.20.5", 3837, 41)):
            with tempfile.TemporaryDirectory() as folder:
                world = Path(folder)
                level = world / "level.dat"
                root = {"Data": (10, {"DataVersion": (3, number), "DataPacks": (10, {"Enabled": (9, (8, ["vanilla"]))})})}
                level.write_bytes(gzip.compress(encode(root)))
                prepare_seed_light(world, version)
                data = decode(gzip.decompress(level.read_bytes()))["Data"][1]
                self.assertEqual(data["DataVersion"], (3, number))
                self.assertEqual(data["DataPacks"][1]["Enabled"][1][1], ["vanilla", "file/structura-bone-meal-light"])
                pack = world / "datapacks/structura-bone-meal-light"
                self.assertEqual(json.loads((pack / "pack.mcmeta").read_text())["pack"]["pack_format"], pack_format)
                self.assertTrue(any(call.endswith("if predicate structura:bone_meal_light")
                                    for call in bone_meal_commands([case], version=version)[1]))

    def test_dark_growth_uses_zero_light_in_each_native_predicate_format(self):
        for version, number, pack_format in (("1.20.4", 3700, 26), ("1.20.5", 3837, 41)):
            with tempfile.TemporaryDirectory() as folder:
                world = Path(folder)
                level = world / "level.dat"
                root = {"Data": (10, {"DataVersion": (3, number), "DataPacks": (10, {"Enabled": (9, (8, ["vanilla"]))})})}
                level.write_bytes(gzip.compress(encode(root)))
                prepare_seed_light(world, version, dark=True)
                data = decode(gzip.decompress(level.read_bytes()))["Data"][1]
                self.assertEqual(data["DataVersion"], (3, number))
                self.assertEqual(data["DataPacks"][1]["Enabled"][1][1], ["vanilla", "file/structura-dark-growth-light"])
                pack = world / "datapacks/structura-dark-growth-light"
                self.assertEqual(json.loads((pack / "pack.mcmeta").read_text())["pack"]["pack_format"], pack_format)
                predicate = json.loads((pack / "data/structura/predicates/dark_growth_light.json").read_text())
                self.assertEqual(predicate["predicate"]["light"]["light"], {"max": 0})
                self.assertEqual(light_predicate(version, dark=True), "structura:dark_growth_light")
        self.assertTrue(light_predicate("1.21.1", dark=True).endswith("{max:0}}}}"))
        self.assertTrue(light_predicate("1.21.1").endswith("{min:9}}}}"))

    def testAdditionalFamiliesHaveValidInputsAndBoundedEdits(self):
        for profile, count in (("bone-meal-plants", 26), ("bone-meal-trees", 9)):
            cases = bone_meal_cases(profile)
            self.assertEqual(len(cases), count)
            self.assertEqual(len({case["id"] for case in cases}), count)
            for case in cases:
                with self.subTest(profile=profile, case=case["id"]):
                    self.inspect(case, grown=False)
                    self.inspect(case)
                    for edit in bone_meal_edits(case):
                        lower, upper = edit["lower"], edit["upper"]
                        self.assertTrue(496 <= lower[0] <= upper[0] <= 527 and 0 <= lower[2] <= upper[2] <= 31)
                        self.assertTrue(-64 <= lower[1] <= upper[1] <= 319)
                        self.assertTrue(all(b - a < 32 for a, b in zip(lower, upper)))
                        self.assertTrue(not edit["paint"] or lower == upper)
                        name, values = self.state(edit["block"].removeprefix("minecraft:"))
                        self.assertEqual(set(dict(values)), set(self.catalog[name]["properties"]))
                        self.assertTrue(all(value in self.catalog[name]["properties"][key] for key, value in values))

    def testColumnsNeedEveryStemTheFinalHeadAndAnIntactLimit(self):
        for case in bone_meal_cases("bone-meal-plants"):
            if "column" not in case: continue
            x, y, z = case["point"]
            for offset in (0, 2, 4, 5):
                board = self.board(case)
                board[(x, y + offset * case["column"]["step"], z)] = self.state("air")
                with self.subTest(case=case["id"], offset=offset), self.assertRaises(ValueError): self.inspect(case, board)

    def testSpreadMustCreateNewBlocksAndPreserveTheSource(self):
        for case in bone_meal_cases("bone-meal-plants"):
            if "spread" not in case: continue
            with self.subTest(case=case["id"]), self.assertRaises(ValueError): self.inspect(case, self.board(case, grown=False))
            board = self.board(case)
            board[tuple(case["point"])] = self.state("air")
            with self.assertRaises(ValueError): self.inspect(case, board)

    def testMatureStemsOnlyAttachTowardTheMatchingFruit(self):
        for case in bone_meal_cases("bone-meal-plants"):
            if "fruit" not in case: continue
            x, y, z = case["point"]
            board = self.board(case)
            board[(x, y, z)] = self.state("attached_" + case["fruit"] + "_stem[facing=east]")
            with self.assertRaises(ValueError): self.inspect(case, board)
            board[(x + 1, y, z)] = self.state(case["fruit"])
            self.inspect(case, board)
            board[(x, y, z)] = self.state("attached_" + case["fruit"] + "_stem[facing=west]")
            with self.assertRaises(ValueError): self.inspect(case, board)

    def testFlowerDuplicationNeedsLocalTypedItemDropsAndBothOriginalHalves(self):
        for case in bone_meal_cases("bone-meal-plants"):
            if "drops" not in case: continue
            self.assertEqual(self.inspect(case)[0]["flower_drops"], 12)
            with self.assertRaises(ValueError): self.inspect(case, entities={})
            for field, value in (("count", (1, 12)), ("count", (3, 0)), ("id", (8, "minecraft:stone"))):
                entities = self.flower_entities(case)
                entities[(31, 1)]["Entities"][1][1][0]["Item"][1][field] = value
                with self.subTest(case=case["id"], field=field), self.assertRaises(ValueError): self.inspect(case, entities=entities)
            entities = self.flower_entities(case)
            entities[(31, 1)]["Entities"][1][1][0]["Pos"] = (9, (6, [struct.pack(">d", value + 50) for value in case["point"]]))
            with self.assertRaises(ValueError): self.inspect(case, entities=entities)
            board = self.board(case)
            x, y, z = case["point"]
            board[(x, y + 1, z)] = self.state("air")
            with self.assertRaises(ValueError): self.inspect(case, board)

    def testRootedTreesCanRaiseTheirTrunkButCannotLeaveAnUnchangedSapling(self):
        for case in bone_meal_cases("bone-meal-trees"):
            if case["stem_at_seed"]: continue
            board = self.board(case)
            x, y, z = case["point"]
            board[(x, y + 4, z)] = self.state(case["stem"].removeprefix("minecraft:"))
            board[tuple(case["point"])] = self.state("air")
            self.inspect(case, board)
            board[tuple(case["point"])] = self.state(case["block"])
            with self.assertRaises(ValueError): self.inspect(case, board)

    def testMangroveRootsHaveGroundBeyondTheNarrowSaplingPlatform(self):
        case = next(case for case in bone_meal_cases("bone-meal-trees") if case["id"] == "mangrove")
        board = self.board(case, grown=False)
        x, y, z = case["point"]
        for dx, dz in product((-4, 4), repeat=2):
            self.assertEqual(board[(x + dx, y - 1, z + dz)], self.state("dirt"))


if __name__ == "__main__":
    unittest.main()
