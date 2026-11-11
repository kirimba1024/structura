import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile


DIRECTORY = Path(__file__).parent / "minecraft"
SCRIPTS = ["extract-renderer-scales.py", "extract-saved-poses.py", "extract-sleeping-pose.py",
           "extract-renderer-roots.py", "extract-camel-poses.py", "extract-wolf-tail.py",
           "extract-armadillo-poses.py"]
spec = importlib.util.spec_from_file_location("client_probe", DIRECTORY / "client_probe.py")
probe = importlib.util.module_from_spec(spec)
spec.loader.exec_module(probe)


class ClientProbeTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="structura-client-probe-test-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.minecraft = self.root / "Minecraft files"
        self.client = self.minecraft / "versions/1.21.1/1.21.1.jar"
        self.client.parent.mkdir(parents=True)
        with zipfile.ZipFile(self.client, "w") as archive:
            for name in ["META-INF/MANIFEST.MF", "META-INF/CLIENT.SF", "META-INF/CLIENT.RSA",
                         "META-INF/CLIENT.DSA", "META-INF/CLIENT.EC", "META-INF/CLIENT.sF",
                         "META-INF/services/provider", "assets/keep.SF", "Entry.class"]:
                archive.writestr(name, name.encode())
        self.original = self.client.read_bytes()
        self.library = self.minecraft / "libraries/example/library.jar"
        self.library.parent.mkdir(parents=True)
        self.library.write_bytes(b"local library")
        self.client.with_suffix(".json").write_text(json.dumps({
            "downloads": {"client": {"sha1": hashlib.sha1(self.original).hexdigest()}},
            "libraries": [{"downloads": {"artifact": {"path": "example/library.jar"}}},
                          {"downloads": {"artifact": {"path": "example/missing.jar"}}}, {"name": "without artifact"}],
        }))
        self.output = self.root / "output"

    def capture(self):
        return probe.JavaCapture(self.minecraft, self.output, "Native test capture")

    def test_invalid_client_does_not_create_output(self):
        self.client.write_bytes(self.original + b"changed")
        with self.assertRaisesRegex(ValueError, "does not match its version metadata"):
            self.capture()
        self.assertFalse(self.output.exists())

    def test_existing_output_is_never_reused(self):
        self.output.mkdir()
        note = self.output / "keep.txt"
        note.write_text("keep")
        with self.assertRaises(FileExistsError):
            self.capture()
        self.assertEqual(note.read_text(), "keep")

    def test_classpath_strips_only_jar_signatures_and_preserves_the_client(self):
        capture = self.capture()
        directory = self.root / "working"
        directory.mkdir()
        classpath = capture.prepare_classpath(directory)
        copied = directory / "client-probe.jar"
        self.assertEqual(classpath.split(os.pathsep), [str(directory), str(copied), str(self.library)])
        with zipfile.ZipFile(copied) as archive:
            names = ["META-INF/MANIFEST.MF", "META-INF/services/provider", "assets/keep.SF", "Entry.class"]
            self.assertEqual(archive.namelist(), names)
            for name in names:
                self.assertEqual(archive.read(name), name.encode())
        self.assertEqual(self.client.read_bytes(), self.original)
        self.assertEqual(capture.client_sha256, hashlib.sha256(self.original).hexdigest())

    def test_process_success_and_failure_both_keep_logs_and_provenance(self):
        capture = self.capture()
        directory = self.root / "working"
        directory.mkdir()
        success = [sys.executable, "-c", "print('captured')"]
        capture.run(success, directory, "success.log")
        failure = [sys.executable, "-c", "import sys\nprint('failure detail',file=sys.stderr)\nsys.exit(7)"]
        with self.assertRaisesRegex(RuntimeError, "Native test capture failed; see"):
            capture.run(failure, directory, "failure.log")
        self.assertIn("captured", (self.output / "success.log").read_text())
        self.assertIn("failure detail", (self.output / "failure.log").read_text())
        self.assertEqual([record["command"] for record in capture.processes], [success, failure])
        self.assertEqual([record["exit_code"] for record in capture.processes], [0, 7])
        for record in capture.processes:
            self.assertEqual(record["cwd"], str(directory))
            self.assertGreater(record["pid"], 0)
            self.assertGreaterEqual(record["seconds"], 0)

    def test_missing_java_tools_fail_without_starting_a_process(self):
        capture = self.capture()
        with patch.object(probe.shutil, "which", side_effect=lambda name: "/local/javac" if name == "javac" else None):
            with self.assertRaisesRegex(RuntimeError, "Local Java 21.*java"):
                capture.tools("javac", "java")
        self.assertEqual(capture.processes, [])

    def test_all_entrypoints_keep_help_available_without_a_client_or_java(self):
        for script in SCRIPTS:
            with self.subTest(script=script):
                result = subprocess.run([sys.executable, str(DIRECTORY / script), "--minecraft", str(self.root / "absent"), "--help"],
                                        capture_output=True, text=True, timeout=10,
                                        env={**os.environ, "PATH": "", "PYTHONDONTWRITEBYTECODE": "1"})
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("--minecraft", result.stdout)
                self.assertIn("--output", result.stdout)

    def run_capture(self, script, payloads):
        tools = self.root / "Fake Java"
        tools.mkdir()
        payload_file = self.root / "payloads.json"
        payload_file.write_text(json.dumps(payloads))
        for name in ["javac", "javap"]:
            executable = tools / name
            executable.write_text("#!" + sys.executable + "\nprint('local test tool')\n")
            executable.chmod(0o755)
        java = tools / "java"
        java.write_text("#!" + sys.executable + "\nimport json,sys\nfrom pathlib import Path\n"
                        + "print(json.loads(Path(" + repr(str(payload_file)) + ").read_text())[sys.argv[-1]])\n")
        java.chmod(0o755)
        result = subprocess.run([sys.executable, str(DIRECTORY / script), "--minecraft", str(self.minecraft),
                                 "--output", str(self.output)], capture_output=True, text=True, timeout=15,
                                env={**os.environ, "PATH": str(tools), "PYTHONDONTWRITEBYTECODE": "1"})
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        record = json.loads((self.output / "provenance.json").read_text())
        self.assertEqual(record["minecraft"], "1.21.1")
        self.assertEqual(record["client_sha256"], hashlib.sha256(self.original).hexdigest())
        self.assertEqual(self.client.read_bytes(), self.original)
        for process in record["processes"]:
            self.assertEqual(process["exit_code"], 0)
            self.assertEqual(Path(process["command"][0]).parent, tools)
            self.assertTrue((self.output / process["log"]).is_file())
            self.assertFalse(Path(process["cwd"]).exists())
        return record

    def source_hash(self, name):
        return hashlib.sha256((DIRECTORY / name).read_bytes()).hexdigest()

    def assert_fixture(self, record, name, digest="fixture_sha256"):
        fixture = self.output / name
        self.assertEqual(record[digest], hashlib.sha256(fixture.read_bytes()).hexdigest())
        return json.loads(fixture.read_text())

    def test_camel_entrypoint_keeps_javap_order_fixture_and_single_source_hash(self):
        native = {"version": "1.21.1", "poses": [{}] * 80, "pose_clock": 64}
        record = self.run_capture("extract-camel-poses.py", {"ExtractCamelPose": "CAMEL=" + json.dumps(native)})
        self.assertEqual(record["source_sha256"], self.source_hash("ExtractCamelPose.java"))
        commands = [process["command"] for process in record["processes"]]
        self.assertEqual([Path(command[0]).name for command in commands], ["javac", "javap", "javap", "javap", "java"])
        self.assertEqual([command[-1] for command in commands[1:4]], ["cgv", "fuu", "chi"])
        fixture = self.assert_fixture(record, "NativeCamelPoses.json")
        self.assertEqual(fixture["poses"], native["poses"])
        self.assertEqual(fixture["client_sha256"], record["client_sha256"])

    def test_renderer_roots_keeps_two_sources_nowarn_and_named_hashes(self):
        roots = {name: {"renderer": "test", **{str(index): [] for index in range(count)}}
                 for name, count in [("minecraft:squid", 3), ("minecraft:glow_squid", 3), ("minecraft:phantom", 30)]}
        native = {"version": "1.21.1", "failures": [], "roots": roots}
        record = self.run_capture("extract-renderer-roots.py",
                                  {"ExtractRendererRoots": "RENDERER_ROOTS=" + json.dumps(native)})
        self.assertEqual(record["source_sha256"],
                         {name: self.source_hash(name) for name in ["ExtractRendererRoots.java", "ExtractRendererScales.java"]})
        self.assertIn("-nowarn", record["processes"][0]["command"])
        self.assertEqual(len(record["processes"]), 2)
        fixture = self.assert_fixture(record, "NativeRendererRoots.json")
        self.assertEqual(fixture["roots"], roots)
        self.assertEqual(fixture["scope"], record["scope"])

    def test_saved_poses_keep_both_main_classes_and_all_three_fixtures(self):
        shulker = {"poses": [{}] * 101, "placements": [[]] * 18, "headPoses": [[]] * 3, "headYaws": [0] * 3}
        native = {"version": "1.21.1", "poses": [{}] * 16,
                  "endermanCarriedBlockTransform": [0] * 16, "shulker": shulker}
        named = {"names": [{"inverted": index < 7} for index in range(12)], "heights": [0] * 130, "matrices": [[]] * 15}
        record = self.run_capture("extract-saved-poses.py", {"ExtractSavedPoses": json.dumps(native),
                                                           "ExtractNamedPose": "NAMED_POSE=" + json.dumps(named)})
        self.assertEqual(record["source_sha256"], self.source_hash("ExtractSavedPoses.java"))
        self.assertEqual(record["named_source_sha256"], self.source_hash("ExtractNamedPose.java"))
        commands = [process["command"] for process in record["processes"]]
        self.assertEqual([command[-1] for command in commands[1:]], ["ExtractSavedPoses", "ExtractNamedPose"])
        self.assertEqual(self.assert_fixture(record, "NativeSavedAnimalPoses.json")["poses"], native["poses"])
        self.assertEqual(self.assert_fixture(record, "NativeShulkerPoses.json", "shulker_fixture_sha256")["poses"], shulker["poses"])
        self.assertEqual(self.assert_fixture(record, "NativeNamedPose.json", "named_fixture_sha256")["names"], named["names"])
