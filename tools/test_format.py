import importlib.util
import unittest
from pathlib import Path


spec = importlib.util.spec_from_file_location("format_check", Path(__file__).with_name("check-format.py"))
format_check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(format_check)


class FormatTests(unittest.TestCase):
    def test_every_changed_file_must_meet_the_style_including_legacy_sources(self):
        def lint(path, source):
            return [path] if source == b"unformatted" else []
        checked, problems = format_check.check([
            ("new.swift", b"unformatted"),
            ("clean.swift", b"unformatted"),
            ("legacy.swift", b"unformatted"),
            ("good.swift", b"formatted"),
        ], lint)
        self.assertEqual(checked, 4)
        self.assertEqual(problems, ["new.swift", "clean.swift", "legacy.swift"])
