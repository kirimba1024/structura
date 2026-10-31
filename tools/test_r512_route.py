import importlib.util
import json
from pathlib import Path
import shutil
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("r512_route", Path(__file__).with_name("r512-route.py"))
route = importlib.util.module_from_spec(spec)
spec.loader.exec_module(route)


class RouteWorldCopyTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.base = Path(self.folder.name)
        budget = patch.object(route, "require_storage_budget", return_value={"free_bytes": 80 << 30, "build_bytes": 0})
        self.budget = budget.start()
        self.addCleanup(budget.stop)
        self.world = self.base / "original"
        (self.world / "region").mkdir(parents=True)
        (self.world / "level.dat").write_bytes(b"typed level fixture")
        (self.world / "region/r.0.0.mca").write_bytes(bytes(range(256)) * 8192)

    def copy(self):
        path, value = route.prepare(self.world, self.base / "reports")
        self.addCleanup(shutil.rmtree, value["temporary_root"], ignore_errors=True)
        return path, value

    def test_copy_has_independent_files_and_verification_keeps_every_source_byte(self):
        original = route.manifest(self.world)
        path, value = self.copy()
        source, copy = route.owned_world(value)
        self.assertEqual(source, self.world.resolve())
        self.assertNotEqual(source, copy)
        self.assertEqual(route.manifest(copy), original)
        self.assertNotEqual((copy / "level.dat").stat().st_ino, (source / "level.dat").stat().st_ino)
        (copy / "level.dat").write_bytes(b"saved temporary result")
        self.assertTrue(route.verify(path)["source_unchanged"])
        self.assertEqual(route.manifest(self.world), original)

    def test_report_inside_source_is_rejected_before_creating_files(self):
        before = route.manifest(self.world)
        with self.assertRaisesRegex(ValueError, "outside"):
            route.prepare(self.world, self.world / "reports")
        self.assertEqual(route.manifest(self.world), before)

    def test_existing_temporary_report_link_cannot_write_the_original_world(self):
        before = route.manifest(self.world)
        output = self.base / "reports"
        output.mkdir()
        (output / "world-copy.json.temporary").symlink_to(self.world / "level.dat")
        path, _ = self.copy()
        self.assertTrue(route.verify(path)["source_unchanged"])
        self.assertEqual(route.manifest(self.world), before)

    def test_symbolic_links_are_rejected_before_copying(self):
        (self.world / "region/link.mca").symlink_to(self.world / "level.dat")
        with self.assertRaisesRegex(ValueError, "symbolic link"):
            route.prepare(self.world, self.base / "reports")
        self.assertFalse((self.base / "reports").exists())

    def test_source_change_is_visible_after_the_route(self):
        path, _ = self.copy()
        (self.world / "level.dat").write_bytes(b"changed externally")
        with self.assertRaisesRegex(ValueError, "original world changed"):
            route.verify(path)

    def test_an_incomplete_copy_cannot_be_opened_as_a_ready_world(self):
        _, value = self.copy()
        value["status"] = "copying"
        with self.assertRaisesRegex(ValueError, "provenance"):
            route.owned_world(value)

    def test_empty_dimension_directories_are_preserved(self):
        (self.world / "DIM-1/region").mkdir(parents=True)
        path, value = self.copy()
        self.assertTrue((Path(value["world"]) / "DIM-1/region").is_dir())
        self.assertTrue(route.verify(path)["source_unchanged"])

    def test_previous_copy_provenance_is_not_replaced_by_another_preparation(self):
        path, _ = self.copy()
        before = path.read_bytes()
        with self.assertRaisesRegex(ValueError, "new report directory"):
            route.prepare(self.world, path.parent)
        self.assertEqual(path.read_bytes(), before)

    def test_original_world_cannot_be_substituted_for_the_writable_copy(self):
        path, value = self.copy()
        value["world"] = str(self.world)
        path.write_text(json.dumps(value))
        with self.assertRaisesRegex(ValueError, "independent temporary world"):
            route.verify(path)

    def test_storage_refusal_happens_before_allocating_a_temporary_world(self):
        self.budget.side_effect = ValueError("Storage budget refused")
        with patch.object(route.tempfile, "mkdtemp") as create:
            with self.assertRaisesRegex(ValueError, "Storage budget"):
                route.prepare(self.world, self.base / "reports")
            create.assert_not_called()
        self.assertFalse((self.base / "reports").exists())

    def test_copy_bytes_are_reserved_in_addition_to_the_free_space_floor(self):
        with patch.object(route.shutil, "disk_usage", return_value=SimpleNamespace(free=route.MIN_FREE_BYTES + 1)), \
             patch.object(route.tempfile, "mkdtemp") as create:
            with self.assertRaisesRegex(ValueError, "temporary copy"):
                route.prepare(self.world, self.base / "reports")
            create.assert_not_called()
        self.assertFalse((self.base / "reports").exists())

    def test_finish_keeps_compact_evidence_and_removes_only_the_owned_copy(self):
        before = route.manifest(self.world)
        path, record = self.copy()
        copy = Path(record["world"])
        (copy / "level.dat").write_bytes(b"accepted route edits")
        expected = route.manifest_digest(route.manifest(copy))
        result = route.cleanup(path, "failed")
        self.assertEqual(result["world_files_sha256"], expected)
        self.assertEqual(result["outcome"], "failed")
        self.assertTrue(result["source_unchanged"])
        self.assertFalse(copy.parent.exists())
        self.assertEqual(route.manifest(self.world), before)
        self.assertEqual(route.cleanup(path), result)
        self.assertTrue(route.verify(path)["source_unchanged"])

    def test_an_active_copy_cannot_be_cleaned_and_is_released_after_the_run(self):
        path, record = self.copy()
        with route.claim(record):
            with self.assertRaisesRegex(ValueError, "in use"):
                route.cleanup(path)
            self.assertTrue(Path(record["world"]).exists())
        self.assertTrue(route.cleanup(path)["source_unchanged"])
        self.assertFalse(Path(record["temporary_root"]).exists())

    def test_preparation_holds_its_lease_before_publishing_a_copying_manifest(self):
        copyfile = route.shutil.copyfile
        def copying(source, destination):
            path = self.base / "reports/world-copy.json"
            self.assertEqual(json.loads(path.read_text())["status"], "copying")
            with self.assertRaisesRegex(ValueError, "in use"):
                route.cleanup(path)
            return copyfile(source, destination)
        with patch.object(route.shutil, "copyfile", side_effect=copying):
            path, _ = self.copy()
        self.assertTrue(route.cleanup(path)["source_unchanged"])

    def test_cancelled_preparation_can_remove_its_owned_incomplete_world(self):
        path, record = self.copy()
        record["status"] = "copying"
        (Path(record["world"]) / "level.dat").unlink()
        route.write_json(path, record)
        result = route.cleanup(path, "cancelled")
        self.assertEqual(result["outcome"], "cancelled")
        self.assertTrue(result["source_unchanged"])
        self.assertFalse(Path(record["temporary_root"]).exists())

    def test_cancelled_preparation_before_world_creation_still_releases_its_directory(self):
        path, record = self.copy()
        shutil.rmtree(record["world"])
        record["status"] = "copying"
        route.write_json(path, record)
        result = route.cleanup(path, "cancelled")
        self.assertEqual(result["world_files"], 0)
        self.assertEqual(result["world_bytes"], 0)
        self.assertTrue(result["source_unchanged"])
        self.assertFalse(Path(record["temporary_root"]).exists())

    def test_cleanup_resumes_after_removal_before_the_final_manifest_write(self):
        path, record = self.copy()
        write = route.write_json
        def interrupted(path, value):
            if value.get("status") == "cleaned":
                raise OSError("Interrupted final write")
            write(path, value)
        with patch.object(route, "write_json", side_effect=interrupted):
            with self.assertRaisesRegex(OSError, "Interrupted"):
                route.cleanup(path, "passed")
        self.assertFalse(Path(record["temporary_root"]).exists())
        self.assertEqual(json.loads(path.read_text())["status"], "cleaning")
        result = route.cleanup(path)
        self.assertEqual(result["outcome"], "passed")
        self.assertEqual(json.loads(path.read_text())["status"], "cleaned")
        self.assertTrue(route.verify(path)["source_unchanged"])

    def test_foreign_owner_is_never_removed(self):
        path, record = self.copy()
        marker = Path(record["temporary_root"]) / route.MARKER
        owner = json.loads(marker.read_text())
        owner["nonce"] = "another preparation"
        marker.write_text(json.dumps(owner))
        with self.assertRaisesRegex(ValueError, "belongs to another"):
            route.cleanup(path)
        self.assertTrue(Path(record["world"]).exists())

    def test_a_source_change_is_reported_while_the_owned_temporary_copy_is_removed(self):
        path, record = self.copy()
        (self.world / "level.dat").write_bytes(b"external change")
        self.assertFalse(route.cleanup(path)["source_unchanged"])
        self.assertFalse(Path(record["temporary_root"]).exists())
        self.assertEqual((self.world / "level.dat").read_bytes(), b"external change")

    def test_an_unavailable_source_does_not_leave_the_owned_copy_behind(self):
        path, record = self.copy()
        shutil.rmtree(self.world)
        result = route.cleanup(path)
        self.assertFalse(result["source_unchanged"])
        self.assertIn("source_verification_error", result)
        self.assertFalse(Path(record["temporary_root"]).exists())


if __name__ == "__main__":
    unittest.main()
