import collections
from contextlib import nullcontext
import datetime
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import re
import signal
import shutil
import subprocess
import sys
import time
import uuid


GIB = 1 << 30
MIN_FREE_BYTES = 30 * GIB
MAX_BUILD_BYTES = 20 * GIB
MAX_RUNS = 5
MAX_LOG_BYTES = 256 * 1024
RUN_OWNER = "Structura dev runner"


def command_environment(command):
    environment = os.environ.copy()
    if command[:2] == ["swift", "test"] and "--scratch-path" in command:
        scratch = Path(command[command.index("--scratch-path") + 1])
        configuration = command[command.index("--configuration") + 1] if "--configuration" in command else "debug"
        if "PACKAGE_RESOURCE_BUNDLE_PATH" not in environment and "PACKAGE_RESOURCE_BUNDLE_URL" not in environment:
            environment["PACKAGE_RESOURCE_BUNDLE_PATH"] = str(scratch / "out/Products" / configuration.capitalize())
    return environment


def compact_output(step, run_dir):
    if step.get("status") != "passed":
        return
    log = Path(step["log"])
    size = log.stat().st_size
    if size > MAX_LOG_BYTES:
        with log.open("rb") as stream:
            stream.seek(-MAX_LOG_BYTES, 2)
            tail = stream.read()
        log.write_bytes(b"[Earlier successful output omitted; see structured result]\n" + tail)
        step["log_original_bytes"] = size
        step["log_truncated"] = True
    command = step["command"]
    if step.get("tests") and "-resultBundlePath" in command:
        bundle = Path(command[command.index("-resultBundlePath") + 1])
        if bundle.parent.resolve() == run_dir.resolve() and bundle.is_dir() and not bundle.is_symlink():
            try:
                step["tests"]["slowestTests"] = xcresult_test_times(bundle)
            except (OSError, ValueError, subprocess.SubprocessError) as error:
                step["timing_error"] = str(error)
            shutil.rmtree(bundle)
            step["result_bundle_removed"] = str(bundle)


def xcresult_test_times(bundle):
    value = json.loads(subprocess.check_output(
        ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(bundle), "--compact"], text=True, timeout=30))
    if not isinstance(value, dict) or not isinstance(value.get("testNodes"), list):
        raise ValueError("The XCTest timing tree is missing")
    pending = list(value["testNodes"])
    cases = []
    while pending:
        node = pending.pop()
        pending.extend(node.get("children", []))
        seconds = node.get("durationInSeconds")
        if node.get("nodeType") != "Test Case" or type(seconds) not in (float, int) or not math.isfinite(seconds) or seconds < 0:
            continue
        name = node.get("nodeIdentifier") or node.get("name")
        if name:
            cases.append({"test": name, "seconds": seconds, "result": node.get("result", "unknown")})
    if not cases:
        raise ValueError("The XCTest report contains no test-case durations")
    return sorted(cases, key=lambda case: (-case["seconds"], case["test"]))[:20]


def prune_runs(folder):
    completed = []
    for path in (folder / "runs").glob("*/run.json"):
        if path.parent.is_symlink():
            continue
        try:
            value = json.loads(path.read_text())
        except (OSError, ValueError):
            continue
        if isinstance(value, dict) and value.get("owner") == RUN_OWNER and value.get("status") in {"passed", "failed", "changed", "inconclusive", "interrupted", "cancelled"}:
            completed.append(path.parent)
    for path in sorted(completed, key=lambda path: path.name, reverse=True)[MAX_RUNS:]:
        shutil.rmtree(path)


def require_storage_budget(root, folder=None):
    root = Path(root)
    free = shutil.disk_usage(root).free
    if free < MIN_FREE_BYTES:
        raise ValueError(f"Storage budget: {free / GIB:.1f} GiB free; need at least 30 GiB. Stop and remove completed output; do not create another cache or copy.")
    build = root / "build"
    if build.is_symlink():
        raise ValueError("Storage budget cannot inspect a symbolic build directory")
    used = 0
    if build.exists():
        try:
            result = subprocess.run(["du", "-skx", str(build)], capture_output=True, text=True, check=True, timeout=60)
        except subprocess.TimeoutExpired as error:
            raise ValueError("Storage budget could not measure build within 60 seconds; heavy work was not started.") from error
        size = result.stdout.split(maxsplit=1)
        if not size or not size[0].isdigit():
            raise ValueError("Storage budget received an invalid build size; heavy work was not started.")
        used = int(size[0]) * 1024
    if used > MAX_BUILD_BYTES:
        raise ValueError(f"Storage budget: build uses {used / GIB:.1f} GiB; limit is 20 GiB. Preserve the compact useful result and remove completed output before continuing.")
    return {"free_bytes": free, "build_bytes": used, "minimum_free_bytes": MIN_FREE_BYTES, "maximum_build_bytes": MAX_BUILD_BYTES}


def resource_heavy(command):
    if not command:
        return False
    name = Path(command[0]).name
    return name in {"xcodebuild", "swift", "swiftc"} or "--typecheck" in command or any(Path(value).name == "performance.py" for value in command)


def file_sha256(path):
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            value.update(block)
    return value.hexdigest()


def source_snapshot(root):
    paths = {root / name for name in ("dev", "AGENTS.md", ".swift-format", ".clang-format")}
    for directory in (root / "Modules", root / "App", root / "tools", root / "Structura.xcodeproj", root / ".claude", root / ".agents"):
        paths.update(path for path in directory.rglob("*")
                     if (path.is_file() or path.is_symlink())
                     and not {".build", "__pycache__", "xcuserdata", ".swiftpm"}.intersection(path.parts))
    files = {}
    for path in sorted(paths):
        if path.is_symlink():
            data = b"symlink\0" + os.readlink(path).encode()
            if path.is_file():
                data += b"\0" + path.read_bytes()
        elif path.is_file():
            data = path.read_bytes()
        else:
            continue
        files[str(path.relative_to(root))] = hashlib.sha256(data).hexdigest()
    digest = hashlib.sha256(json.dumps(files, sort_keys=True).encode()).hexdigest()
    return {"sha256": digest, "files": files}


def write_json(path, value):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n")
    temporary.replace(path)


def process_alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return None


def latest_run(root):
    runs = root / "build/dev/runs"
    paths = list(runs.glob("*/run.json"))
    if not paths:
        return {"status": "no_runs"}
    managed = [path for path in paths if re.fullmatch(r"\d{8}T\d{6}\.\d{6}Z-[^/]+", path.parent.name)]
    try:
        path = max(managed, key=lambda path: path.parent.name) if managed else max(paths, key=lambda path: path.stat().st_mtime_ns)
        value = json.loads(path.read_text())
    except (OSError, ValueError) as error:
        return {"status": "unavailable", "reason": "The latest run report could not be read: " + str(error)}
    statuses = {"running", "passed", "failed", "changed", "inconclusive", "interrupted", "cancelled"}
    if not isinstance(value, dict) or not isinstance(value.get("status"), str) or value["status"] not in statuses:
        return {"status": "unavailable", "directory": str(path.parent), "reason": "The latest run report has an unsupported format; completion is unverified."}
    if value["status"] == "running":
        pid = value.get("pid")
        if type(pid) is not int or not 0 < pid < 1 << 31:
            return {"status": "unavailable", "directory": str(path.parent), "reason": "The running report has no valid process ID; completion is unverified."}
        alive = process_alive(value["pid"])
        if alive is False:
            value["status"] = "interrupted"
            value["reason"] = "Runner exited without recording completion."
        elif alive is None:
            value["reason"] = "Process status is unavailable; completion is unverified."
    return value


def stop_process(process):
    if process is None or process.poll() is not None:
        return
    os.killpg(process.pid, signal.SIGTERM)
    try:
        process.wait(timeout=10)
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGKILL)
        process.wait()


def interrupt(signum, frame):
    raise KeyboardInterrupt


def test_summary(command, log=None):
    if command[:2] == ["swift", "test"]:
        output = Path(log).read_text()
        matches = re.findall(r"Test Suite '[^'\n]+\.xctest' (?:passed|failed)[^\n]*\n\s*Executed (\d+) tests?, with (?:(\d+) tests? skipped and )?(\d+) failures?", output)
        cases = re.findall(r"^Test Case '([^'\n]+)' (passed|failed|skipped) \(", output, re.MULTILINE)
        if not matches:
            raise ValueError("Swift XCTest summary is missing.")
        total = sum(int(count) for count, _, _ in matches)
        skipped = sum(int(count or 0) for _, count, _ in matches)
        failures = sum(int(count) for _, _, count in matches)
        if len(cases) != total:
            raise ValueError("Swift XCTest case count differs from its suite summaries.")
        counts = collections.Counter(status for _, status in cases)
        if counts["skipped"] != skipped:
            raise ValueError("Swift XCTest skipped test count differs from its suite summaries.")
        timings = re.findall(r"^Test Case '([^'\n]+)' (passed|failed|skipped) \(([0-9]+(?:\.[0-9]+)?) seconds\)\.", output, re.MULTILINE)
        slowest = sorted(({"test": name, "seconds": float(seconds), "result": status} for name, status, seconds in timings),
                         key=lambda case: (-case["seconds"], case["test"]))[:20]
        return {"result": "Passed" if failures == 0 else "Failed", "totalTestCount": total,
                "passedTests": counts["passed"], "failedTests": counts["failed"],
                "skippedTests": counts["skipped"], "assertionFailures": failures,
                "slowestTests": slowest,
                "testFailures": [{"testIdentifierString": name, "failureText": "Test case failed; see full log"}
                                 for name, status in cases if status == "failed"]}
    if not command or command[0] != "xcodebuild" or not {"test", "test-without-building"}.intersection(command):
        return None
    bundle = command[command.index("-resultBundlePath") + 1]
    value = json.loads(subprocess.check_output(
        ["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", bundle, "--compact"], text=True))
    return {key: value[key] for key in ("result", "totalTestCount", "passedTests", "failedTests", "skippedTests", "testFailures")}


def print_test_failures(tests, report):
    failures = (tests or {}).get("testFailures") or []
    if not failures:
        return
    print(f"Test failures ({len(failures)}; full details in {report}):", file=sys.stderr)
    for failure in failures[:10]:
        name = failure.get("testIdentifierString") or failure.get("testName") or "Unknown test"
        line = " ".join(f"{name}: {failure.get('failureText', '')}".split())
        print("  " + (line if len(line) <= 600 else line[:600] + "… [full failure in report]"), file=sys.stderr)
    if len(failures) > 10:
        print(f"  {len(failures)-10} more failures in {report}", file=sys.stderr)


def run_steps(root, label, make_steps, finish=None):
    folder = root / "build/dev"
    folder.mkdir(parents=True, exist_ok=True)
    with (folder / "runner.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("Another dev run is active. Use ./dev status to inspect it.", file=sys.stderr)
            return 1
        return execute(root, folder, label, make_steps, finish)


def execute(root, folder, label, make_steps, finish=None):
    started = time.monotonic()
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
    run_dir = folder / "runs" / f"{stamp}-{uuid.uuid4().hex[:6]}"
    run_dir.mkdir(parents=True)
    before = source_snapshot(root)
    write_json(run_dir / "sources.json", before)
    metadata = {"owner": RUN_OWNER, "command": label, "status": "running", "pid": os.getpid(), "steps": [],
                "started_utc": stamp, "source_sha256": before["sha256"], "directory": str(run_dir),
                "head": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, text=True).strip(),
                "git_status": subprocess.check_output(["git", "status", "--short"], cwd=root, text=True)}
    report = run_dir / "run.json"
    write_json(report, metadata)
    process = None
    exit_code = 0
    previous_handler = signal.signal(signal.SIGTERM, interrupt)
    try:
        for name, command, inconclusive_codes in make_steps(run_dir):
            log_path = run_dir / f"{name}.log"
            stderr_path = log_path.with_suffix(".stderr.log") if command[:2] == ["swift", "test"] else None
            step = {"name": name, "command": command, "status": "running", "log": str(log_path)}
            metadata["steps"].append(step)
            write_json(report, metadata)
            print(f"Running {name}. Log: {step['log']}", flush=True)
            step_started = time.monotonic()
            if resource_heavy(command):
                step["storage"] = require_storage_budget(root, folder)
                write_json(report, metadata)
            with log_path.open("wb") as log, (
                stderr_path.open("w+b") if stderr_path is not None else nullcontext(subprocess.STDOUT)
            ) as stderr:
                if stderr_path is not None:
                    step["stderr_log"] = str(stderr_path)
                environment = command_environment(command)
                if "PACKAGE_RESOURCE_BUNDLE_PATH" in environment:
                    step["resource_bundle_path"] = environment["PACKAGE_RESOURCE_BUNDLE_PATH"]
                try:
                    process = subprocess.Popen(command, cwd=root, env=environment, stdout=log, stderr=stderr, start_new_session=True)
                    step["pid"] = process.pid
                    write_json(report, metadata)
                    exit_code = process.wait()
                    step["seconds"] = round(time.monotonic() - step_started, 3)
                    step["exit_code"] = exit_code
                    try:
                        step["tests"] = test_summary(command, step["log"])
                    except (OSError, ValueError, subprocess.CalledProcessError) as error:
                        if exit_code == 0:
                            raise
                        step["summary_error"] = str(error)
                finally:
                    if stderr_path is not None:
                        stop_process(process)
                        if stderr.tell():
                            stderr.seek(0)
                            log.write(b"\n[stderr]\n")
                            shutil.copyfileobj(stderr, log)
                            log.flush()
                        stderr_path.unlink(missing_ok=True)
                        del step["stderr_log"]
            tests = step.get("tests")
            if exit_code == 0 and tests is not None and (tests.get("result") != "Passed" or tests["passedTests"] == 0 or tests["failedTests"] > 0):
                step["reason"] = "Test report is not Passed, has no passing tests, or contains failures."
                exit_code = 1
            step["status"] = "passed" if exit_code == 0 else "inconclusive" if exit_code in inconclusive_codes else "failed"
            write_json(report, metadata)
            print(f"{name}: {step['status']} ({step['seconds']} s)", flush=True)
            if exit_code:
                metadata["status"] = step["status"]
                print_test_failures(tests, report)
                with Path(step["log"]).open() as log:
                    print("".join(line if len(line) <= 600 else line[:600] + "… [full line in log]\n"
                                  for line in collections.deque(log, maxlen=30)), file=sys.stderr)
                break
        else:
            metadata["status"] = "passed"
    except KeyboardInterrupt:
        stop_process(process)
        metadata["status"] = "interrupted"
        exit_code = 130
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        stop_process(process)
        metadata["status"] = "failed"
        metadata["reason"] = str(error)
        exit_code = 1
    finally:
        signal.signal(signal.SIGTERM, previous_handler)
        after = source_snapshot(root)
        metadata["sources_unchanged"] = before["sha256"] == after["sha256"]
        if not metadata["sources_unchanged"]:
            metadata["changed_sources"] = sorted(path for path in before["files"].keys() | after["files"].keys()
                                                 if before["files"].get(path) != after["files"].get(path))
            if metadata["status"] == "passed":
                metadata["status"] = "changed"
                metadata["reason"] = "Sources changed during the run; results do not verify the current snapshot."
                exit_code = 1
        metadata["exit_code"] = exit_code
        if metadata["steps"] and metadata["steps"][-1]["status"] == "running":
            metadata["steps"][-1]["status"] = metadata["status"]
        try:
            for step in metadata["steps"]:
                compact_output(step, run_dir)
        except OSError as error:
            metadata["retention_error"] = str(error)
            metadata["status"] = "failed"
            exit_code = metadata["exit_code"] = 1
        if finish is not None:
            try:
                finish(root, run_dir, metadata)
            except (OSError, ValueError, subprocess.CalledProcessError) as error:
                metadata.update(status="failed", reason=str(error), exit_code=1)
                print(error, file=sys.stderr)
                exit_code = 1
        metadata["seconds"] = round(time.monotonic() - started, 3)
        write_json(report, metadata)
        try:
            prune_runs(folder)
        except OSError as error:
            metadata.update(retention_error=str(error), status="failed", exit_code=1)
            exit_code = 1
            write_json(report, metadata)
        print(f"Result: {metadata['status']}. Report: {report}", flush=True)
    return exit_code
