import copy
import gzip
import hashlib
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest import mock
import zipfile

import server_oracle as oracle
import server_semantics
import server_plants
import server_sequence
import server_fluid_interactions
import server_fluid_timing
import server_material_replace
import server_saved_light
from world_contracts import decode, encode


FAKE = '''import sys
print("Starting minecraft server version 1.21.1", flush=True)
print("Done (0.1s)! For help, type help", flush=True)
clock = 100
for line in sys.stdin:
    value = line.strip()
    if " run say " in value:
        print("[Server] " + value.split(" run say ", 1)[1], flush=True)
    elif value.startswith("say "):
        print("[Server] " + value[4:], flush=True)
    elif value == "time query gametime":
        print("[Server thread/INFO]: The time is " + str(clock), flush=True)
    elif value.startswith("tick sprint "):
        clock += int(value.split()[2][:-1])
        print("[Server thread/INFO]: Sprint completed with 2000 ticks per second, or 0.5 ms per tick", flush=True)
    elif value.startswith("tick step "):
        clock += int(value.split()[2][:-1])
        print("[Server thread/INFO]: Stepping " + value.split()[2][:-1] + " tick(s)", flush=True)
    elif value == "stop":
        break
'''


class ServerOracleTests(unittest.TestCase):
    def test_plant_corpus_waits_for_loaded_columns_and_keeps_each_edit_and_seed_bounded(self):
        load, seed, _ = server_plants.console("create")
        self.assertEqual(server_plants.preparation(load, "overworld")[0], load)
        self.assertEqual(len(server_plants.preparation(load, "overworld")[1]), 4)
        self.assertLessEqual(len(server_plants.EDITS), 128)
        for item in server_plants.EDITS:
            for x, y, z in [item["lower"], item["upper"]]:
                self.assertIn([x // 16, z // 16], server_plants.SCENARIO["columns"])
                self.assertTrue(61 <= y <= 83)
        for command in seed:
            words = command.split()
            if words[0] == "fill":
                values = [int(value) for value in words[1:7]]
                self.assertLessEqual(math.prod(values[axis + 3] - values[axis] + 1 for axis in range(3)), 32768)

    def test_missing_plant_cannot_pass_the_independent_saved_state_gate(self):
        with mock.patch.object(server_plants, "roots", return_value={}), \
             mock.patch.object(server_plants, "block_state", return_value=("minecraft:air", ())):
            with self.assertRaisesRegex(ValueError, "Plant/support state differs before ticking"):
                server_plants.verify_before_ticks(self.root)

    def test_corpus_requires_its_native_world_and_all_four_chunk_versions(self):
        columns = [tuple(column) for column in server_plants.SCENARIO["columns"]]
        metadata = self.root / "level.dat"
        for version, number in (("1.20.4", 3700), ("1.20.5", 3837), ("1.21.1", 3955)):
            metadata.write_bytes(gzip.compress(encode({"Data": (10, {"DataVersion": (3, number)})})))
            terrain = {column: {"DataVersion": (3, number)} for column in columns}
            with mock.patch.object(server_sequence, "roots", return_value=terrain):
                self.assertEqual(server_sequence.verify_version(self.root, version, columns), {"data_version": number, "columns": 4})
                terrain[columns[-1]]["DataVersion"] = (3, number + 1)
                with self.assertRaisesRegex(ValueError, "Every corpus column"):
                    server_sequence.verify_version(self.root, version, columns)
                del terrain[columns[-1]]
                with self.assertRaisesRegex(ValueError, "Every corpus column"):
                    server_sequence.verify_version(self.root, version, columns)
        with mock.patch.object(server_sequence, "roots") as read_regions:
            with self.assertRaisesRegex(ValueError, "level.dat must use DataVersion 3700"):
                server_sequence.verify_version(self.root, "1.20.4", columns)
            read_regions.assert_not_called()

    def test_sequence_dry_run_uses_versioned_chest_commands_and_waits_for_all_columns(self):
        command = [sys.executable, str(oracle.ROOT / "tools/server-check.py"), "create", "--sequence",
                   "--server-jar", str(self.root / "missing.jar"), "--eula-file", str(self.root / "missing-eula.txt"),
                   "--oracle", str(self.root / "missing-oracle"), "--dry-run", "--version"]
        for version, item, count in [("1.20.4", "minecraft:stone{", "Count:3b"),
                                     ("1.20.5", "minecraft:stone[minecraft:custom_data={", "count:3"),
                                     ("1.21.1", "minecraft:stone[minecraft:custom_data={", "count:3")]:
            result = subprocess.run(command + [version], capture_output=True, text=True, check=True)
            plan = json.loads(result.stdout)
            self.assertEqual(plan["preparation_conditions"], [
                "execute if loaded 496 64 0", "execute if loaded 512 64 0",
                "execute if loaded 496 64 16", "execute if loaded 512 64 16"])
            self.assertTrue(any(value.startswith("item replace block 510 64 2 container.0 with " + item)
                                for value in plan["console"]))
            self.assertIn('execute if data block 510 64 2 Items[{id:"minecraft:stone",' + count + "}]", plan["console"])
        result = subprocess.run(command + ["1.20.1"], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("The twenty-edit sequence requires Java", result.stderr)
        self.assertEqual(list(self.root.iterdir()), [])

    def test_sequence_chest_reader_rejects_widened_count_and_preexisting_typed_payload_loss(self):
        world = oracle.ROOT / "fixtures/vanilla-server/1.21.1-r3"
        terrain = server_sequence.roots(world, "region")
        original = next(node for node in terrain[(31, 0)]["block_entities"][1][1] if node["id"] == (8, "minecraft:chest"))
        modern_item = original["Items"][1][1][0]
        legacy = copy.deepcopy(original)
        legacy_item = legacy["Items"][1][1][0]
        del legacy_item["count"]
        legacy_item["Count"] = (1, 3)
        legacy_item["tag"] = legacy_item.pop("components")[1]["minecraft:custom_data"]
        for version, source, original_item, count, tag, custom in [
            ("1.20.4", legacy, legacy_item, "Count", 1, legacy_item["tag"]),
            ("1.20.5", original, modern_item, "count", 3, modern_item["components"][1]["minecraft:custom_data"]),
        ]:
            with self.subTest(version=version):
                saved = copy.deepcopy(source)
                saved_item = saved["Items"][1][1][0]
                saved_item[count] = (tag, 9)
                proof = server_sequence.verify_chest(source, saved, version)
                self.assertEqual(proof["inventory_count_tag"], tag)
                self.assertEqual(proof["typed_custom_data_tags"], list(range(1, 13)))
                self.assertEqual(original_item[count], (tag, 3))
                saved_item[count] = (4, 9)
                with self.assertRaisesRegex(ValueError, "beyond the native count change"):
                    server_sequence.verify_chest(source, saved, version)
                custom[1]["list"][1][1][0]["value"] = (3, 1)
                saved = copy.deepcopy(source)
                saved["Items"][1][1][0][count] = (tag, 9)
                with self.assertRaisesRegex(ValueError, "seeded NBT types or values"):
                    server_sequence.verify_chest(source, saved, version)

    def test_reference_server_warning_cannot_be_a_passed_oracle(self):
        source = self.root / "source"
        source.mkdir()
        (source / "level.dat").write_bytes(b"mock world")
        before = oracle.inventory(source)
        run = self.root / "run"
        run.mkdir()
        jar = self.root / "mock-server.jar"
        jar.write_bytes(b"mock jar")
        eula = self.root / "mock-eula.txt"
        eula.write_text("eula=true\n")
        fake = self.root / "server.py"
        fake.write_text('''from pathlib import Path
warning = "[Server thread/WARN] A new reference-only warning" if Path("started").exists() else ""
Path("started").touch()
Path("logs").mkdir(exist_ok=True)
Path("logs/latest.log").write_text(warning)
if warning:
    print(warning, flush=True)
''' + FAKE)
        args = oracle.parser().parse_args([
            "check", "--semantics", "--version", "1.21.1", "--world", str(source), "--server-jar", str(jar),
            "--eula-file", str(eula), "--oracle", str(self.root / "structura-world-oracle"), "--run-directory", str(run), "--timeout", "3"])
        with mock.patch.object(oracle, "validate_server"), mock.patch.object(oracle, "server_command", return_value=[sys.executable, "-B", str(fake)]), \
             mock.patch.object(oracle.subprocess, "run"), mock.patch.object(server_semantics, "verify_before_ticks", return_value={"fluid_states_checked": 0}), \
             mock.patch.object(server_semantics, "compare", return_value={"blocks_checked": 0}), \
             mock.patch.object(oracle, "slim_world", side_effect=lambda src, dst, columns, **kwargs: oracle.shutil.copytree(src, dst)):
            result = oracle.execute(args)
        reference = json.loads((run / "reference-server.json").read_text())
        self.assertEqual(reference["status"], "inconclusive")
        self.assertEqual(oracle.inventory(source), before)
        self.assertEqual(result, 2, "A reference-only warning must not become a passed oracle")
        report = json.loads((run / "oracle.json").read_text())
        self.assertEqual(report["status"], "inconclusive")
        self.assertEqual(report["unclassified_warnings"], ["[Server thread/WARN] A new reference-only warning"])

    def test_fluid_reference_builds_isolated_trays_and_keeps_native_plant_halves(self):
        commands = server_semantics.reference_commands()
        expected = [
            "fill 500 52 4 504 55 8 minecraft:stone", "fill 501 53 5 503 55 7 minecraft:air",
            "setblock 502 53 6 minecraft:lava[level=0]", "setblock 508 53 6 minecraft:water[level=3]",
            "setblock 514 53 6 minecraft:lava[level=4]", "setblock 511 26 3 minecraft:tall_seagrass[half=upper]",
            "setblock 511 31 5 minecraft:pitcher_crop[age=4,half=upper]",
        ]
        for command in expected:
            self.assertIn(command, commands)
        for item in server_semantics.EDITS:
            for x, y, z in [item["lower"], item["upper"]]:
                self.assertIn([x // 16, z // 16], server_semantics.SCENARIO["columns"])
                self.assertTrue(500 <= x <= 516 and 20 <= y <= 115 and 2 <= z <= 21)
        cases = server_semantics.FLUID_CASES
        self.assertEqual(len(cases), 32)
        self.assertEqual({block for x, y, z, block in cases},
                         {f"{kind}[level={level}]" for kind in ("water", "lava") for level in range(16)})
        for index, (x, y, z, _) in enumerate(cases):
            for ox, oy, oz, _ in cases[index + 1:]:
                self.assertTrue(x + 4 < ox or ox + 4 < x or y + 3 < oy or oy + 3 < y or z + 4 < oz or oz + 4 < z)
        _, _, conditions = server_semantics.console("check")
        self.assertEqual(len(conditions), 34)
        self.assertIn("execute if block 510 33 7 minecraft:water", conditions)
        self.assertIn("execute if block 501 53 5 minecraft:lava", conditions)
        self.assertIn("execute if block 508 53 6 minecraft:air", conditions)
        self.assertIn("execute if block 514 53 6 minecraft:air", conditions)
        self.assertEqual(server_semantics.console("create")[2], ["execute if block 510 64 4 minecraft:stone"])

    def test_semantics_dimensions_scope_every_command_and_bound_the_enclosure(self):
        for dimension in ["nether", "end"]:
            prefix = "execute in " + server_semantics.DIMENSIONS[dimension][0] + " run "
            load, seed, conditions = server_semantics.console("create", dimension)
            self.assertTrue(all(value.startswith(prefix) for value in load + seed + conditions))
            self.assertTrue(all(value.startswith(prefix) for value in server_semantics.reference_commands(dimension)))
            self.assertIn(prefix + "fill 496 0 0 496 127 31 minecraft:stone", seed)
            self.assertIn(prefix + "fill 497 97 1 526 126 30 minecraft:air", seed)
            self.assertIn(prefix + "setblock 511 28 5 minecraft:glowstone", seed)
            for value in seed:
                command = value.removeprefix(prefix).split()
                if command[0] == "fill":
                    points = [int(v) for v in command[1:7]]
                    lengths = [points[axis + 3] - points[axis] + 1 for axis in range(3)]
                    self.assertLessEqual(lengths[0] * lengths[1] * lengths[2], 32768)
            preparation = server_semantics.preparation(load, dimension)
            self.assertEqual(preparation[0], load)
            self.assertEqual(len(preparation[1]), 4)
            self.assertIn(prefix + "execute if loaded 496 64 0", preparation[1])
        self.assertIsNone(server_semantics.preparation([], "overworld"))

    def test_slim_dimensions_keep_their_terrain_path_and_shared_world_metadata(self):
        for dimension in ["nether", "end"]:
            source = self.root / (dimension + "-source")
            source.mkdir()
            (source / "level.dat").write_bytes(b"level")
            terrain = server_semantics.dimension_storage(source, dimension) / "region"
            terrain.mkdir(parents=True)
            payload = self.region([((0, 0), b"first", False), ((1, 0), b"second", False)])
            (terrain / "r.0.0.mca").write_bytes(payload)
            before = oracle.inventory(source)
            output = self.root / (dimension + "-output")
            files = oracle.slim_world(source, output, [[0, 0], [1, 0]], dimension=dimension)
            self.assertIn(server_semantics.DIMENSIONS[dimension][1] + "/region/r.0.0.mca", files)
            self.assertFalse((output / "region").exists())
            self.assertEqual((output / "level.dat").read_bytes(), b"level")
            self.assertEqual(oracle.inventory(source), before)

    def test_preparation_confirms_loaded_chunks_before_world_mutation(self):
        fake = self.root / "server.py"
        fake.write_text(FAKE)
        record = self.root / "server.json"
        mutation = "setblock 0 64 0 minecraft:stone"
        oracle.serve([sys.executable, str(fake)], self.root, [mutation], [], "1.21.1", 3, record,
                     preparation=(["forceload add 0 0 0 0"], ["execute if loaded 0 64 0"]))
        result = json.loads(record.read_text())
        self.assertEqual(result["exit_code"], 0)
        self.assertEqual(len(result["preparation_conditions"]), 1)
        self.assertLess(next(index for index, value in enumerate(result["commands"]) if value.startswith("execute if loaded")),
                        result["commands"].index(mutation))

    def test_dimension_dry_runs_scope_commands_and_require_semantics(self):
        command = [sys.executable, str(oracle.ROOT / "tools/server-check.py"), "create", "--version", "1.21.1",
                   "--server-jar", str(self.root / "missing.jar"), "--eula-file", str(self.root / "missing-eula.txt"),
                   "--oracle", str(self.root / "missing-oracle"), "--dry-run"]
        for dimension in ["nether", "end"]:
            result = subprocess.run(command + ["--semantics", "--dimension", dimension], capture_output=True, text=True, check=True)
            plan = json.loads(result.stdout)
            self.assertEqual(plan["dimension"], dimension)
            self.assertEqual(len(plan["preparation_conditions"]), 4)
            self.assertTrue(all(value.startswith("execute in ") for value in plan["console"] if "setblock" in value))
            refused = subprocess.run(command + ["--dimension", dimension], capture_output=True, text=True)
            self.assertNotEqual(refused.returncode, 0)
            self.assertIn("requires --semantics", refused.stderr)
        self.assertEqual(list(self.root.iterdir()), [])

    def testFluidPreTickCheckRejectsTheUneditedVanillaInput(self):
        world = Path(__file__).resolve().parents[1] / "fixtures/vanilla-server/1.21.1-semantics"
        with self.assertRaisesRegex(ValueError, "Saved fluid differs before ticking"):
            server_semantics.verify_before_ticks(world)

    def test_material_replace_has_full_sections_and_a_distinct_bounded_cell_mask(self):
        plan = server_material_replace.SCENARIO
        expected = {case.point for case in server_material_replace.CASES if case.point[2] >= 16}
        whole = [edit for edit in plan["edits"] if "cells" not in edit]
        masked = [edit for edit in plan["edits"] if "cells" in edit]
        self.assertEqual(len(whole), 8)
        self.assertEqual(len(masked), len(whole))
        self.assertTrue(all(edit["lower"] == [496, 64, 0] and edit["upper"] == [527, 79, 15] for edit in whole))
        self.assertEqual({tuple(point) for edit in masked for point in edit["cells"]}, expected)
        self.assertEqual(sum(len(edit["cells"]) for edit in masked), len(expected))
        self.assertFalse(expected & set(server_material_replace.CONTROLS))

    def test_material_replace_dry_run_uses_native_banner_and_shulker_formats(self):
        command = [sys.executable, str(oracle.ROOT / "tools/server-check.py"), "create", "--material-replace",
                   "--server-jar", str(self.root / "missing.jar"), "--eula-file", str(self.root / "missing-eula.txt"),
                   "--oracle", str(self.root / "missing-oracle"), "--dry-run", "--version"]
        for version, pattern, item in (("1.20.4", "{Patterns:", "minecraft:diamond{"),
                                       ("1.20.5", "{patterns:", "minecraft:diamond[minecraft:custom_data={"),
                                       ("1.21.1", "{patterns:", "minecraft:diamond[minecraft:custom_data={")):
            result = subprocess.run(command + [version], text=True, capture_output=True, check=True)
            plan = json.loads(result.stdout)
            self.assertEqual(len(plan["preparation_conditions"]), 4)
            self.assertTrue(any("minecraft:white_banner[rotation=11]" + pattern in line for line in plan["console"]))
            self.assertTrue(any("container.5 with " + item in line for line in plan["console"]))
        rejected = subprocess.run(command + ["1.21.1", "--sequence"], text=True, capture_output=True)
        self.assertNotEqual(rejected.returncode, 0)
        self.assertIn("Material Replace requires Overworld", rejected.stderr)
        self.assertEqual(list(self.root.iterdir()), [])

    def test_saved_light_waits_for_the_first_side_before_requesting_the_pair(self):
        for east_first, primary, secondary in ((False, 496, 512), (True, 512, 496)):
            events = []
            server_saved_light.interaction("check", east_first)(
                lambda command: events.append(("send", command)),
                lambda conditions, *args: events.append(("confirm", conditions)))
            isolated = ("confirm", [f"execute if loaded {primary} 65 0 unless loaded {secondary} 65 0"])
            both = ("send", "forceload add 496 0 559 31")
            self.assertIn(isolated, events)
            self.assertLess(events.index(("send", f"forceload add {primary} 0")), events.index(isolated))
            self.assertLess(events.index(isolated), events.index(both))
            self.assertTrue(all(not command.startswith(("setblock", "fill")) for kind, command in events if kind == "send"))

    def test_saved_light_reader_checks_array_presence_type_and_both_nibbles(self):
        layer = bytearray(2048)
        layer[0] = 0x7e
        zero = (7, [0] * 2048)
        chunks = {address: {"isLightOn": (1, 1), "sections": (9, (10, [{"Y": (1, 4), "SkyLight": zero}]))}
                  for address in server_saved_light.COLUMNS}
        column = chunks[server_saved_light.WEST]
        column["sections"][1][1][0]["BlockLight"] = (7, layer)
        self.assertEqual([server_saved_light.sample(chunks, (x, 64, 0), "BlockLight") for x in (496, 497)], [14, 7])
        self.assertEqual(server_saved_light.compare_arrays(chunks, chunks)["arrays_compared"], 5)
        other = copy.deepcopy(chunks)
        other[server_saved_light.EAST]["sections"][1][1][0]["BlockLight"] = zero
        equivalent = server_saved_light.compare_arrays(chunks, other)
        self.assertEqual(equivalent["equivalent_zero_encodings"], 1)
        self.assertEqual(equivalent["light_sha256"], server_saved_light.compare_arrays(chunks, chunks)["light_sha256"])
        del other[server_saved_light.EAST]["sections"][1][1][0]["SkyLight"]
        with self.assertRaisesRegex(ValueError, "Saved light differs.*SkyLight"):
            server_saved_light.compare_arrays(chunks, other)
        column["sections"][1][1][0]["BlockLight"] = (11, [0] * 2048)
        with self.assertRaisesRegex(ValueError, "2048-byte"):
            server_saved_light.compare_arrays(chunks, chunks)

    def test_mixed_fluid_dry_run_is_bounded_and_rejects_other_profiles_without_writing(self):
        command = [sys.executable, str(oracle.ROOT / "tools/server-check.py"), "create", "--version", "1.21.1",
                   "--server-jar", str(self.root / "missing.jar"), "--eula-file", str(self.root / "missing-eula.txt"),
                   "--oracle", str(self.root / "missing-oracle"), "--fluid-interactions", "--dry-run"]
        plan = json.loads(subprocess.run(command, capture_output=True, text=True, check=True).stdout)
        self.assertLessEqual(len(plan["scenario"]["edits"]), 128)
        self.assertEqual(len(plan["preparation_conditions"]), 4)
        for item in plan["scenario"]["edits"]:
            self.assertTrue(all(b - a < 32 for a, b in zip(item["lower"], item["upper"])))
            self.assertIn([item["lower"][0] // 16, item["lower"][2] // 16], plan["scenario"]["columns"])
        for flags in [["--plants"], ["--semantics"], ["--sequence"], ["--dimension", "nether"], ["--version", "1.20.1"]]:
            result = subprocess.run(command + flags, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("mixed-fluid comparison requires Overworld", result.stderr)
        self.assertEqual(list(self.root.iterdir()), [])

    def test_mixed_fluid_reference_rejects_two_identical_unedited_worlds(self):
        with mock.patch.object(server_fluid_interactions, "roots", return_value={}), \
             mock.patch.object(server_fluid_interactions, "block_state", return_value=("minecraft:air", ())):
            with self.assertRaisesRegex(ValueError, "vanilla mixed-fluid control"):
                server_fluid_interactions.compare(self.root, self.root)

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)

    def region(self, records):
        data = bytearray(8192)
        sector = 2
        for (x, z), payload, external in records:
            index = (x % 32 + 32 * (z % 32)) * 4
            record = struct.pack(">I", len(payload) + 1) + bytes([130 if external else 2]) + payload
            count = (len(record) + 4095) // 4096
            data[index:index + 4] = ((sector << 8) | count).to_bytes(4, "big")
            data[4096 + index:4100 + index] = struct.pack(">I", 123 + x)
            data.extend(record + bytes(count * 4096 - len(record)))
            sector += count
        return bytes(data)

    def test_slim_corpus_keeps_exact_payloads_external_chunks_and_selected_timestamps(self):
        source = self.root / "source"
        (source / "region").mkdir(parents=True)
        (source / "level.dat").write_bytes(gzip.compress(b"real level bytes"))
        first, neighbor = b"unchanged chosen payload", b"not in corpus"
        file = source / "region/r.0.0.mca"
        file.write_bytes(self.region([((0, 0), first, False), ((1, 0), b"", True), ((2, 0), neighbor, False)]))
        (source / "region/c.1.0.mcc").write_bytes(b"unchanged external payload")
        pack = source / "datapacks/local/data/example/dimension_type"
        pack.mkdir(parents=True)
        (pack / "terrain.json").write_text('{"min_y":-64,"height":384}')
        (source / "datapacks/local/pack.mcmeta").write_text('{"pack":{"pack_format":48,"description":"Local"}}')
        before = oracle.inventory(source)
        output = self.root / "corpus"
        oracle.slim_world(source, output, [[0, 0], [1, 0]])
        data = (output / "region/r.0.0.mca").read_bytes()
        self.assertEqual(data[8192 + 5:8192 + 5 + len(first)], first)
        self.assertEqual(data[8:12], bytes(4))
        self.assertEqual(data[4096:4104], file.read_bytes()[4096:4104])
        self.assertEqual((output / "region/c.1.0.mcc").read_bytes(), b"unchanged external payload")
        self.assertEqual(oracle.inventory(output / "datapacks"), oracle.inventory(source / "datapacks"))
        self.assertEqual(oracle.inventory(source), before)
        with self.assertRaisesRegex(ValueError, "new directory"):
            oracle.slim_world(source, output, [[0, 0]])

    def test_slim_datapacks_refuse_linked_roots_members_and_oversized_inputs(self):
        for mode in ("root", "member", "size"):
            with self.subTest(mode=mode):
                source = self.root / mode
                (source / "region").mkdir(parents=True)
                (source / "level.dat").write_bytes(b"level")
                (source / "region/r.0.0.mca").write_bytes(self.region([((0, 0), b"chunk", False)]))
                external = self.root / (mode + "-pack")
                external.mkdir()
                (external / "pack.mcmeta").write_text("keep")
                packs = source / "datapacks"
                if mode == "root":
                    packs.symlink_to(external, target_is_directory=True)
                    reason = "regular directory"
                else:
                    packs.mkdir()
                    if mode == "member":
                        (packs / "linked").symlink_to(external / "pack.mcmeta")
                        reason = "regular files"
                    else:
                        (packs / "large.zip").write_bytes(bytes(20_000))
                        reason = "byte limit"
                with self.assertRaisesRegex(ValueError, reason):
                    oracle.slim_world(source, self.root / (mode + "-output"), [[0, 0]], limit=16_384)
                self.assertEqual((external / "pack.mcmeta").read_text(), "keep")

    def test_truncated_or_missing_required_terrain_cannot_become_a_corpus(self):
        source = self.root / "source"
        (source / "region").mkdir(parents=True)
        (source / "level.dat").write_bytes(b"level")
        (source / "region/r.0.0.mca").write_bytes(bytes(8192))
        with self.assertRaisesRegex(ValueError, "missing requested"):
            oracle.slim_world(source, self.root / "missing", [[0, 0]])
        (source / "region/r.0.0.mca").write_bytes(b"short")
        with self.assertRaisesRegex(ValueError, "Truncated region"):
            oracle.slim_world(source, self.root / "truncated", [[0, 0]])

    def test_existing_eula_is_read_only_and_requires_unambiguous_acceptance(self):
        file = self.root / "eula.txt"
        for content in ("eula=false", "", "eula=true\neula=false", "eula=true\neula=true"):
            file.write_text(content)
            with self.assertRaisesRegex(ValueError, "existing eula"):
                oracle.accepted_eula(file)
            self.assertEqual(file.read_text(), content)
        file.write_text("# accepted by the user\neula=true\n")
        before = file.read_bytes()
        oracle.accepted_eula(file)
        self.assertEqual(file.read_bytes(), before)

    def test_regular_copy_inventory_refuses_links_and_excessive_inputs(self):
        source = self.root / "world"
        source.mkdir()
        (source / "level.dat").write_bytes(b"abc")
        with self.assertRaisesRegex(ValueError, "byte limit"):
            oracle.inventory(source, 2)
        (source / "linked").symlink_to(source / "level.dat")
        with self.assertRaisesRegex(ValueError, "regular files"):
            oracle.inventory(source)

    def test_client_installer_and_wrong_version_jars_are_refused_before_launch(self):
        file = self.root / "server.jar"
        for main, version, accepted in [("net.minecraft.client.main.Main", "1.21.1", False),
                                         ("net.minecraftforge.installer.SimpleInstaller", "1.21.1", False),
                                         ("net.minecraft.bundler.Main", "1.20.1", False),
                                         ("net.minecraft.bundler.Main", "1.21.1", True)]:
            with zipfile.ZipFile(file, "w") as jar:
                jar.writestr("META-INF/MANIFEST.MF", "Manifest-Version: 1.0\r\nMain-Class: " + main + "\r\n")
                jar.writestr("META-INF/versions.list", "sha256\t" + version + "\tserver.jar\n")
            if accepted:
                oracle.validate_server(file, "1.21.1")
            else:
                with self.assertRaises(ValueError):
                    oracle.validate_server(file, "1.21.1")

    def installed_client(self):
        directory = self.root / "minecraft/versions/1.21.1"
        directory.mkdir(parents=True)
        client = directory / "1.21.1.jar"
        with zipfile.ZipFile(client, "w") as jar:
            jar.writestr("version.json", json.dumps({"id": "1.21.1"}))
            jar.writestr("net/minecraft/server/Main.class", b"local class")
        library = self.root / "minecraft/libraries/example/library.jar"
        library.parent.mkdir(parents=True)
        library.write_bytes(b"local library")
        def artifact(file):
            return {"size": file.stat().st_size, "sha1": hashlib.sha1(file.read_bytes()).hexdigest()}
        dependency = {"path": "example/library.jar", **artifact(library)}
        manifest = {"id": "1.21.1", "downloads": {"client": artifact(client)}, "libraries": [
            {"name": "example:library:1", "downloads": {"artifact": dependency}},
            {"name": "example:library:1:natives-linux", "downloads": {"artifact": {"path": "absent-native.jar", "size": 1, "sha1": "unused"}}}]}
        (directory / "1.21.1.json").write_text(json.dumps(manifest))
        args = oracle.parser().parse_args(["check", "--version", "1.21.1", "--installed-client", str(directory),
                                          "--eula-file", "existing-eula.txt", "--oracle", "structura-world-oracle"])
        return args, manifest, library

    def test_installed_client_runs_only_the_server_entry_point_using_verified_local_artifacts(self):
        args, _, library = self.installed_client()
        command = oracle.server_command(args)
        self.assertEqual(command[-2:], ["net.minecraft.server.Main", "--nogui"])
        self.assertIn("-Djava.awt.headless=true", command)
        self.assertNotIn("-jar", command)
        self.assertEqual(command[command.index("-cp") + 1].split(os.pathsep),
                         [str((args.installed_client / "1.21.1.jar").resolve()), str(library.resolve())])
        library.write_bytes(b"changed local library")
        with self.assertRaisesRegex(ValueError, "artifact is missing or differs"):
            oracle.server_command(args)

    def test_installed_runtime_refuses_missing_java_libraries_and_paths_outside_its_library_directory(self):
        args, manifest, library = self.installed_client()
        library.unlink()
        with self.assertRaisesRegex(ValueError, "artifact is missing or differs"):
            oracle.server_command(args)
        manifest["libraries"][0]["downloads"]["artifact"]["path"] = "../../outside.jar"
        (args.installed_client / "1.21.1.json").write_text(json.dumps(manifest))
        with self.assertRaisesRegex(ValueError, "path leaves"):
            oracle.server_command(args)

    def test_existing_plant_probe_can_still_use_server_arguments_without_installed_client_fields(self):
        args = SimpleNamespace(java="java", version="1.21.1", server_jar=self.root / "server.jar")
        command = oracle.server_command(args)
        self.assertEqual(command[-3:], ["-jar", str(args.server_jar.resolve()), "nogui"])
        self.assertNotIn("net.minecraft.server.Main", command)

    def test_exact_tick_checkpoints_refuse_overshoot_before_any_success_can_be_saved(self):
        fake = self.root / "clock.py"
        record = self.root / "clock.json"
        fake.write_text(FAKE)
        oracle.serve([sys.executable, str(fake)], self.root, ["tick freeze"], [], "1.21.1", 3, record,
                     checkpoints=server_fluid_timing.checkpoints(False))
        saved = json.loads(record.read_text())
        self.assertEqual([entry["game_time"] for entry in saved["checkpoints"]], [100, 104, 105, 129, 130])
        fake.write_text(FAKE.replace("clock += int(value.split()[2][:-1])", "clock += int(value.split()[2][:-1]) + 1"))
        with self.assertRaisesRegex(ValueError, "missed exact checkpoint 4"):
            oracle.serve([sys.executable, str(fake)], self.root, ["tick freeze"], [], "1.21.1", 3, record,
                         checkpoints=server_fluid_timing.checkpoints(True))
        saved = json.loads(record.read_text())
        self.assertEqual(saved["status"], "failed")
        self.assertNotIn("save-all flush", saved["commands"])

    def test_first_tick_gate_rejects_a_correct_fluid_with_an_incorrect_saved_delay(self):
        center = server_fluid_timing.CASES[0][1]
        tick = {**{axis: (3, value) for axis, value in zip(("x", "y", "z"), center)},
                "i": (8, "minecraft:water"), "t": (3, 4)}
        terrain = {(center[0] // 16, center[2] // 16): {"fluid_ticks": (9, (10, [tick]))}}
        with mock.patch.object(server_fluid_timing, "roots", return_value=terrain), \
             mock.patch.object(server_fluid_timing, "block_state", side_effect=[("minecraft:water", (("level", "0"),)), ("minecraft:air", ())]):
            with self.assertRaisesRegex(ValueError, "Saved first-tick delay differs"):
                server_fluid_timing.verify_before_ticks(self.root, False)

    def test_fluid_timing_uses_the_local_dimension_schema_and_checks_both_spawn_columns(self):
        for version, number, pack, rules in (("1.20.4", 3700, 26, {}), ("1.20.5", 3837, 41, {"spawnChunkRadius": (8, "2")})):
            world = self.root / version
            world.mkdir()
            level = world / "level.dat"
            fields = {"DataVersion": (3, number), "SpawnX": (3, 43 * 16), "SpawnZ": (3, 0), "GameRules": (10, rules),
                      "DataPacks": (10, {"Enabled": (9, (8, ["vanilla"]))}),
                      "WorldGenSettings": (10, {"dimensions": (10, {"minecraft:overworld": (10, {"type": (8, "minecraft:overworld")})})})}
            level.write_bytes(gzip.compress(encode({"Data": (10, fields)})))
            client = self.root / (version + ".jar")
            light = {"min_inclusive": 0, "max_inclusive": 7}
            definition = {"ultrawarm": False, "monster_spawn_light_level": {"type": "minecraft:uniform",
                          **({"value": light} if version == "1.20.4" else light)}}
            with zipfile.ZipFile(client, "w") as jar:
                jar.writestr("data/minecraft/dimension_type/overworld.json", json.dumps(definition))
                jar.writestr("version.json", json.dumps({"pack_version": {"data": pack}}))
            before = level.read_bytes()
            with self.assertRaisesRegex(ValueError, "outside the startup spawn area"):
                server_fluid_timing.configure(world, client, True)
            self.assertEqual(level.read_bytes(), before)
            self.assertFalse((world / "datapacks").exists())
            fields["SpawnX"] = (3, 0)
            level.write_bytes(gzip.compress(encode({"Data": (10, fields)})))
            configured = server_fluid_timing.configure(world, client, True)
            saved = decode(gzip.decompress(level.read_bytes()))["Data"][1]
            self.assertEqual(saved["DataVersion"], (3, number))
            self.assertEqual(saved["GameRules"][1], {key: (8, "0") for key in rules})
            self.assertEqual(configured["pack_format"], pack)
            self.assertEqual(configured["definition"], {**definition, "ultrawarm": True})

    def test_exact_tick_gate_waits_for_observed_step_completion_after_the_console_acknowledgement(self):
        program = FAKE.replace("clock = 100", "clock = 100\npending = 0")
        program = program.replace('    elif value == "time query gametime":',
                                  '    elif value == "time query gametime":\n        if pending:\n            clock += 1\n            pending -= 1')
        program = program.replace('    elif value.startswith("tick step "):\n        clock += int(value.split()[2][:-1])',
                                  '    elif value.startswith("tick step "):\n        pending = int(value.split()[2][:-1])')
        fake, record = self.root / "delayed-clock.py", self.root / "delayed-clock.json"
        fake.write_text(program)
        oracle.serve([sys.executable, str(fake)], self.root, ["tick freeze"], [], "1.21.1", 3, record,
                     checkpoints=server_fluid_timing.checkpoints(False)[:3])
        saved = json.loads(record.read_text())
        self.assertEqual([entry["game_time"] for entry in saved["checkpoints"]], [100, 104, 105])
        self.assertGreater(saved["commands"].count("time query gametime"), 7)

    def test_console_acknowledgements_flush_stop_and_save_exact_command_pid_log(self):
        fake = self.root / "fake.py"
        fake.write_text(FAKE)
        record = self.root / "server.json"
        result = oracle.serve([sys.executable, str(fake)], self.root, ["forceload add 0 0", "setblock 4 64 4 stone"],
                              ["execute if block 4 64 4 stone"], "1.21.1", 3, record)
        saved = json.loads(record.read_text())
        self.assertEqual(saved["status"], "passed")
        self.assertEqual(saved["commands"][:2], ["forceload add 0 0", "setblock 4 64 4 stone"])
        self.assertIn("save-all flush", saved["commands"])
        self.assertEqual(saved["commands"][-1], "stop")
        self.assertEqual(saved["exit_code"], 0)
        self.assertEqual(result, {"errors": [], "unclassified_warnings": []})
        self.assertTrue(record.with_suffix(".log").is_file())
        self.assertGreater(saved["pid"], 0)

    def test_game_ticks_require_observed_progress_before_save(self):
        self.verify_tick_advance(FAKE, expected=True)
        self.verify_tick_advance(FAKE.replace("clock += int(value.split()[2][:-1])", "clock += 0"), expected=False)

    def test_failed_player_interaction_stops_the_owned_server_before_save(self):
        fake, record = self.root / "interaction.py", self.root / "interaction.json"
        fake.write_text(FAKE)
        def interaction(send, confirm):
            raise ValueError("Player hand did not match the required input")
        with self.assertRaisesRegex(ValueError, "Player hand"):
            oracle.serve([sys.executable, str(fake)], self.root, [], [], "1.21.1", 3, record, interaction=interaction)
        saved = json.loads(record.read_text())
        self.assertEqual(saved["status"], "failed")
        self.assertNotIn("save-all flush", saved["commands"])
        self.assertIsNotNone(saved["exit_code"])

    def test_a_condition_is_retried_while_the_server_publishes_its_entities(self):
        program = FAKE.replace("clock = 100", "clock = 100\nprobes = 0").replace(
            '    if " run say " in value:', '    if " run say " in value:\n        probes += 1\n        if probes == 1:\n            continue')
        fake = self.root / "delayed.py"
        fake.write_text(program)
        record = self.root / "delayed.json"
        oracle.serve([sys.executable, str(fake)], self.root, [], ["execute if entity @e[tag=parent]"], "1.21.1", 3, record)
        self.assertGreaterEqual(json.loads(record.read_text())["conditions"][0]["attempts"], 2)

    def test_a_false_condition_stays_failed_and_stops_the_owned_process(self):
        fake = self.root / "absent.py"
        fake.write_text(FAKE.replace('    if " run say " in value:', '    if " run say " in value:\n        continue'))
        record = self.root / "absent.json"
        with self.assertRaises(TimeoutError):
            oracle.serve([sys.executable, str(fake)], self.root, [], ["execute if entity @e[tag=absent]"], "1.21.1", 0.3, record)
        saved = json.loads(record.read_text())
        self.assertEqual(saved["status"], "failed")
        with self.assertRaises(ProcessLookupError):
            os.kill(saved["pid"], 0)

    def verify_tick_advance(self, program, expected):
        fake = self.root / "ticks.py"
        fake.write_text(program)
        record = self.root / "ticks.json"
        if expected:
            oracle.serve([sys.executable, str(fake)], self.root, [], [], "1.21.1", 3, record, ticks=100)
            self.assertEqual(json.loads(record.read_text())["ticks"], {"before": 100, "after": 200, "minimum": 100})
        else:
            with self.assertRaisesRegex(ValueError, "required game ticks"):
                oracle.serve([sys.executable, str(fake)], self.root, [], [], "1.21.1", 3, record, ticks=100)
            self.assertEqual(json.loads(record.read_text())["status"], "failed")

    def test_timeout_kills_owned_process_and_retains_failed_report(self):
        fake = self.root / "fake.py"
        fake.write_text("import time\nprint('Starting minecraft server version 1.21.1', flush=True)\ntime.sleep(60)\n")
        record = self.root / "server.json"
        with self.assertRaises(TimeoutError):
            oracle.serve([sys.executable, str(fake)], self.root, [], [], "1.21.1", 0.1, record)
        saved = json.loads(record.read_text())
        self.assertEqual(saved["status"], "failed")
        with self.assertRaises(ProcessLookupError):
            os.kill(saved["pid"], 0)

    def test_version_mismatch_fails_before_world_commands(self):
        fake = self.root / "fake.py"
        fake.write_text(FAKE)
        record = self.root / "server.json"
        with self.assertRaisesRegex(ValueError, "version differs"):
            oracle.serve([sys.executable, str(fake)], self.root, ["setblock 4 64 4 stone"], [], "1.20.1", 3, record)
        self.assertEqual(json.loads(record.read_text())["commands"], [])

    def test_loading_errors_and_unknown_warnings_are_not_a_green_oracle(self):
        file = self.root / "latest.log"
        file.write_text('[Server thread/WARN]: SERVER IS RUNNING IN OFFLINE/INSECURE MODE!\n'
                        '[Server thread/WARN]: Duplicate UUID for entity\n'
                        '[Server thread/ERROR]: Failed to load chunk\n'
                        '[Server thread/WARN]: Unclassified loader warning\n')
        result = oracle.review_log(file)
        self.assertEqual(len(result["errors"]), 2)
        self.assertEqual(len(result["unclassified_warnings"]), 2)

    def test_old_macos_cpu_frequency_warning_is_recorded_without_removing_other_warnings(self):
        file = self.root / "latest.log"
        hardware = "[12:00:00] [main/WARN]: Failed sysctl call: hw.cpufrequency, Error code: 2"
        unrecognized = "[12:00:00] [main/WARN]: Failed sysctl call: hw.cpufrequency, Error code: 13"
        world = "[12:00:01] [Server thread/ERROR]: Failed to save chunk"
        file.write_text("\n".join([hardware, unrecognized, world]))
        with mock.patch.object(oracle.sys, "platform", "darwin"), \
             mock.patch.object(oracle.os, "uname", return_value=SimpleNamespace(machine="arm64")):
            for version in ("1.20.4", "1.20.5"):
                result = oracle.review_log(file, version)
                self.assertEqual(result["platform_warnings"], [hardware])
                self.assertEqual(result["unclassified_warnings"], [unrecognized])
                self.assertEqual(result["errors"], [world])
            self.assertEqual(oracle.review_log(file, "1.21.1")["unclassified_warnings"], [hardware, unrecognized])

    def test_dry_run_launches_nothing_and_creates_no_files(self):
        command = [sys.executable, str(oracle.ROOT / "tools/server-check.py"), "create", "--version", "1.21.1",
                   "--server-jar", str(self.root / "missing.jar"), "--eula-file", str(self.root / "missing-eula.txt"),
                   "--oracle", str(self.root / "missing-oracle"), "--output", str(self.root / "out"), "--dry-run"]
        result = subprocess.run(command, cwd=self.root, capture_output=True, text=True, check=True)
        self.assertEqual(json.loads(result.stdout)["status"], "planned")
        command = json.loads(result.stdout)["java_command"]
        self.assertIn("-XX:ActiveProcessorCount=2", command)
        self.assertEqual([value for value in command if value.startswith("-DbundlerRepoDir=")],
                         ["-DbundlerRepoDir=" + str(oracle.ROOT / "build/minecraft-runtime/1.21.1")])
        self.assertEqual(list(self.root.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
