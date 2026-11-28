import copy
import contextlib
import io
import json
import plistlib
import tempfile
from types import SimpleNamespace
import unittest
from pathlib import Path
from unittest.mock import patch
import performance
from performance import EDITING, INTERACTION, OPENING, RENDERING, STREAMING, assess, compare, interval, required_scenarios
from performance_artifacts import products_digest


def report(milliseconds=100, cpu=80, resident=100, footprint=80):
    return {"format": 1, "scenario": "save", "fixtureDigest": "fixed-fixture", "units": 4096, "mode": "normal",
        "cache": "fresh-document", "absoluteMilliseconds": 1000,
        "environment": {"os": "test", "machine": "test", "cpu": "test", "gpu": "test", "processors": "8",
            "configuration": "Release", "viewport": "256x160 offscreen", "page_cache": "uncontrolled", "thermal_state": "0",
            "MTL_DEBUG_LAYER": "unset", "MTL_SHADER_VALIDATION": "unset", "MTL_CAPTURE_ENABLED": "unset",
            "metal_capture_active": "false", "gpu_device_type": "test"},
        "resourceAllowances": {"cpuMilliseconds": 0, "residentBytes": 0, "footprintBytes": 0},
        "samples": [{"milliseconds": milliseconds, "cpuMilliseconds": cpu, "residentBefore": resident, "residentAfter": resident,
                     "footprintBefore": footprint, "footprintAfter": footprint, "thermalBefore": 0, "thermalAfter": 0}]}


def write_object(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value))


def collection(root, milliseconds=100, cpu=80, modes=("normal",), suite="opening", resident=100, footprint=80, allowances=None):
    build = {"format": 2, "id": root.name, "status": "complete", "sources_unchanged": True, "source_sha256": "a" * 64,
             "suite": suite, "extended": False, "xcode": "test", "process_runs_per_mode": 20, "samples_per_run": 1,
             "build_report": "build/run.json", "binary_uuids": ["binary"], "symbol_uuids": ["binary"]}
    build["expected_scenarios"] = sorted(required_scenarios(build))
    write_object(root / "build.json", build)
    managed = {"status": "passed", "sources_unchanged": True, "source_sha256": build["source_sha256"],
               "steps": [{"tests": {"result": "Passed", "passedTests": 1, "failedTests": 0}}]}
    write_object(root / "build/run.json", managed)
    for index in range(20):
        for mode in modes:
            folder = root / f"{index:03}-{mode}"
            invocation = f"{root.name}-{index}-{mode}"
            write_object(folder / "process.json", {"id": invocation, "report": str((folder / "run/managed.json").relative_to(root))})
            write_object(folder / "run/managed.json", managed)
            for name in build["expected_scenarios"]:
                value = report(milliseconds, cpu, resident, footprint)
                if allowances is not None:
                    value["resourceAllowances"] = allowances
                value.update(format=2, status="complete", runID=build["id"], invocationID=invocation,
                             sourceSHA256=build["source_sha256"], processID=1000 + index, scenario=name, mode=mode)
                if name in RENDERING:
                    value["environment"]["viewport"] = name.rsplit("-", 1)[-1] + " offscreen"
                    value["rendering"] = {"cameraPosition": [44, 42, -36], "cameraForward": [0, 0, 1], "view": {}, "animationTime": 8,
                                          "readyColumns": 4, "readyObjects": 256 if name.startswith("render-entities-") else 0,
                                          "pixelSHA256": "a" * 64}
                write_object(folder / (name + ".json"), value)
    return build


class PerformanceComparisonTests(unittest.TestCase):
    def test_smoke_uses_one_process_and_checks_absolute_budgets_and_wall_time(self):
        expected = {"open-first", "map-cold-column", "entity-move", "save-recover", "render-32"}
        for value, duration, status, code in [(100, 3, "passed", 0), (1001, 3, "regression", 1),
                                               (0, 3, "inconclusive", 2), (100, 181, "regression", 1)]:
            with self.subTest(value=value, duration=duration), tempfile.TemporaryDirectory() as directory:
                root = Path(directory).resolve()
                args = SimpleNamespace(artifact=root / "release", output=root / "result")
                artifact = {"xcode": "test", "source_sha256": "a" * 64, "products_sha256": "b" * 64}
                rows = {name: report(milliseconds=value if name == "save-recover" else 100) | {"processID": 1567} for name in expected}
                with patch.object(performance, "read_artifact", return_value=(artifact, root / "test.xctestrun")), \
                        patch.object(performance, "xcode_version", return_value="test"), patch.object(performance, "verify_products"), \
                        patch.object(performance, "source_snapshot", return_value={"sha256": "c" * 64}), \
                        patch.object(performance.time, "monotonic", side_effect=[0, duration]), \
                        patch.object(performance, "measure_process", return_value=("invocation", rows)) as execute, \
                        contextlib.redirect_stdout(io.StringIO()):
                    self.assertEqual(performance.smoke(args), code)
                execute.assert_called_once()
                _, _, mode, build, command = execute.call_args.args
                self.assertEqual(mode, "normal")
                self.assertEqual(build["samples_per_run"], 1)
                self.assertEqual(required_scenarios(build), expected)
                self.assertEqual(len(performance.selectors_for(build)), 5)
                self.assertIn("-xctestrun", command)
                self.assertNotIn("-project", command)
                result = json.loads((args.output / "smoke.json").read_text())
                self.assertEqual(result["status"], status)
                self.assertEqual(result["duration_seconds"], duration)
                self.assertEqual(set(result["scenarios"]), expected)

    def test_alternating_runs_record_twenty_pairs_and_reject_incompatible_processes(self):
        for fault in (None, "reused process", "changed cache"):
            with self.subTest(fault=fault), tempfile.TemporaryDirectory() as directory:
                root = Path(directory).resolve()
                args = SimpleNamespace(reference=root / "A", candidate=root / "B", output=root / "result", pairs=20,
                                       repetitions=1, extended=False, suite="opening", mode="normal")
                runner = "c" * 64
                launches = []

                def artifact(path):
                    source = ("a" if path == args.reference else "b") * 64
                    return {"source_sha256": source, "xcode": "test"}, path / "StructuraPerformance.xctestrun"

                def run_process(folder, _name, command, environment):
                    side = Path(command[command.index("-xctestrun") + 1]).parent.name
                    launches.append(side)
                    source = environment["STRUCTURA_PERFORMANCE_SOURCE_SHA256"]
                    self.assertEqual(source, ("a" if side == "A" else "b") * 64)
                    self.assertEqual(environment["STRUCTURA_DIAGNOSTICS"], "normal")
                    managed = folder / "run/run.json"
                    write_object(managed, {"status": "passed", "sources_unchanged": True, "source_sha256": runner,
                                           "steps": [{"tests": {"result": "Passed", "passedTests": 1, "failedTests": 0}}]})
                    for scenario in OPENING:
                        row = report(milliseconds=100 if side == "A" else 80)
                        row.update(format=2, status="complete", scenario=scenario, fixtureDigest="f" * 64,
                                   processID=1000 if fault == "reused process" else 1000 + len(launches), sourceSHA256=source,
                                   runID=environment["STRUCTURA_PERFORMANCE_RUN_ID"], invocationID=environment["STRUCTURA_PERFORMANCE_INVOCATION_ID"])
                        if len(launches) == 3 and fault == "changed cache":
                            row["cache"] = "warm"
                        write_object(folder / (scenario + ".json"), row)
                    return 0, managed

                with patch.object(performance, "read_artifact", side_effect=artifact), patch.object(performance, "verify_products"), \
                        patch.object(performance, "xcode_version", return_value="test"), \
                        patch.object(performance, "source_snapshot", return_value={"sha256": runner}), \
                        patch.object(performance, "managed_step", side_effect=run_process), contextlib.redirect_stdout(io.StringIO()):
                    self.assertEqual(performance.alternate(args), 2 if fault else 0)
                schedule = json.loads((args.output / "pairs.json").read_text())
                result = json.loads((args.output / "comparison.json").read_text())
                expected = ["A", "B", "B", "A"] * 10
                self.assertEqual(len(schedule["pairs"]), 20)
                self.assertEqual(launches, expected[:len(launches)])
                if fault:
                    self.assertEqual(schedule["status"], "inconclusive")
                    self.assertEqual(result["status"], "inconclusive")
                    self.assertLess(len(launches), 40)
                else:
                    self.assertEqual(schedule["status"], "complete")
                    self.assertEqual(result["status"], "passed")
                    self.assertEqual(len({run["process_id"] for pair in schedule["pairs"] for run in pair["runs"]}), 40)

    def test_changed_prepared_bundle_cannot_run(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            products = root / "products"
            test = products / "Release/StructuraTests.xctest"
            test.mkdir(parents=True)
            executable = test / "executable"
            executable.write_bytes(b"recorded executable")
            xctestrun = products / "StructuraPerformance.xctestrun"
            xctestrun.write_bytes(plistlib.dumps({"StructuraTests": {"TestBundlePath": "__TESTROOT__/Release/StructuraTests.xctest",
                "DependentProductPaths": ["__TESTROOT__/Release/StructuraTests.xctest"],
                "TestHostPath": "__PLATFORMS__/MacOSX.platform/Developer/Library/Xcode/Agents/xctest"}}))
            write_object(root / "build/run.json", {"status": "passed", "sources_unchanged": True, "head": "test", "source_sha256": "a" * 64})
            write_object(root / "artifact.json", {"format": 1, "build_report": "build/run.json", "head": "test", "source_sha256": "a" * 64,
                "products_sha256": products_digest(products), "xctestrun": xctestrun.name, "binary_uuids": ["uuid"], "symbol_uuids": ["uuid"]})
            self.assertEqual(performance.read_artifact(root)[1], xctestrun)
            executable.write_bytes(b"changed executable")
            with self.assertRaisesRegex(ValueError, "Release products changed"):
                performance.read_artifact(root)

    def test_faster_result_does_not_hide_cpu_and_memory_regressions(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            collection(root / "before")
            collection(root / "after", milliseconds=80, cpu=160, resident=200, footprint=160)
            result = compare(root / "before", root / "after")
            self.assertEqual(result["status"], "regression")
            metrics = result["scenarios"]["open-first"]["metrics"]
            self.assertEqual(metrics["milliseconds"]["status"], "passed")
            for metric in ["cpuMilliseconds", "residentAfter", "footprintAfter"]:
                self.assertEqual(metrics[metric]["status"], "regression")

    def test_unknown_resource_metric_cannot_become_zero_or_pass(self):
        for key in ["cpuMilliseconds", "residentAfter", "footprintAfter"]:
            with self.subTest(key=key), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                collection(root / "before")
                collection(root / "after", milliseconds=80)
                for path in (root / "after").glob("[0-9][0-9][0-9]-normal/open-*.json"):
                    value = json.loads(path.read_text()); value["samples"][0][key] = None; write_object(path, value)
                result = compare(root / "before", root / "after")
                self.assertEqual(result["status"], "inconclusive")
                self.assertEqual(result["scenarios"]["open-first"]["metrics"][key]["status"], "inconclusive")
                self.assertEqual(result["scenarios"]["open-first"]["metrics"]["milliseconds"]["status"], "passed")

    def test_zero_and_negative_memory_deltas_keep_valid_snapshot_verdicts(self):
        for delta in [0, -20]:
            with self.subTest(delta=delta), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                for variant in ["before", "after"]:
                    collection(root / variant)
                    for path in (root / variant).glob("[0-9][0-9][0-9]-normal/open-*.json"):
                        value = json.loads(path.read_text())
                        value["samples"][0]["residentBefore"] = 100 - delta
                        value["samples"][0]["footprintBefore"] = 80 - delta
                        write_object(path, value)
                result = compare(root / "before", root / "after")
                self.assertEqual(result["status"], "passed")
                self.assertEqual(result["scenarios"]["open-first"]["metrics"]["residentAfter"]["before_median"], 100)
                self.assertIn("snapshots", result["memory_sampling"])

    def test_resource_allowance_must_be_identical_and_predefined(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            policy = {"cpuMilliseconds": 2, "residentBytes": 10, "footprintBytes": 4}
            collection(root / "before", allowances=policy)
            collection(root / "after", milliseconds=99, cpu=81, resident=105, footprint=83, allowances=policy)
            self.assertEqual(compare(root / "before", root / "after")["status"], "passed")
            for path in (root / "after").glob("[0-9][0-9][0-9]-normal/open-*.json"):
                value = json.loads(path.read_text()); value["resourceAllowances"]["residentBytes"] = 11; write_object(path, value)
            result = compare(root / "before", root / "after")
            self.assertEqual(result["status"], "inconclusive")
            self.assertEqual(result["scenarios"]["open-first"]["metrics"]["milliseconds"]["status"], "passed")

    def test_missing_resource_policy_is_not_assumed_to_be_zero(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            collection(root / "before")
            collection(root / "after", milliseconds=80)
            for path in (root / "after").glob("[0-9][0-9][0-9]-normal/open-*.json"):
                value = json.loads(path.read_text()); del value["resourceAllowances"]; write_object(path, value)
            self.assertEqual(compare(root / "before", root / "after")["status"], "inconclusive")

    def test_complete_looking_legacy_reports_cannot_prove_a_completed_run(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for index in range(20):
                folder = root / f"{index:03}-normal"
                folder.mkdir()
                (folder / "save.json").write_text(json.dumps(report()))
            result = compare(root, root)
            self.assertEqual(result["status"], "inconclusive")

    def test_unfinished_mixed_or_unverified_collection_cannot_pass(self):
        cases = [("build.json", "status", "running"), ("build.json", "sources_unchanged", False),
                 ("build.json", "symbol_uuids", ["other"]), ("build.json", "process_runs_per_mode", 21),
                 ("build/run.json", "source_sha256", "other"), ("000-normal/run/managed.json", "status", "interrupted"),
                 ("000-normal/run/managed.json", "sources_unchanged", False),
                 ("000-normal/open-first.json", "sourceSHA256", "other"), ("000-normal/open-first.json", "runID", "other"),
                 ("000-normal/open-first.json", "invocationID", "other"), ("000-normal/open-first.json", "processID", 0),
                 ("000-normal/open-first.json", "status", "failed"), ("000-normal/open-first.json", "samples", [])]
        for relative, key, value in cases:
            with self.subTest(relative=relative, key=key), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                collection(root)
                path = root / relative
                data = json.loads(path.read_text()); data[key] = value; write_object(path, data)
                self.assertEqual(compare(root, root)["status"], "inconclusive")

    def test_thermal_state_on_either_sample_boundary_is_required(self):
        for key in ["thermalBefore", "thermalAfter"]:
            for state in [None, 1]:
                with self.subTest(key=key, state=state), tempfile.TemporaryDirectory() as directory:
                    root = Path(directory)
                    collection(root)
                    path = root / "000-normal/open-first.json"
                    value = json.loads(path.read_text()); value["samples"][0][key] = state; write_object(path, value)
                    self.assertEqual(compare(root, root)["status"], "inconclusive")

    def test_collection_failure_saves_diagnostics_and_keeps_the_baseline(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            baseline = root / "baseline/marker"
            baseline.parent.mkdir(); baseline.write_text("previous result")
            args = SimpleNamespace(output=root / "candidate", derived=root / "derived", pairs=1, repetitions=1,
                                   extended=False, suite="opening", profile=False, baseline=baseline.parent)
            def failed_build(folder, name, command, environment=None):
                path = folder / "run/run.json"
                write_object(path, {"status": "failed", "reason": "Synthetic build refusal"})
                return 1, path
            with patch.object(performance, "managed_step", side_effect=failed_build), contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(performance.run(args), 1)
            metadata = json.loads((args.output / "build.json").read_text())
            self.assertEqual(metadata["status"], "failed")
            self.assertTrue(metadata["sources_unchanged"])
            self.assertTrue((args.output / metadata["build_report"]).exists())
            self.assertEqual(json.loads((args.output / "comparison.json").read_text())["status"], "inconclusive")
            self.assertEqual(baseline.read_text(), "previous result")

    def test_measurement_environment_is_restored_after_failure(self):
        with patch.dict(performance.os.environ, {"STRUCTURA_DIAGNOSTICS": "original"}):
            with self.assertRaises(RuntimeError):
                with performance.measurement_environment({"STRUCTURA_DIAGNOSTICS": "off", "STRUCTURA_MEASUREMENT_TEST": "yes"}):
                    raise RuntimeError("stopped")
            self.assertEqual(performance.os.environ["STRUCTURA_DIAGNOSTICS"], "original")
            self.assertNotIn("STRUCTURA_MEASUREMENT_TEST", performance.os.environ)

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

    def test_rendering_suite_requires_three_distinct_scenes_at_two_sizes(self):
        self.assertEqual(required_scenarios({"suite": "rendering", "extended": False}), {
            "render-terrain-256x160", "render-terrain-960x600", "render-mixed-256x160", "render-mixed-960x600",
            "render-entities-256x160", "render-entities-960x600",
        })

    def test_rendering_comparison_requires_ready_objects_and_matching_pixels(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            reference, candidate = root / "before", root / "after"
            collection(reference, suite="rendering")
            collection(candidate, milliseconds=70, suite="rendering")
            path = candidate / "005-normal/render-entities-960x600.json"
            value = json.loads(path.read_text())
            value["rendering"]["pixelSHA256"] = "b" * 64
            write_object(path, value)
            result = compare(reference, candidate)
            self.assertEqual(result["status"], "inconclusive")
            self.assertEqual(result["scenarios"]["render-entities-960x600"]["status"], "inconclusive")
            self.assertEqual(result["scenarios"]["render-terrain-960x600"]["status"], "passed")
            value["rendering"]["readyObjects"] = 255
            write_object(path, value)
            result = compare(reference, candidate)
            self.assertEqual(result["status"], "inconclusive")
            self.assertIn("Rendering control is missing or incomplete", result["reason"])

    def test_missing_interaction_variant_is_inconclusive(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            collection(root, suite="interaction")
            for index in range(20):
                (root / f"{index:03}-normal/entity-drag-apply.json").unlink()
            result = compare(root, root)
            self.assertEqual(result["status"], "inconclusive")
            self.assertIn("incomplete", result["reason"])

    def test_missing_editing_variant_is_inconclusive(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            collection(root, suite="editing")
            for index in range(20):
                (root / f"{index:03}-normal/edit-stroke-2000.json").unlink()
            result = compare(root, root)
            self.assertEqual(result["status"], "inconclusive")
            self.assertIn("incomplete", result["reason"])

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
            collection(before, modes=("off", "normal"))
            collection(after, milliseconds=102, cpu=80.4)
            result = compare(before, after)
            self.assertEqual(result["status"], "regression")
            self.assertEqual(result["scenarios"]["open-first"]["metrics"]["milliseconds"]["allowed_change"], 0)
            overhead = compare(before, after, overhead=True)
            self.assertEqual(overhead["status"], "passed")
            self.assertEqual(overhead["scenarios"]["open-first"]["metrics"]["cpuMilliseconds"]["allowed_change"], 0.01)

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
