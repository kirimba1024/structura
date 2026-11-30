import json
from pathlib import Path
import stat
import tempfile
import unittest
import zipfile

from export_evidence import digest, export_evidence, redact


class EvidenceExportTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.source = self.root / "measurements"
        self.source.mkdir()
        self.output = self.root / "public"

    def test_redaction_preserves_json_values_and_handles_escaped_and_encoded_paths(self):
        values = {"log": "/Users/Alice/worlds/test/run.log", "other": "/home/Bob/test", "milliseconds": 12.5, "passed": 123}
        text, count = redact(json.dumps(values))
        result = json.loads(text)
        self.assertEqual(result["milliseconds"], 12.5)
        self.assertEqual(result["passed"], 123)
        self.assertEqual(result["log"], "<LOCAL>/worlds/test/run.log")
        self.assertEqual(count, 2)
        escaped, count = redact(r'{"log":"\/Users\/Alice\/test"}')
        self.assertEqual(json.loads(escaped)["log"], "<LOCAL>/test")
        encoded, count = redact("file://%2FUsers%2FAlice%2Fworld")
        self.assertEqual(encoded, "file://<LOCAL>%2Fworld")
        self.assertEqual(count, 1)

    def test_redact_device_and_encoded_checkout_directory(self):
        source = '{"deviceId":"00000000-1234567890ABCDEF","source":"/private/tmp/claude-502/-Users-Alice-project/result.json"}'
        text, count = redact(source)
        self.assertEqual(json.loads(text), {"deviceId": "<DEVICE>", "source": "<LOCAL>/result.json"})
        self.assertEqual(count, 2)

    def test_export_keeps_originals_and_reports_every_omitted_attachment(self):
        report = self.source / "report.json"
        report.write_text(json.dumps({"path": "/Users/Alice/world", "passed": 4}))
        archive = self.source / "raw.zip"
        with zipfile.ZipFile(archive, "w") as bundle:
            bundle.comment = b"Private workstation"
            bundle.writestr("run/test.log", "Saved at /Users/Alice/world\nPassed 4 tests\n")
            bundle.writestr("run/screenshot.png", b"image")
            bundle.writestr("run/world.nbt", b"binary")
            bundle.writestr("run/invalid.txt", b"\xff")
            link = zipfile.ZipInfo("run/link.txt")
            link.create_system = 3
            link.external_attr = (stat.S_IFLNK | 0o777) << 16
            bundle.writestr(link, "/Users/Alice/private")
        before = {path.name: path.read_bytes() for path in self.source.iterdir()}
        manifest = export_evidence(self.source, self.output)
        self.assertEqual({path.name: path.read_bytes() for path in self.source.iterdir()}, before)
        self.assertEqual(json.loads((self.output / "report.json").read_text())["passed"], 4)
        with zipfile.ZipFile(self.output / "raw.zip") as bundle:
            self.assertEqual(bundle.namelist(), ["run/test.log"])
            self.assertEqual(bundle.comment, b"")
            self.assertNotIn(b"Alice", bundle.read("run/test.log"))
        entries = {item["path"]: item for item in manifest["files"]}
        self.assertEqual(len(entries["raw.zip"]["omitted_members"]), 4)
        for name, item in entries.items():
            self.assertEqual(item["source_sha256"], digest(before[name]))
            self.assertEqual(item["export_sha256"], digest((self.output / name).read_bytes()))

    def test_existing_output_is_never_replaced(self):
        self.output.mkdir()
        sentinel = self.output / "keep.txt"
        sentinel.write_text("Keep")
        with self.assertRaises(FileExistsError):
            export_evidence(self.source, self.output)
        self.assertEqual(sentinel.read_text(), "Keep")

    def test_export_inside_original_evidence_is_rejected(self):
        with self.assertRaises(ValueError):
            export_evidence(self.source, self.source / "public")

    def test_unsafe_archive_paths_cannot_be_exported(self):
        with zipfile.ZipFile(self.source / "raw.zip", "w") as bundle:
            bundle.writestr("../outside.log", "Private")
        with self.assertRaisesRegex(ValueError, "relative path"):
            export_evidence(self.source, self.output)
        self.assertFalse((self.root / "outside.log").exists())
        self.assertFalse((self.output / "export-manifest.json").exists())


if __name__ == "__main__":
    unittest.main()
