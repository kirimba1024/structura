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

    def test_executable_uses_the_same_dependency_and_source_inventory(self):
        targets = self.manifest('.target(name: "Core", path: "Engine/Core/Sources"), '
                                '.executableTarget(name: "Oracle", dependencies: ["Core"], path: "Tools/Oracle/Sources")')
        self.assertEqual(targets["Oracle"]["dependencies"], ["Core"])
        self.assertFalse(targets["Oracle"]["test"])
        self.assertEqual(targets["Oracle"]["path"], "Tools/Oracle/Sources")

    def test_transitive_import_requires_a_direct_dependency(self):
        targets = self.manifest('.target(name: "Core", path: "Engine/Core/Sources"), .target(name: "Other", path: "Engine/Other/Sources")')
        self.source("Core", "import Other\nstruct Value {}")
        self.assertTrue(any("declare direct dependencies" in value for value in architecture.package_violations(targets, self.root)))

    def test_engine_ui_and_production_test_gates_are_rejected(self):
        targets = self.manifest('.target(name: "Core", path: "Engine/Core/Sources")')
        self.source("Core", 'import SwiftUI\nlet key = "XCTestConfigurationFilePath"')
        problems = architecture.package_violations(targets, self.root)
        self.assertEqual(len(problems), 2)

    def test_declared_forbidden_edge_is_rejected_without_an_import(self):
        targets = self.manifest('.target(name: "Voxel", dependencies: ["Document"], path: "Engine/Voxel/Sources"), '
                                '.target(name: "Document", path: "Engine/Document/Sources")')
        self.assertEqual(architecture.package_violations(targets, self.root), ["Package.swift: Voxel cannot depend on Document"])

    def test_inventory_preserves_same_named_files_in_separate_targets(self):
        targets = self.manifest('.target(name: "Core", path: "Engine/Core/Sources"), .target(name: "Other", path: "Engine/Other/Sources")')
        first = self.source("Core", "struct First {}")
        second = self.source("Other", "struct Second {}")
        sources = architecture.collect_sources(targets, self.root)
        self.assertEqual(set(sources), {first, second})
        self.assertEqual(architecture.violations(sources, targets=targets, root=self.root), [])

    def test_inventory_follows_explicit_sources_and_composition_ownership(self):
        targets = self.manifest('.target(name: "Editing", path: "Features/Editing/Sources"), '
                                '.target(name: "Shell", dependencies: ["Editing"], path: ".", '
                                'sources: ["Shell/Sources", "Features/Editing/Composition"])')
        for path in ["Features/Editing/Sources/Model.swift", "Features/Editing/Composition/Panel.swift", "Shell/Sources/Session.swift", "Unlisted/Ignored.swift"]:
            file = self.root / "Modules" / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text("struct " + file.stem + " {}")
        sources = architecture.collect_sources(targets, self.root)
        files = architecture.analyze(sources, targets, self.root)
        report = architecture.report(files, targets)
        self.assertEqual(report["swiftFiles"], 3)
        self.assertEqual(report["owners"]["Features/Editing/Composition/Panel.swift"], "Shell")
        self.assertEqual(report["owners"]["Features/Editing/Sources/Model.swift"], "Editing")
        self.assertEqual(report["dependencies"], {"Editing": [], "Shell": ["Editing"]})

    def test_inventory_rejects_a_file_owned_by_two_targets(self):
        targets = self.manifest('.target(name: "Core", path: "Engine/Core/Sources"), .target(name: "Other", path: "Engine/Core/Sources")')
        self.source("Core", "struct Value {}")
        with self.assertRaisesRegex(ValueError, "Source belongs to multiple targets"):
            architecture.collect_sources(targets, self.root)


if __name__ == "__main__":
    unittest.main()
