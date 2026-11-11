import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import safety_audit


class SafetyAuditTests(unittest.TestCase):
    def test_native_review_marks_force_operations_and_preserves_sources_and_configuration(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            path = root / "Example.swift"
            source = 'let text = "try! value!"\nfunc forced(_ value: Int?) -> Int { value! }\nfunc load(_ body: () throws -> Int) -> Int { try! body() }\n'
            path.write_text(source)
            configuration = {"rules": {"NeverForceUnwrap": False, "NeverUseForceTry": False}}
            original = json.dumps(configuration)
            with patch.object(safety_audit, "ROOT", root):
                result = safety_audit.review([str(path)], configuration)
            self.assertTrue(result["review_only"])
            self.assertEqual(len(result["findings"]), 2)
            self.assertEqual({item["rule"] for item in result["findings"]}, safety_audit.REVIEW_RULES)
            self.assertEqual(path.read_text(), source)
            self.assertEqual(json.dumps(configuration), original)

    def test_native_review_does_not_treat_a_parser_failure_as_an_empty_report(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "Broken.swift"
            path.write_text("func broken() {\n")
            with self.assertRaises(ValueError):
                safety_audit.review([str(path)], {"rules": {}})

    def test_compiler_summary_deduplicates_primary_diagnostics_and_keeps_other_warnings(self):
        first = str(safety_audit.ROOT / "Modules/Example.swift") + ":3:7: warning: unsafe expression [#StrictMemorySafety]"
        second = str(safety_audit.ROOT / "Modules/Example.swift") + ":5:2: warning: unused value [#NoUsage]"
        result = safety_audit.memory_diagnostics("\n".join([first, "  | warning: repeated context", first, second]))
        self.assertEqual(len(result), 2)
        self.assertEqual(result[0]["path"], "Modules/Example.swift")
        self.assertEqual(result[0]["line"], 3)
        self.assertIn("NoUsage", result[1]["message"])
