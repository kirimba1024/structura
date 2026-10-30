import importlib.util
import json
from pathlib import Path
import shutil
import tempfile
import unittest


spec = importlib.util.spec_from_file_location("r512_route", Path(__file__).with_name("r512-route.py"))
route = importlib.util.module_from_spec(spec)
spec.loader.exec_module(route)


class RouteWorldCopyTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.base = Path(self.folder.name)
        self.world = self.base / "original"
        (self.world / "region").mkdir(parents=True)
        (self.world / "level.dat").write_bytes(b"typed level fixture")
        (self.world / "region/r.0.0.mca").write_bytes(bytes(range(256)) * 8192)

    def copy(self):
        path, value = route.prepare(self.world, self.base / "reports")
        self.addCleanup(shutil.rmtree, value["temporary_root"])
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


if __name__ == "__main__":
    unittest.main()
