import argparse
import json
import math
import os
import random
import statistics
import subprocess
import sys
from pathlib import Path


PROJECT = Path(__file__).resolve().parents[1]
CLASSES = ["WorkflowPerformanceTests", "ComputationPerformanceTests", "ScenePerformanceTests", "InteractionPerformanceTests"]
EDITING_TESTS = ["EditingPerformanceTests", "WorkflowPerformanceTests/testFillUndoRedoAcrossScales", "WorkflowPerformanceTests/testDurableSaveAndRecovery"]
STREAMING_TESTS = ["ScenePerformanceTests/testWorldStoreColdAndWarmReads", "ScenePerformanceTests/testRefreshDuringPendingReads",
    "ScenePerformanceTests/testColdColumnsWithCartographyAndCompleteSurface",
    "ScenePerformanceTests/testTerrainFlightTeleportAndReturnReachExactCoverage", "ScenePerformanceTests/testColdReadDecodeAndFirstLocalMapPublication",
    "WorkflowPerformanceTests/testDurableSaveAndRecovery"]
STREAMING = {"store-cold-16", "store-warm-16", "store-refresh-pending", "store-map-ready-16", "store-map-drained-16", "map-cold-column", "save-recover"}
OPENING = {"open-first", "open-reopen", "open-warm"}
EDITING = {"edit-single-center", "edit-single-face", "edit-single-corner", "edit-prepare-4096", "edit-digest-4096", "edit-stroke-2000",
    "edit-16384", "edit-32768", "edit-65536", "save-recover"}
INTERACTION = {"picking-32", "picking-64", "picking-128", "entity-drag-cancel", "entity-drag-apply", "entity-drag-immediate",
    "preview-sides-4096", "preview-sides-8192", "preview-sides-16384", "preview-switch-4096", "preview-switch-8192", "preview-switch-16384", "preview-entity-sides"}
REQUIRED = {"edit-16384", "edit-32768", "edit-65536", "analysis-preview-4096", "analysis-preview-8192", "analysis-preview-16384",
    "cleanup-search-1024", "cleanup-search-2048", "cleanup-search-4096", "brush-64", "brush-128", "brush-256", "batch-fill",
    "format-nbt", "format-snbt", "format-schem", "format-litematic", "format-mcstructure", "format-schematic",
    "geometry-4096", "geometry-8192", "geometry-16384", "tagged-analysis-10976", "tagged-analysis-21952", "tagged-analysis-43904",
    "entity-move", "scheduler-batch", "model-glb", "model-stl", "model-vox", "save-recover", "open-reopen", "map-flight", "render-32",
    "player-save-local", "player-save-profile", "player-conflict-local", "player-conflict-profile", "map-modes", "map-filter-edit", "map-cold-column"}
ENVIRONMENT = ["os", "machine", "cpu", "gpu", "processors", "configuration", "viewport", "page_cache"]


def required_scenarios(build):
    if build.get("suite") == "opening":
        return OPENING
    if build.get("suite") == "interaction":
        return INTERACTION
    if build.get("suite") == "streaming":
        return STREAMING | {"terrain-flight-r512" if build["extended"] else "terrain-flight-r16"}
    if build.get("suite") == "editing":
        return EDITING | ({"large-history"} if build["extended"] else set())
    return REQUIRED | INTERACTION | ({"large-history", "terrain-flight-r512"} if build["extended"] else {"terrain-flight-r16"})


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


def assess(before, after, metric="milliseconds", tolerance=0.05, allowance=0.2):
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
    a = [statistics.median(s[metric] for s in r["samples"]) for r in before]
    b = [statistics.median(s[metric] for s in r["samples"]) for r in after]
    if any(not math.isfinite(v) or v <= 0 for v in a + b):
        return result | {"reason": "Missing or invalid timing samples"}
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


def reports(root, mode):
    result = {}
    for folder in sorted(root.glob("[0-9][0-9][0-9]-" + mode)):
        for file in sorted(folder.glob("*.json")):
            report = json.loads(file.read_text())
            if report["mode"] != mode:
                raise ValueError("Requested diagnostic mode was not applied: " + str(file))
            result.setdefault(report["scenario"], {})[folder.name.split("-")[0]] = report
    return result


def compare(reference, candidate, mode="normal", overhead=False):
    before = reports(reference, "off" if overhead else mode)
    after = reports(candidate, mode)
    outcomes = {}
    expected = set()
    metadata = candidate / "build.json"
    if metadata.exists():
        build = json.loads(metadata.read_text())
        expected = required_scenarios(build)
        old = reference / "build.json"
        if old.exists() and json.loads(old.read_text())["xcode"] != build["xcode"]:
            return {"format": 1, "status": "inconclusive", "comparison": "baseline", "reason": "Compiler differs"}
    for name in sorted(before.keys() | after.keys() | expected):
        a, b = before.get(name, {}), after.get(name, {})
        if not a or not b or a.keys() != b.keys():
            outcomes[name] = {"status": "inconclusive", "reason": "Scenario or matched process run is missing"}
            continue
        keys = sorted(a)
        outcomes[name] = assess([a[k] for k in keys], [b[k] for k in keys],
            metric="cpuMilliseconds" if overhead else "milliseconds", tolerance=0.01 if overhead else 0.05,
            allowance=0 if overhead else 0.2)
    if not outcomes:
        outcomes["suite"] = {"status": "inconclusive", "reason": "No scenario reports found"}
    statuses = {result["status"] for result in outcomes.values()}
    status = "regression" if "regression" in statuses else "inconclusive" if "inconclusive" in statuses else "passed"
    return {"format": 1, "status": status, "comparison": "diagnostics CPU overhead" if overhead else "baseline latency", "scenarios": outcomes}


def write_result(root, name, result):
    (root / name).write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    print(result["comparison"] + ": " + result["status"])


def run(args):
    root = args.output.resolve()
    if root.exists() and any(root.iterdir()):
        raise ValueError("Output directory must be new or empty; previous results must not be mixed")
    root.mkdir(parents=True, exist_ok=True)
    derived = args.derived.resolve()
    common = ["xcodebuild", "-quiet", "-project", str(PROJECT / "Structura.xcodeproj"), "-scheme", "StructuraPerformance",
        "-destination", "platform=macOS,arch=arm64", "-configuration", "Release", "-derivedDataPath", str(derived),
        "CODE_SIGNING_ALLOWED=NO", "ENABLE_TESTABILITY=YES", "-enableCodeCoverage", "NO", "-enableAddressSanitizer", "NO",
        "-enableThreadSanitizer", "NO", "-parallel-testing-enabled", "NO"]
    with (root / "build.log").open("w") as log:
        subprocess.run(common + ["build-for-testing"], stdout=log, stderr=subprocess.STDOUT, check=True)
    executable = derived / "Build/Products/Release/Structura.app/Contents/MacOS/Structura"
    symbols = derived / "Build/Products/Release/Structura.app.dSYM"
    metadata = {"xcode": subprocess.check_output(["xcodebuild", "-version"], text=True).strip(),
        "binary_uuid": subprocess.check_output(["dwarfdump", "--uuid", str(executable)], text=True).strip(),
        "symbol_uuid": subprocess.check_output(["dwarfdump", "--uuid", str(symbols)], text=True).strip(),
        "process_runs_per_mode": args.pairs, "samples_per_run": args.repetitions, "extended": args.extended, "suite": args.suite,
        "sampling_unit": "median of a fresh XCTest process; OS page cache uncontrolled"}
    (root / "build.json").write_text(json.dumps(metadata, indent=2) + "\n")
    for index in range(args.pairs):
        modes = ["off", "normal"] if index % 2 == 0 else ["normal", "off"]
        if args.profile:
            modes.append("profile")
        for mode in modes:
            folder = root / f"{index:03}-{mode}"
            folder.mkdir()
            environment = os.environ.copy()
            values = {"STRUCTURA_PERFORMANCE": "1", "STRUCTURA_PERFORMANCE_OUTPUT": str(folder), "STRUCTURA_DIAGNOSTICS": mode,
                "STRUCTURA_PERFORMANCE_REPETITIONS": str(args.repetitions), "STRUCTURA_PERFORMANCE_EXTENDED": "1" if args.extended else "0"}
            environment.update(values)
            environment.update({"TEST_RUNNER_" + key: value for key, value in values.items()})
            print(f"Process {index + 1}/{args.pairs}: {mode}", flush=True)
            selectors = ["InteractionPerformanceTests"] if args.suite == "interaction" else CLASSES
            if args.suite == "streaming":
                selectors = STREAMING_TESTS
            if args.suite == "editing":
                selectors = EDITING_TESTS + (["WorkflowPerformanceTests/testLargeEditAndHistory"] if args.extended else [])
            if args.suite == "opening":
                selectors = ["WorkflowPerformanceTests/testOpenReopenAndCancelWithoutWindow"]
            with (folder / "test.log").open("w") as log:
                subprocess.run(common + ["test-without-building", "-resultBundlePath", str(folder / "tests.xcresult")]
                    + ["-only-testing:StructuraTests/" + name for name in selectors], env=environment,
                    stdout=log, stderr=subprocess.STDOUT, check=True)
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
    execute.add_argument("--suite", choices=["all", "interaction", "editing", "streaming", "opening"], default="all")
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
