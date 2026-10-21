import datetime
import hashlib
import json
import os
import subprocess
import sys
import time
from pathlib import Path

output = Path(__file__).resolve().parent
report_path = output / "run.json"
report = json.loads(report_path.read_text())
workspace = Path(report["workspace"])


def write_report():
    report_path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")


def manifest(root):
    result = {}
    for path in sorted(root.rglob("*")):
        if path.is_file():
            digest = hashlib.sha256()
            with path.open("rb") as source:
                for data in iter(lambda: source.read(1024 * 1024), b""):
                    digest.update(data)
            result[str(path.relative_to(root))] = {"bytes": path.stat().st_size, "sha256": digest.hexdigest()}
    return result


def source_manifest():
    return {
        str(path.relative_to(workspace)): hashlib.sha256(path.read_bytes()).hexdigest()
        for folder in ["App", "Modules", "Structura.xcodeproj"]
        for path in (workspace / folder).rglob("*")
        if path.is_file() and not {".build", ".swiftpm"}.intersection(path.parts)
    }


world = Path(report["world"])
original = Path(report["original_world"])
assert world.name.startswith("structura-world-a-copy-") and world.parent == Path("/private/tmp")
assert not world.is_symlink() and world.resolve() != original.resolve()
environment = os.environ.copy()
environment["TEST_RUNNER_STRUCTURA_TOUR"] = report["tour"]
environment["STRUCTURA_TOUR"] = report["tour"]
base = ["xcodebuild", "-quiet", "-project", str(workspace / "Structura.xcodeproj"), "-scheme", "Structura",
        "-destination", "platform=macOS,arch=arm64", "-configuration", "Release", "-derivedDataPath", report["derived"],
        "-disableAutomaticPackageResolution", "-skipPackageUpdates", "CODE_SIGNING_ALLOWED=NO", "ENABLE_TESTABILITY=YES", "ONLY_ACTIVE_ARCH=YES", "ARCHS=arm64"]
commands = [("build", base + ["build-for-testing"]),
            ("tour", base + ["-resultBundlePath", str(output / "tour.xcresult")] +
             ["-only-testing:StructuraTests/" + method for method in report["test_methods"]] + ["test-without-building"])]
started = time.monotonic()
report.update({"status": "running", "pid": os.getpid(), "started_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(), "steps": []})
original_before = manifest(original)
copy_before = manifest(world)
assert original_before == copy_before, "Temporary copy must initially match all original file hashes"
(output / "original-world-before.json").write_text(json.dumps(original_before, indent=2))
(output / "copy-before.json").write_text(json.dumps(copy_before, indent=2))
sources = source_manifest()
(output / "sources.json").write_text(json.dumps(sources, indent=2))
report["source_sha256"] = hashlib.sha256(json.dumps(sources, sort_keys=True).encode()).hexdigest()
report["configuration_sha256"] = hashlib.sha256(Path(report["tour"]).read_bytes()).hexdigest()
report["source_archive_sha256"] = hashlib.sha256(Path(report["source_archive"]).read_bytes()).hexdigest()
write_report()
exit_code = 1
try:
    for name, command in commands:
        step = {"name": name, "command": command, "log": str(output / (name + ".log")), "status": "running"}
        report["steps"].append(step)
        step_started = time.monotonic()
        with Path(step["log"]).open("w") as log:
            process = subprocess.Popen(command, cwd=workspace, env=environment, stdout=log, stderr=subprocess.STDOUT)
            step["pid"] = process.pid
            write_report()
            print(json.dumps({"phase": name, "pid": process.pid, "log": step["log"]}), flush=True)
            exit_code = process.wait()
        step.update({"exit_code": exit_code, "seconds": round(time.monotonic() - step_started, 3), "status": "passed" if exit_code == 0 else "failed"})
        write_report()
        print(json.dumps({"phase": name, "status": step["status"], "seconds": step["seconds"]}), flush=True)
        if exit_code:
            break
finally:
    original_after = manifest(original)
    copy_after = manifest(world)
    (output / "original-world-after.json").write_text(json.dumps(original_after, indent=2))
    (output / "copy-after.json").write_text(json.dumps(copy_after, indent=2))
    report["original_world_unchanged"] = original_before == original_after
    report["original_world_changes"] = [k for k in sorted(original_before.keys() | original_after.keys()) if original_before.get(k) != original_after.get(k)]
    report["copy_changes"] = [k for k in sorted(copy_before.keys() | copy_after.keys()) if copy_before.get(k) != copy_after.get(k)]
    report["sources_unchanged"] = sources == source_manifest()
    report["configuration_unchanged"] = hashlib.sha256(Path(report["tour"]).read_bytes()).hexdigest() == report["configuration_sha256"]
    report["seconds"] = round(time.monotonic() - started, 3)
    report["exit_code"] = exit_code
    report["images"] = [str(path.relative_to(output)) for path in sorted((output / "shots").glob("*.png"))]
    frames_path = output / "shots/frames.json"
    if frames_path.exists():
        frames = json.loads(frames_path.read_text())
        report["captured_frames"] = len(frames)
        report["step_failures"] = [{"name": f["name"], "errors": f["step_errors"]} for f in frames if f["step_errors"]]
    result = output / "tour.xcresult"
    if result.exists():
        for kind in ["summary", "tests"]:
            summary = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", kind, "--path", str(result), "--format", "json"], capture_output=True, text=True)
            (output / ("test-" + kind + ".json")).write_text(summary.stdout if summary.returncode == 0 else summary.stderr)
    report["status"] = "failed" if exit_code else "completed" if len(report["images"]) == report["expected_shots"] else "incomplete"
    if not report["original_world_unchanged"] or not report["sources_unchanged"] or not report["configuration_unchanged"]:
        report["status"] = "changed_during_run"
    write_report()
    print(json.dumps({key: report.get(key) for key in ["status", "exit_code", "captured_frames", "original_world_unchanged", "copy_changes", "sources_unchanged", "seconds", "step_failures"]}), flush=True)
sys.exit(exit_code)
