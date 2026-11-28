import argparse
from contextlib import contextmanager
import json
import math
import os
import random
import re
import statistics
import subprocess
import sys
import uuid
from pathlib import Path
from dev_runs import execute, source_snapshot, write_json


PROJECT = Path(__file__).resolve().parents[1]
CLASSES = ["WorkflowPerformanceTests", "ComputationPerformanceTests", "ScenePerformanceTests", "InteractionPerformanceTests"]
EDITING_TESTS = ["EditingPerformanceTests", "WorkflowPerformanceTests/testFillUndoRedoAcrossScales", "WorkflowPerformanceTests/testDurableSaveAndRecovery"]
STREAMING_TESTS = ["ScenePerformanceTests/testWorldStoreColdAndWarmReads", "ScenePerformanceTests/testRefreshDuringPendingReads",
    "ScenePerformanceTests/testColdColumnsWithCartographyAndCompleteSurface",
    "ScenePerformanceTests/testTerrainFlightTeleportAndReturnReachExactCoverage", "ScenePerformanceTests/testColdReadDecodeAndFirstLocalMapPublication",
    "WorkflowPerformanceTests/testDurableSaveAndRecovery"]
STREAMING = {"store-cold-16", "store-warm-16", "store-refresh-pending", "store-map-ready-16", "store-map-drained-16", "map-cold-column", "save-recover"}
OPENING = {"open-first", "open-reopen", "open-warm"}
RENDERING = {f"render-{scene}-{size}" for scene in ("terrain", "mixed", "entities") for size in ("256x160", "960x600")}
RENDERING_TEST = "RenderScenePerformanceTests/testSixOffscreenScenesKeepReadyGeometryAndControlPixels"
EDITING = {"edit-single-center", "edit-single-face", "edit-single-corner", "edit-prepare-4096", "edit-digest-4096", "edit-stroke-2000",
    "edit-16384", "edit-32768", "edit-65536", "save-recover"}
INTERACTION = {"picking-32", "picking-64", "picking-128", "cursor-preview-100", "entity-drag-cancel", "entity-drag-apply", "entity-drag-immediate",
    "preview-sides-4096", "preview-sides-8192", "preview-sides-16384", "preview-switch-4096", "preview-switch-8192", "preview-switch-16384", "preview-entity-sides"}
REQUIRED = {"edit-16384", "edit-32768", "edit-65536", "analysis-preview-4096", "analysis-preview-8192", "analysis-preview-16384",
    "cleanup-search-1024", "cleanup-search-2048", "cleanup-search-4096", "brush-64", "brush-128", "brush-256", "batch-fill",
    "format-nbt", "format-snbt", "format-schem", "format-litematic", "format-mcstructure", "format-schematic",
    "geometry-4096", "geometry-8192", "geometry-16384", "tagged-analysis-10976", "tagged-analysis-21952", "tagged-analysis-43904",
    "selection-summary-10976", "selection-summary-21952", "selection-summary-43904",
    "entity-move", "scheduler-batch", "model-glb", "model-stl", "model-vox", "save-recover", "open-reopen", "map-flight", "render-32",
    "player-save-local", "player-save-profile", "player-conflict-local", "player-conflict-profile", "map-modes", "map-slice-edit", "map-cold-column"}
ENVIRONMENT = ["os", "machine", "cpu", "gpu", "processors", "configuration", "viewport", "page_cache",
    "MTL_DEBUG_LAYER", "MTL_SHADER_VALIDATION", "MTL_CAPTURE_ENABLED", "metal_capture_active", "gpu_device_type"]
COMPARISON_FORMAT = 3


def required_scenarios(build):
    if build.get("suite") == "opening":
        return OPENING
    if build.get("suite") == "rendering":
        return RENDERING
    if build.get("suite") == "interaction":
        return INTERACTION
    if build.get("suite") == "streaming":
        return STREAMING | {"terrain-flight-r512" if build["extended"] else "terrain-flight-r16"}
    if build.get("suite") == "editing":
        return EDITING | ({"large-history"} if build["extended"] else set())
    return REQUIRED | INTERACTION | OPENING | STREAMING | ({"large-history", "terrain-flight-r512"} if build["extended"] else {"terrain-flight-r16"})


def interval(before, after, seed=3955, iterations=4000):
    if len(before) != len(after) or len(before) < 20:
        raise ValueError("At least 20 matched independent runs are required")
    rng = random.Random(seed)
    estimates = []
    for _ in range(iterations):
        indices = [rng.randrange(len(before)) for _ in before]
        a = statistics.median(before[i] for i in indices)
        b = statistics.median(after[i] for i in indices)
        estimates.append(b / a - 1)
    estimates.sort()
    return estimates[int(iterations * 0.025)], estimates[int(iterations * 0.975)]


def assess(before, after, metric="milliseconds", tolerance=0, allowance=0):
    result = {"status": "inconclusive", "metric": metric, "runs": len(after)}
    if len(before) != len(after) or len(before) < 20:
        return result | {"reason": "At least 20 matched independent process runs are required"}
    for a, b in zip(before, after):
        if metric == "milliseconds" and a.get("mode") != b.get("mode"):
            return result | {"reason": "Diagnostic mode differs"}
        keys = ["format", "scenario", "fixtureDigest", "units", "cache", "absoluteMilliseconds"]
        if any(a.get(key) != b.get(key) for key in keys):
            return result | {"reason": "Fixture, scale, cache policy or budget differs"}
        if any(a["environment"].get(key) != b["environment"].get(key) for key in ENVIRONMENT):
            return result | {"reason": "Hardware, OS or measurement configuration differs"}
        if any(r["environment"].get("thermal_state") != "0" for r in (a, b)):
            return result | {"reason": "Thermal pressure invalidates the comparison"}
    for report in before + after:
        samples = report.get("samples")
        if not isinstance(samples, list) or not samples or any(not isinstance(sample, dict) or type(sample.get(metric)) not in (int, float)
                or not math.isfinite(sample[metric]) or sample[metric] <= 0 for sample in samples):
            return result | {"reason": "Missing or invalid " + metric + " samples"}
    a = [statistics.median(s[metric] for s in r["samples"]) for r in before]
    b = [statistics.median(s[metric] for s in r["samples"]) for r in after]
    if metric == "milliseconds" and any(type(r.get("absoluteMilliseconds")) not in (int, float)
            or not math.isfinite(r["absoluteMilliseconds"]) or r["absoluteMilliseconds"] < 0 for r in before + after):
        return result | {"reason": "Missing or invalid absolute time budget"}
    if metric == "milliseconds" and any(s[metric] > r["absoluteMilliseconds"] for r in after for s in r["samples"]):
        return result | {"status": "regression", "reason": "Absolute scenario budget exceeded"}
    low, high = interval(a, b)
    baseline = statistics.median(a)
    limit = tolerance + allowance / baseline
    result |= {"before_median": baseline, "after_median": statistics.median(b), "change_interval_95": [low, high], "allowed_change": limit}
    if low > limit:
        return result | {"status": "regression", "reason": "Confirmed slowdown exceeds the allowance"}
    if high <= limit:
        return result | {"status": "passed"}
    return result | {"reason": "Noise overlaps the allowed slowdown"}


def read_object(path):
    value = json.loads(path.read_text())
    if not isinstance(value, dict):
        raise ValueError(f"Expected an object in {path}")
    return value


def process_reports(root, folder, mode, build):
    expected = required_scenarios(build)
    process = read_object(folder / "process.json")
    managed = read_object(root / process["report"])
    if managed.get("status") != "passed" or managed.get("sources_unchanged") is not True or managed.get("source_sha256") != build["source_sha256"]:
        raise ValueError(f"Unverified process snapshot: {folder.name}")
    tests = managed["steps"][-1].get("tests")
    if not isinstance(tests, dict) or tests.get("result") != "Passed" or tests.get("failedTests") != 0 or not tests.get("passedTests"):
        raise ValueError(f"Process has no completed passing XCTest summary: {folder.name}")
    invocation = process["id"]
    reports, pids = {}, set()
    for file in sorted(folder.glob("*.json")):
        if file.name == "process.json":
            continue
        report = read_object(file)
        if report.get("format") != 2 or report.get("status") != "complete":
            raise ValueError(f"Scenario did not complete: {file}")
        if report.get("runID") != build["id"] or report.get("invocationID") != invocation or report.get("sourceSHA256") != build["source_sha256"]:
            raise ValueError(f"Scenario belongs to another run or snapshot: {file}")
        if report.get("mode") != mode or len(report["samples"]) != build["samples_per_run"]:
            raise ValueError(f"Scenario mode or sample count differs: {file}")
        if any(not isinstance(sample, dict) for sample in report["samples"]):
            raise ValueError(f"Invalid sample in {file}")
        if any(type(sample.get(key)) is not int or sample[key] != 0 for sample in report["samples"] for key in ["thermalBefore", "thermalAfter"]):
            raise ValueError(f"Thermal state is unknown or non-nominal: {file}")
        if not isinstance(report.get("environment"), dict) or any(not isinstance(report["environment"].get(key), str) for key in ENVIRONMENT):
            raise ValueError(f"Scenario environment is incomplete: {file}")
        if report["environment"]["configuration"] != "Release":
            raise ValueError(f"Scenario was not measured in Release: {file}")
        name = report["scenario"]
        if name in RENDERING:
            control = report.get("rendering")
            required = {"cameraPosition", "cameraForward", "view", "animationTime", "readyColumns", "readyObjects", "pixelSHA256"}
            if (not isinstance(control, dict) or not required <= control.keys() or control["readyColumns"] != 4
                    or control["readyObjects"] != (256 if name.startswith("render-entities-") else 0)
                    or not re.fullmatch(r"[a-f0-9]{64}", control["pixelSHA256"])
                    or report["environment"]["viewport"] != name.rsplit("-", 1)[-1] + " offscreen"):
                raise ValueError(f"Rendering control is missing or incomplete in {file}")
        pid = report.get("processID")
        if type(pid) is not int or pid <= 0:
            raise ValueError(f"Scenario has no valid sample process ID: {file}")
        pids.add(pid)
        if report["scenario"] in reports:
            raise ValueError(f"Repeated scenario in one process: {file}")
        reports[report["scenario"]] = report
    if reports.keys() != expected or len(pids) != 1:
        raise ValueError(f"Process scenario set is incomplete or mixed: {folder.name}")
    return invocation, reports


def reports(root, mode, build):
    result, invocations, indices = {}, set(), set()
    for folder in sorted(root.glob("[0-9][0-9][0-9]-" + mode)):
        invocation, scenarios = process_reports(root, folder, mode, build)
        if invocation in invocations:
            raise ValueError("A process invocation was reused")
        invocations.add(invocation)
        index = folder.name.split("-")[0]
        indices.add(index)
        for name, report in scenarios.items():
            result.setdefault(name, {})[index] = report
    if indices != {f"{index:03}" for index in range(build["process_runs_per_mode"])}:
        raise ValueError(f"Process count is incomplete for {mode}")
    return result


def completed_build(root):
    build = read_object(root / "build.json")
    if build.get("format") != 2 or build.get("status") != "complete" or build.get("sources_unchanged") is not True:
        raise ValueError(f"Measurement collection is incomplete or unverified: {root}")
    if not isinstance(build.get("id"), str) or not build["id"] or not isinstance(build.get("source_sha256"), str) or not re.fullmatch(r"[a-f0-9]{64}", build["source_sha256"]):
        raise ValueError(f"Measurement collection has no source identity: {root}")
    if type(build.get("samples_per_run")) is not int or build["samples_per_run"] < 1 or type(build.get("process_runs_per_mode")) is not int or build["process_runs_per_mode"] < 1:
        raise ValueError(f"Measurement collection has invalid sample or process counts: {root}")
    if set(build["expected_scenarios"]) != required_scenarios(build):
        raise ValueError(f"Measurement collection has another expected scenario set: {root}")
    managed = read_object(root / build["build_report"])
    if managed.get("status") != "passed" or managed.get("sources_unchanged") is not True or managed.get("source_sha256") != build["source_sha256"]:
        raise ValueError(f"Build has no verified source snapshot: {root}")
    if not build.get("binary_uuids") or build["binary_uuids"] != build.get("symbol_uuids"):
        raise ValueError(f"Binary and symbols do not match: {root}")
    return build


def combined_status(results):
    statuses = {result["status"] for result in results}
    return "regression" if "regression" in statuses else "inconclusive" if "inconclusive" in statuses else "passed"


def resource_assessment(before, after, metric, key):
    allowances = []
    for report in before + after:
        policy = report.get("resourceAllowances")
        value = policy.get(key) if isinstance(policy, dict) else None
        if type(value) not in (int, float) or not math.isfinite(value) or value < 0:
            return {"status": "inconclusive", "metric": metric, "reason": "Resource allowance was not defined by the scenario"}
        allowances.append(value)
    if len(set(allowances)) != 1:
        return {"status": "inconclusive", "metric": metric, "reason": "Resource allowance differs between runs"}
    return assess(before, after, metric=metric, allowance=allowances[0]) | {"absolute_allowance": allowances[0]}


def compare(reference, candidate, mode="normal", overhead=False):
    comparison = "diagnostics CPU overhead" if overhead else "baseline latency"
    try:
        old, build = completed_build(reference), completed_build(candidate)
        before = reports(reference, "off" if overhead else mode, old)
        after = reports(candidate, mode, build)
    except (OSError, ValueError, KeyError, TypeError, IndexError) as error:
        return {"format": COMPARISON_FORMAT, "status": "inconclusive", "comparison": comparison, "reason": str(error), "scenarios": {}}
    outcomes = {}
    expected = required_scenarios(build)
    if old["xcode"] != build["xcode"] or required_scenarios(old) != expected:
        return {"format": COMPARISON_FORMAT, "status": "inconclusive", "comparison": comparison, "reason": "Compiler or required scenario set differs", "scenarios": {}}
    for name in sorted(before.keys() | after.keys() | expected):
        a, b = before.get(name, {}), after.get(name, {})
        if not a or not b or a.keys() != b.keys():
            outcomes[name] = {"status": "inconclusive", "reason": "Scenario or matched process run is missing"}
            continue
        keys = sorted(a)
        baseline_rows, candidate_rows = [a[k] for k in keys], [b[k] for k in keys]
        if name in RENDERING and any(row["rendering"] != baseline_rows[0]["rendering"] for row in baseline_rows + candidate_rows):
            outcomes[name] = {"status": "inconclusive", "reason": "Rendering control changed between process runs"}
            continue
        if overhead:
            metrics = {"cpuMilliseconds": assess(baseline_rows, candidate_rows, metric="cpuMilliseconds", tolerance=0.01)}
        else:
            metrics = {"milliseconds": assess(baseline_rows, candidate_rows)}
            for metric, policy in [("cpuMilliseconds", "cpuMilliseconds"), ("residentAfter", "residentBytes"), ("footprintAfter", "footprintBytes")]:
                metrics[metric] = resource_assessment(baseline_rows, candidate_rows, metric, policy)
        outcomes[name] = {"status": combined_status(metrics.values()), "metrics": metrics}
    if not outcomes:
        outcomes["suite"] = {"status": "inconclusive", "reason": "No scenario reports found"}
    return {"format": COMPARISON_FORMAT, "status": combined_status(outcomes.values()), "comparison": comparison, "scenarios": outcomes,
        "memory_sampling": "Raw RSS/footprint before/after snapshots; operation peak is not measured",
        "sources": {"reference": old["source_sha256"], "candidate": build["source_sha256"]}}


def write_result(root, name, result):
    write_json(root / name, result)
    print(result["comparison"] + ": " + result["status"])


@contextmanager
def measurement_environment(values):
    previous = {key: os.environ.get(key) for key in values}
    os.environ.update(values)
    try:
        yield
    finally:
        for key, value in previous.items():
            if value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = value


def managed_step(folder, name, command, environment=None):
    report = None
    def steps(directory):
        nonlocal report
        report = directory / "run.json"
        arguments = command + ["-resultBundlePath", str(directory / "tests.xcresult")] if "test-without-building" in command else command
        return [(name, arguments, [])]
    with measurement_environment(environment or {}):
        code = execute(PROJECT, folder, "performance " + name, steps)
    return code, report


def run(args):
    root = args.output.resolve()
    if root.exists() and any(root.iterdir()):
        raise ValueError("Output directory must be new or empty; previous results must not be mixed")
    root.mkdir(parents=True, exist_ok=True)
    derived = args.derived.resolve()
    common = ["xcodebuild", "-jobs", "2", "-quiet", "-project", str(PROJECT / "Structura.xcodeproj"), "-scheme", "StructuraPerformance",
        "-destination", "platform=macOS,arch=arm64", "-configuration", "Release", "-derivedDataPath", str(derived),
        "CODE_SIGNING_ALLOWED=NO", "ENABLE_TESTABILITY=YES", "-enableCodeCoverage", "NO", "-enableAddressSanitizer", "NO",
        "-enableThreadSanitizer", "NO", "-parallel-testing-enabled", "NO"]
    snapshot = source_snapshot(PROJECT)
    write_json(root / "sources.json", snapshot)
    metadata = {"format": 2, "id": uuid.uuid4().hex, "status": "running", "source_sha256": snapshot["sha256"],
        "process_runs_per_mode": args.pairs, "samples_per_run": args.repetitions, "extended": args.extended, "suite": args.suite,
        "sampling_unit": "median of a fresh XCTest process; OS page cache uncontrolled"}
    metadata["expected_scenarios"] = sorted(required_scenarios(metadata))
    write_json(root / "build.json", metadata)
    exit_code = 0
    try:
        command = common + ["build-for-testing"]
        code, report = managed_step(root / "build", "build", command)
        metadata["build_report"] = str(report.relative_to(root))
        write_json(root / "build.json", metadata)
        if code:
            raise subprocess.CalledProcessError(code, command)
        if read_object(report)["source_sha256"] != snapshot["sha256"]:
            raise ValueError("Sources changed before the measurement build")
        executable = derived / "Build/Products/Release/Structura.app/Contents/MacOS/Structura"
        symbols = derived / "Build/Products/Release/Structura.app.dSYM"
        metadata["xcode"] = subprocess.check_output(["xcodebuild", "-version"], text=True).strip()
        for key, path in [("binary_uuids", executable), ("symbol_uuids", symbols)]:
            output = subprocess.check_output(["dwarfdump", "--uuid", str(path)], text=True)
            metadata[key] = sorted(re.findall(r"UUID: ([A-Fa-f0-9-]+)", output))
        for index in range(args.pairs):
            modes = ["off", "normal"] if index % 2 == 0 else ["normal", "off"]
            if args.profile:
                modes.append("profile")
            for mode in modes:
                folder = root / f"{index:03}-{mode}"
                folder.mkdir()
                invocation = uuid.uuid4().hex
                values = {"STRUCTURA_PERFORMANCE": "1", "STRUCTURA_PERFORMANCE_OUTPUT": str(folder), "STRUCTURA_DIAGNOSTICS": mode,
                    "STRUCTURA_PERFORMANCE_REPETITIONS": str(args.repetitions), "STRUCTURA_PERFORMANCE_EXTENDED": "1" if args.extended else "0",
                    "STRUCTURA_PERFORMANCE_RUN_ID": metadata["id"], "STRUCTURA_PERFORMANCE_INVOCATION_ID": invocation,
                    "STRUCTURA_PERFORMANCE_SOURCE_SHA256": metadata["source_sha256"]}
                environment = values | {"TEST_RUNNER_" + key: value for key, value in values.items()}
                print(f"Process {index + 1}/{args.pairs}: {mode}", flush=True)
                selectors = ["InteractionPerformanceTests"] if args.suite == "interaction" else CLASSES
                if args.suite == "streaming":
                    selectors = STREAMING_TESTS
                if args.suite == "editing":
                    selectors = EDITING_TESTS + (["WorkflowPerformanceTests/testLargeEditAndHistory"] if args.extended else [])
                if args.suite == "opening":
                    selectors = ["WorkflowPerformanceTests/testOpenReopenAndCancelWithoutWindow"]
                if args.suite == "rendering":
                    selectors = [RENDERING_TEST]
                command = common + ["test-without-building"] + ["-only-testing:StructuraTests/" + name for name in selectors]
                code, report = managed_step(folder, "tests", command, environment)
                write_json(folder / "process.json", {"id": invocation, "report": str(report.relative_to(root))})
                if code:
                    raise subprocess.CalledProcessError(code, command)
                process_reports(root, folder, mode, metadata)
        metadata["status"] = "complete"
    except subprocess.CalledProcessError as error:
        exit_code = 130 if error.returncode == 130 else 1
        metadata.update(status="interrupted" if exit_code == 130 else "failed", reason=str(error))
    except KeyboardInterrupt:
        exit_code = 130
        metadata.update(status="interrupted", reason="Measurement collection interrupted")
    except (OSError, ValueError, KeyError, TypeError, IndexError) as error:
        exit_code = 2
        metadata.update(status="inconclusive", reason=str(error))
    finally:
        metadata["sources_unchanged"] = snapshot["sha256"] == source_snapshot(PROJECT)["sha256"]
        if not metadata["sources_unchanged"] and metadata["status"] == "complete":
            exit_code = 2
            metadata.update(status="changed", reason="Sources changed during the measurement collection")
        write_json(root / "build.json", metadata)
    if metadata["status"] != "complete":
        write_result(root, "comparison.json", {"format": COMPARISON_FORMAT, "status": "inconclusive", "comparison": "collection",
            "reason": metadata.get("reason", "Collection did not complete")})
        return exit_code
    overhead = compare(root, root, overhead=True)
    write_result(root, "overhead.json", overhead)
    results = [overhead]
    if args.baseline:
        baseline = compare(args.baseline.resolve(), root)
        write_result(root, "comparison.json", baseline)
        results.append(baseline)
    else:
        print("No baseline supplied: raw candidate results saved; no relative regression claim")
        results.append({"status": "inconclusive"})
    return 1 if any(r["status"] == "regression" for r in results) else 2 if any(r["status"] == "inconclusive" for r in results) else 0


def main():
    parser = argparse.ArgumentParser(description="Headless Release scenario measurements; 0 passed, 1 regression/failure, 2 inconclusive")
    sub = parser.add_subparsers(dest="command", required=True)
    execute = sub.add_parser("run")
    execute.add_argument("--output", type=Path, required=True)
    execute.add_argument("--derived", type=Path, default=Path("/tmp/structura-performance-build"))
    execute.add_argument("--baseline", type=Path)
    execute.add_argument("--pairs", type=int, default=20)
    execute.add_argument("--repetitions", type=int, default=3)
    execute.add_argument("--extended", action="store_true")
    execute.add_argument("--profile", action="store_true")
    execute.add_argument("--suite", choices=["all", "interaction", "editing", "streaming", "opening", "rendering"], default="all")
    inspect = sub.add_parser("compare")
    inspect.add_argument("reference", type=Path)
    inspect.add_argument("candidate", type=Path)
    inspect.add_argument("--overhead", action="store_true")
    inspect.add_argument("--mode", choices=["normal", "profile"], default="normal")
    args = parser.parse_args()
    if args.command == "run":
        if not 1 <= args.pairs <= 100 or not 1 <= args.repetitions <= 100:
            parser.error("Pairs and repetitions must be between 1 and 100")
        return run(args)
    result = compare(args.reference, args.candidate, mode=args.mode, overhead=args.overhead)
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return {"passed": 0, "regression": 1, "inconclusive": 2}[result["status"]]


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
