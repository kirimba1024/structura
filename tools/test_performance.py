import copy
import json
import tempfile
import unittest
from pathlib import Path
from performance import EDITING, INTERACTION, OPENING, STREAMING, assess, compare, interval, required_scenarios


def report(milliseconds=100, cpu=80):
    return {"format": 1, "scenario": "save", "fixtureDigest": "fixed-fixture", "units": 4096, "mode": "normal",
        "cache": "fresh-document", "absoluteMilliseconds": 1000,
        "environment": {"os": "test", "machine": "test", "cpu": "test", "gpu": "test", "processors": "8",
            "configuration": "Release", "viewport": "256x160 offscreen", "page_cache": "uncontrolled", "thermal_state": "0"},
        "samples": [{"milliseconds": milliseconds, "cpuMilliseconds": cpu}]}


class PerformanceComparisonTests(unittest.TestCase):
    def test_opening_suite_keeps_the_complete_open_reopen_cancel_scenario(self):
        self.assertEqual(required_scenarios({"suite": "opening", "extended": False}), OPENING)
        self.assertEqual(required_scenarios({"suite": "opening", "extended": True}), OPENING)

    def test_streaming_suite_requires_reads_map_save_and_exact_radius(self):
        self.assertEqual(required_scenarios({"suite": "streaming", "extended": False}), STREAMING | {"terrain-flight-r16"})
        self.assertEqual(required_scenarios({"suite": "streaming", "extended": True}), STREAMING | {"terrain-flight-r512"})

    def test_editing_suite_requires_the_complete_route_and_optional_history(self):
        self.assertEqual(required_scenarios({"suite": "editing", "extended": False}), EDITING)
        self.assertEqual(required_scenarios({"suite": "editing", "extended": True}), EDITING | {"large-history"})

    def test_interaction_suite_requires_every_variant_and_full_suite_keeps_it(self):
        self.assertEqual(required_scenarios({"suite": "interaction", "extended": False}), INTERACTION)
        self.assertTrue(INTERACTION < required_scenarios({"suite": "all", "extended": False}))
        self.assertTrue(INTERACTION < required_scenarios({"extended": False}))

    def test_missing_interaction_variant_is_inconclusive(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "build.json").write_text(json.dumps({"suite": "interaction", "extended": False, "xcode": "test"}))
            for index in range(20):
                folder = root / f"{index:03}-normal"
                folder.mkdir()
                value = report()
                value["scenario"] = "picking-32"
                (folder / "picking-32.json").write_text(json.dumps(value))
            result = compare(root, root)
            self.assertEqual(result["scenarios"]["picking-32"]["status"], "passed")
            self.assertEqual(result["scenarios"]["entity-drag-apply"]["status"], "inconclusive")
            self.assertEqual(result["status"], "inconclusive")

    def test_missing_editing_variant_is_inconclusive(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "build.json").write_text(json.dumps({"suite": "editing", "extended": False, "xcode": "test"}))
            for index in range(20):
                folder = root / f"{index:03}-normal"
                folder.mkdir()
                value = report()
                value["scenario"] = "edit-16384"
                (folder / "edit-16384.json").write_text(json.dumps(value))
            result = compare(root, root)
            self.assertEqual(result["scenarios"]["edit-16384"]["status"], "passed")
            self.assertEqual(result["scenarios"]["edit-stroke-2000"]["status"], "inconclusive")
            self.assertEqual(result["status"], "inconclusive")

    def test_confirmed_regression_fails(self):
        result = assess([report() for _ in range(20)], [report(120) for _ in range(20)])
        self.assertEqual(result["status"], "regression")
        self.assertGreater(result["change_interval_95"][0], 0.05)

    def test_confirmed_small_slowdown_has_no_default_allowance(self):
        for before, after in [(100, 102), (1, 1.00001)]:
            with self.subTest(before=before, after=after):
                result = assess([report(before) for _ in range(20)], [report(after) for _ in range(20)])
                self.assertEqual(result["status"], "regression")
                self.assertEqual(result["allowed_change"], 0)

    def test_baseline_compare_uses_zero_allowance_but_diagnostics_keep_their_budget(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            before, after = root / "before", root / "after"
            for index in range(20):
                for base, mode, value in [(before, "normal", report()), (after, "normal", report(102, cpu=80.4)),
                                           (before, "off", report())]:
                    folder = base / f"{index:03}-{mode}"
                    folder.mkdir(parents=True)
                    value["mode"] = mode
                    (folder / "save.json").write_text(json.dumps(value))
            result = compare(before, after)
            self.assertEqual(result["status"], "regression")
            self.assertEqual(result["scenarios"]["save"]["allowed_change"], 0)
            overhead = compare(before, after, overhead=True)
            self.assertEqual(overhead["status"], "passed")
            self.assertEqual(overhead["scenarios"]["save"]["allowed_change"], 0.01)

    def test_noise_is_not_a_pass(self):
        result = assess([report() for _ in range(20)], [report(50 if i % 2 else 170) for i in range(20)])
        self.assertEqual(result["status"], "inconclusive")

    def test_small_improvement_passes(self):
        self.assertEqual(assess([report() for _ in range(20)], [report(99) for _ in range(20)])["status"], "passed")

    def test_insufficient_independent_runs_are_inconclusive(self):
        self.assertEqual(assess([report() for _ in range(19)], [report() for _ in range(19)])["status"], "inconclusive")

    def test_incompatible_hardware_and_fixtures_are_not_compared(self):
        for kind in ["fixture", "hardware", "thermal"]:
            value = report()
            if kind == "fixture":
                value["fixtureDigest"] = "another-fixture"
            elif kind == "hardware":
                value["environment"]["machine"] = "another-machine"
            else:
                value["environment"]["thermal_state"] = "1"
            self.assertEqual(assess([report() for _ in range(20)], [copy.deepcopy(value) for _ in range(20)])["status"], "inconclusive")

    def test_absolute_budget_does_not_get_hidden_by_a_bad_baseline(self):
        self.assertEqual(assess([report(1200) for _ in range(20)], [report(1100) for _ in range(20)])["status"], "regression")

    def test_cpu_overhead_has_a_separate_budget(self):
        result = assess([report() for _ in range(20)], [report(cpu=82) for _ in range(20)], metric="cpuMilliseconds", tolerance=0.01, allowance=0)
        self.assertEqual(result["status"], "regression")

    def test_paired_bootstrap_is_reproducible_and_keeps_matching_runs(self):
        before = [100+i*10 for i in range(20)]
        after = [value*1.1 for value in before]
        self.assertEqual(interval(before, after), interval(before, after))
        for bound in interval(before, after):
            self.assertAlmostEqual(bound, 0.1)


if __name__ == "__main__":
    unittest.main()
