import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
from types import SimpleNamespace
import unittest
import xml.etree.ElementTree as ET
from unittest.mock import patch

import dev
import dev_runs
import package_app


class DevelopmentCommandsTests(unittest.TestCase):
    def test_package_resources_prefer_current_products_and_respect_explicit_overrides(self):
        command = ["swift", "test", "--scratch-path", str(self.root / "build/dev/derived/swift-debug"), "--configuration", "debug"]
        with patch.dict(os.environ, {"PATH": "existing"}, clear=True):
            environment = dev_runs.command_environment(command)
            self.assertEqual(environment["PACKAGE_RESOURCE_BUNDLE_PATH"], str(self.root / "build/dev/derived/swift-debug/out/Products/Debug"))
            self.assertEqual(environment["PATH"], "existing")
            self.assertNotIn("PACKAGE_RESOURCE_BUNDLE_PATH", os.environ)
            self.assertNotIn("PACKAGE_RESOURCE_BUNDLE_PATH", dev_runs.command_environment(["xcodebuild", "test"]))
        for key in ["PACKAGE_RESOURCE_BUNDLE_PATH", "PACKAGE_RESOURCE_BUNDLE_URL"]:
            with patch.dict(os.environ, {key: "explicit"}, clear=True):
                environment = dev_runs.command_environment(command)
                self.assertEqual(environment[key], "explicit")
                self.assertEqual(set(environment), {key})

    def test_retention_keeps_five_owned_reports_and_preserves_running_and_foreign_data(self):
        folder = self.root / "build/dev"
        for number in range(dev_runs.MAX_RUNS + 2):
            run = folder / "runs" / f"20261030T00000{number}.000000Z-fixture"
            run.mkdir(parents=True)
            (run / "run.json").write_text(json.dumps({"owner": dev_runs.RUN_OWNER, "status": "passed"}))
        running = folder / "runs/running"
        running.mkdir()
        (running / "run.json").write_text(json.dumps({"owner": dev_runs.RUN_OWNER, "status": "running"}))
        foreign = folder / "runs/foreign"
        foreign.mkdir()
        (foreign / "run.json").write_text(json.dumps({"status": "passed"}))
        dev_runs.prune_runs(folder)
        self.assertEqual(len(list((folder / "runs").glob("2026*"))), dev_runs.MAX_RUNS)
        self.assertTrue(running.is_dir())
        self.assertTrue(foreign.is_dir())

    def test_successful_output_is_compacted_and_failed_evidence_is_preserved(self):
        folder = self.root / "run"
        folder.mkdir()
        log = folder / "test.log"
        log.write_bytes(b"x" * (dev_runs.MAX_LOG_BYTES + 100))
        bundle = folder / "test.xcresult"
        bundle.mkdir()
        step = {"status": "failed", "log": str(log), "command": ["xcodebuild", "-resultBundlePath", str(bundle)], "tests": {"result": "Failed"}}
        dev_runs.compact_output(step, folder)
        self.assertTrue(bundle.exists())
        self.assertGreater(log.stat().st_size, dev_runs.MAX_LOG_BYTES)
        step.update(status="passed", tests={"result": "Passed"})
        timings = [{"test": "Suite/testSlow", "seconds": 2.5, "result": "Passed"}]
        with patch.object(dev_runs, "xcresult_test_times", return_value=timings) as extract:
            dev_runs.compact_output(step, folder)
        extract.assert_called_once_with(bundle)
        self.assertEqual(step["tests"]["slowestTests"], timings)
        self.assertFalse(bundle.exists())
        self.assertTrue(step["log_truncated"])
        self.assertLess(log.stat().st_size, dev_runs.MAX_LOG_BYTES + 100)

    def test_xcode_timings_keep_twenty_cases_without_counting_suites_or_case_runs(self):
        cases = [{"nodeType": "Test Case", "nodeIdentifier": f"Suite/test{index}", "durationInSeconds": index + 0.25, "result": "Passed",
                  "children": [{"nodeType": "Test Case Run", "durationInSeconds": 10000, "name": "run"}]} for index in range(25)]
        for seconds in [None, -1, float("nan"), float("inf"), "15 s", True]:
            cases.append({"nodeType": "Test Case", "name": "Invalid", "durationInSeconds": seconds})
        value = {"testNodes": [{"nodeType": "Test Suite", "name": "Suite", "durationInSeconds": 20000, "children": cases}]}
        with patch.object(dev_runs.subprocess, "check_output", return_value=json.dumps(value)):
            timings = dev_runs.xcresult_test_times(self.root / "report.xcresult")
        self.assertEqual(len(timings), 20)
        self.assertEqual(timings[0], {"test": "Suite/test24", "seconds": 24.25, "result": "Passed"})
        self.assertEqual(timings[-1]["test"], "Suite/test5")

    def test_missing_timing_data_is_recorded_without_retaining_successful_bundles_or_changing_test_results(self):
        folder = self.root / "timing-unavailable"
        folder.mkdir()
        log = folder / "test.log"
        log.write_text("passed")
        bundle = folder / "test.xcresult"
        bundle.mkdir()
        step = {"status": "passed", "log": str(log), "command": ["xcodebuild", "-resultBundlePath", str(bundle)], "tests": {"result": "Passed"}}
        with patch.object(dev_runs, "xcresult_test_times", side_effect=ValueError("No timing tree")):
            dev_runs.compact_output(step, folder)
        self.assertEqual(step["status"], "passed")
        self.assertEqual(step["tests"]["result"], "Passed")
        self.assertEqual(step["timing_error"], "No timing tree")
        self.assertFalse(bundle.exists())

    def test_storage_budget_refuses_low_free_space_before_measuring_output(self):
        with patch.object(dev_runs.shutil, "disk_usage", return_value=SimpleNamespace(free=dev_runs.MIN_FREE_BYTES-1)), \
                patch.object(dev_runs.subprocess, "run") as measure:
            with self.assertRaisesRegex(ValueError, "need at least 30 GiB"):
                dev_runs.require_storage_budget(self.root)
            measure.assert_not_called()

    def test_storage_budget_refuses_oversized_build_without_deleting_it(self):
        build = self.root / "build"
        build.mkdir()
        marker = build / "keep.txt"
        marker.write_text("preserve")
        with patch.object(dev_runs.shutil, "disk_usage", return_value=SimpleNamespace(free=40*dev_runs.GIB)), \
                patch.object(dev_runs.subprocess, "run", return_value=SimpleNamespace(stdout=str(21*dev_runs.GIB//1024)+"\tbuild\n")):
            with self.assertRaisesRegex(ValueError, "limit is 20 GiB"):
                dev_runs.require_storage_budget(self.root)
        self.assertEqual(marker.read_text(), "preserve")

    def test_storage_measurement_failure_refuses_heavy_work(self):
        (self.root / "build").mkdir()
        with patch.object(dev_runs.shutil, "disk_usage", return_value=SimpleNamespace(free=40*dev_runs.GIB)):
            for output in ("", "not-a-size\tbuild\n"):
                with self.subTest(output=output), patch.object(dev_runs.subprocess, "run", return_value=SimpleNamespace(stdout=output)):
                    with self.assertRaisesRegex(ValueError, "invalid build size"):
                        dev_runs.require_storage_budget(self.root)
            with patch.object(dev_runs.subprocess, "run", side_effect=subprocess.TimeoutExpired("du", 60)):
                with self.assertRaisesRegex(ValueError, "within 60 seconds"):
                    dev_runs.require_storage_budget(self.root)

    def test_release_launch_avoids_metal_debug_overhead_and_debug_launch_keeps_validation(self):
        schemes = dev.ROOT / "Structura.xcodeproj/xcshareddata/xcschemes"
        for name in ["Structura", "StructuraPerformance"]:
            launch = ET.parse(schemes / (name + ".xcscheme")).getroot().find("LaunchAction")
            self.assertEqual(launch.get("buildConfiguration"), "Release")
            self.assertEqual(launch.get("enableGPUValidationMode"), "1")
            self.assertEqual(launch.get("enableGPUFrameCaptureMode"), "3")
        debug = ET.parse(schemes / "StructuraDebug.xcscheme").getroot()
        self.assertEqual(debug.find("LaunchAction").get("buildConfiguration"), "Debug")
        self.assertIsNone(debug.find("LaunchAction").get("enableGPUValidationMode"))
        self.assertIsNone(debug.find("TestAction").get("enableGPUValidationMode"))

    def setUp(self):
        git_variables = subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).splitlines()
        environment = {name: value for name, value in os.environ.items() if name not in git_variables}
        isolated_environment = patch.dict(os.environ, environment, clear=True)
        isolated_environment.start()
        self.addCleanup(isolated_environment.stop)
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.source = self.root / "Modules/Engine/WorldModel/Sources/Value.swift"
        self.source.parent.mkdir(parents=True)
        self.source.write_text("struct Value {}\n")
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        subprocess.run(["git", "-C", str(self.root), "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                        "commit", "--allow-empty", "-qm", "Fixture"], check=True)

    def run_step(self, code, inconclusive=()):
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            result = dev_runs.run_steps(self.root, "fixture", lambda folder: [
                ("fixture", [sys.executable, "-c", code], inconclusive)])
        return result, dev_runs.latest_run(self.root)

    def test_nested_fixture_does_not_inherit_a_foreign_git_index(self):
        subprocess.run(["git", "-C", str(self.root), "add", "."], check=True)
        environment = dict(os.environ, GIT_INDEX_FILE=str(self.root / ".git/index"))
        code = ("import unittest; import test_dev; "
                "suite = unittest.TestSuite([test_dev.DevelopmentCommandsTests('test_unfinished_run_is_not_a_success')]); "
                "result = unittest.TextTestRunner().run(suite); raise SystemExit(not result.wasSuccessful())")
        result = subprocess.run([sys.executable, "-c", code], cwd=Path(__file__).parent,
                                env=environment, capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_pre_commit_refuses_changes_to_the_effective_index(self):
        hooks = Path(__file__).resolve().parent / "hooks"
        git = ["git", "-C", str(self.root)]
        commit = [*git, "-c", f"core.hooksPath={hooks}", "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                  "commit", "-qm", "Fixture changes"]
        head = subprocess.check_output([*git, "rev-parse", "HEAD"])
        (self.root / "picked.txt").write_text("Reviewed\n")
        (self.root / "late.txt").touch()
        subprocess.run([*git, "add", "--", "picked.txt"], check=True)
        subprocess.run([*git, "add", "-N", "--", "late.txt"], check=True)
        dev = self.root / "dev"
        check = "#!/bin/sh\nset -eu\n[ \"$STRUCTURA_FORMAT_STAGED\" = 1 ]\n[ \"$*\" = 'check --quick' ]\n"
        dev.write_text(check + "git add -- late.txt\n")
        dev.chmod(0o700)

        partial = ["--", "picked.txt"]
        alternate = dict(os.environ, GIT_INDEX_FILE=str(self.root / "alternate.index"))
        subprocess.run([*git, "read-tree", "HEAD"], env=alternate, check=True)
        subprocess.run([*git, "add", "--", "picked.txt"], env=alternate, check=True)
        for mode, selection, environment in (("default", [], None), ("path", partial, None), ("alternate", [], alternate)):
            with self.subTest(mode=mode):
                result = subprocess.run([*commit, *selection], env=environment, capture_output=True, text=True, timeout=10)
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn("Staged Git content changed during pre-commit checks", result.stderr)
                self.assertEqual(subprocess.check_output([*git, "rev-parse", "HEAD"]), head)

        dev.write_text(check + "touch picked.txt\ngit update-index --refresh\n")
        (self.root / "picked.txt").write_text("Selected working content\n")
        subprocess.run([*commit, *partial], check=True, capture_output=True, timeout=10)
        committed_paths = [*git, "diff-tree", "--no-commit-id", "--name-only", "-r", "HEAD"]
        self.assertEqual(subprocess.check_output(committed_paths).splitlines(), [b"picked.txt"])
        self.assertEqual(subprocess.check_output([*git, "show", "HEAD:picked.txt"]), b"Selected working content\n")
        remaining = subprocess.check_output([*git, "diff", "--cached", "--name-only"])
        self.assertEqual(remaining.splitlines(), [b"late.txt"])

        default_index = [*git, "ls-files", "--stage", "-z"]
        default_entries = subprocess.check_output(default_index)
        (self.root / "alternate.txt").write_text("Selected through GIT_INDEX_FILE\n")
        subprocess.run([*git, "read-tree", "HEAD"], env=alternate, check=True)
        subprocess.run([*git, "add", "--", "alternate.txt"], env=alternate, check=True)
        subprocess.run(commit, env=alternate, check=True, capture_output=True, timeout=10)
        self.assertEqual(subprocess.check_output(committed_paths).splitlines(), [b"alternate.txt"])
        self.assertEqual(subprocess.check_output(default_index), default_entries)

    def test_failure_is_recorded_and_stops_following_steps(self):
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            result = dev_runs.run_steps(self.root, "failure", lambda folder: [
                ("failure", [sys.executable, "-c", "raise SystemExit(7)"], []),
                ("unexpected", [sys.executable, "-c", "raise SystemExit(0)"], [])])
        report = dev_runs.latest_run(self.root)
        self.assertEqual(result, 7)
        self.assertEqual(report["status"], "failed")
        self.assertEqual(len(report["steps"]), 1)
        self.assertEqual(report["steps"][0]["exit_code"], 7)

    def test_source_change_invalidates_a_successful_process(self):
        code = "from pathlib import Path; Path('Modules/Engine/WorldModel/Sources/Value.swift').write_text('struct Changed {}')"
        result, report = self.run_step(code)
        self.assertEqual(result, 1)
        self.assertEqual(report["status"], "changed")
        self.assertEqual(report["changed_sources"], ["Modules/Engine/WorldModel/Sources/Value.swift"])

    def package_fixture(self, code, missing_archive=False):
        output = self.root / "build/package"

        def populate(folder, value):
            for name in ("Structura.app", "symbols"):
                path = folder / name
                path.mkdir(parents=True)
                (path / "payload").write_text(value)
            (folder / package_app.SYMBOLS).write_text(value)
            if not missing_archive or folder == output:
                (folder / package_app.ARCHIVE).write_text(value)

        def prepare(folder):
            plan = dev.steps_for(SimpleNamespace(command="package"), folder)
            self.assertEqual(plan[-1][1][-1], str(folder))
            populate(folder / "package", "new")
            return [("package", [sys.executable, "-c", code], [])]

        populate(output, "previous")
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            result = dev_runs.run_steps(self.root, "package", prepare, package_app.finish_package)
        run = dev_runs.latest_run(self.root)
        self.assertEqual(run["exit_code"], result)
        self.assertFalse((Path(run["directory"]) / "package").exists())
        for name in ("Structura.app/payload", "symbols/payload", package_app.SYMBOLS, package_app.ARCHIVE):
            self.assertEqual((output / name).read_text(), "previous" if result else "new")
        return run

    def test_package_replaces_both_archives_only_on_success(self):
        self.assertEqual(self.package_fixture("pass")["status"], "passed")

    def test_package_keeps_previous_release_when_sources_change(self):
        code = "from pathlib import Path; Path('Modules/Engine/WorldModel/Sources/Value.swift').write_text('changed')"
        self.assertEqual(self.package_fixture(code)["status"], "changed")

    def test_package_keeps_previous_release_when_only_head_changes(self):
        code = ("import subprocess; subprocess.run(['git', '-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', "
                "'commit', '--allow-empty', '-qm', 'New head'], check=True)")
        run = self.package_fixture(code)
        self.assertEqual(run["status"], "failed")
        self.assertTrue(run["sources_unchanged"])
        self.assertIn("HEAD changed", run["reason"])

    def test_failed_package_never_publishes_partial_output(self):
        self.assertEqual(self.package_fixture("raise SystemExit(2)")["exit_code"], 2)

    def test_package_restores_symbols_and_application_if_archive_replacement_fails(self):
        self.assertEqual(self.package_fixture("pass", missing_archive=True)["status"], "failed")

    def test_package_sources_are_tracked_and_generated_files_are_excluded(self):
        module = self.root / "Modules/Core/Sources/Value.swift"
        module.parent.mkdir(parents=True)
        module.write_text("struct Value {}")
        before = dev_runs.source_snapshot(self.root)
        generated = self.root / "Modules/.build/generated.swift"
        generated.parent.mkdir(parents=True)
        generated.write_text("struct Generated {}")
        self.assertEqual(before, dev_runs.source_snapshot(self.root))
        module.write_text("struct Changed {}")
        self.assertNotEqual(before["sha256"], dev_runs.source_snapshot(self.root)["sha256"])

    def test_project_skill_instructions_and_invocation_policy_are_part_of_the_snapshot(self):
        folder = self.root / ".agents/skills/example"
        folder.mkdir(parents=True)
        skill = folder / "SKILL.md"
        skill.write_text("---\nname: example\ndescription: Example\n---\nOriginal\n")
        before = dev_runs.source_snapshot(self.root)
        skill.write_text(skill.read_text().replace("Original", "Updated"))
        changed = dev_runs.source_snapshot(self.root)
        self.assertNotEqual(before["sha256"], changed["sha256"])
        (folder / "agents").mkdir()
        (folder / "agents/openai.yaml").write_text("policy:\n  allow_implicit_invocation: false\n")
        self.assertNotEqual(changed["sha256"], dev_runs.source_snapshot(self.root)["sha256"])

    def test_native_formatter_configuration_is_part_of_the_snapshot(self):
        configuration = self.root / ".clang-format"
        before = dev_runs.source_snapshot(self.root)
        configuration.write_text("BasedOnStyle: LLVM\nIndentWidth: 4\n")
        after = dev_runs.source_snapshot(self.root)
        self.assertNotEqual(before["sha256"], after["sha256"])
        self.assertIn(".clang-format", after["files"])

    def test_repointing_a_skill_directory_link_changes_the_snapshot(self):
        first = self.root / ".agents/skills/first"
        second = self.root / ".agents/skills/second"
        first.mkdir(parents=True)
        second.mkdir()
        (first / "SKILL.md").write_text("Same instructions\n")
        (second / "SKILL.md").write_text("Same instructions\n")
        link = self.root / ".claude/skills/example"
        link.parent.mkdir(parents=True)
        link.symlink_to("../../.agents/skills/first", target_is_directory=True)
        before = dev_runs.source_snapshot(self.root)
        link.unlink()
        link.symlink_to("../../.agents/skills/second", target_is_directory=True)
        after = dev_runs.source_snapshot(self.root)
        self.assertNotEqual(before["sha256"], after["sha256"])
        self.assertIn(str(link.relative_to(self.root)), after["files"])
        link.unlink()
        link.symlink_to("../../.agents/skills/missing", target_is_directory=True)
        self.assertIn(str(link.relative_to(self.root)), dev_runs.source_snapshot(self.root)["files"])

    def test_failed_process_preserves_available_test_counts_and_exit_code(self):
        counts = {"passedTests": 2, "failedTests": 1}
        with patch.object(dev_runs, "test_summary", return_value=counts):
            result, report = self.run_step("raise SystemExit(7)")
        self.assertEqual(result, 7)
        self.assertEqual(report["steps"][0]["tests"], counts)
        self.assertEqual(report["status"], "failed")

    def test_failed_test_process_without_a_summary_keeps_its_error(self):
        with patch.object(dev_runs, "test_summary", side_effect=ValueError("Test summary is missing")):
            result, report = self.run_step("raise SystemExit(7)")
        self.assertEqual(result, 7)
        self.assertEqual(report["status"], "failed")
        self.assertEqual(report["steps"][0]["status"], "failed")
        self.assertEqual(report["steps"][0]["exit_code"], 7)
        self.assertEqual(report["steps"][0]["summary_error"], "Test summary is missing")
        self.assertNotIn("tests", report["steps"][0])

    def test_failure_names_survive_a_quiet_log_tail_without_truncating_the_saved_report(self):
        failure = {"testIdentifierString": "MapWorkflowTests/testExactHits()", "failureText": "Crash: xctest\n" + "geometry" * 2000}
        counts = {"result": "Failed", "passedTests": 2, "failedTests": 1, "testFailures": [failure]}
        errors = io.StringIO()
        with patch.object(dev_runs, "test_summary", return_value=counts), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(errors):
            result = dev_runs.run_steps(self.root, "failure", lambda folder: [
                ("tests", [sys.executable, "-c", "print('finished\\n'*50); raise SystemExit(65)"], [])])
        self.assertEqual(result, 65)
        output = errors.getvalue()
        self.assertIn("MapWorkflowTests/testExactHits(): Crash: xctest", output)
        self.assertIn("full failure in report", output)
        self.assertIn("run.json", output)
        self.assertLess(len(output), 2000)
        report = dev_runs.latest_run(self.root)
        self.assertEqual(report["status"], "failed")
        self.assertEqual(report["steps"][0]["tests"], counts)

    def test_failure_output_is_bounded_and_keeps_the_total_count(self):
        failures = [{"testName": f"test{index}", "failureText": "XCTAssertEqual failed"} for index in range(100)]
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors):
            dev_runs.print_test_failures({"testFailures": failures}, self.root / "run.json")
        self.assertIn("Test failures (100", errors.getvalue())
        self.assertIn("test9:", errors.getvalue())
        self.assertNotIn("test10:", errors.getvalue())
        self.assertIn("90 more failures", errors.getvalue())

    def test_successful_exit_does_not_override_incomplete_test_results(self):
        for status in ["Failed", "Cancelled", "Unknown", None]:
            with self.subTest(result=status):
                counts = {"totalTestCount": 3, "passedTests": 2, "failedTests": 0, "skippedTests": 1}
                if status is not None:
                    counts["result"] = status
                with patch.object(dev_runs, "test_summary", return_value=counts):
                    result, report = self.run_step("raise SystemExit(0)")
                self.assertEqual(result, 1)
                self.assertEqual(report["status"], "failed")
                self.assertEqual(report["steps"][0]["status"], "failed")
                self.assertEqual(report["steps"][0]["exit_code"], 0)
                self.assertEqual(report["steps"][0]["tests"], counts)

    def test_passed_test_results_preserve_executed_and_skipped_counts(self):
        counts = {"result": "Passed", "totalTestCount": 3, "passedTests": 2, "failedTests": 0, "skippedTests": 1}
        with patch.object(dev_runs, "test_summary", return_value=counts):
            result, report = self.run_step("raise SystemExit(0)")
        self.assertEqual(result, 0)
        self.assertEqual(report["status"], "passed")
        self.assertEqual(report["steps"][0]["tests"], counts)

    def test_inconclusive_measurement_is_not_reported_as_passed(self):
        result, report = self.run_step("raise SystemExit(2)", [2])
        self.assertEqual(result, 2)
        self.assertEqual(report["status"], "inconclusive")

    def test_missing_executable_is_a_recorded_failure(self):
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            result = dev_runs.run_steps(self.root, "missing", lambda folder: [("missing", ["/missing/command"], [])])
        self.assertEqual(result, 1)
        self.assertEqual(dev_runs.latest_run(self.root)["status"], "failed")

    def test_unfinished_run_is_not_a_success(self):
        path = self.root / "build/dev/runs/fixture/run.json"
        path.parent.mkdir(parents=True)
        dev_runs.write_json(path, {"status": "running", "pid": 123})
        with patch.object(dev_runs, "process_alive", return_value=False):
            self.assertEqual(dev_runs.latest_run(self.root)["status"], "interrupted")

    def test_existing_runner_blocks_a_second_run(self):
        folder = self.root / "build/dev"
        folder.mkdir(parents=True)
        with (folder / "runner.lock").open("a") as lock:
            dev_runs.fcntl.flock(lock, dev_runs.fcntl.LOCK_EX | dev_runs.fcntl.LOCK_NB)
            with contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(dev_runs.run_steps(self.root, "blocked", lambda path: []), 1)
        self.assertFalse((folder / "runs").exists())

    def test_status_ignores_foreign_run_directories_that_sort_after_managed_runs(self):
        result, expected = self.run_step("pass")
        self.assertEqual(result, 0)
        foreign = self.root / "build/dev/runs/architecture-baseline-failures-20261026/run.json"
        foreign.parent.mkdir()
        dev_runs.write_json(foreign, {"command": ["xcodebuild"], "pid": 123})
        actual = dev_runs.latest_run(self.root)
        self.assertEqual(actual["directory"], expected["directory"])
        self.assertEqual(actual["status"], "passed")

    def test_status_does_not_report_a_previous_success_when_the_latest_report_is_invalid(self):
        self.run_step("pass")
        latest = self.root / "build/dev/runs/99991231T235959.999999Z-corrupt/run.json"
        latest.parent.mkdir()
        for data in ['{', '[]', '{}', '{"status": []}', '{"status":"unknown"}']:
            with self.subTest(data=data):
                latest.write_text(data)
                self.assertEqual(dev_runs.latest_run(self.root)["status"], "unavailable")

    def test_status_checks_a_running_process_id_before_using_it(self):
        path = self.root / "build/dev/runs/fixture/run.json"
        path.parent.mkdir(parents=True)
        for pid in [None, True, "123", 0, -1, 1 << 63]:
            with self.subTest(pid=pid), patch.object(dev_runs, "process_alive") as alive:
                dev_runs.write_json(path, {"status": "running", "pid": pid})
                self.assertEqual(dev_runs.latest_run(self.root)["status"], "unavailable")
                alive.assert_not_called()

    def test_targeted_tests_include_existing_classes_and_keep_arguments_separate(self):
        selectors = dev.test_selectors(["maps"])
        self.assertIn("StructuraTests/MapSessionTests", selectors)
        command = dev.xcode_command("test", "Release", Path("/tmp/path with spaces"), selectors)
        self.assertIn("/tmp/path with spaces/release.xcresult", command)
        self.assertIn("ENABLE_TESTABILITY=YES", command)
        self.assertTrue(any(value.startswith("-only-testing:") for value in command))
        with self.assertRaises(ValueError):
            dev.test_selectors(["MissingTests"])

    def test_visible_application_host_is_explicit_and_excludes_package_or_full_suites(self):
        selectors = ["StructuraTests/LivePreviewMeasurementsTests"]
        normal = dev.xcode_command("test", "Release", self.root / "run", selectors)
        hosted = dev.xcode_command("test", "Release", self.root / "run", selectors, app_host=True)
        self.assertFalse(any(value.startswith("TEST_HOST") for value in normal))
        self.assertIn("TEST_HOST=$(TEST_HOST_$(TARGET_NAME))", hosted)
        self.assertIn("BUNDLE_LOADER=$(TEST_HOST)", hosted)
        self.assertIn("TEST_HOST_StructuraTests=" + str(dev.ROOT / "build/dev/derived/release/Build/Products/Release/Structura.app/Contents/MacOS/Structura"), hosted)
        for groups in [["RuntimeMetricsTests"], ["all"]]:
            with self.subTest(groups=groups), self.assertRaisesRegex(ValueError, "explicit StructuraTests"):
                dev.steps_for(SimpleNamespace(command="test", groups=groups, app_host=True), self.root / "run")

    def test_safety_audit_reuses_debug_cache_and_keeps_memory_review_out_of_normal_tests(self):
        steps = dev.steps_for(SimpleNamespace(command="audit"), self.root / "run")
        self.assertEqual([step[0] for step in steps], ["force-review", "memory-safety", "launcher-safety", "safety-summary"])
        audit = steps[1][1]
        normal = dev.package_test_command("Debug")
        self.assertEqual(audit[audit.index("--scratch-path") + 1], normal[normal.index("--scratch-path") + 1])
        self.assertEqual(audit[audit.index("--jobs") + 1], "2")
        self.assertIn("-strict-memory-safety", audit)
        self.assertIn("-Wwarning", audit)
        self.assertIn("StrictMemorySafety", audit)
        self.assertNotIn("-no-warnings-as-errors", audit)
        self.assertNotIn("-strict-memory-safety", normal)

    def test_explicit_profile_reaches_xctest_without_forwarding_unrelated_environment(self):
        supplied = {"STRUCTURA_PERFORMANCE": "1", "STRUCTURA_PERFORMANCE_OUTPUT": "/tmp/profile with spaces",
                    "STRUCTURA_PERFORMANCE_REPETITIONS": "2", "STRUCTURA_UNRELATED": "local"}
        received = []
        with patch.dict(dev.os.environ, supplied, clear=True), patch.object(dev.sys, "argv", ["dev", "test", "BrushFootprintTests"]), \
                patch.object(dev, "run_steps", side_effect=lambda *args: received.append(dict(dev.os.environ)) or 0):
            self.assertEqual(dev.main(), 0)
        self.assertEqual(received[0]["TEST_RUNNER_STRUCTURA_PERFORMANCE"], "1")
        self.assertEqual(received[0]["TEST_RUNNER_STRUCTURA_PERFORMANCE_OUTPUT"], "/tmp/profile with spaces")
        self.assertEqual(received[0]["TEST_RUNNER_STRUCTURA_PERFORMANCE_REPETITIONS"], "2")
        self.assertNotIn("TEST_RUNNER_STRUCTURA_UNRELATED", received[0])

    def test_run_builds_current_sources_even_when_a_packaged_copy_exists(self):
        packaged = self.root / "build/package/Structura.app"
        packaged.mkdir(parents=True)
        args = SimpleNamespace(command="run", arguments=["--world", "/tmp/world with spaces"])
        with patch.object(dev, "ROOT", self.root):
            steps = dev.steps_for(args, self.root / "run")
        self.assertEqual([step[0] for step in steps], ["release", "launch"])
        self.assertEqual(steps[0][1][-1], "build")
        self.assertEqual(steps[1][1], ["open", str(self.root / "build/dev/derived/release/Build/Products/Release/Structura.app"),
                                     "--args", "--world", "/tmp/world with spaces"])

    def test_group_routes_pure_and_xcode_scenarios_without_dropping_either(self):
        package, hosted, all_tests = dev.route_tests(["maps"])
        self.assertIn("MapsCoreTests.MapTileCacheTests", package)
        self.assertIn("StructuraTests/MapSessionTests", hosted)
        self.assertFalse(all_tests)
        package, hosted, _ = dev.route_tests(["NBTPreservationTests/testUnknownNBTTypesRoundTrip"])
        self.assertEqual(package, ["FormatsTests.NBTPreservationTests/testUnknownNBTTypesRoundTrip"])
        self.assertEqual(hosted, [])

    def test_mixed_dry_run_only_overrides_the_package_build_system(self):
        argv = ["dev", "test", "PlayerSaveRecoveryTests", "SaveOwnerRoutingTests", "--dry-run"]
        plans = []
        for options in ([], ["--package-build-system", "native"]):
            output = io.StringIO()
            with patch.object(sys, "argv", argv + options), contextlib.redirect_stdout(output):
                self.assertEqual(dev.main(), 0)
            plans.append(json.loads(output.getvalue()))
        default, native = plans
        self.assertEqual([step[0] for step in default], ["package-tests", "tests"])
        self.assertEqual(native, [
            ["package-tests", default[0][1] + ["--build-system", "native"], default[0][2]],
            default[1],
        ])

    def test_contracts_build_the_adapter_and_run_the_independent_verifier_in_each_configuration(self):
        package, hosted, all_tests = dev.route_tests(["contracts"])
        self.assertEqual(package, ["DataEditingTests.LatestProfileContractTests", "WorldFilesTests.EditSequenceContractTests",
                                   "WorldFilesTests.PalettePackingContractTests", "WorldOracleTests.WorldOracleTests"])
        self.assertEqual(hosted, ["StructuraTests/MapEditContractTests", "StructuraTests/ReadOnlyToolsContractTests", "StructuraTests/SearchCancellationTests"])
        self.assertFalse(all_tests)
        for configuration, asan in [("Debug", False), ("Release", False), ("Debug", True)]:
            args = SimpleNamespace(command="test", groups=["contracts"], configuration=configuration, asan=asan)
            steps = dev.steps_for(args, self.root / "run")
            self.assertEqual([step[0] for step in steps], ["package-tests", "world-contracts", "tests"])
            command = steps[1][1]
            variant = "swift-" + configuration.lower() + ("-asan" if asan else "")
            self.assertEqual(command[command.index("--oracle") + 1],
                             str(dev.ROOT / "build/dev/derived" / variant / configuration.lower() / "structura-world-oracle"))
            self.assertEqual(command[command.index("--output") + 1], str(self.root / "run/world-contracts"))

    def test_independent_contracts_are_in_full_check_and_all_but_not_quick_checks(self):
        full = dev.steps_for(SimpleNamespace(command="full"), self.root / "run")
        self.assertEqual([step[0] for step in full if "world-contracts" in step[0]],
                         ["debug-world-contracts", "release-world-contracts", "asan-world-contracts"])
        check = dev.steps_for(SimpleNamespace(command="check", quick=False), self.root / "run")
        self.assertIn("world-contracts", [step[0] for step in check])
        quick = dev.steps_for(SimpleNamespace(command="check", quick=True), self.root / "run")
        self.assertNotIn("world-contracts", [step[0] for step in quick])
        all_steps = dev.steps_for(SimpleNamespace(command="test", groups=["all"], configuration="Debug", asan=False), self.root / "run")
        self.assertEqual([step[0] for step in all_steps], ["package-tests", "world-contracts", "tests"])

    def test_feature_and_tool_classes_route_through_their_package_targets(self):
        package, hosted, all_tests = dev.route_tests(["InventorySlotSessionTests", "InventoryItemCopySessionTests",
                                                    "PreviewReuseTests/testDefaultsAndModeSwitchesReuseBothReadyViews", "WorldOracleTests"])
        self.assertEqual(package, ["AnalysisTests.PreviewReuseTests/testDefaultsAndModeSwitchesReuseBothReadyViews",
                                   "DataEditingTests.InventoryItemCopySessionTests", "DataEditingTests.InventorySlotSessionTests",
                                   "WorldOracleTests.WorldOracleTests"])
        self.assertEqual(hosted, [])
        self.assertFalse(all_tests)

    def test_class_route_follows_a_relocated_target_and_nested_source(self):
        manifest = self.root / "Modules/Package.swift"
        source = self.root / "Modules/Features/Example/Tests/Nested/RelocationTests.swift"
        source.parent.mkdir(parents=True)
        source.write_text("final class RelocationTests: XCTestCase {}")
        manifest.write_text('.testTarget(name: "ExampleTests", path: "Features/Example/Tests")')
        selector = "RelocationTests/testStillRoutes"
        with patch.object(dev, "ROOT", self.root):
            self.assertEqual(dev.route_tests([selector]), (["ExampleTests.RelocationTests/testStillRoutes"], [], False))
            destination = self.root / "Modules/Tools/Relocated/Checks/Nested/RelocationTests.swift"
            destination.parent.mkdir(parents=True)
            source.rename(destination)
            manifest.write_text('.testTarget(name: "ExampleTests", path: "Tools/Relocated", sources: ["Checks"])')
            self.assertEqual(dev.route_tests(["Example", selector]),
                             (["ExampleTests", "ExampleTests.RelocationTests/testStillRoutes"], [], False))

    def test_same_named_classes_require_an_explicit_package_owner(self):
        manifest = self.root / "Modules/Package.swift"
        manifest.write_text('.testTarget(name: "FirstTests", path: "Features/First/Tests"), '
                            '.testTarget(name: "SecondTests", path: "Tools/Second/Tests")')
        for relative in ["Features/First/Tests/SharedTests.swift", "Tools/Second/Tests/SharedTests.swift"]:
            path = self.root / "Modules" / relative
            path.parent.mkdir(parents=True)
            path.write_text("final class SharedTests: XCTestCase {}")
        hosted = self.root / "Modules/Shell/Tests/SharedTests.swift"
        hosted.parent.mkdir(parents=True)
        hosted.write_text("final class SharedTests: XCTestCase {}")
        with patch.object(dev, "ROOT", self.root):
            with self.assertRaisesRegex(ValueError, "Ambiguous test class.*FirstTests.SharedTests.*SecondTests.SharedTests"):
                dev.route_tests(["SharedTests/testOne"])
            self.assertEqual(dev.route_tests(["SecondTests.SharedTests/testOne"]),
                             (["SecondTests.SharedTests/testOne"], [], False))
            self.assertEqual(dev.route_tests(["StructuraTests/SharedTests/testOne"]),
                             ([], ["StructuraTests/SharedTests/testOne"], False))
            with self.assertRaisesRegex(ValueError, "Unknown test group or class"):
                dev.route_tests(["MissingTests.SharedTests/testOne"])

    def test_routing_uses_declared_classes_instead_of_requiring_matching_filenames(self):
        manifest = self.root / "Modules/Package.swift"
        manifest.write_text('.testTarget(name: "ExampleTests", path: "Features/Example/Tests")')
        source = self.root / "Modules/Features/Example/Tests/Combined.swift"
        source.parent.mkdir(parents=True)
        source.write_text("final class FirstTests: XCTestCase {}\nfinal class SecondTests: XCTestCase {}")
        hosted = self.root / "Modules/Shell/Tests/Combined.swift"
        hosted.parent.mkdir(parents=True)
        hosted.write_text("final class HostedTests: XCTestCase {}")
        with patch.object(dev, "ROOT", self.root):
            self.assertEqual(dev.route_tests(["SecondTests", "HostedTests"]),
                             (["ExampleTests.SecondTests"], ["StructuraTests/HostedTests"], False))

    def test_chrome_group_keeps_isolate_availability_and_independent_save_targets(self):
        package, hosted, all_tests = dev.route_tests(["chrome"])
        self.assertEqual(package, [])
        self.assertFalse(all_tests)
        for name in ["IsolatedWorkspaceChromeTests", "CommandAvailabilityTests", "SaveOwnerRoutingTests"]:
            self.assertIn("StructuraTests/" + name, hosted)

    def test_fast_group_keeps_pure_contracts_and_the_save_history_lifecycle(self):
        package, hosted, all_tests = dev.route_tests(["fast"])
        expected = {name+"Tests" for name in ["Concurrency", "Diagnostics", "Document", "FileIO", "Formats", "Minecraft", "WorldFiles", "WorldModel"]}
        self.assertEqual(set(package),expected | {"StreamingTests.MalformedWorldDataTests"})
        self.assertFalse(all_tests)
        self.assertEqual(set(hosted),{"StructuraTests/"+name for name in ["AlgorithmCancellationTests", "DocumentHistoryTests", "DocumentReadTests", "SaveResponsivenessTests", "SaveRetryTests", "SaveTests", "LazyPlayerProfileTests", "CommandAcknowledgementTests"]})

    def test_fast_excludes_only_the_exhaustive_rail_matrix_and_explicit_requests_keep_it(self):
        for groups in [["fast"], ["Formats"], ["fast", "JavaCircuitConnectionTests"]]:
            args = SimpleNamespace(command="test", groups=groups, configuration="Debug", asan=False)
            steps = dev.steps_for(args, self.root)
            command = next(command for name, command, _ in steps if name == "package-tests")
            self.assertEqual("--skip" in command, groups == ["fast"])
            if "--skip" in command:
                expression = command[command.index("--skip")+1]
                self.assertRegex("FormatsTests.JavaCircuitConnectionTests/testRailEndpointsCurvesRisesAndJunctionsMatchAllThreeClients", expression)
                self.assertNotRegex("FormatsTests.JavaCircuitConnectionTests/testRailKeepsPoweredWaterAndRejectsUnknownEndpoint", expression)
                self.assertNotRegex("FormatsTests.JavaCircuitConnectionTests/testRailEndpointsCurvesRisesAndJunctionsMatchAllThreeClientsExtra", expression)

    def test_result_bundle_is_checked_for_executed_tests(self):
        value = {"result": "Passed", "totalTestCount": 0, "passedTests": 0, "failedTests": 0,
                 "skippedTests": 0, "testFailures": []}
        command = ["xcodebuild", "-resultBundlePath", "/tmp/tests.xcresult", "test"]
        with patch.object(dev_runs.subprocess, "check_output", return_value=json.dumps(value)):
            self.assertEqual(dev_runs.test_summary(command)["passedTests"], 0)
            without_building = ["xcodebuild", "test-without-building", "-resultBundlePath", "/tmp/tests.xcresult", "-only-testing:StructuraTests/OpeningTests"]
            self.assertEqual(dev_runs.test_summary(without_building)["passedTests"], 0)

    def test_swift_summaries_count_separate_bundles_and_failed_cases(self):
        log = self.root / "tests.log"
        log.write_text("Test Case 'First.one' passed (0.01 seconds).\n"
                       "Test Case 'First.two' passed (0.01 seconds).\n"
                       "Test Suite 'First.xctest' passed at now.\n"
                       "Executed 2 tests, with 0 failures in 0.02 seconds.\n"
                       "Test Case 'Second.one' failed (0.01 seconds).\n"
                       "Test Suite 'Second.xctest' failed at now.\n"
                       "Executed 1 test, with 2 failures in 0.01 seconds.\n"
                       "Test run with 0 tests passed.\n")
        summary = dev_runs.test_summary(["swift", "test"], log)
        self.assertEqual(summary["totalTestCount"], 3)
        self.assertEqual(summary["passedTests"], 2)
        self.assertEqual(summary["failedTests"], 1)
        self.assertEqual(summary["assertionFailures"], 2)
        self.assertEqual(summary["result"], "Failed")
        self.assertEqual(summary["testFailures"], [{"testIdentifierString": "Second.one", "failureText": "Test case failed; see full log"}])
        self.assertEqual(summary["slowestTests"], [{"test": name, "seconds": 0.01, "result": result}
                                                  for name, result in [("First.one", "passed"), ("First.two", "passed"), ("Second.one", "failed")]])

    def test_swift_footer_cannot_replace_missing_xctest_results(self):
        log = self.root / "tests.log"
        log.write_text("Test run with 0 tests passed.\n")
        with self.assertRaises(ValueError):
            dev_runs.test_summary(["swift", "test"], log)

    def test_swift_case_summary_survives_a_warning_written_between_stdout_fragments(self):
        warning = "warning: '--build-system native' has been deprecated\n"
        case_start = "Test Case 'Suite.test"
        case_end = "Example' passed (0.01 seconds).\n"
        suite = "Test Suite 'Suite.xctest' passed at now.\nExecuted 1 test, with 0 failures in 0.01 seconds.\n"
        launch = subprocess.Popen
        summarize = dev_runs.test_summary

        def summarize_fixture(command, log):
            running = dev_runs.latest_run(self.root)["steps"][0]
            self.assertEqual(running["status"], "running")
            self.assertEqual(Path(running["stderr_log"]).read_text(), warning)
            self.assertNotIn(warning, Path(log).read_text())
            return summarize(command, log)

        for exit_code in (0, 7):
            with self.subTest(exit_code=exit_code):
                code = (f"import os\nos.write(1, {case_start.encode()!r})\n"
                        f"os.write(2, {warning.encode()!r})\nos.write(1, {(case_end + suite).encode()!r})\n"
                        f"raise SystemExit({exit_code})")

                def launch_fixture(command, **options):
                    return launch([sys.executable, "-c", code] if command == ["swift", "test"] else command, **options)

                with patch.object(dev_runs.subprocess, "Popen", side_effect=launch_fixture), \
                        patch.object(dev_runs, "require_storage_budget", return_value={}), \
                        patch.object(dev_runs, "test_summary", side_effect=summarize_fixture), \
                        contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                    result = dev_runs.run_steps(self.root, "fixture", lambda folder: [("package-tests", ["swift", "test"], [])])
                report = dev_runs.latest_run(self.root)
                step = report["steps"][0]
                self.assertEqual(result, exit_code, report.get("reason"))
                self.assertEqual(step["exit_code"], exit_code)
                self.assertEqual(step["status"], "failed" if exit_code else "passed")
                self.assertEqual(step["tests"]["passedTests"], 1)
                log_path = Path(step["log"])
                self.assertNotIn("stderr_log", step)
                self.assertFalse(log_path.with_suffix(".stderr.log").exists())
                log = log_path.read_text()
                self.assertIn(case_start + case_end, log)
                self.assertIn(warning, log)

    def test_swift_summaries_include_singular_and_plural_skipped_cases(self):
        log = self.root / "tests.log"
        log.write_text("Test Case 'First.one' passed (0.01 seconds).\n"
                       "Test Case 'First.two' skipped (0.01 seconds).\n"
                       "Test Case 'First.three' skipped (0.01 seconds).\n"
                       "Test Suite 'First.xctest' passed at now.\n"
                       "Executed 3 tests, with 2 tests skipped and 0 failures in 0.03 seconds.\n"
                       "Test Case 'Second.one' failed (0.01 seconds).\n"
                       "Test Case 'Second.two' skipped (0.01 seconds).\n"
                       "Test Suite 'Second.xctest' failed at now.\n"
                       "Executed 2 tests, with 1 test skipped and 1 failure in 0.02 seconds.\n")
        summary = dev_runs.test_summary(["swift", "test"], log)
        self.assertEqual(summary["totalTestCount"], 5)
        self.assertEqual(summary["passedTests"], 1)
        self.assertEqual(summary["skippedTests"], 3)
        self.assertEqual(summary["failedTests"], 1)
        self.assertEqual(summary["result"], "Failed")

    def test_swift_skipped_case_count_must_match_the_suite_summary(self):
        log = self.root / "tests.log"
        log.write_text("Test Case 'First.one' passed (0.01 seconds).\n"
                       "Test Case 'First.two' skipped (0.01 seconds).\n"
                       "Test Suite 'First.xctest' passed at now.\n"
                       "Executed 2 tests, with 2 tests skipped and 0 failures in 0.02 seconds.\n")
        with self.assertRaisesRegex(ValueError, "skipped test count differs"):
            dev_runs.test_summary(["swift", "test"], log)

    def test_cancel_stops_the_owned_child_and_records_interruption(self):
        tools = str(Path(dev_runs.__file__).parent)
        code = (f"import sys; sys.path.insert(0, {tools!r}); from pathlib import Path; from dev_runs import run_steps; "
                "sys.exit(run_steps(Path.cwd(), 'cancel', lambda folder: "
                "[('waiting', [sys.executable, '-c', 'import time; time.sleep(60)'], [])]))")
        process = subprocess.Popen([sys.executable, "-c", code], cwd=self.root, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        try:
            deadline = time.monotonic() + 5
            report = {"steps": []}
            while time.monotonic() < deadline:
                report = dev_runs.latest_run(self.root)
                if report.get("steps") and "pid" in report["steps"][0]:
                    break
                time.sleep(0.01)
            self.assertIn("pid", report["steps"][0])
            child = report["steps"][0]["pid"]
            process.terminate()
            process.communicate(timeout=12)
            self.assertEqual(process.returncode, 130)
            self.assertEqual(dev_runs.latest_run(self.root)["status"], "interrupted")
            self.assertFalse(dev_runs.process_alive(child))
        finally:
            if process.poll() is None:
                process.terminate()
                process.communicate(timeout=12)


if __name__ == "__main__":
    unittest.main()
