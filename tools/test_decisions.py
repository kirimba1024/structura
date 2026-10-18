import contextlib
import io
from pathlib import Path
import tempfile
import unittest

from decisions import decision_index, read_decisions, show_decisions


class DecisionNavigationTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.folder = self.root / "docs/decisions"
        self.folder.mkdir(parents=True)

    def decision(self, name, text):
        (self.folder / name).write_text(text)

    def test_index_preserves_explicit_status_and_does_not_guess_from_prose(self):
        self.decision("0001-original.md", "# 0001. First\n\nСтатус: частично заменено 0002\n")
        self.decision("0002-current.md", "# Current\n\nAn example is not a status field:\n```\nСтатус: отклонено\n```\n")
        self.decision("README.md", "# Previous index\n")
        result = decision_index(self.root)
        self.assertIn("| 0001 | [First](0001-original.md) | частично заменено 0002 |", result)
        self.assertIn("| 0002 | [Current](0002-current.md) | — |", result)
        self.assertNotIn("Previous index", result)
        self.assertEqual(len(read_decisions(self.root)), 2)

    def test_search_finds_an_old_decision_by_body_text_and_reports_the_source_line(self):
        self.decision("0070-numbers.md", "# 0070. Prototype not accepted\n\nMeasured loadUnaligned on the full chain.\n")
        self.decision("0071-other.md", "# Other\n\nMeasured another prototype.\n")
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            show_decisions(["LOADUNALIGNED", "measured"], self.root)
        self.assertIn("0070 · Prototype not accepted · —", output.getvalue())
        self.assertIn("docs/decisions/0070-numbers.md:3:", output.getvalue())
        self.assertNotIn("0071", output.getvalue())

    def test_search_also_accepts_a_file_number_and_bounds_long_matching_lines(self):
        self.decision("0070-numbers.md", "# Prototype\n\nloadUnaligned " + "x" * 2000)
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            show_decisions(["0070", "loadUnaligned"], self.root)
        self.assertIn("0070 · Prototype", output.getvalue())
        self.assertLess(len(output.getvalue()), 400)
        self.assertIn("…", output.getvalue())

    def test_markdown_cells_escape_pipes_and_brackets(self):
        self.decision("0001-test.md", "# 0001 — Value [A] | B\n\nСтатус: A | B\n")
        self.assertIn(r"[Value \[A\] \| B](0001-test.md) | A \| B", decision_index(self.root))

    def test_duplicate_numbers_and_missing_titles_are_rejected(self):
        self.decision("0001-first.md", "# First\n")
        self.decision("0001-copy.md", "# Copy\n")
        with self.assertRaisesRegex(ValueError, "Duplicate decision number"):
            read_decisions(self.root)
        (self.folder / "0001-copy.md").unlink()
        self.decision("0002-missing.md", "No heading\n")
        with self.assertRaisesRegex(ValueError, "Missing decision heading"):
            read_decisions(self.root)


if __name__ == "__main__":
    unittest.main()
