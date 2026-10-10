import argparse
import json
import os
import plistlib
import re
import signal
import subprocess
import tempfile
import time
from pathlib import Path


PROJECT = Path(__file__).resolve().parents[1]
SCENARIOS = {
    "world": ["prepared", "partial", "installed", "checkpoint", "committed", "finished"],
    "player-local": ["prepared", "installed", "finished"],
    "player-profile": ["prepared", "installed", "finished"],
    "history": ["uncommitted", "committed"],
    "migration": ["uncommitted", "committed"],
}


def headless_bundle(args, output):
    root = args.derived.resolve()
    bundle = root / "StructuraSaveTests.xctest"
    if not args.skip_build:
        executable = bundle / "Contents/MacOS/StructuraSaveTests"
        executable.parent.mkdir(parents=True, exist_ok=True)
        (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleExecutable": "StructuraSaveTests",
            "CFBundleIdentifier": "com.structura.persistence-tests", "CFBundlePackageType": "BNDL"}))
        owners = ["Model", "Execution", "Formats", "Resources", "Geometry", "Document", "WorldIO", "Cache", "Diagnostics"]
        sources = sorted(str(file) for owner in owners for file in (PROJECT / "Sources" / owner).rglob("*.swift"))
        for name in ["TestWorld.swift", "PlayerSaveScenario.swift", "SaveCrashCheckpoint.swift", "SaveCrashTests.swift"]:
            file = root / name
            file.write_text((PROJECT / "Tests" / name).read_text().replace("@testable import Structura\n", ""))
            sources.append(str(file))
        developer = Path(subprocess.check_output(["xcode-select", "-p"], text=True).strip())
        platform = developer / "Platforms/MacOSX.platform/Developer"
        frameworks = str(platform / "Library/Frameworks")
        libraries = str(platform / "usr/lib")
        command = ["xcrun", "swiftc", "-emit-library", "-module-name", "Structura", "-swift-version", "6",
            "-target", "arm64-apple-macos15.0", "-Onone" if args.configuration == "Debug" else "-O", "-g",
            "-module-cache-path", str(root / "cache"), "-I", libraries, "-L", libraries, "-F", frameworks,
            "-Xlinker", "-rpath", "-Xlinker", frameworks, "-Xlinker", "-rpath", "-Xlinker", libraries]
        if args.configuration == "Debug":
            command += ["-D", "DEBUG"]
        with (output / "build.log").open("w") as log:
            subprocess.run(command + sources + ["-o", str(executable)], stdout=log, stderr=subprocess.STDOUT, check=True)
    if not bundle.exists():
        raise ValueError("Headless XCTest bundle is missing")
    return bundle


def stop_build(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()


def interrupt(command, environment, case, log, timeout):
    marker = case / "ready.json"
    with log.open("w") as output:
        process = subprocess.Popen(command, env=environment, stdout=output, stderr=subprocess.STDOUT)
        try:
            deadline = time.monotonic() + timeout
            while not marker.exists():
                if process.poll() is not None:
                    raise RuntimeError("Writer exited before the requested checkpoint: " + str(log))
                if time.monotonic() >= deadline:
                    raise RuntimeError("Writer did not reach the checkpoint: " + str(log))
                time.sleep(0.1)
            ready = json.loads(marker.read_text())
            if ready.get("phase") != json.loads((case / "case.json").read_text())["phase"] or ready.get("signal") != "SIGKILL":
                raise RuntimeError("Writer reached an unexpected checkpoint")
            try:
                status = process.wait(timeout=timeout)
            except subprocess.TimeoutExpired as error:
                raise RuntimeError("XCTest did not finish after SIGKILL: " + str(log)) from error
            if status == 0:
                raise RuntimeError("Interrupted XCTest unexpectedly reported success")
            return {"signal": "SIGKILL", "pid": ready["pid"], "writer_exit_code": status, "checkpoint": ready["phase"]}
        finally:
            stop_build(process)


def run(args):
    output = args.output.resolve()
    if output.exists() and any(output.iterdir()):
        raise ValueError("Output directory must be new or empty")
    output.mkdir(parents=True, exist_ok=True)
    common = ["xcodebuild", "-quiet", "-project", str(PROJECT / "Structura.xcodeproj"), "-scheme", "Structura",
        "-destination", "platform=macOS,arch=arm64", "-configuration", args.configuration,
        "-derivedDataPath", str(args.derived.resolve()), "CODE_SIGNING_ALLOWED=NO", "ENABLE_TESTABILITY=YES",
        "-parallel-testing-enabled", "NO"]
    bundle = headless_bundle(args, output) if args.headless else None
    if not args.headless and not args.skip_build:
        with (output / "build.log").open("w") as log:
            subprocess.run(common + ["build-for-testing"], stdout=log, stderr=subprocess.STDOUT, check=True)
    report = {"configuration": args.configuration, "runner": "isolated persistence XCTest bundle" if bundle else "hosted app XCTest",
        "interruption": "process SIGKILL; filesystem remains mounted",
        "physical_power_loss": "not tested", "cases": [], "status": "running"}
    selected = SCENARIOS if args.scenario == "all" else {args.scenario: SCENARIOS[args.scenario]}
    with tempfile.TemporaryDirectory(prefix="structura-save-crash-") as temporary:
        for scenario, phases in selected.items():
            for phase in phases:
                if args.phase and phase != args.phase:
                    continue
                name = scenario + "-" + phase
                case = Path(temporary) / name
                case.mkdir()
                (case / "case.json").write_text(json.dumps({"scenario": scenario, "phase": phase}))
                environment = {key: os.environ[key] for key in ["PATH", "TMPDIR", "DEVELOPER_DIR"] if key in os.environ}
                environment["TEST_RUNNER_STRUCTURA_SAVE_CRASH_CASE"] = str(case)
                environment["STRUCTURA_SAVE_CRASH_CASE"] = str(case)
                folder = output / name
                folder.mkdir()
                print("Interrupt and recover: " + name, flush=True)
                writer = ["xcrun", "xctest", "-XCTest", "Structura.SaveCrashTests/testInterruptedWriter", str(bundle)] if bundle else common + ["test-without-building", "-only-testing:StructuraTests/SaveCrashTests/testInterruptedWriter"]
                result = {"scenario": scenario, "phase": phase}
                try:
                    result |= interrupt(writer, environment, case, folder / "writer.log", args.timeout)
                    if bundle and result["writer_exit_code"] != -signal.SIGKILL:
                        raise RuntimeError("The headless writer did not terminate with SIGKILL")
                    result["ready"] = json.loads((case / "ready.json").read_text())
                    verifier = ["xcrun", "xctest", "-XCTest", "Structura.SaveCrashTests/testFreshProcessRecovery", str(bundle)] if bundle else common + ["test-without-building", "-only-testing:StructuraTests/SaveCrashTests/testFreshProcessRecovery", "-resultBundlePath", str(folder / "recovery.xcresult")]
                    with (folder / "recovery.log").open("w") as log:
                        completed = subprocess.run(verifier, env=environment, stdout=log, stderr=subprocess.STDOUT, timeout=args.timeout)
                    result["recovery_exit_code"] = completed.returncode
                    if completed.returncode != 0:
                        raise RuntimeError("Fresh-process recovery failed: " + str(folder / "recovery.log"))
                    if bundle:
                        matches = re.findall(r"Executed (\d+) tests?, with (?:(\d+) tests? skipped and )?(\d+) failures", (folder / "recovery.log").read_text())
                        if not matches:
                            raise RuntimeError("Missing XCTest execution totals")
                        count, skipped, failed = (int(value or 0) for value in matches[-1])
                        totals = {"passedTests": count - skipped - failed, "skippedTests": skipped, "failedTests": failed}
                    else:
                        totals = json.loads(subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(folder / "recovery.xcresult")], text=True))
                    (folder / "summary.json").write_text(json.dumps(totals, indent=2) + "\n")
                    if totals["passedTests"] != 1 or totals["skippedTests"] != 0 or totals["failedTests"] != 0:
                        raise RuntimeError("Recovery test did not execute exactly once")
                    result["status"] = "passed"
                except (OSError, RuntimeError, subprocess.SubprocessError) as error:
                    result |= {"status": "failed", "error": str(error)}
                    report["cases"].append(result)
                    report["status"] = "failed"
                    (output / "run.json").write_text(json.dumps(report, indent=2) + "\n")
                    raise
                report["cases"].append(result)
                (output / "run.json").write_text(json.dumps(report, indent=2) + "\n")
    if not report["cases"]:
        raise ValueError("No scenario matches the selected phase")
    report["status"] = "passed"
    (output / "run.json").write_text(json.dumps(report, indent=2) + "\n")
    print(str(len(report["cases"])) + " process interruptions recovered", flush=True)
    return 0


def main():
    parser = argparse.ArgumentParser(description="Interrupt disposable Save transactions with SIGKILL and recover in a fresh XCTest process without a window")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--derived", type=Path, default=Path("/tmp/structura-debug"))
    parser.add_argument("--configuration", choices=["Debug", "Release"], default="Debug")
    parser.add_argument("--scenario", choices=["all"] + list(SCENARIOS), default="all")
    parser.add_argument("--phase", choices=sorted({phase for phases in SCENARIOS.values() for phase in phases}))
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument("--headless", action="store_true", help="Compile the persistence owners and the same XCTest cases into a temporary bundle; does not validate the integrated app")
    parser.add_argument("--timeout", type=int, default=120)
    args = parser.parse_args()
    try:
        return run(args)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        parser.exit(1, str(error) + "\n")


if __name__ == "__main__":
    raise SystemExit(main())
