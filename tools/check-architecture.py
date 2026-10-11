import argparse
import json
import re
import sys
import subprocess
import tempfile
from pathlib import Path
from package_targets import read_targets, source_files, topological_targets


SOURCE = Path(__file__).resolve().parents[1] / "Modules/Shell/Sources"
ENGINE = SOURCE.parents[1] / "Engine"
MOVED = {"Minecraft": "Minecraft", "Model": "WorldModel", "FileIO": "FileIO", "Execution": "Concurrency", "Diagnostics": "Diagnostics", "Formats": "Formats",
         "Resources": "Assets", "Geometry": "Voxel", "Document": "Document", "WorldIO": "WorldFiles",
         "Cache": "Streaming", "Streaming": "Streaming", "Rendering": "Rendering"}
SUBDIRECTORIES = {"Cache": "Cache", "Streaming": "Delivery"}
GEOMETRY_MODULES = ["Voxel", "Meshing", "MapsCore"]
BASELINE = Path(__file__).with_name("architecture-baseline.json")
HEADLESS = {"FileIO", "Minecraft", "Model", "Formats", "Document", "Geometry", "Tools", "Streaming", "Cache", "WorldIO", "Resources", "Execution", "Diagnostics"}
PURE = {"FileIO", "Minecraft", "Model", "Formats", "Document", "Geometry", "Cache", "WorldIO", "Resources"}
UI_MODULES = {"AppKit", "SwiftUI", "UIKit", "Metal", "MetalKit"}
ALLOWED = {
    "FileIO": {"Model"},
    "Minecraft": set(),
    "Model": {"Minecraft"},
    "Execution": set(),
    "Formats": {"Model", "Execution"},
    "WorldIO": {"Model", "Formats", "Resources", "Geometry", "Document", "Execution"},
    "Resources": {"Model", "Formats", "Execution"},
    "Geometry": {"Model", "Formats", "Resources"},
    "Document": {"Model", "Formats", "Geometry", "Execution"},
    "Cache": {"Model", "Geometry", "Resources", "Execution"},
    "Diagnostics": {"Model", "Execution"},
    "Tools": {"Model", "Formats", "Document", "Geometry", "Resources", "Execution"},
    "Streaming": {"Model", "Formats", "Document", "WorldIO", "Resources", "Geometry", "Cache", "Execution", "Diagnostics"},
    "Rendering": {"Model", "Resources", "Geometry", "Diagnostics", "Execution"},
    "App": HEADLESS | {"Rendering"},
}
for owner in ["Formats", "WorldIO", "Cache", "App"]:
    ALLOWED[owner].add("FileIO")

for owner in ALLOWED:
    if owner not in {"Minecraft", "Execution"}:
        ALLOWED[owner].add("Minecraft")

DECLARATION = re.compile(r"^(?:@\w+(?:\([^\n]*\))?\s+)*(?:(?:final|private|fileprivate|public|internal|package|open|nonisolated|indirect|distributed)\s+)*(?:struct|class|enum|actor|protocol|typealias|func)\s+(\w+)", re.MULTILINE)
IMPORT = re.compile(r"^\s*(?:@\w+\s+)*import(?:\s+(?:class|enum|func|let|protocol|struct|typealias|var))?\s+(\w+)", re.MULTILINE)
EXTENSION = re.compile(r"^(?:(?:private|fileprivate|public|internal|package|nonisolated)\s+)*extension\s+(\w+(?:\.\w+)*)", re.MULTILINE)
STRING = re.compile(r'(#+)?("""|")')
OBSERVABLE = re.compile(r"^(?:@\w+(?:\([^\n]*\))?\s+)*(?:(?:final|private|fileprivate|public|internal|package|open|nonisolated)\s+)*(?:class|struct)\s+(\w+)[^{}]*:\s*[^{}]*\bObservableObject\b", re.MULTILINE)


def code_only(text):
    index = 0

    def scan(stop=False):
        nonlocal index
        output = []
        depth = 0
        while index < len(text):
            if text.startswith("//", index):
                end = text.find("\n", index)
                index = len(text) if end < 0 else end
                output.append(" ")
            elif text.startswith("/*", index):
                index += 2
                nesting = 1
                while index < len(text) and nesting:
                    if text.startswith("/*", index):
                        nesting += 1
                        index += 2
                    elif text.startswith("*/", index):
                        nesting -= 1
                        index += 2
                    else:
                        output.append("\n" if text[index] == "\n" else " ")
                        index += 1
                output.append(" ")
            elif match := STRING.match(text, index):
                hashes = match[1] or ""
                end = match[2] + hashes
                escape = "\\" + hashes
                index += len(match[0])
                output.append(" ")
                while index < len(text):
                    if text.startswith(escape + "(", index):
                        index += len(escape) + 1
                        output.extend([" ", scan(True), " "])
                    elif text.startswith(escape, index):
                        index += len(escape) + 1
                    elif text.startswith(end, index):
                        index += len(end)
                        break
                    else:
                        if text[index] == "\n":
                            output.append("\n")
                        index += 1
                output.append(" ")
            elif stop and text[index] == ")" and depth == 0:
                index += 1
                return "".join(output)
            else:
                char = text[index]
                if char == "(":
                    depth += 1
                elif char == ")":
                    depth -= 1
                output.append(char)
                index += 1
        return "".join(output)

    return scan()


def analyze(sources):
    cleaned = {path: code_only(text) for path, text in sources.items()}
    declarations = {}
    for path, code in cleaned.items():
        relative = path.relative_to(SOURCE)
        owner = "App" if relative.parts[0] == "Features" else relative.parts[0]
        for name in DECLARATION.findall(code):
            declarations.setdefault(name, set()).add(owner)
    symbols = {name: next(iter(owners)) for name, owners in declarations.items() if len(owners) == 1}
    files = {}
    for path, code in cleaned.items():
        relative = path.relative_to(SOURCE)
        owner = "App" if relative.parts[0] == "Features" else relative.parts[0]
        references = {}
        for token in set(re.findall(r"\b\w+\b", code)):
            target = symbols.get(token)
            if target and target != owner:
                references.setdefault(target, set()).add(token)
        foreign = sorted(name for name in EXTENSION.findall(code) if symbols.get(name.split(".")[0], owner) != owner)
        files[str(relative)] = {
            "owner": owner,
            "imports": sorted(UI_MODULES.intersection(IMPORT.findall(code))),
            "references": references,
            "extensions": foreign,
            "workPools": len(re.findall(r"\bWorkPool\s*\(", code)) if owner != "Execution" else 0,
            "observableObjects": sorted(OBSERVABLE.findall(code)),
        }
    return files


def exceptions(files):
    result = {"schema": 1, "dependencies": {}, "extensions": {}, "workPools": {}, "observableObjects": {}}
    for path, item in sorted(files.items()):
        owner = item["owner"]
        references = sorted(f"{target}.{name}" for target, names in item["references"].items() if target not in ALLOWED.get(owner, set()) for name in names)
        if references:
            result["dependencies"][path] = references
        for field in ["extensions", "workPools", "observableObjects"]:
            if item[field]:
                result[field][path] = item[field]
    return result


def violations(sources, baseline=None):
    baseline = baseline or {}
    problems = []
    filenames = {}
    for path in sources:
        filenames.setdefault(path.name.casefold(), []).append(str(path.relative_to(SOURCE)))
    for paths in filenames.values():
        if len(paths) > 1:
            problems.append(f"Duplicate Swift filename: {', '.join(sorted(paths))}")
    files = analyze(sources)
    for path, item in sorted(files.items()):
        owner = item["owner"]
        if owner != "Minecraft":
            code = code_only(sources[SOURCE / path])
            if re.search(r"\b3955\b", code):
                problems.append(f"{path}: use MinecraftTarget.dataVersion from Minecraft")
            if re.search(r"\b30_000_00[01]\b", code):
                problems.append(f"{path}: use WorldLimits from Minecraft; keep format safety separate from world positions")
        if owner not in ALLOWED:
            problems.append(f"{path} has no declared owner")
            continue
        if owner in HEADLESS and item["imports"]:
            problems.append(f"{path} imports UI/GPU modules: {', '.join(item['imports'])}")
        forbidden = {"App", "Rendering"} if owner in HEADLESS else set()
        if owner in PURE:
            forbidden.add("Streaming")
        if owner == "Geometry":
            forbidden.add("Document")
        if owner in {"Model", "Execution"}:
            forbidden = set(ALLOWED) - {owner} - ALLOWED[owner]
        for target, names in sorted(item["references"].items()):
            rejected = sorted(name for name in names if target in forbidden or target not in ALLOWED[owner])
            if rejected:
                problems.append(f"{path} depends on {target} types: {', '.join(rejected)}")
        known_extensions = baseline.get("extensions", {}).get(path, [])
        for name in item["extensions"]:
            if name not in known_extensions:
                problems.append(f"{path} extends foreign type: {name}")
        known_pools = baseline.get("workPools", {}).get(path, 0)
        if item["workPools"] > known_pools:
            problems.append(f"{path} creates {item['workPools']} WorkPool instances (baseline: {known_pools})")
        known_models = baseline.get("observableObjects", {}).get(path, [])
        for name in item["observableObjects"]:
            if name not in known_models:
                problems.append(f"{path} adds ObservableObject: {name}")
    return problems


def cycles(edges):
    remaining = set(edges)
    result = []

    def reachable(start):
        found = {start}
        pending = [start]
        while pending:
            for target in edges.get(pending.pop(), set()) - found:
                found.add(target)
                pending.append(target)
        return found

    while remaining:
        first = min(remaining)
        group = {owner for owner in reachable(first) if first in reachable(owner)}
        remaining -= group
        if len(group) > 1:
            result.append(sorted(group))
    return result


def report(files):
    edges = {owner: set() for owner in ALLOWED}
    for item in files.values():
        edges.setdefault(item["owner"], set()).update(item["references"])
    return {
        "swiftFiles": len(files),
        "dependencies": {owner: sorted(targets) for owner, targets in sorted(edges.items())},
        "cycles": cycles(edges),
        "foreignExtensions": sum(len(item["extensions"]) for item in files.values()),
        "workPoolSites": sum(item["workPools"] for item in files.values()),
        "observableObjects": sum(len(item["observableObjects"]) for item in files.values()),
        "legacyReferences": sum(len(names) for names in exceptions(files)["dependencies"].values()),
    }


def prune(baseline, current):
    result = {"schema": 1}
    for field in ["dependencies", "extensions", "workPools", "observableObjects"]:
        result[field] = {}
        for path, known in baseline.get(field, {}).items():
            actual = current[field].get(path, 0 if field == "workPools" else [])
            retained = min(known, actual) if field == "workPools" else sorted(set(known).intersection(actual))
            if retained:
                result[field][path] = retained
    return result


def typecheck():
    with tempfile.TemporaryDirectory(prefix="structura-boundaries-") as temporary:
        modules = Path(temporary) / "modules"
        modules.mkdir()
        resource_interface = Path(temporary) / "PackageResourceInterface.swift"
        resource_interface.write_text("import Foundation\nextension Bundle { static var module: Bundle { .main } }\n")
        targets = read_targets()
        for module in topological_targets(targets):
            target = targets[module]
            if target["test"] or module in {"RenderStyle", "TestSupport"}:
                continue
            sources = source_files(target)
            if not sources:
                print(f"Missing sources for {module}", file=sys.stderr)
                return 1
            inputs = [str(path) for path in sources]
            if any("Bundle.module" in path.read_text() or ".module" in path.read_text() for path in sources):
                inputs.append(str(resource_interface))
            result = subprocess.run(["xcrun", "swiftc", "-emit-module", "-parse-as-library", "-swift-version", "6",
                                     "-module-name", module, "-package-name", "modules", "-I", str(modules),
                                     "-I", str(ENGINE / "RenderStyle/include"),
                                     "-module-cache-path", temporary + "/cache", "-emit-module-path", str(modules / (module + ".swiftmodule")),
                                     *inputs], capture_output=True, text=True)
            if result.returncode:
                print(result.stderr, file=sys.stderr)
                return result.returncode
            print(f"{module} standalone compiler boundary passed ({len(sources)} source files)")
    return 0


def package_violations(targets, root=None):
    problems = []
    for target in targets.values():
        if target["test"] or target["name"] in {"RenderStyle", "TestSupport"}:
            continue
        inputs = source_files(target) if root is None else source_files(target, root)
        for path in inputs:
            text = path.read_text()
            imports = set(IMPORT.findall(code_only(text)))
            undeclared = imports.intersection(targets) - set(target["dependencies"]) - {target["name"]}
            if undeclared:
                problems.append(f"{path.name}: declare direct dependencies of {target['name']}: {', '.join(sorted(undeclared))}")
            if "XCTestConfigurationFilePath" in text or "XCTest" in imports:
                problems.append(f"{path.name}: test execution belongs outside production targets")
            if target["path"].startswith("Engine/"):
                forbidden = imports.intersection({"SwiftUI", "AppKit", "UIKit"})
                forbidden.update(name for name in imports.intersection(targets)
                                 if targets[name]["path"].startswith(("UI/", "Features/")) or name == "Shell")
                if forbidden:
                    problems.append(f"{path.name}: Engine cannot import {', '.join(sorted(forbidden))}")
            elif target["name"] != "Shell" and "Shell" in imports:
                problems.append(f"{path.name}: feature models cannot depend on Shell")
    return problems


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--graph", action="store_true")
    parser.add_argument("--typecheck", action="store_true")
    parser.add_argument("--prune-baseline", action="store_true")
    arguments = parser.parse_args()
    sources = {path: path.read_text() for path in SOURCE.rglob("*.swift")}
    for owner, module in MOVED.items():
        directories = [ENGINE / name / "Sources" for name in GEOMETRY_MODULES] if owner == "Geometry" else [ENGINE / module / "Sources" / SUBDIRECTORIES.get(owner, "")]
        for directory in directories:
            sources.update({SOURCE / owner / path.relative_to(directory): path.read_text()
                            for path in directory.rglob("*.swift")})
    for module in ["PixelUI", "DataUI"]:
        directory = ENGINE.parent / "UI" / module / "Sources"
        sources.update({SOURCE / "App" / path.name: path.read_text() for path in directory.rglob("*.swift")})
    for directory in (ENGINE.parent / "Features").glob("*/*"):
        if directory.name not in {"Sources", "Composition"}:
            continue
        sources.update({SOURCE / "App" / path.name: path.read_text() for path in directory.rglob("*.swift")})
    baseline = json.loads(BASELINE.read_text())
    if baseline.get("schema") != 1:
        raise ValueError("Unsupported architecture baseline")
    files = analyze(sources)
    if arguments.prune_baseline:
        baseline = prune(baseline, exceptions(files))
        BASELINE.write_text(json.dumps(baseline, ensure_ascii=False, indent=2) + "\n")
    problems = violations(sources, baseline) + package_violations(read_targets())
    stale = baseline != prune(baseline, exceptions(files))
    if stale:
        problems.append("Architecture baseline has resolved entries; run --prune-baseline")
    if arguments.graph:
        print(json.dumps(report(files), ensure_ascii=False, indent=2))
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    if not arguments.graph:
        summary = report(files)
        print(f"Architecture boundaries passed for {len(sources)} Swift files; {summary['legacyReferences']} known references, {len(summary['cycles'])} cyclic groups")
    return typecheck() if arguments.typecheck else 0


if __name__ == "__main__":
    sys.exit(main())
