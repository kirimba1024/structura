import argparse
import csv
import json
import os
from pathlib import Path
import re
import sys

from dev_runs import latest_run, run_steps
from package_targets import read_targets


ROOT = Path(__file__).resolve().parents[1]
TOOLS = ROOT / "tools"
PACKAGE_TESTS = {target["name"].removesuffix("Tests") for target in read_targets().values() if target["test"]}
GROUPS = {
    "fast": ["Minecraft", "WorldModel", "Concurrency", "FileIO", "Formats", "Document", "WorldFiles", "Diagnostics", "MalformedWorldDataTests",
             "DocumentReadTests", "DocumentHistoryTests", "SaveTests", "SaveRetryTests", "SaveResponsivenessTests", "AlgorithmCancellationTests", "LazyPlayerProfileTests", "CommandAcknowledgementTests"],
    "opening": ["OpeningTests", "WorldHeightTests", "ModernWorldTests", "ServerWorldTests"],
    "players": ["PlayerStorageTests", "LazyPlayerProfileTests", "PlayerDraftTests", "PlayerLifetimeTests", "PlayerSaveRecoveryTests",
                "PlayerProfileWorkflowTests", "PlayerCloseTests", "PlayerTransformLifetimeTests", "PlayerDisplayTests", "IndividualWorkflowTests",
                "InventoryItemWorkflowTests", "WorkflowQualityTests", "UserScenarioRepairTests", "ApplicationExitTests", "InventorySearchTests"],
    "responsiveness": ["Diagnostics", "DiagnosticsTests", "CommandAcknowledgementTests", "SaveResponsivenessTests", "OpeningTests", "PlayerLifetimeTests",
                       "CompassLayoutTests", "PointerLifetimeTests", "TerrainDemandTests", "MapPresentationTests", "CommandAvailabilityTests"],
    "maps": ["MapSessionTests", "MapLocalTests", "MapTileCacheTests", "MapSurfaceRasterTests", "MapCachedTerrainTests"],
    "save": ["SaveTests", "SaveRetryTests", "PlayerSaveRecoveryTests", "DocumentPortTests", "DocumentHistoryTests", "PlayerStorageTests"],
    "editing": ["UserJourneyTests", "BlockRotationWorkflowTests", "InteractionWorkflowTests", "CurrentPlacementTests"],
}


def xcode_command(action, configuration, run_dir, selectors=(), asan=False):
    variant = configuration.lower() + ("-asan" if asan else "")
    command = ["xcodebuild", "-quiet", "-project", str(ROOT / "Structura.xcodeproj"),
               "-scheme", "Structura", "-destination", "platform=macOS,arch=arm64", "-configuration", configuration,
               "-derivedDataPath", str(ROOT / "build/dev/derived" / variant), "CODE_SIGNING_ALLOWED=NO"]
    if configuration == "Release" and action == "test":
        command.append("ENABLE_TESTABILITY=YES")
    if asan:
        command.extend(["-enableAddressSanitizer", "YES"])
    if action == "test":
        command.extend(["-resultBundlePath", str(run_dir / f"{variant}.xcresult")])
        command.extend("-only-testing:" + selector for selector in selectors)
    return command + [action]


def route_tests(names):
    if "all" in names:
        if len(names) != 1:
            raise ValueError("Use all on its own, or name specific test groups/classes.")
        return [], [], True
    classes = {path.stem: path.parent.parent.name + "Tests" for path in (ROOT / "Modules/Engine").glob("*/Tests/*.swift")}
    package, hosted = [], []
    for name in names:
        for selected in GROUPS.get(name, [name]):
            if selected in PACKAGE_TESTS:
                package.append(selected + "Tests")
                continue
            parts = selected.split("/")
            test_class = parts[1] if parts[0] == "StructuraTests" else parts[0]
            if test_class in classes:
                method = parts[2:] if parts[0] == "StructuraTests" else parts[1:]
                package.append(classes[test_class] + "." + test_class + ("/" + "/".join(method) if method else ""))
            elif (ROOT / "Modules/Shell/Tests" / f"{test_class}.swift").exists():
                hosted.append(selected if selected.startswith("StructuraTests/") else "StructuraTests/" + selected)
            else:
                raise ValueError(f"Unknown test group or class: {name}")
    return sorted(set(package)), sorted(set(hosted)), False


def test_selectors(names):
    return route_tests(names)[1]


def steps_for(args, run_dir):
    if args.command == "run":
        app = ROOT / "build/dev/derived/release/Build/Products/Release/Structura.app"
        return [("release", xcode_command("build", "Release", run_dir), []),
                ("launch", ["open", str(app), "--args", *args.arguments], [])]
    if args.command == "package":
        return [("release", xcode_command("build", "Release", run_dir), []),
                ("package", [sys.executable, str(TOOLS / "package_app.py")], [])]
    if args.command in {"build", "release"}:
        configuration = "Release" if args.command == "release" else "Debug"
        return [(args.command, xcode_command("build", configuration, run_dir), [])]
    if args.command == "test":
        package, hosted, all_tests = route_tests(args.groups)
        steps = []
        if package or all_tests:
            steps.append(("package-tests", package_test_command(args.configuration, package, args.asan), []))
        if hosted or all_tests:
            steps.append(("tests", xcode_command("test", args.configuration, run_dir, hosted, args.asan), []))
        return steps
    if args.command == "full":
        return [step for name, config, asan in [("debug", "Debug", False), ("release", "Release", False), ("asan", "Debug", True)]
                for step in [(name + "-package", package_test_command(config, asan=asan), []),
                             (name, xcode_command("test", config, run_dir, asan=asan), [])]]
    if args.command == "perf":
        return [("performance", [sys.executable, str(TOOLS / "performance.py"), *args.arguments], [2])]
    if args.command == "map":
        return [("architecture-map", [sys.executable, str(TOOLS / "check-architecture.py"), "--graph"], [])]
    architecture = [sys.executable, str(TOOLS / "check-architecture.py")]
    if not args.quick:
        architecture.append("--typecheck")
    steps = [("architecture", architecture, []),
             ("module-map", [sys.executable, str(TOOLS / "agent-map.py"), "--check"], []),
             ("tool-tests", [sys.executable, "-m", "unittest", "discover", "-s", str(TOOLS), "-p", "test_*.py"], [])]
    if not args.quick:
        steps.append(("package-tests", package_test_command("Debug"), []))
        steps.append(("tests", xcode_command("test", "Debug", run_dir), []))
    return steps


def package_test_command(configuration, modules=(), asan=False):
    variant = "swift-" + configuration.lower() + ("-asan" if asan else "")
    command = ["swift", "test", "--package-path", str(ROOT / "Modules"), "--scratch-path",
               str(ROOT / "build/dev/derived" / variant), "--configuration", configuration.lower()]
    if modules:
        command.extend(["--filter", "|".join(re.escape(name) for name in sorted(set(modules)))])
    if asan:
        command.extend(["--sanitize", "address"])
    return command


def health():
    from health_metrics import duplicate_candidates, ownership_metrics, test_only_candidates
    owners, owned = ownership_metrics()
    sources = {str(path.relative_to(ROOT)): text for path, text in owned.items()}
    value = {"swift_files": len(sources), "swift_lines": sum(len(text.splitlines()) for text in sources.values()),
             "agents_characters": len((ROOT / "AGENTS.md").read_text()),
             "startup_characters": sum(len((ROOT / name).read_text()) for name in
                                       ("AGENTS.md", "docs/product/README.md", "docs/dev.md"))}
    value["owners"] = owners
    duplicates = duplicate_candidates(owned)
    value["duplicate_candidates"] = {"count": len(duplicates), "examples": duplicates[:5], "window_lines": 6}
    tests = [path for path in (ROOT / "Modules").rglob("*.swift") if "Tests" in path.parts or "TestSupport" in path.parts]
    value["test_only_type_candidates"] = test_only_candidates(owned, tests)
    value["candidate_limit"] = "Text matches require review; they do not prove code is dead or duplication should be merged."
    patterns = {"data_version_literal": r"\b3955\b", "horizontal_limit_literal": r"\b30_000_00[01]\b",
                "try_optional": r"try\?", "wait_helpers": r"func\s+(?:waitFor\w*|waitUntilIdle)\b"}
    value["text_matches"] = {name: sum(len(re.findall(pattern, text)) for text in sources.values())
                             for name, pattern in patterns.items()}
    table = ROOT / "RESTRUCTURE-files.tsv"
    if table.exists():
        with table.open() as stream:
            rows = list(csv.DictReader(stream, delimiter="\t"))
        paths = [row["path"] for row in rows]
        tracked = {str(path.relative_to(ROOT)) for path in (ROOT / "Modules").rglob("*")
                   if path.is_file() and not {".build", ".swiftpm"}.intersection(path.parts)
                   and path.name not in {"Package.swift", "README.md", "MODULE.md", "AGENTS.md"} and not path.name.startswith(".")}
        value["migration_table"] = {"entries": len(rows), "missing_files": sorted(path for path in paths if not (ROOT / path).exists()),
                                    "unmapped_files": sorted(tracked - set(paths)), "duplicate_paths": sorted(path for path in set(paths) if paths.count(path) > 1)}
    print(json.dumps(value, indent=2, ensure_ascii=False))
    return int(bool(value.get("migration_table") and any(value["migration_table"][key]
                    for key in ("missing_files", "unmapped_files", "duplicate_paths"))))


def parse_arguments(parser, arguments):
    arguments = list(arguments)
    if arguments and arguments[0] == "run":
        prefix = [arguments.pop(0)]
        if arguments and arguments[0] == "--dry-run":
            prefix.append(arguments.pop(0))
        if arguments and arguments[0] == "--":
            arguments.pop(0)
        arguments = prefix + ["--"] + arguments
    args = parser.parse_args(arguments)
    if args.command == "run" and args.arguments[:1] == ["--"]:
        args.arguments = args.arguments[1:]
    return args


def main():
    parser = argparse.ArgumentParser(description="Structura development commands; reports are stored in build/dev/runs.")
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("build", "release", "check", "full", "map"):
        command = sub.add_parser(name)
        command.add_argument("--dry-run", action="store_true")
        if name == "check":
            command.add_argument("--quick", action="store_true")
        if name == "map":
            command.add_argument("module", nargs="?")
    run = sub.add_parser("run")
    run.add_argument("--dry-run", action="store_true")
    run.add_argument("arguments", nargs=argparse.REMAINDER)
    package = sub.add_parser("package")
    package.add_argument("--dry-run", action="store_true")
    test = sub.add_parser("test")
    test.add_argument("groups", nargs="*", default=["all"], help="all, opening, maps, save, editing, or a test class/method")
    test.add_argument("--configuration", choices=["Debug", "Release"], default="Debug")
    test.add_argument("--asan", action="store_true")
    test.add_argument("--dry-run", action="store_true")
    sub.add_parser("health")
    sub.add_parser("status")
    perf = sub.add_parser("perf")
    perf.add_argument("arguments", nargs=argparse.REMAINDER)
    args = parse_arguments(parser, sys.argv[1:])
    try:
        if args.command == "health":
            return health()
        if args.command == "map":
            import importlib.util
            spec = importlib.util.spec_from_file_location("agent_map", TOOLS / "agent-map.py")
            module = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
            module.show_map(args.module)
            return 0
        if args.command == "status":
            value = latest_run(ROOT)
            summary = {key: value[key] for key in ("status", "command", "pid", "source_sha256", "directory", "seconds", "reason") if key in value}
            summary["steps"] = [{key: step[key] for key in ("name", "status", "pid", "seconds", "tests", "log") if key in step}
                                for step in value.get("steps", [])]
            print(json.dumps(summary, indent=2, ensure_ascii=False))
            return 0
        if args.command == "test":
            for key in ("STRUCTURA_PERFORMANCE", "STRUCTURA_PERFORMANCE_OUTPUT", "STRUCTURA_PERFORMANCE_REPETITIONS",
                        "STRUCTURA_PERFORMANCE_EXTENDED", "STRUCTURA_DIAGNOSTICS"):
                if key in os.environ:
                    os.environ["TEST_RUNNER_" + key] = os.environ[key]
        planned = steps_for(args, ROOT / "build/dev/planned-run")
        if getattr(args, "dry_run", False):
            print(json.dumps(planned, indent=2))
            return 0
        return run_steps(ROOT, " ".join(sys.argv[1:]), lambda run_dir: steps_for(args, run_dir))
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    sys.exit(main())
