import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from dev_runs import latest_run, run_steps
from affected_tests import TEST_CLASS
from package_app import finish_package
from package_targets import read_targets, source_files


ROOT = Path(__file__).resolve().parents[1]
TOOLS = ROOT / "tools"
GROUPS = {
    "contracts": ["EditSequenceContractTests", "LatestProfileContractTests", "SearchCancellationTests", "MapEditContractTests", "ReadOnlyToolsContractTests", "PalettePackingContractTests", "WorldOracleTests"],
    "fast": ["Minecraft", "WorldModel", "Concurrency", "FileIO", "Formats", "Document", "WorldFiles", "Diagnostics", "MalformedWorldDataTests",
             "DocumentReadTests", "DocumentHistoryTests", "SaveTests", "SaveRetryTests", "SaveResponsivenessTests", "AlgorithmCancellationTests", "LazyPlayerProfileTests", "CommandAcknowledgementTests"],
    "opening": ["OpeningTests", "WorldHeightTests", "ModernWorldTests", "ServerWorldTests"],
    "players": ["PlayerSupportTests", "PlayerBackupTests", "PlayerSupportWorkflowTests", "PlayerStorageTests", "LazyPlayerProfileTests", "PlayerDraftTests", "PlayerLifetimeTests", "PlayerSaveRecoveryTests",
                "PlayerProfileWorkflowTests", "PlayerCloseTests", "PlayerTransformLifetimeTests", "PlayerDisplayTests", "IndividualWorkflowTests",
                "InventoryItemWorkflowTests", "WorkflowQualityTests", "UserScenarioRepairTests", "ApplicationExitTests", "InventorySearchTests"],
    "search": ["AnvilRegionTests", "WholeWorldSearchTests", "SearchCancellationTests", "SearchWorkspaceTests", "ObjectSearchTests", "InventorySearchTests", "WorkspaceNavigationTests"],
    "responsiveness": ["Diagnostics", "DiagnosticsTests", "CommandAcknowledgementTests", "SaveResponsivenessTests", "OpeningTests", "PlayerLifetimeTests",
                       "CompassLayoutTests", "PointerLifetimeTests", "TerrainDemandTests", "MapPresentationTests", "CommandAvailabilityTests"],
    "maps": ["MapSessionTests", "MapLocalTests", "MapTileCacheTests", "MapSurfaceRasterTests", "MapCachedTerrainTests"],
    "save": ["SaveTests", "SaveRetryTests", "FirstSaveWorkflowTests", "PlayerSaveRecoveryTests", "DocumentPortTests", "DocumentHistoryTests", "PlayerStorageTests"],
    "editing": ["UserJourneyTests", "BlockRotationWorkflowTests", "InteractionWorkflowTests", "CurrentPlacementTests", "EditorInteractionHistoryTests"],
    "chrome": ["IsolatedWorkspaceChromeTests", "WorkspaceNavigationTests", "WorkspaceToolDockTests", "InspectorPresentationTests",
               "CommandAvailabilityTests", "SaveOwnerRoutingTests"],
}
FAST_EXTENDED_TESTS = ["FormatsTests.JavaCircuitConnectionTests/testRailEndpointsCurvesRisesAndJunctionsMatchAllThreeClients"]


def xcode_command(action, configuration, run_dir, selectors=(), asan=False, app_host=False):
    variant = configuration.lower() + ("-asan" if asan else "")
    command = ["xcodebuild", "-jobs", "2", "-quiet", "-project", str(ROOT / "Structura.xcodeproj"),
               "-scheme", "Structura", "-destination", "platform=macOS,arch=arm64", "-configuration", configuration,
               "-derivedDataPath", str(ROOT / "build/dev/derived" / variant), "CODE_SIGNING_ALLOWED=NO"]
    if configuration == "Release" and action == "test":
        command.append("ENABLE_TESTABILITY=YES")
    if asan:
        command.extend(["-enableAddressSanitizer", "YES"])
    if action == "test":
        if app_host:
            host = ROOT / "build/dev/derived" / variant / "Build/Products" / configuration / "Structura.app/Contents/MacOS/Structura"
            command.extend(["TEST_HOST_StructuraTests=" + str(host), "TEST_HOST=$(TEST_HOST_$(TARGET_NAME))", "BUNDLE_LOADER=$(TEST_HOST)"])
        command.extend(["-resultBundlePath", str(run_dir / f"{variant}.xcresult")])
        command.extend("-only-testing:" + selector for selector in selectors)
    return command + [action]


def route_tests(names):
    if "all" in names:
        if len(names) != 1:
            raise ValueError("Use all on its own, or name specific test groups/classes.")
        return [], [], True
    targets = {name: target for name, target in read_targets(ROOT).items() if target["test"]}
    modules = {name.removesuffix("Tests"): name for name in targets}
    classes = {}
    for name, target in targets.items():
        for path in source_files(target, ROOT):
            for test_class in TEST_CLASS.findall(path.read_text()):
                classes.setdefault(test_class, set()).add(name)
    hosted_classes = {name for path in (ROOT / "Modules/Shell/Tests").rglob("*.swift")
                      for name in TEST_CLASS.findall(path.read_text())}
    package, hosted = [], []
    for name in names:
        for selected in GROUPS.get(name, [name]):
            if selected in modules:
                package.append(modules[selected])
                continue
            parts = selected.split("/")
            test_class = parts[1] if parts[0] == "StructuraTests" else parts[0]
            method = parts[2:] if parts[0] == "StructuraTests" else parts[1:]
            if parts[0] == "StructuraTests":
                if test_class not in hosted_classes:
                    raise ValueError(f"Unknown test group or class: {name}")
                hosted.append(selected)
                continue
            owners = classes.get(test_class, set())
            qualified = "." in test_class
            if "." in test_class:
                owner, test_class = test_class.split(".", 1)
                if owner not in classes.get(test_class, set()):
                    raise ValueError(f"Unknown test group or class: {name}")
                owners = {owner}
            if len(owners) > 1 or owners and test_class in hosted_classes and not qualified:
                choices = [name + "." + test_class for name in sorted(owners)]
                if test_class in hosted_classes:
                    choices.append("StructuraTests/" + test_class)
                choices = ", ".join(choices)
                raise ValueError(f"Ambiguous test class: {selected}; use {choices}")
            if owners:
                package.append(next(iter(owners)) + "." + test_class + ("/" + "/".join(method) if method else ""))
            elif test_class in hosted_classes:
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
                ("package", [sys.executable, str(TOOLS / "package_app.py"), str(run_dir)], [])]
    if args.command in {"build", "release"}:
        configuration = "Release" if args.command == "release" else "Debug"
        return [(args.command, xcode_command("build", configuration, run_dir), [])]
    if args.command == "audit":
        scratch = ROOT / "build/dev/derived/swift-debug"
        products = scratch / "out/Products/Debug"
        return [
            ("force-review", [sys.executable, str(TOOLS / "safety_audit.py"), "--force-review", "--output", str(run_dir / "force-review.json")], []),
            ("memory-safety", ["swift", "build", "--jobs", "2", "--package-path", str(ROOT / "Modules"), "--scratch-path", str(scratch),
                               "-Xswiftc", "-strict-memory-safety", "-Xswiftc", "-Wwarning", "-Xswiftc", "StrictMemorySafety"], []),
            ("launcher-safety", ["xcrun", "swiftc", "-typecheck", "-parse-as-library", "-swift-version", "6", "-warnings-as-errors",
                                 "-strict-memory-safety", "-Wwarning", "StrictMemorySafety", "-I", str(products),
                                 "-I", str(ROOT / "Modules/Engine/RenderStyle/include"),
                                 "-module-cache-path", str(scratch / "out/ModuleCache.noindex"), str(ROOT / "App/Main.swift")], []),
            ("safety-summary", [sys.executable, str(TOOLS / "safety_audit.py"), "--review-input", str(run_dir / "force-review.json"),
                                "--memory-logs", str(run_dir / "memory-safety.log"), str(run_dir / "launcher-safety.log"),
                                "--output", str(run_dir / "safety-audit.json")], []),
        ]
    if args.command == "test":
        package, hosted, all_tests = route_tests(args.groups)
        app_host = getattr(args, "app_host", False)
        if app_host and (package or all_tests or not hosted):
            raise ValueError("--app-host requires explicit StructuraTests classes or methods")
        steps = []
        if getattr(args, "affected_tool_checks", False):
            steps.append(("tool-tests", [sys.executable, "-m", "unittest", "discover", "-s", str(TOOLS), "-p", "test_*.py"], []))
        if package or all_tests:
            excluded = FAST_EXTENDED_TESTS if args.groups == ["fast"] else ()
            command = package_test_command(args.configuration, package, args.asan, excluded,
                                           build_system=getattr(args, "package_build_system", None))
            steps.append(("package-tests", command, []))
        if all_tests or "contracts" in args.groups:
            steps.append(("world-contracts", world_contract_command(args.configuration, run_dir / "world-contracts", args.asan), []))
        if hosted or all_tests:
            steps.append(("tests", xcode_command("test", args.configuration, run_dir, hosted, args.asan, app_host), []))
        return steps
    if args.command == "full":
        return [step for name, config, asan in [("debug", "Debug", False), ("release", "Release", False), ("asan", "Debug", True)]
                for step in [(name + "-package", package_test_command(config, asan=asan), []),
                             (name + "-world-contracts", world_contract_command(config, run_dir / (name + "-world-contracts"), asan), []),
                             (name, xcode_command("test", config, run_dir, asan=asan), [])]]
    if args.command == "perf":
        return [("performance", [sys.executable, str(TOOLS / "performance.py"), *args.arguments], [2])]
    if args.command == "map":
        return [("architecture-map", [sys.executable, str(TOOLS / "check-architecture.py"), "--graph"], [])]
    architecture = [sys.executable, str(TOOLS / "check-architecture.py")]
    if not args.quick:
        architecture.append("--typecheck")
    steps = [("repository-policy", [sys.executable, str(TOOLS / "repository_policy.py")], []),
             ("source-format", [sys.executable, str(TOOLS / "check-format.py")], []),
             ("architecture", architecture, []),
             ("module-map", [sys.executable, str(TOOLS / "agent-map.py"), "--check"], []),
             ("tool-tests", [sys.executable, "-m", "unittest", "discover", "-s", str(TOOLS), "-p", "test_*.py"], [])]
    if not args.quick:
        steps.append(("package-tests", package_test_command("Debug"), []))
        steps.append(("world-contracts", world_contract_command("Debug", run_dir / "world-contracts"), []))
        steps.append(("tests", xcode_command("test", "Debug", run_dir), []))
    return steps


def package_test_command(configuration, modules=(), asan=False, excluded=(), *, build_system=None):
    variant = "swift-" + configuration.lower() + ("-asan" if asan else "")
    command = ["swift", "test", "--jobs", "2", "--package-path", str(ROOT / "Modules"), "--scratch-path",
               str(ROOT / "build/dev/derived" / variant), "--configuration", configuration.lower()]
    if modules:
        command.extend(["--filter", "|".join(re.escape(name) for name in sorted(set(modules)))])
    if excluded:
        command.extend(["--skip", "|".join("^" + re.escape(name) + "$" for name in excluded)])
    if asan:
        command.extend(["--sanitize", "address"])
    if build_system is not None:
        command.extend(["--build-system", build_system])
    return command


def world_contract_command(configuration, output, asan=False):
    variant = "swift-" + configuration.lower() + ("-asan" if asan else "")
    oracle = ROOT / "build/dev/derived" / variant / configuration.lower() / "structura-world-oracle"
    return [sys.executable, "-B", str(TOOLS / "world_contracts.py"), "--oracle", str(oracle), "--output", str(output)]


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
    print(json.dumps(value, indent=2, ensure_ascii=False))
    return 0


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
    for name in ("build", "release", "check", "full", "map", "audit"):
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
    test.add_argument("groups", nargs="*", help="all, opening, maps, save, editing, chrome, or a test class/method")
    test.add_argument("--affected", action="store_true", help="Select owner tests and textual consumers of changed sources; inspect with --dry-run")
    test.add_argument("--since", default="HEAD", help="Base commit for --affected, including working and untracked changes")
    test.add_argument("--configuration", choices=["Debug", "Release"], default="Debug")
    test.add_argument("--asan", action="store_true")
    test.add_argument("--package-build-system", choices=["native", "swiftbuild"], help="Select the SwiftPM build system for package tests")
    test.add_argument("--app-host", action="store_true", help="Launch explicit application tests inside the visible Structura app")
    test.add_argument("--dry-run", action="store_true")
    sub.add_parser("health")
    decisions = sub.add_parser("decisions")
    decisions.add_argument("words", nargs="*")
    sub.add_parser("status")
    import verify_head
    verify_head.arguments(sub.add_parser("verify-head"))
    perf = sub.add_parser("perf")
    perf.add_argument("arguments", nargs=argparse.REMAINDER)
    args = parse_arguments(parser, sys.argv[1:])
    try:
        if args.command == "verify-head":
            return verify_head.run(ROOT, args.revision, sys.stdin if args.pre_push else None, args.dry_run)
        if args.command == "health":
            return health()
        if args.command == "decisions":
            from decisions import show_decisions
            show_decisions(args.words)
            return 0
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
            summary["steps"] = [{key: step[key] for key in ("name", "status", "pid", "seconds", "tests", "log", "stderr_log") if key in step}
                                for step in value.get("steps", [])]
            print(json.dumps(summary, indent=2, ensure_ascii=False))
            return 0
        if args.command == "test":
            if args.affected:
                from affected_tests import changed_sources, select_tests
                changed, previous, revision = changed_sources(ROOT, args.since)
                selection = select_tests(ROOT, changed, previous)
                selection.update(base=revision, changed=changed)
                if selection["unmapped_swift"]:
                    raise ValueError("No test owner for: " + ", ".join(selection["unmapped_swift"]) + "; select explicit test classes instead")
                args.groups = sorted(set(args.groups + selection["selection"]))
                args.affected_tool_checks = selection["tool_changes"]
                if not args.groups and not args.affected_tool_checks:
                    raise ValueError("No affected Swift tests or tools; use ./dev check --quick for documentation")
                args.affected_selection = selection
            else:
                if args.since != "HEAD":
                    raise ValueError("--since requires --affected")
                args.groups = args.groups or ["all"]
            for key in ("STRUCTURA_PERFORMANCE", "STRUCTURA_PERFORMANCE_OUTPUT", "STRUCTURA_PERFORMANCE_REPETITIONS",
                        "STRUCTURA_PERFORMANCE_EXTENDED", "STRUCTURA_DIAGNOSTICS"):
                if key in os.environ:
                    os.environ["TEST_RUNNER_" + key] = os.environ[key]
        planned = steps_for(args, ROOT / "build/dev/planned-run")
        if getattr(args, "dry_run", False):
            value = {"affected": args.affected_selection, "steps": planned} if getattr(args, "affected_selection", None) else planned
            print(json.dumps(value, indent=2))
            return 0
        if args.command != "check" or not args.quick:
            os.environ["SDKROOT"] = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
        def prepare(run_dir):
            if getattr(args, "affected_selection", None):
                (run_dir / "selected-tests.json").write_text(json.dumps(args.affected_selection, indent=2) + "\n")
            return steps_for(args, run_dir)
        return run_steps(ROOT, " ".join(sys.argv[1:]), prepare, finish_package if args.command == "package" else None)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    sys.exit(main())
