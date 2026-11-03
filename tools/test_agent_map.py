import importlib.util
from pathlib import Path
import tempfile
import unittest

from package_targets import map_table, read_targets
from decisions import INDEX, decision_index


spec = importlib.util.spec_from_file_location("agent_map", Path(__file__).with_name("agent-map.py"))
agent_map = importlib.util.module_from_spec(spec)
spec.loader.exec_module(agent_map)


class AgentMapTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        (self.root / "Modules").mkdir()
        (self.root / "Modules/Package.swift").write_text(
            '.target(name: "Core", path: "Engine/Core/Sources"),'
            '.target(name: "Shell", dependencies: ["Core"], path: ".", sources: ["Shell/Sources", "Engine/Core/Composition"])')
        self.targets = read_targets(self.root)

    def source(self, name, text):
        path = self.root / "Modules" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def test_inventory_reports_current_symbols_and_lines_without_comments_or_strings(self):
        self.source("Engine/Core/Sources/Value.swift",
                    '// struct Comment {}\nlet message = """\nstruct Literal {}\n"""\n'
                    '@MainActor final class Value {}\nextension Value {}\n')
        result = agent_map.code_inventory(self.targets["Core"], self.root)
        self.assertIn("6 lines", result)
        self.assertIn("Value:5", result)
        self.assertIn("extension Value:6", result)
        self.assertNotIn("Comment", result)
        self.assertNotIn("Literal", result)

    def test_inventory_follows_compilation_ownership_including_composition(self):
        self.source("Engine/Core/Sources/Value.swift", "struct Value {}")
        self.source("Engine/Core/Composition/Value.swift", "struct Panel {}")
        self.source("Shell/Sources/Value.swift", "struct Session {}")
        self.source("Unlisted/Value.swift", "struct Unlisted {}")
        core = agent_map.code_inventory(self.targets["Core"], self.root)
        shell = agent_map.code_inventory(self.targets["Shell"], self.root)
        self.assertIn("Value:1", core)
        self.assertNotIn("Panel:1", core)
        self.assertIn("Panel:1", shell)
        self.assertIn("Session:1", shell)
        self.assertNotIn("Unlisted", core + shell)

    def test_inventory_is_bounded_and_keeps_largest_files_first(self):
        for number in range(50):
            self.source(f"Engine/Core/Sources/Value{number:02}.swift", "struct Значение {}\n" + "\n" * number)
        result = agent_map.code_inventory(self.targets["Core"], self.root, limit=600)
        self.assertLessEqual(len((result + "\n").encode()), 600)
        self.assertLess(result.index("Value49.swift"), result.index("Value48.swift"))
        self.assertNotIn("Value00.swift", result)
        self.assertIn("more files", result)

    def test_check_rejects_a_missing_or_stale_decision_index(self):
        (self.root / "AGENTS.md").write_text("<!-- generated -->\n" + map_table(self.targets, self.root) + "\n<!-- /generated -->")
        for path in ["Modules/Engine/Core/AGENTS.md", "Modules/Shell/AGENTS.md", "docs/plan.md"]:
            file = self.root / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text("# Card\n")
        index = self.root / INDEX
        index.parent.mkdir()
        decision = index.parent / "0001-test.md"
        decision.write_text("# 0001. Original\n")
        self.assertTrue(any("Decision index" in problem for problem in agent_map.check_map(self.root)))
        index.write_text(decision_index(self.root))
        self.assertEqual(agent_map.check_map(self.root), [])
        plan = self.root / "docs/plan.md"
        plan.write_text("я" * (6 * 1024 + 1))
        self.assertTrue(any("docs/plan.md exceeds 12 KiB" in problem for problem in agent_map.check_map(self.root)))
        plan.write_text("# Queue\n")
        canon = self.root / "docs/ui.md"
        canon.write_text("я" * (12 * 1024 + 1))
        self.assertTrue(any("docs/ui.md exceeds 24 KiB" in problem for problem in agent_map.check_map(self.root)))
        canon.write_text("# Current UI rules\n")
        self.assertEqual(agent_map.check_map(self.root), [])
        decision.write_text("# 0001. Updated\n")
        self.assertTrue(any("Decision index" in problem for problem in agent_map.check_map(self.root)))


if __name__ == "__main__":
    unittest.main()
