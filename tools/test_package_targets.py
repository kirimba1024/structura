import importlib.util
from pathlib import Path
import tempfile
import unittest

from package_targets import read_targets, source_files


spec = importlib.util.spec_from_file_location("architecture", Path(__file__).with_name("check-architecture.py"))
architecture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(architecture)


class PackageBoundaryTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        (self.root / "Modules").mkdir()

    def manifest(self, declarations):
        (self.root / "Modules/Package.swift").write_text("let targets = [" + declarations + "]")
        return read_targets(self.root)

    def source(self, module, text):
        path = self.root / "Modules/Engine" / module / "Sources/Value.swift"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        return path

    def test_resources_are_not_mistaken_for_explicit_source_paths(self):
        targets = self.manifest('.target(name: "Core", path: "Engine/Core/Sources", resources: [.process("Data.json")])')
        path = self.source("Core", "struct Value {}")
        self.assertEqual(source_files(targets["Core"], self.root), [path])

    def test_cycles_are_rejected_before_compilation(self):
        with self.assertRaisesRegex(ValueError, "Cyclic targets"):
            self.manifest('.target(name: "A", dependencies: ["B"], path: "A"), .target(name: "B", dependencies: ["A"], path: "B")')

    def test_transitive_import_requires_a_direct_dependency(self):
        targets = self.manifest('.target(name: "Core", path: "Engine/Core/Sources"), .target(name: "Other", path: "Engine/Other/Sources")')
        self.source("Core", "import Other\nstruct Value {}")
        self.assertTrue(any("declare direct dependencies" in value for value in architecture.package_violations(targets, self.root)))

    def test_engine_ui_and_production_test_gates_are_rejected(self):
        targets = self.manifest('.target(name: "Core", path: "Engine/Core/Sources")')
        self.source("Core", 'import SwiftUI\nlet key = "XCTestConfigurationFilePath"')
        problems = architecture.package_violations(targets, self.root)
        self.assertEqual(len(problems), 2)


if __name__ == "__main__":
    unittest.main()
