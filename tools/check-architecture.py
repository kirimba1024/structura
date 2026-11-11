import argparse
import json
import re
import sys
import subprocess
import tempfile
from pathlib import Path
from package_targets import ROOT, read_targets, source_files, topological_targets


MODULES = ROOT / "Modules"
ENGINE = MODULES / "Engine"
BASELINE = Path(__file__).with_name("architecture-baseline.json")
NUMERIC = {"Voxel", "Meshing", "MapsCore"}
UI_MODULES = {"AppKit", "SwiftUI", "UIKit", "Metal", "MetalKit"}


def production_targets(targets):
    return {name: target for name, target in targets.items() if not target["test"] and name != "TestSupport"}


def source_roots(target, root):
    base = root / "Modules" / target["path"]
    return [base / path for path in target["sources"]] if target["sources"] else [base]


def source_owner(path, targets, root):
    owners = {name for name, target in production_targets(targets).items()
              if any(path.is_relative_to(directory) for directory in source_roots(target, root))}
    if len(owners) > 1:
        raise ValueError(f"Source belongs to multiple targets: {path}: {', '.join(sorted(owners))}")
    return next(iter(owners), None)


def collect_sources(targets, root=ROOT):
    sources = {}
    for target in production_targets(targets).values():
        for path in source_files(target, root):
            source_owner(path, targets, root)
            sources[path] = path.read_text()
    return sources


def forbidden_targets(owner, targets):
    target = targets[owner]
    forbidden = set()
    if target["path"].startswith("Engine/"):
        forbidden.update(name for name, item in targets.items()
                         if item["path"].startswith(("UI/", "Features/")) or name == "Shell")
        if owner != "Rendering":
            forbidden.add("Rendering")
    elif owner != "Shell":
        forbidden.add("Shell")
    if owner in {"Minecraft", "WorldModel", "Concurrency"}:
        forbidden.update(set(targets) - ({"Minecraft"} if owner == "WorldModel" else set()) - {owner})
    if owner in {"FileIO", "Formats"}:
        forbidden.update(NUMERIC | {"Assets", "Document", "WorldFiles", "Streaming", "Diagnostics", "Rendering"})
        if owner == "FileIO":
            forbidden.update({"Formats", "Concurrency"})
    if owner == "Assets":
        forbidden.update(NUMERIC | {"FileIO", "Document", "WorldFiles", "Streaming", "Diagnostics", "Rendering"})
    if owner in NUMERIC:
        forbidden.update({"FileIO", "Concurrency", "Document", "WorldFiles", "Streaming", "Diagnostics", "Rendering"})
    if owner == "Meshing":
        forbidden.add("MapsCore")
    if owner == "AtlasCore":
        forbidden.update({"MapsCore", "Maps", "Streaming"})
    if owner == "Document":
        forbidden.update({"FileIO", "Assets", "WorldFiles", "Streaming", "Diagnostics", "Rendering"})
    if owner == "WorldFiles":
        forbidden.update({"Streaming", "Diagnostics", "Rendering"})
    if owner == "Diagnostics":
        forbidden.update(NUMERIC | {"FileIO", "Formats", "Assets", "Document", "WorldFiles", "Streaming", "Rendering"})
    if owner == "Rendering":
        forbidden.update({"FileIO", "Formats", "Document", "WorldFiles", "Streaming"})
    if owner == "Batch":
        forbidden.add("Rendering")
    if owner == "Editing":
        forbidden.update({"DataUI", "PixelUI", "Rendering"})
    if owner == "Inspection":
        forbidden.add("Rendering")
    return forbidden

DECLARATION = re.compile(r"^(?:@\w+(?:\([^\n]*\))?\s+)*(?:(?:final|private|fileprivate|public|internal|package|open|nonisolated|indirect|distributed)\s+)*(?:struct|class|enum|actor|protocol|typealias|func)\s+(\w+)", re.MULTILINE)
IMPORT = re.compile(r"^\s*(?:@\w+\s+)*import(?:\s+(?:class|enum|func|let|protocol|struct|typealias|var))?\s+(\w+)", re.MULTILINE)
EXTENSION = re.compile(r"^(?:(?:private|fileprivate|public|internal|package|nonisolated)\s+)*extension\s+(\w+(?:\.\w+)*)", re.MULTILINE)
STRING = re.compile(r'(#+)?("""|")')
OBSERVABLE = re.compile(r"^(?:@\w+(?:\([^\n]*\))?\s+)*(?:(?:final|private|fileprivate|public|internal|package|open|nonisolated)\s+)*(?:class|struct)\s+(\w+)[^{}]*:\s*[^{}]*\bObservableObject\b", re.MULTILINE)
COUNTED_SITES = {
    "workPools": r"\bWorkPool\s*\(",
    "detachedTasks": r"\bTask\s*(?:<[^{}\n]+>)?\s*\.\s*detached\b",
    "mainDispatches": r"\bDispatchQueue\s*\.\s*main\s*\.\s*async\b",
}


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


def analyze(sources, targets, root=ROOT):
    cleaned = {path: code_only(text) for path, text in sources.items()}
    declarations = {}
    owners = {path: source_owner(path, targets, root) for path in sources}
    for path, code in cleaned.items():
        for name in DECLARATION.findall(code):
            declarations.setdefault(name, set()).add(path)
    symbols = {name: next(iter({owners[path] for path in paths})) for name, paths in declarations.items()
               if len({owners[path] for path in paths}) == 1}
    files = {}
    for path, code in cleaned.items():
        relative = path.relative_to(root / "Modules")
        owner = owners[path]
        references = {}
        tokens = set(re.findall(r"\b\w+\b", code))
        for token in tokens:
            target = symbols.get(token)
            if target and target != owner:
                references.setdefault(target, set()).add(token)
        foreign = sorted(name for name in EXTENSION.findall(code) if symbols.get(name.split(".")[0], owner) != owner)
        cache = owner == "Streaming" and "Cache" in relative.parts
        cache_references = sorted(token for token in tokens if symbols.get(token) == "Streaming"
                                  and any("Cache" not in site.relative_to(root / "Modules").parts for site in declarations[token])) if cache else []
        files[str(relative)] = {
            "owner": owner,
            "imports": sorted(UI_MODULES.intersection(IMPORT.findall(code))),
            "references": references,
            "extensions": foreign,
            "cache": cache,
            "cacheReferences": cache_references,
            **{field: len(re.findall(pattern, code)) if field != "workPools" or owner != "Concurrency" else 0
               for field, pattern in COUNTED_SITES.items()},
            "metalSurfaceSites": bool(re.search(r"\b(?:CAMetalLayer|CAMetalDisplayLink|CAFrameRateRange)\s*\(", code)),
            "wholeEnvironment": bool(re.search(r"@Environment\s*\(\s*\\\s*\.\s*self\s*\)", code)),
            "observableObjects": sorted(OBSERVABLE.findall(code)),
        }
    return files


def exceptions(files, targets):
    result = {"schema": 2, **{field: {} for field in ["dependencies", "extensions", "observableObjects", *COUNTED_SITES]}}
    for path, item in sorted(files.items()):
        owner = item["owner"]
        allowed = set(targets.get(owner, {}).get("dependencies", []))
        references = sorted(f"{target}.{name}" for target, names in item["references"].items() if target not in allowed for name in names)
        if references:
            result["dependencies"][path] = references
        for field in ["extensions", "observableObjects", *COUNTED_SITES]:
            if item[field]:
                result[field][path] = item[field]
    return result


def violations(sources, baseline=None, targets=None, root=ROOT):
    targets = targets if targets is not None else read_targets(root)
    baseline = baseline or {}
    problems = []
    files = analyze(sources, targets, root)
    filenames = {}
    for path in sources:
        relative = str(path.relative_to(root / "Modules"))
        filenames.setdefault((files[relative]["owner"], path.name.casefold()), []).append(relative)
    for paths in filenames.values():
        if len(paths) > 1:
            problems.append(f"Duplicate Swift filename: {', '.join(sorted(paths))}")
    for path, item in sorted(files.items()):
        owner = item["owner"]
        if owner != "Minecraft":
            code = code_only(sources[root / "Modules" / path])
            if re.search(r"\b3955\b", code):
                problems.append(f"{path}: use MinecraftTarget.dataVersion from Minecraft")
            if re.search(r"\b30_000_00[01]\b", code):
                problems.append(f"{path}: use WorldLimits from Minecraft; keep format safety separate from world positions")
        if owner not in targets:
            problems.append(f"{path} has no declared owner")
            continue
        if owner == "Editing":
            dialogs = sorted(set(re.findall(r"\b(?:NSOpenPanel|NSSavePanel|FormatSavePanel|DialogPresenter)\b", code)))
            if dialogs:
                problems.append(f"{path}: native file choices belong to Shell composition: {', '.join(dialogs)}")
        headless = targets[owner]["path"].startswith("Engine/") and owner != "Rendering" or owner in {"Batch", "Editing", "Inspection"}
        if headless and item["imports"]:
            problems.append(f"{path} imports UI/GPU modules: {', '.join(item['imports'])}")
        forbidden = forbidden_targets(owner, targets)
        if item["cache"]:
            forbidden.update({"Formats", "Document", "WorldFiles", "Diagnostics", "Rendering"})
        allowed = set(targets[owner]["dependencies"])
        for target, names in sorted(item["references"].items()):
            rejected = sorted(name for name in names if target in forbidden or target not in allowed)
            if rejected:
                problems.append(f"{path} depends on {target} types: {', '.join(rejected)}")
        if item["cacheReferences"]:
            problems.append(f"{path} depends on Streaming delivery types: {', '.join(item['cacheReferences'])}")
        known_extensions = baseline.get("extensions", {}).get(path, [])
        for name in item["extensions"]:
            if name not in known_extensions:
                problems.append(f"{path} extends foreign type: {name}")
        for field, label in [("workPools", "WorkPool instances"), ("detachedTasks", "detached tasks"), ("mainDispatches", "main queue dispatches")]:
            known = baseline.get(field, {}).get(path, 0)
            if item[field] > known:
                problems.append(f"{path} creates {item[field]} {label} (baseline: {known})")
        if item["metalSurfaceSites"] and not (owner == "PixelUI" and Path(path).name == "MetalSurface.swift"):
            problems.append(f"{path}: Metal surface setup belongs to PixelUI.MetalSurface")
        if item["wholeEnvironment"]:
            problems.append(f"{path}: read specific environment values instead of the whole environment")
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


def report(files, targets):
    production = production_targets(targets)
    edges = {name: set(target["dependencies"]) for name, target in production.items()}
    references = {name: set() for name in production}
    for item in files.values():
        references.setdefault(item["owner"], set()).update(item["references"])
    return {
        "swiftFiles": len(files),
        "dependencies": {owner: sorted(targets) for owner, targets in sorted(edges.items())},
        "references": {owner: sorted(targets) for owner, targets in sorted(references.items())},
        "owners": {path: item["owner"] for path, item in sorted(files.items())},
        "cycles": cycles(edges),
        "referenceCycles": cycles(references),
        "foreignExtensions": sum(len(item["extensions"]) for item in files.values()),
        "workPoolSites": sum(item["workPools"] for item in files.values()),
        "observableObjects": sum(len(item["observableObjects"]) for item in files.values()),
        "legacyReferences": sum(len(names) for names in exceptions(files, targets)["dependencies"].values()),
    }


def prune(baseline, current):
    result = {"schema": 2}
    for field in ["dependencies", "extensions", "observableObjects", *COUNTED_SITES]:
        result[field] = {}
        for path, known in baseline.get(field, {}).items():
            actual = current[field].get(path, 0 if field in COUNTED_SITES else [])
            retained = min(known, actual) if field in COUNTED_SITES else sorted(set(known).intersection(actual))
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
            result = subprocess.run(["xcrun", "swiftc", "-emit-module", "-parse-as-library", "-swift-version", "6", "-warnings-as-errors",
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
    root = root if root is not None else ROOT
    problems = []
    for target in production_targets(targets).values():
        if target["name"] == "RenderStyle":
            continue
        rejected = set(target["dependencies"]).intersection(forbidden_targets(target["name"], targets))
        if rejected:
            problems.append(f"Package.swift: {target['name']} cannot depend on {', '.join(sorted(rejected))}")
        inputs = source_files(target, root)
        for path in inputs:
            text = path.read_text()
            imports = set(IMPORT.findall(code_only(text)))
            undeclared = imports.intersection(targets) - set(target["dependencies"]) - {target["name"]}
            if undeclared:
                problems.append(f"{path.name}: declare direct dependencies of {target['name']}: {', '.join(sorted(undeclared))}")
            if "XCTestConfigurationFilePath" in text or "XCTest" in imports:
                problems.append(f"{path.name}: test execution belongs outside production targets")
            forbidden = imports.intersection(forbidden_targets(target["name"], targets))
            if target["path"].startswith("Engine/"):
                forbidden.update(imports.intersection({"SwiftUI", "AppKit", "UIKit"}))
            if target["name"] == "Streaming" and "Cache" in path.relative_to(root / "Modules").parts:
                forbidden.update(imports.intersection({"Formats", "Document", "WorldFiles", "Diagnostics", "Rendering"}))
            if forbidden:
                problems.append(f"{path.relative_to(root / 'Modules')}: {target['name']} cannot import {', '.join(sorted(forbidden))}")
    return problems


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--graph", action="store_true")
    parser.add_argument("--typecheck", action="store_true")
    parser.add_argument("--prune-baseline", action="store_true")
    arguments = parser.parse_args()
    targets = read_targets()
    sources = collect_sources(targets)
    baseline = json.loads(BASELINE.read_text())
    if baseline.get("schema") != 2:
        raise ValueError("Unsupported architecture baseline")
    files = analyze(sources, targets)
    if arguments.prune_baseline:
        baseline = prune(baseline, exceptions(files, targets))
        BASELINE.write_text(json.dumps(baseline, ensure_ascii=False, indent=2) + "\n")
    problems = violations(sources, baseline, targets) + package_violations(targets)
    stale = baseline != prune(baseline, exceptions(files, targets))
    if stale:
        problems.append("Architecture baseline has resolved entries; run --prune-baseline")
    if arguments.graph:
        print(json.dumps(report(files, targets), ensure_ascii=False, indent=2))
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    if not arguments.graph:
        summary = report(files, targets)
        print(f"Architecture boundaries passed for {len(sources)} Swift files; {summary['legacyReferences']} known references, {len(summary['cycles'])} cyclic groups")
    return typecheck() if arguments.typecheck else 0


if __name__ == "__main__":
    sys.exit(main())
