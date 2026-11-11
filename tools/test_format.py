import contextlib
import importlib.util
import io
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("format_check", Path(__file__).with_name("check-format.py"))
format_check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(format_check)


class FormatTests(unittest.TestCase):
    def setUp(self):
        variables = subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).splitlines()
        environment = {name: value for name, value in os.environ.items() if name not in variables}
        isolated = patch.dict(os.environ, environment, clear=True)
        isolated.start()
        self.addCleanup(isolated.stop)

    def test_application_and_module_changes_are_checked_including_staged_content(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q", directory], check=True)
            source = root / "App/Entry.swift"
            source.parent.mkdir()
            source.write_text("original")
            native = [root / ("Modules/Example/Value" + suffix) for suffix in (".metal", ".h", ".c")]
            native[0].parent.mkdir(parents=True)
            for path in native:
                path.write_text("original")
            subprocess.run(["git", "-C", directory, "add", "."], check=True)
            subprocess.run(["git", "-C", directory, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                            "commit", "-qm", "Fixture"], check=True)
            source.write_text("staged")
            for path in native:
                path.write_text("staged")
            subprocess.run(["git", "-C", directory, "add", "."], check=True)
            source.write_text("working")
            for path in native:
                path.write_text("working")
            module = root / "Modules/Example/Sources/Value.swift"
            module.parent.mkdir(parents=True, exist_ok=True)
            module.write_text("new")
            with patch.object(format_check, "ROOT", root):
                self.assertEqual(dict(format_check.changes()), {
                    "App/Entry.swift": b"working", "Modules/Example/Sources/Value.swift": b"new",
                    **{str(path.relative_to(root)): b"working" for path in native}})
                self.assertEqual(dict(format_check.changes(staged=True)), {
                    "App/Entry.swift": b"staged", **{str(path.relative_to(root)): b"staged" for path in native}})

    def test_configuration_change_checks_unchanged_sources_and_respects_deleted_files(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q", directory], check=True)
            values = {"Modules/Example/Keep.metal": b"keep", "Modules/Example/Removed.metal": b"remove",
                      "App/Entry.swift": b"swift", ".clang-format": b"BasedOnStyle: LLVM\n"}
            for name, value in values.items():
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(value)
            subprocess.run(["git", "-C", directory, "add", "."], check=True)
            subprocess.run(["git", "-C", directory, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                            "commit", "-qm", "Fixture"], check=True)
            (root / ".clang-format").write_text("BasedOnStyle: LLVM\nIndentWidth: 4\n")
            (root / "Modules/Example/Removed.metal").unlink()
            with patch.object(format_check, "ROOT", root):
                self.assertEqual(dict(format_check.changes()), {"Modules/Example/Keep.metal": b"keep"})
                subprocess.run(["git", "-C", directory, "add", ".clang-format"], check=True)
                self.assertEqual(dict(format_check.changes(staged=True)), {
                    "Modules/Example/Keep.metal": b"keep", "Modules/Example/Removed.metal": b"remove"})

    def test_native_metal_check_uses_staged_configuration_and_sources_without_rewriting_them(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q", directory], check=True)
            source = root / "Modules/Example/Value.metal"
            source.parent.mkdir(parents=True)
            original = "kernel void fill() {\n    int index = 0;\n}\n"
            source.write_text(original)
            configuration = root / ".clang-format"
            style = "BasedOnStyle: LLVM\nIndentWidth: 4\nAllowShortFunctionsOnASingleLine: None\n"
            configuration.write_text(style)
            subprocess.run(["git", "-C", directory, "add", "."], check=True)
            subprocess.run(["git", "-C", directory, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                            "commit", "-qm", "Fixture"], check=True)
            configuration.write_text(style.replace("IndentWidth: 4", "IndentWidth: 2"))
            subprocess.run(["git", "-C", directory, "add", ".clang-format"], check=True)
            configuration.write_text(style)
            source.write_text(original.replace("    int", "  int"))
            with patch.object(format_check, "ROOT", root), patch("sys.argv", ["check-format.py", "--staged"]), \
                    contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(format_check.main(), 1)
                subprocess.run(["git", "-C", directory, "add", str(source.relative_to(root))], check=True)
                self.assertEqual(format_check.main(), 0)
            self.assertEqual(configuration.read_text(), style)
            self.assertEqual(source.read_text(), original.replace("    int", "  int"))
            subprocess.run(["git", "-C", directory, "reset", "-q", "HEAD", "--", str(source.relative_to(root)), ".clang-format"], check=True)
            subprocess.run(["git", "-C", directory, "rm", "--cached", "-q", ".clang-format"], check=True)
            with patch.object(format_check, "ROOT", root), patch("sys.argv", ["check-format.py", "--staged"]), \
                    contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as failure:
                format_check.main()
            self.assertEqual(failure.exception.code, 1)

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
