from pathlib import Path
import os
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from affected_tests import changed_sources, select_tests


class AffectedTests(unittest.TestCase):
    def setUp(self):
        variables = subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).splitlines()
        environment = {name: value for name, value in os.environ.items() if name not in variables}
        isolated = patch.dict(os.environ, environment, clear=True)
        isolated.start()
        self.addCleanup(isolated.stop)
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.write("Modules/Package.swift", '''
            .target(name: "Math", path: "Engine/Math/Sources")
            .testTarget(name: "MathTests", dependencies: ["Math"], path: "Engine/Math/Tests")
            .target(name: "Shell", dependencies: ["Math"], path: ".",
                    sources: ["Shell/Sources", "Features/Example/Composition"])
        ''')
        self.write("Modules/Engine/Math/Sources/Value.swift", "struct Value {}")
        self.write("Modules/Engine/Math/Tests/ValueTests.swift", "final class ValueTests: XCTestCase { let value: Value }")
        self.write("Modules/Shell/Tests/ConsumerTests.swift", "final class ConsumerTests: XCTestCase { let value: Value }")

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        return path

    def test_owner_tests_and_hosted_consumers_are_both_selected(self):
        result = select_tests(self.root, ["Modules/Engine/Math/Sources/Value.swift"])
        self.assertEqual(result["owners"], ["Math"])
        self.assertEqual(result["selection"], ["Math", "StructuraTests/ConsumerTests"])
        self.assertIn("mentions Value", result["reasons"]["Math"])
        self.assertIn("mentions Value", result["reasons"]["StructuraTests/ConsumerTests"])

    def test_composition_belongs_to_shell_and_always_keeps_chrome(self):
        name = "Modules/Features/Example/Composition/Panel.swift"
        self.write(name, "struct Panel {}")
        result = select_tests(self.root, [name])
        self.assertEqual(result["owners"], ["Shell"])
        self.assertEqual(result["selection"], ["chrome"])

    def test_changed_test_selects_its_actual_class_and_shared_fixture_consumers(self):
        name = "Modules/Shell/Tests/Fixtures.swift"
        self.write(name, "struct SharedFixture {}\nfinal class ActualTests: XCTestCase {}")
        self.write("Modules/Shell/Tests/OtherTests.swift", "final class OtherTests: XCTestCase { let fixture: SharedFixture }")
        self.write("Modules/Engine/Math/Tests/PrivateFixtureTests.swift",
                   "private struct SharedFixture {}\nfinal class PrivateFixtureTests: XCTestCase { let fixture = SharedFixture() }")
        result = select_tests(self.root, [name])
        self.assertIn("StructuraTests/ActualTests", result["selection"])
        self.assertIn("StructuraTests/OtherTests", result["selection"])
        self.assertNotIn("MathTests.PrivateFixtureTests", result["selection"])

    def test_xctest_extension_selects_only_its_own_helper_consumers(self):
        name = "Modules/Shell/Tests/LayoutWait.swift"
        self.write(name, "extension XCTestCase { func waitForLayout() {} }")
        self.write("Modules/Shell/Tests/LayoutTests.swift", "final class LayoutTests: XCTestCase { func testLayout() { waitForLayout() } }")
        result = select_tests(self.root, [name])
        self.assertEqual(result["selection"], ["StructuraTests/LayoutTests", "chrome"])

    def test_removed_declarations_still_select_their_consumers(self):
        name = "Modules/Engine/Math/Sources/Old.swift"
        self.write("Modules/Shell/Tests/OldConsumerTests.swift", "final class OldConsumerTests: XCTestCase { let old: OldValue }")
        result = select_tests(self.root, [name], {name: "struct OldValue {}"})
        self.assertIn("StructuraTests/OldConsumerTests", result["selection"])

    def test_deleted_hosted_helper_still_selects_its_consumers(self):
        name = "Modules/Shell/Tests/LayoutWait.swift"
        self.write("Modules/Shell/Tests/LayoutTests.swift", "final class LayoutTests: XCTestCase { func testLayout() { waitForLayout() } }")
        result = select_tests(self.root, [name], {name: "extension XCTestCase { func waitForLayout() {} }"})
        self.assertEqual(result["selection"], ["StructuraTests/LayoutTests", "chrome"])

    def test_high_fanout_is_not_silently_truncated(self):
        for index in range(101):
            self.write(f"Modules/Shell/Tests/Consumer{index}Tests.swift", f"final class Consumer{index}Tests: XCTestCase {{ let value: Value }}")
        result = select_tests(self.root, ["Modules/Engine/Math/Sources/Value.swift"])
        self.assertEqual(len([name for name in result["selection"] if name.startswith("StructuraTests/")]), 102)

    def test_resource_changes_include_tests_importing_the_owner(self):
        name = "Modules/Engine/Math/Sources/Lookup.json"
        self.write(name, "{}")
        self.write("Modules/Shell/Tests/TableTests.swift", "import Math\nfinal class TableTests: XCTestCase {}")
        result = select_tests(self.root, [name])
        self.assertIn("Math", result["selection"])
        self.assertIn("StructuraTests/TableTests", result["selection"])

    def test_unknown_swift_is_reported_and_docs_do_not_select_the_full_suite(self):
        result = select_tests(self.root, ["Modules/Unknown/Value.swift", "docs/ui.md", "docs/archive/Old.swift", "tools/dev.py"])
        self.assertEqual(result["unmapped_swift"], ["Modules/Unknown/Value.swift"])
        self.assertEqual(result["selection"], [])
        self.assertTrue(result["tool_changes"])

    def test_package_graph_change_selects_all_test_classes(self):
        result = select_tests(self.root, ["Modules/Package.swift"])
        self.assertEqual(result["selection"], ["MathTests.ValueTests", "StructuraTests/ConsumerTests"])

    def test_git_selection_includes_deleted_untracked_and_modified_sources(self):
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        subprocess.run(["git", "-C", str(self.root), "add", "."], check=True)
        subprocess.run(["git", "-C", str(self.root), "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                        "commit", "-qm", "Fixture"], check=True)
        old = self.root / "Modules/Engine/Math/Sources/Value.swift"
        old.unlink()
        self.write("Modules/Engine/Math/Sources/New.swift", "struct NewValue {}")
        changed, previous, revision = changed_sources(self.root)
        self.assertEqual(changed, ["Modules/Engine/Math/Sources/New.swift", "Modules/Engine/Math/Sources/Value.swift"])
        self.assertEqual(previous["Modules/Engine/Math/Sources/Value.swift"], "struct Value {}")
        self.assertEqual(len(revision), 40)
