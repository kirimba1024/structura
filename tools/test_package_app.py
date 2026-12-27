import gzip
from io import BytesIO
import stat
import unittest
import zipfile

from package_app import check_distribution


class PackagePrivacyTests(unittest.TestCase):
    def check(self, name, data=b"", binary=b"app"):
        archive = BytesIO()
        with zipfile.ZipFile(archive, "w") as package:
            package.writestr("Structura.app/Contents/MacOS/Structura", binary)
            package.writestr(name, data)
        check_distribution(archive)

    def test_only_application_resources(self):
        prefix = "Structura.app/Contents/Resources/"
        self.check(prefix + "palette.json.gz", gzip.compress(b"{}"))
        for path in ("run.log.gz", "logs/frames.json", "session.out", "actions.1.jsonl",
                     "signing.p12", ".env.local", "Structura.app.dSYM/data", "../local", "nested//file", "./file", ".git/config", "sub/.env/file"):
            with self.subTest(path=path), self.assertRaises(ValueError):
                self.check(prefix + path)
        with self.assertRaises(ValueError):
            self.check("Structura-symbols.zip")
        link = zipfile.ZipInfo(prefix + "external")
        link.external_attr = (stat.S_IFLNK | 0o777) << 16
        with self.assertRaises(ValueError):
            self.check(link, b"target")

    def test_private_paths_in_binary_and_compressed_resources(self):
        name = "Structura.app/Contents/Resources/metadata.json.gz"
        with self.assertRaises(ValueError):
            self.check(name, gzip.compress(b"{}"), binary=b"\0/Users/Example/Project\0")
        with self.assertRaises(ValueError):
            self.check(name, gzip.compress(b"/private/var/folders/temporary/data"))
        with self.assertRaises(ValueError):
            self.check(name, gzip.compress(b"x" * ((1 << 20) - 3) + b"/Users/Example"))
        with self.assertRaises(ValueError):
            self.check("Structura.app/Contents/Users/Example/local")

    def test_duplicate_archive_paths(self):
        archive = BytesIO()
        with zipfile.ZipFile(archive, "w") as package:
            name = "Structura.app/Contents/MacOS/Structura"
            package.writestr(name, b"app")
            with self.assertWarns(UserWarning):
                package.writestr(name, b"second")
        with self.assertRaises(ValueError):
            check_distribution(archive)
