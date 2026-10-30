from pathlib import Path
import os
import tempfile
import unittest

from embed_resource_bundles import resource_bundles, synchronize


class ResourceBundleEmbeddingTests(unittest.TestCase):
    def test_incremental_nested_changes_removals_and_type_changes_are_mirrored(self):
        self.assertEqual(resource_bundles(Path(__file__).resolve().parents[1]),
                         {"Structura_" + name + ".bundle" for name in ["Assets", "Formats", "Maps", "PixelUI", "Rendering"]})
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            products, resources = root / "Products", root / "Structura.app/Contents/Resources"
            name = "Structura_PixelUI.bundle"
            source = products / name / "Contents/Resources/CommandArt"
            source.mkdir(parents=True)
            image, steady = source / "save.png", source / "unchanged.txt"
            image.write_bytes(b"first")
            steady.write_text("stable")
            self.assertEqual(synchronize(products, resources, {name}), (2, 0))
            destination = resources / name / "Contents/Resources/CommandArt"
            unchanged = (destination / "unchanged.txt").stat()
            self.assertEqual(synchronize(products, resources, {name}), (0, 0))
            self.assertEqual((destination / "unchanged.txt").stat().st_ino, unchanged.st_ino)
            image.write_bytes(b"other")
            os.utime(image, ns=(image.stat().st_atime_ns, image.stat().st_mtime_ns + 1000000))
            self.assertEqual(synchronize(products, resources, {name}), (1, 0))
            self.assertEqual((destination / "save.png").read_bytes(), b"other")
            (destination / "obsolete.txt").write_text("old")
            steady.unlink()
            steady.mkdir()
            (steady / "nested.txt").write_text("new")
            obsolete = resources / "Structura_Obsolete.bundle"
            obsolete.mkdir()
            (obsolete / "old.txt").write_text("old")
            foreign = resources / "Other.bundle"
            foreign.mkdir()
            self.assertEqual(synchronize(products, resources, {name}), (1, 3))
            self.assertEqual((destination / "unchanged.txt/nested.txt").read_text(), "new")
            self.assertFalse((destination / "obsolete.txt").exists())
            self.assertFalse(obsolete.exists())
            self.assertTrue(foreign.exists())

    def test_output_guards_reject_symlinks_and_non_bundle_destinations(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            products, resources = root / "Products", root / "StructuraTests.xctest/Contents/Resources"
            name = "Structura_PixelUI.bundle"
            source = products / name
            source.mkdir(parents=True)
            protected = root / "protected.txt"
            protected.write_text("keep")
            (source / "link").symlink_to(protected)
            with self.assertRaisesRegex(ValueError, "symlink"):
                synchronize(products, resources, {name})
            self.assertFalse(resources.exists())
            (source / "link").unlink()
            with self.assertRaisesRegex(ValueError, "application or test"):
                synchronize(products, root / "unrelated", {name})
            resources.mkdir(parents=True)
            (resources / name).symlink_to(source, target_is_directory=True)
            with self.assertRaisesRegex(ValueError, "Invalid embedded"):
                synchronize(products, resources, {name})
            self.assertEqual(protected.read_text(), "keep")
