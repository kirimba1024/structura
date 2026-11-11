import base64
import gzip
import hashlib
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import textwrap
import unittest
import zipfile

from minecraft.client_probe import InstalledClient, run_profile


DIRECTORY = Path(__file__).parent / "minecraft"
VERSIONS = {"1.20.4": 3700, "1.20.5": 3837, "1.21.1": 3955}
CLASSES = ["aa,ahi,cwq,cws,djh,hx,cte,ash,n", "aa,alh,dfa,dfc,dsd,iz,dbo,awp,l", "ab,akt,dfy,dga,dtc,jd,dcl,awe,l"]
DEFAULT_CLASSES = ["aa,ahi,dgx,cwq,djh,hx,sn,dgv,none", "aa,alh,dpk,dfa,dsd,iz,us,dpi,jk$a,lp,aw,jw,jv",
                   "ab,akt,dqj,dfy,dtc,jd,ub,dqh,jo$a,lt,aA,ka,jz"]
SCRIPTS = {"extract-block-entity-defaults.py": "ExtractBlockEntityDefaults",
           "extract-horizontal-connections.py": "ExtractHorizontalConnections",
           "extract-stair-shapes.py": "ExtractStairShapes",
           "extract-circuit-shapes.py": "ExtractCircuitShapes",
           "extract-chest-shapes.py": "ExtractChestShapes"}


class BlockProbeTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="structura-block-probe-test-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.minecraft = self.root / "Minecraft files"
        self.library = self.minecraft / "libraries/example/library.jar"
        self.library.parent.mkdir(parents=True)
        self.library.write_bytes(b"library")
        self.clients = {}
        self.originals = {}
        self.payloads = {name: {} for name in SCRIPTS.values()}
        self.nbt = {}
        for version, data_version in VERSIONS.items():
            client = self.minecraft / "versions" / version / (version + ".jar")
            client.parent.mkdir(parents=True)
            with zipfile.ZipFile(client, "w") as archive:
                archive.writestr("version.json", json.dumps({"world_version": data_version}))
                folder = "block" if version == "1.21.1" else "blocks"
                tags = {"wooden_fences": ["minecraft:oak_fence", "#minecraft:extra_fences"],
                        "extra_fences": ["minecraft:spruce_fence"], "walls": ["minecraft:cobblestone_wall"],
                        "wall_post_override": ["minecraft:stone"], "shulker_boxes": ["minecraft:shulker_box"]}
                for name, values in tags.items():
                    archive.writestr(f"data/minecraft/tags/{folder}/{name}.json", json.dumps({"values": values}))
            client.with_suffix(".json").write_text(json.dumps({
                "downloads": {"client": {"sha1": hashlib.sha1(client.read_bytes()).hexdigest()}},
                "libraries": [{"downloads": {"artifact": {"path": "example/library.jar"}}},
                              {"downloads": {"artifact": {"path": "example/missing.jar"}}}, {"name": "no artifact"}],
            }))
            self.clients[version] = client
            self.originals[version] = client.read_bytes()
            self.nbt[version] = b"\x0a\0\0\x03\0\x07Version" + struct.pack(">i", data_version) + b"\0"
            self.payloads["ExtractBlockEntityDefaults"][version] = {
                "BLOCK_ENTITIES": {"test": data_version}, "PROFILE_NBT": base64.b64encode(self.nbt[version]).decode(),
                "DEFAULT_CHECKS": [{"block": "minecraft:chest", "factory_roundtrip": True, "variants_checked": 3},
                                   {"block": "minecraft:moving_piston", "transient": True}]}
            self.payloads["ExtractHorizontalConnections"][version] = {
                "HORIZONTAL_PROFILE": {"blocks": {"minecraft:stone": {"mask": 123, "variants": {"other": 456}}},
                                       "panes": ["minecraft:glass_pane"], "stairs": ["minecraft:stone_stairs"], "states": 3},
                "WALL_CASES": [{"test": data_version}]}
            self.payloads["ExtractStairShapes"][version] = {
                "STAIR_PROFILE": {"states": list(range(8)), "results": "01234" * 10497 + "012", "kinds": ["straight", "inner", "outer"]}}
            self.payloads["ExtractCircuitShapes"][version] = {
                "CIRCUIT_PROFILE": {"states": data_version}, "WIRE_CASES": [data_version],
                "RAIL_CASES": {"results": "0123401234"}, "SIGNAL_CASES": [{"test": data_version}]}
            self.payloads["ExtractChestShapes"][version] = {"CHEST_CASES": [{"test": data_version}]}
        self.tools = self.root / "Fake Java"
        self.tools.mkdir()
        self.calls = self.root / "calls.jsonl"
        payload_file = self.root / "payloads.json"
        payload_file.write_text(json.dumps(self.payloads))
        self.environment = {**os.environ, "PATH": "", "PYTHONDONTWRITEBYTECODE": "1",
                            "STRUCTURA_PROBE_CALLS": str(self.calls), "STRUCTURA_PROBE_PAYLOADS": str(payload_file)}
        program = textwrap.dedent("""
            import json, os, sys
            from pathlib import Path
            with Path(os.environ["STRUCTURA_PROBE_CALLS"]).open("a") as log:
                log.write(json.dumps(sys.argv) + "\\n")
            if Path(sys.argv[0]).name == "java":
                paths = sys.argv[sys.argv.index("-cp") + 1].split(os.pathsep)
                version = next(Path(path).stem for path in paths if Path(path).stem in {"1.20.4", "1.20.5", "1.21.1"})
                name = next(value.rsplit(".", 1)[1] for value in sys.argv if value.startswith("dev.structura.tools."))
                payload = json.loads(Path(os.environ["STRUCTURA_PROBE_PAYLOADS"]).read_text())[name][version]
                for marker, value in payload.items():
                    print(marker + "=" + (value if isinstance(value, str) else json.dumps(value)))
        """)
        for name in ["javac", "java"]:
            executable = self.tools / name
            executable.write_text("#!" + sys.executable + "\n" + program)
            executable.chmod(0o755)

    def tearDown(self):
        for version, client in self.clients.items():
            self.assertEqual(client.read_bytes(), self.originals[version])

    def run_cli(self, script, *, optimized=False, existing=False):
        folder = self.root / script.removesuffix(".py")
        folder.mkdir(exist_ok=True)
        evidence = folder / "evidence"
        if existing:
            evidence.mkdir()
            (evidence / "keep.txt").write_text("keep")
        output = folder / "profile.gz"
        fixtures = folder / "fixtures.gz"
        command = [sys.executable, *(["-O"] if optimized else []), str(DIRECTORY / script),
                   "--minecraft", str(self.minecraft), "--java-bin", str(self.tools), "--evidence", str(evidence)]
        if script != "extract-chest-shapes.py":
            command += ["--output", str(output)]
        if script in {"extract-chest-shapes.py", "extract-circuit-shapes.py"}:
            command += ["--fixtures", str(fixtures)]
        result = subprocess.run(command, text=True, capture_output=True, timeout=10, env=self.environment)
        return result, evidence, fixtures if script == "extract-chest-shapes.py" else output

    def test_all_five_clis_preserve_results_arguments_and_provenance_for_three_versions(self):
        for script, java_class in SCRIPTS.items():
            with self.subTest(script=script):
                result, evidence, output = self.run_cli(script)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                report = json.loads((evidence / "report.json").read_text())
                self.assertEqual(report["status"], "passed")
                self.assertIs(report["game_or_server_started"], False)
                records = report["records"]
                self.assertEqual(len(records), 4)
                directory = Path(records[0]["command"][records[0]["command"].index("-d") + 1])
                self.assertFalse(directory.exists())
                self.assertEqual(records[0]["command"][-1], str((DIRECTORY / (java_class + ".java")).resolve()))
                exported = java_class in {"ExtractCircuitShapes", "ExtractChestShapes"}
                self.assertEqual("--add-exports" in records[0]["command"], exported)
                classes = DEFAULT_CLASSES if java_class == "ExtractBlockEntityDefaults" else CLASSES
                for index, (version, data_version) in enumerate(VERSIONS.items(), 1):
                    record = records[index]
                    command = record["command"]
                    self.assertEqual(command[command.index("-cp") + 1].split(os.pathsep),
                                     [str(directory), str(self.clients[version]), str(self.library)])
                    class_index = command.index("dev.structura.tools." + java_class)
                    self.assertEqual(command[class_index + 1], classes[index - 1])
                    self.assertEqual("--add-exports" in command, exported)
                    self.assertIn("-Djava.awt.headless=true", command)
                    if java_class == "ExtractHorizontalConnections":
                        self.assertEqual(command[class_index + 2:], ["minecraft:oak_fence,minecraft:spruce_fence",
                            "minecraft:cobblestone_wall", "minecraft:stone", "k", "q", "minecraft:shulker_box"])
                    else:
                        self.assertEqual(len(command), class_index + 2)
                    self.assertEqual(report["inputs"][version]["sha256"], hashlib.sha256(self.originals[version]).hexdigest())
                    self.assertEqual(report["inputs"][version]["jar"], str(self.clients[version]))
                for record in records:
                    self.assertEqual(set(record), {"command", "pid", "exit_code", "log"})
                    self.assertEqual(record["exit_code"], 0)
                    self.assertGreater(record["pid"], 0)
                    self.assertTrue(Path(record["log"]).is_file())
                self.assertEqual(output.read_bytes()[4:8], b"\0" * 4)
                if java_class == "ExtractBlockEntityDefaults":
                    expected = b"\x0a\0\0"
                    for version, data_version in VERSIONS.items():
                        key = str(data_version).encode()
                        expected += b"\x0a" + struct.pack(">H", len(key)) + key + self.nbt[version][3:]
                        self.assertEqual(json.loads((evidence / (version + "-checks.json")).read_text()),
                                         self.payloads[java_class][version]["DEFAULT_CHECKS"])
                    self.assertEqual(gzip.decompress(output.read_bytes()), expected + b"\0")
                else:
                    marker = {"ExtractHorizontalConnections": "HORIZONTAL_PROFILE", "ExtractStairShapes": "STAIR_PROFILE",
                              "ExtractCircuitShapes": "CIRCUIT_PROFILE", "ExtractChestShapes": "CHEST_CASES"}[java_class]
                    expected = {str(dv): dict(self.payloads[java_class][v][marker]) if java_class == "ExtractHorizontalConnections"
                                else self.payloads[java_class][v][marker] for v, dv in VERSIONS.items()}
                    if java_class == "ExtractHorizontalConnections":
                        for profile in expected.values():
                            profile.update(wooden=["minecraft:oak_fence", "minecraft:spruce_fence"], walls=["minecraft:cobblestone_wall"])
                    self.assertEqual(json.loads(gzip.decompress(output.read_bytes())), expected)
                digest = hashlib.sha256(output.read_bytes()).hexdigest()
                self.assertEqual((report[str(output)] if java_class == "ExtractCircuitShapes" else report)["sha256"], digest)
                if java_class == "ExtractCircuitShapes":
                    fixtures = output.with_name("fixtures.gz")
                    expected = {str(dv): {"wire": self.payloads[java_class][v]["WIRE_CASES"],
                                         "rail": self.payloads[java_class][v]["RAIL_CASES"],
                                         "signal": self.payloads[java_class][v]["SIGNAL_CASES"]} for v, dv in VERSIONS.items()}
                    self.assertEqual(json.loads(gzip.decompress(fixtures.read_bytes())), expected)

    def check_rejected_clients(self, message):
        for script in SCRIPTS:
            with self.subTest(script=script):
                result, evidence, output = self.run_cli(script, optimized=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(message, result.stderr)
                self.assertFalse(output.exists())
                report = json.loads((evidence / "report.json").read_text())
                self.assertNotIn("status", report)
                self.assertEqual(len(report["records"]), 1)
                self.assertEqual(Path(report["records"][0]["command"][0]).name, "javac")

    def test_checksum_mismatch_is_rejected_even_with_python_assertions_disabled(self):
        version = "1.20.4"
        self.clients[version].write_bytes(self.originals[version] + b"modified")
        self.originals[version] = self.clients[version].read_bytes()
        self.check_rejected_clients("does not match its version metadata")

    def test_wrong_data_version_is_rejected_even_with_python_assertions_disabled(self):
        version = "1.20.4"
        client = self.clients[version]
        with zipfile.ZipFile(client, "w") as archive:
            archive.writestr("version.json", json.dumps({"world_version": 3955}))
        self.originals[version] = client.read_bytes()
        metadata = json.loads(client.with_suffix(".json").read_text())
        metadata["downloads"]["client"]["sha1"] = hashlib.sha1(self.originals[version]).hexdigest()
        client.with_suffix(".json").write_text(json.dumps(metadata))
        self.check_rejected_clients("Wrong DataVersion")

    def test_existing_evidence_is_preserved_without_starting_java(self):
        for script in SCRIPTS:
            with self.subTest(script=script):
                result, evidence, output = self.run_cli(script, existing=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual((evidence / "keep.txt").read_text(), "keep")
                self.assertFalse(output.exists())
                self.assertFalse(self.calls.exists())

    def test_classpath_preserves_relative_paths_or_resolves_them_as_requested(self):
        target = self.root / "library target.jar"
        self.library.rename(target)
        self.library.symlink_to(target)
        relative = Path(os.path.relpath(self.minecraft))
        client = InstalledClient(relative, "1.20.4", 3700)
        directory = Path("working directory")
        self.assertEqual(client.classpath(directory).split(os.pathsep),
                         [str(directory), str(relative / "versions/1.20.4/1.20.4.jar"), str(relative / "libraries/example/library.jar")])
        self.assertEqual(client.classpath(directory, resolve=True).split(os.pathsep),
                         [str(directory), str(self.clients["1.20.4"].resolve()), str(target)])

    def test_failed_profile_process_retains_its_log_record_and_context(self):
        records = []
        log = self.root / "failed.log"
        command = [sys.executable, "-c", "import sys; print('detail', file=sys.stderr); sys.exit(7)"]
        with self.assertRaisesRegex(RuntimeError, "Local metadata extraction failed; see"):
            run_profile(command, self.root, log, records, failure="Local metadata extraction")
        self.assertEqual(len(records), 1)
        self.assertEqual(set(records[0]), {"command", "pid", "exit_code", "log"})
        self.assertEqual(records[0]["command"], command)
        self.assertEqual(records[0]["exit_code"], 7)
        self.assertEqual(records[0]["log"], str(log))
        self.assertIn("detail", log.read_text())

    def test_all_profile_help_remains_available_without_clients_or_java(self):
        for script in SCRIPTS:
            with self.subTest(script=script):
                result = subprocess.run([sys.executable, str(DIRECTORY / script), "--minecraft", str(self.root / "absent"), "--help"],
                                        capture_output=True, text=True, timeout=10, env=self.environment)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("--evidence", result.stdout)
                self.assertIn("--java-bin", result.stdout)
