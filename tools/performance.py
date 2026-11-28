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
import time
import uuid
from pathlib import Path
from dev_runs import execute, source_snapshot, write_json
from performance_artifacts import export_products, valid_digest, verify_products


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
SMOKE_TESTS = {
    "open-first": "WorkflowPerformanceTests/testOpenReopenAndCancelWithoutWindow",
    "map-cold-column": "ScenePerformanceTests/testColdReadDecodeAndFirstLocalMapPublication",
    "entity-move": "WorkflowPerformanceTests/testEntityMoveUndoRedoPreservesTypedInventoryAndPassengerLinks",
    "save-recover": "WorkflowPerformanceTests/testDurableSaveAndRecovery",
    "render-32": "ScenePerformanceTests/testOffscreenGPUCompletionKeepsIdenticalPixelsInEveryMode",
}
SMOKE_SECONDS = 180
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
SUITES = ["all", "interaction", "editing", "streaming", "opening", "rendering"]
SAMPLE_INPUTS = ["format", "scenario", "fixtureDigest", "units", "cache", "absoluteMilliseconds"]
XCODE_DESTINATION = ["-destination", "platform=macOS,arch=arm64", "-parallel-testing-enabled", "NO"]


def required_scenarios(build):
    if build.get("suite") == "smoke":
        return set(SMOKE_TESTS)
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
        if any(a.get(key) != b.get(key) for key in SAMPLE_INPUTS):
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
    runner_source = build.get("runner_source_sha256", build["source_sha256"])
    if managed.get("status") != "passed" or managed.get("sources_unchanged") is not True or managed.get("source_sha256") != runner_source:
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
        if report["environment"].get("thermal_state") != "0":
            raise ValueError(f"Thermal state is unknown or non-nominal: {file}")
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
    if not isinstance(build.get("id"), str) or not build["id"] or not valid_digest(build.get("source_sha256")):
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
    return compare_collections(old, before, build, after, comparison, overhead)


def compare_collections(old, before, build, after, comparison, overhead=False):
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


def output_directory(path):
    root = path.resolve()
    if root.exists() and any(root.iterdir()):
        raise ValueError("Output directory must be new or empty; previous results must not be mixed")
    root.mkdir(parents=True, exist_ok=True)
    return root


def release_command(derived):
    return ["xcodebuild", "-jobs", "2", "-quiet", "-project", str(PROJECT / "Structura.xcodeproj"), "-scheme", "StructuraPerformance",
        *XCODE_DESTINATION, "-configuration", "Release", "-derivedDataPath", str(derived),
        "CODE_SIGNING_ALLOWED=NO", "ENABLE_TESTABILITY=YES", "-enableCodeCoverage", "NO", "-enableAddressSanitizer", "NO",
        "-enableThreadSanitizer", "NO"]


def xcode_version():
    return subprocess.check_output(["xcodebuild", "-version"], text=True).strip()


def binary_uuids(derived):
    release = derived / "Build/Products/Release"
    paths = {"binary_uuids": release / "Structura.app/Contents/MacOS/Structura", "symbol_uuids": release / "Structura.app.dSYM"}
    return {key: sorted(re.findall(r"UUID: ([A-Fa-f0-9-]+)", subprocess.check_output(["dwarfdump", "--uuid", str(path)], text=True)))
            for key, path in paths.items()}


def selectors_for(build):
    suite = build["suite"]
    if suite == "smoke":
        return list(SMOKE_TESTS.values())
    if suite == "editing":
        return EDITING_TESTS + (["WorkflowPerformanceTests/testLargeEditAndHistory"] if build["extended"] else [])
    return {"interaction": ["InteractionPerformanceTests"], "streaming": STREAMING_TESTS,
            "opening": ["WorkflowPerformanceTests/testOpenReopenAndCancelWithoutWindow"], "rendering": [RENDERING_TEST]}.get(suite, CLASSES)


def measure_process(root, folder, mode, build, common):
    folder.mkdir(parents=True)
    invocation = uuid.uuid4().hex
    values = {"STRUCTURA_PERFORMANCE": "1", "STRUCTURA_PERFORMANCE_OUTPUT": str(folder), "STRUCTURA_DIAGNOSTICS": mode,
        "STRUCTURA_PERFORMANCE_REPETITIONS": str(build["samples_per_run"]), "STRUCTURA_PERFORMANCE_EXTENDED": "1" if build["extended"] else "0",
        "STRUCTURA_PERFORMANCE_RUN_ID": build["id"], "STRUCTURA_PERFORMANCE_INVOCATION_ID": invocation,
        "STRUCTURA_PERFORMANCE_SCENARIOS": ",".join(SMOKE_TESTS) if build["suite"] == "smoke" else "",
        "STRUCTURA_PERFORMANCE_SOURCE_SHA256": build["source_sha256"]}
    environment = values | {"TEST_RUNNER_" + key: value for key, value in values.items()}
    command = common + ["test-without-building"] + ["-only-testing:StructuraTests/" + name for name in selectors_for(build)]
    code, report = managed_step(folder, "tests", command, environment)
    write_json(folder / "process.json", {"id": invocation, "report": str(report.relative_to(root))})
    if code:
        raise subprocess.CalledProcessError(code, command)
    result = process_reports(root, folder, mode, build)
    if "runner_source_sha256" in build:
        duplicate = report.with_name("sources.json")
        if duplicate.is_file() and read_object(duplicate).get("sha256") == build["runner_source_sha256"]:
            duplicate.unlink()
    return result


def run(args):
    root = output_directory(args.output)
    derived = args.derived.resolve()
    common = release_command(derived)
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
        metadata.update(xcode=xcode_version(), **binary_uuids(derived))
        for index in range(args.pairs):
            modes = ["off", "normal"] if index % 2 == 0 else ["normal", "off"]
            if args.profile:
                modes.append("profile")
            for mode in modes:
                print(f"Process {index + 1}/{args.pairs}: {mode}", flush=True)
                measure_process(root, root / f"{index:03}-{mode}", mode, metadata, common)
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


def prepare(args):
    root = output_directory(args.output)
    derived = args.derived.resolve()
    code, report = managed_step(root / "build", "build", release_command(derived) + ["-only-testing:StructuraTests", "build-for-testing"])
    if code:
        return code
    proof = read_object(report)
    if proof.get("status") != "passed" or proof.get("sources_unchanged") is not True or not valid_digest(proof.get("source_sha256")):
        raise ValueError("Release build has no verified source snapshot")
    uuids = binary_uuids(derived)
    if not uuids["binary_uuids"] or uuids["binary_uuids"] != uuids["symbol_uuids"]:
        raise ValueError("Release binary and symbols do not match")
    filename, digest = export_products(PROJECT, derived, root / "products")
    artifact = {"format": 1, "xcode": xcode_version(), "source_sha256": proof["source_sha256"], "head": proof["head"],
                "build_report": str(report.relative_to(root)), "xctestrun": filename, "products_sha256": digest, **uuids}
    write_json(root / "artifact.json", artifact)
    print(f"Captured Release products in {root}", flush=True)
    return 0


def read_artifact(root):
    artifact = read_object(root / "artifact.json")
    proof = read_object(root / artifact["build_report"])
    if (artifact.get("format") != 1 or not valid_digest(artifact.get("source_sha256")) or not valid_digest(artifact.get("products_sha256"))
            or proof.get("status") != "passed" or proof.get("sources_unchanged") is not True
            or proof.get("head") != artifact.get("head") or proof.get("source_sha256") != artifact["source_sha256"]
            or not artifact.get("binary_uuids") or artifact["binary_uuids"] != artifact.get("symbol_uuids")):
        raise ValueError(f"Unverified Release build in {root}")
    return artifact, verify_products(root, artifact)


def alternate(args):
    root = output_directory(args.output)
    reference, candidate = args.reference.resolve(), args.candidate.resolve()
    artifact_roots = {"reference": reference, "candidate": candidate}
    sources = source_snapshot(PROJECT)
    snapshot = sources["sha256"]
    write_json(root / "sources.json", sources)
    pairs = [{"order": list(artifact_roots)[::1 if index % 2 == 0 else -1], "runs": []} for index in range(args.pairs)]
    manifest = {"format": 1, "status": "running", "runner_source_sha256": snapshot, "suite": args.suite, "mode": args.mode,
                "samples_per_process": args.repetitions, "extended": args.extended, "pairs": pairs}
    write_json(root / "pairs.json", manifest)
    comparison = "alternating Release builds"
    result = {"format": COMPARISON_FORMAT, "status": "inconclusive", "comparison": comparison, "scenarios": {}}
    exit_code = 2
    try:
        if reference == candidate:
            raise ValueError("Supply two separately captured Release builds")
        prepared = {side: read_artifact(location) for side, location in artifact_roots.items()}
        if {artifact["xcode"] for artifact, _ in prepared.values()} != {xcode_version()}:
            raise ValueError("Use the Xcode version that built both Release artifacts")
        manifest["artifacts"] = {side: {"directory": str(artifact_roots[side]), **artifact} for side, (artifact, _) in prepared.items()}
        builds = {side: artifact | {"id": uuid.uuid4().hex, "suite": args.suite, "extended": args.extended,
                                    "samples_per_run": args.repetitions, "runner_source_sha256": snapshot}
                  for side, (artifact, _) in prepared.items()}
        rows = {side: {} for side in artifact_roots}
        pids, invocations, inputs = set(), set(), {}
        for index, pair in enumerate(pairs):
            for side in pair["order"]:
                folder = root / side / f"{index:03}-{args.mode}"
                launch = {"side": side, "directory": str(folder.relative_to(root))}
                pair["runs"].append(launch)
                write_json(root / "pairs.json", manifest)
                command = ["xcodebuild", "-jobs", "2", "-quiet", "-xctestrun", str(prepared[side][1]), *XCODE_DESTINATION]
                print(f"Pair {index + 1}/{args.pairs} {side}", flush=True)
                invocation, scenarios = measure_process(root, folder, args.mode, builds[side], command)
                pid = next(iter(scenarios.values()))["processID"]
                if invocation in invocations or pid in pids:
                    raise ValueError("A sample process was reused within the paired run")
                pids.add(pid)
                invocations.add(invocation)
                for name, row in scenarios.items():
                    identity = tuple(row.get(key) for key in SAMPLE_INPUTS) + tuple(row["environment"].get(key) for key in ENVIRONMENT)
                    if not valid_digest(row.get("fixtureDigest")) or inputs.setdefault(name, identity) != identity:
                        raise ValueError(f"Fixture, cache policy, budget or environment changed in {name}")
                    rows[side].setdefault(name, {})[f"{index:03}"] = row
                launch.update(process_id=pid, invocation=invocation)
                write_json(root / "pairs.json", manifest)
        for side, location in artifact_roots.items():
            verify_products(location, prepared[side][0])
        if source_snapshot(PROJECT)["sha256"] != snapshot:
            raise ValueError("Runner sources changed during the paired run")
        result = compare_collections(builds["reference"], rows["reference"], builds["candidate"], rows["candidate"], comparison)
        manifest["status"] = "complete"
        exit_code = {"passed": 0, "regression": 1, "inconclusive": 2}[result["status"]]
    except subprocess.CalledProcessError as error:
        exit_code = 130 if error.returncode == 130 else 1
        manifest.update(status="interrupted" if exit_code == 130 else "failed", reason=str(error))
    except KeyboardInterrupt:
        exit_code = 130
        manifest.update(status="interrupted", reason="Paired measurement interrupted")
    except (OSError, ValueError, KeyError, TypeError, IndexError) as error:
        manifest.update(status="inconclusive", reason=str(error))
    finally:
        write_json(root / "pairs.json", manifest)
        result["schedule"] = "pairs.json"
        if "reason" in manifest:
            result["reason"] = manifest["reason"]
        write_result(root, "comparison.json", result)
    return exit_code


def smoke(args):
    started = time.monotonic()
    root = output_directory(args.output)
    artifact_root = args.artifact.resolve()
    result = {"format": 1, "comparison": "absolute Release check", "status": "inconclusive", "duration_budget_seconds": SMOKE_SECONDS,
              "mode": "normal", "scenarios": {}}
    try:
        artifact, xctestrun = read_artifact(artifact_root)
        if artifact["xcode"] != xcode_version():
            raise ValueError("Use the Xcode version that built the Release artifact")
        snapshot = source_snapshot(PROJECT)
        write_json(root / "sources.json", snapshot)
        build = artifact | {"id": uuid.uuid4().hex, "suite": "smoke", "extended": False, "samples_per_run": 1,
                            "runner_source_sha256": snapshot["sha256"]}
        command = ["xcodebuild", "-jobs", "2", "-quiet", "-xctestrun", str(xctestrun), *XCODE_DESTINATION]
        invocation, rows = measure_process(root, root / "sample", "normal", build, command)
        verify_products(artifact_root, artifact)
        if source_snapshot(PROJECT)["sha256"] != snapshot["sha256"]:
            raise ValueError("Runner sources changed during the absolute check")
        result.update(artifact_source_sha256=artifact["source_sha256"], products_sha256=artifact["products_sha256"], invocation=invocation,
                      process_id=next(iter(rows.values()))["processID"], process="sample/process.json")
        for name, report in rows.items():
            milliseconds = report["samples"][0].get("milliseconds")
            budget = report.get("absoluteMilliseconds")
            if any(type(value) not in (int, float) or not math.isfinite(value) or value <= 0 for value in (milliseconds, budget)):
                result["scenarios"][name] = {"status": "inconclusive", "reason": "Invalid scenario duration or absolute budget"}
            else:
                result["scenarios"][name] = {"status": "regression" if milliseconds > budget else "passed",
                                              "milliseconds": milliseconds, "budget_ms": budget}
        result["status"] = combined_status(result["scenarios"].values())
    except subprocess.CalledProcessError as error:
        result.update(status="interrupted" if error.returncode == 130 else "failed", reason=str(error))
    except KeyboardInterrupt:
        result.update(status="interrupted", reason="Absolute check interrupted")
    except (OSError, ValueError, KeyError, TypeError, IndexError) as error:
        result.update(reason=str(error))
    elapsed = time.monotonic() - started
    result["duration_seconds"] = round(elapsed, 3)
    if result["status"] == "passed" and elapsed > SMOKE_SECONDS:
        result.update(status="regression", reason="Full check exceeded its duration budget")
    write_result(root, "smoke.json", result)
    return {"passed": 0, "regression": 1, "failed": 1, "inconclusive": 2, "interrupted": 130}[result["status"]]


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
    execute.add_argument("--suite", choices=SUITES, default="all")
    capture = sub.add_parser("prepare", help="Capture runnable Release test products from the current source snapshot")
    capture.add_argument("--output", type=Path, required=True)
    capture.add_argument("--derived", type=Path, default=PROJECT / "build/dev/derived/release")
    paired = sub.add_parser("alternate", help="Compare two prepared Release builds in A/B and B/A order")
    paired.add_argument("reference", type=Path)
    paired.add_argument("candidate", type=Path)
    paired.add_argument("--output", type=Path, required=True)
    paired.add_argument("--pairs", type=int, default=20)
    paired.add_argument("--repetitions", type=int, default=3)
    paired.add_argument("--mode", choices=["off", "normal", "profile"], default="normal")
    paired.add_argument("--extended", action="store_true")
    paired.add_argument("--suite", choices=SUITES, default="opening")
    quick = sub.add_parser("smoke", help="Check five absolute budgets in one prepared Release process")
    quick.add_argument("artifact", type=Path)
    quick.add_argument("--output", type=Path, required=True)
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
    if args.command == "prepare":
        return prepare(args)
    if args.command == "alternate":
        if not 20 <= args.pairs <= 100 or not 1 <= args.repetitions <= 100:
            parser.error("Alternating comparison requires 20–100 pairs and 1–100 samples per process")
        return alternate(args)
    if args.command == "smoke":
        return smoke(args)
    result = compare(args.reference, args.candidate, mode=args.mode, overhead=args.overhead)
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return {"passed": 0, "regression": 1, "inconclusive": 2}[result["status"]]


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
