from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import world_contracts as contracts


class IndependentWorldContractTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        root = Path(self.temporary.name)
        self.source, self.edited = root / "source", root / "edited"
        contracts.fixture(self.source, 3955, 2)
        contracts.fixture(self.edited, 3955, 2, edited=True)

    def rewrite(self, mutate):
        roots = {address: contracts.chunk(self.edited, "region", address)[0] for address in contracts.COLUMNS}
        mutate(roots[(-1, -1)])
        contracts.write_regions(self.edited, "region", roots, 2)

    def test_reference_edit_is_accepted(self):
        contracts.verify(self.source, self.edited)

    def test_a_neighbor_keeps_all_fields_except_explicitly_invalidated_light(self):
        address = contracts.COLUMNS[1]
        roots = {value: contracts.chunk(self.edited, "region", value)[0] for value in contracts.COLUMNS}
        roots[address]["sections"][1][1][0]["example:section"][1]["long"] = (4, 17)
        contracts.write_regions(self.edited, "region", roots, 2)
        with self.assertRaisesRegex(AssertionError, r"neighbor.*NBT"):
            contracts.verify(self.source, self.edited)

    def test_a_neighbor_cannot_keep_stale_light_arrays(self):
        address = contracts.COLUMNS[1]
        roots = {value: contracts.chunk(self.edited, "region", value)[0] for value in contracts.COLUMNS}
        roots[address]["sections"][1][1][0]["SkyLight"] = (7, [-1] * 2048)
        contracts.write_regions(self.edited, "region", roots, 2)
        with self.assertRaisesRegex(AssertionError, r"neighbor.*NBT"):
            contracts.verify(self.source, self.edited)

    def test_repacking_and_section_order_without_changed_values_are_accepted(self):
        def mutate(root):
            section = root["sections"][1][1][1]
            states = section["block_states"][1]
            states["palette"][1][1].append({"Name": (8, "minecraft:air")})
            states["data"] = (12, [0] * 256)
            biomes = section["biomes"][1]
            biomes["palette"][1][1].append("minecraft:desert")
            biomes["data"] = (12, [0])
            root["sections"][1][1].reverse()
        self.rewrite(mutate)
        contracts.verify(self.source, self.edited)

    def test_equal_numeric_value_with_a_changed_nbt_type_is_rejected(self):
        self.rewrite(lambda root: root["example:root"][1].__setitem__("int", (4, 70000)))
        with self.assertRaisesRegex(AssertionError, r"example:root\.int"):
            contracts.verify(self.source, self.edited)

    def test_missing_block_state_container_metadata_is_rejected(self):
        self.rewrite(lambda root: root["sections"][1][1][0]["block_states"][1].pop("example:codec"))
        with self.assertRaisesRegex(AssertionError, r"example:codec"):
            contracts.verify(self.source, self.edited)

    def test_missing_unchanged_palette_metadata_is_rejected(self):
        self.rewrite(lambda root: root["sections"][1][1][0]["block_states"][1]["palette"][1][1][0].pop("example:palette"))
        with self.assertRaisesRegex(AssertionError, r"palette.*NBT"):
            contracts.verify(self.source, self.edited)

    def test_palette_metadata_with_a_changed_nbt_type_is_rejected(self):
        self.rewrite(lambda root: root["sections"][1][1][0]["block_states"][1]["palette"][1][1][0]["example:palette"][1].__setitem__("int", (4, 70000)))
        with self.assertRaisesRegex(AssertionError, r"palette.*int"):
            contracts.verify(self.source, self.edited)

    def test_a_neighboring_cell_changed_alongside_the_target_is_rejected(self):
        def mutate(root):
            words = root["sections"][1][1][0]["block_states"][1]["data"][1]
            words[255] = (words[255] & ~(15 << 56)) | (3 << 56)
        self.rewrite(mutate)
        with self.assertRaisesRegex(AssertionError, r"block\(-2, -1, -1\)"):
            contracts.verify(self.source, self.edited)

    def test_an_unchanged_target_is_rejected(self):
        def mutate(root):
            words = root["sections"][1][1][0]["block_states"][1]["data"][1]
            words[255] &= ~(15 << 60)
        self.rewrite(mutate)
        with self.assertRaisesRegex(AssertionError, r"block\(-1, -1, -1\)"):
            contracts.verify(self.source, self.edited)

    def test_a_changed_passenger_uuid_is_rejected(self):
        entities = contracts.chunk(self.edited, "entities", (-1, -1))[0]
        entities["Entities"][1][1][0]["Passengers"][1][1][0]["UUID"] = (11, [5, 6, 7, 9])
        contracts.write_regions(self.edited, "entities", {(-1, -1): entities}, 2)
        with self.assertRaisesRegex(AssertionError, r"entities/r\.-1\.-1\.mca"):
            contracts.verify(self.source, self.edited)

    def test_literal_bytes_keep_nbt_types_signed_zero_and_nan_payload(self):
        literal = bytes.fromhex("0a000002000173012c05000166800000000500016e7fc0123400")
        self.assertEqual(contracts.decode(literal), {"s": (2, 300), "f": (5, bytes.fromhex("80000000")),
            "n": (5, bytes.fromhex("7fc01234"))})

    def test_literal_modified_utf8_keeps_null_and_supplementary_characters(self):
        literal = bytes.fromhex("0a000008000173000941c080eda0bcedbcbf00")
        self.assertEqual(contracts.decode(literal), {"s": (8, "A\0🌿")})
        with self.assertRaises(UnicodeDecodeError):
            contracts.decode(bytes.fromhex("0a0000080001730003eda08000"))

    def test_existing_output_is_refused_without_changing_its_files(self):
        before = contracts.fingerprints(self.source)
        result = subprocess.run([sys.executable, "-B", contracts.__file__, "--oracle", sys.executable, "--output", str(self.source)],
                                capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 1)
        self.assertIn("new directory", result.stdout)
        self.assertEqual(contracts.fingerprints(self.source), before)


if __name__ == "__main__":
    unittest.main()
