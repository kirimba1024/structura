import gzip
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile

import server_oracle as oracle


FAKE = '''import sys
print("Starting minecraft server version 1.21.1", flush=True)
print("Done (0.1s)! For help, type help", flush=True)
for line in sys.stdin:
    value = line.strip()
    if " run say " in value:
        print("[Server] " + value.split(" run say ", 1)[1], flush=True)
    elif value.startswith("say "):
        print("[Server] " + value[4:], flush=True)
    elif value == "stop":
        break
'''


class ServerOracleTests(unittest.TestCase):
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

    def test_dry_run_launches_nothing_and_creates_no_files(self):
        command = [sys.executable, str(oracle.ROOT / "tools/server-check.py"), "create", "--version", "1.21.1",
                   "--server-jar", str(self.root / "missing.jar"), "--eula-file", str(self.root / "missing-eula.txt"),
                   "--oracle", str(self.root / "missing-oracle"), "--output", str(self.root / "out"), "--dry-run"]
        result = subprocess.run(command, cwd=self.root, capture_output=True, text=True, check=True)
        self.assertEqual(json.loads(result.stdout)["status"], "planned")
        self.assertEqual(list(self.root.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
