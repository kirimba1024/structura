from pathlib import Path
import re
import subprocess

from package_targets import read_targets, source_files


DECLARATION = re.compile(r"\b(?:class|struct|enum|actor|protocol|typealias|extension)\s+(\w+)")
TEST_CLASS = re.compile(r"\bclass\s+(\w+)\s*:\s*(?:\w+\.)?XCTestCase\b")
TEST_DECLARATION = re.compile(r"\b(?:class|struct|enum|actor|protocol|typealias)\s+(\w+)")
FUNCTION = re.compile(r"\bfunc\s+(\w+)")


def changed_sources(root, base="HEAD"):
    revision = subprocess.check_output(
        ["git", "rev-parse", "--verify", "--end-of-options", base + "^{commit}"], cwd=root, text=True).strip()
    names = set()
    for arguments in (["diff", "--no-renames", "--name-only", "-z", revision, "--"],
                      ["ls-files", "--others", "--exclude-standard", "-z"]):
        names.update(value.decode() for value in subprocess.check_output(["git", *arguments], cwd=root).split(b"\0") if value)
    previous = {}
    for name in names:
        if Path(name).suffix == ".swift" and name.startswith(("Modules/", "App/")):
            result = subprocess.run(["git", "show", revision + ":" + name], cwd=root, capture_output=True, text=True)
            if result.returncode == 0:
                previous[name] = result.stdout
    return sorted(names), previous, revision


def select_tests(root, changed, previous=None):
    root = Path(root).resolve()
    previous = previous or {}
    targets = read_targets(root)
    directories = []
    tests = []
    for target in targets.values():
        base = root / "Modules" / target["path"]
        for part in target["sources"] or [""]:
            directories.append(((base / part).resolve(), target))
        if target["test"]:
            for path in source_files(target, root):
                text = path.read_text()
                tests.append((target["name"], path.resolve(), text, TEST_CLASS.findall(text)))
    for path in sorted((root / "Modules/Shell/Tests").rglob("*.swift")):
        text = path.read_text()
        tests.append(("StructuraTests", path.resolve(), text, TEST_CLASS.findall(text)))

    def selector(owner, name):
        return owner + ("/" if owner == "StructuraTests" else ".") + name

    reasons = {}

    def add(name, reason):
        reasons.setdefault(name, set()).add(reason)

    owners, symbols, unknown = set(), set(), []
    test_symbols = {}
    tool_changes = False
    for name in sorted(set(changed)):
        path = (root / name).resolve()
        if name.startswith("tools/"):
            tool_changes = True
        if not name.startswith(("Modules/", "App/")):
            continue
        if name == "Modules/Package.swift":
            for owner, _, _, classes in tests:
                for test_class in classes:
                    add(selector(owner, test_class), "package target graph changed")
            continue
        matched_tests = [(owner, text, classes) for owner, source, text, classes in tests if source == path]
        if matched_tests:
            for owner, text, classes in matched_tests:
                for test_class in classes:
                    add(selector(owner, test_class), "changed test: " + name)
                scoped = test_symbols.setdefault(owner, set())
                scoped.update(TEST_DECLARATION.findall(text))
                if not classes:
                    scoped.update(FUNCTION.findall(text))
                    add("chrome" if owner == "StructuraTests" else owner.removesuffix("Tests"), "changed shared test support: " + name)
            continue
        matches = [(directory, target) for directory, target in directories if path.is_relative_to(directory)]
        if matches:
            _, target = max(matches, key=lambda value: len(value[0].parts))
            if target["test"]:
                for owner, _, _, classes in tests:
                    if owner == target["name"]:
                        for test_class in classes:
                            add(selector(owner, test_class), "changed test input: " + name)
                continue
            owner = target["name"]
            owners.add(owner)
            for test_target in targets.values():
                if test_target["test"] and (test_target["name"] == owner + "Tests" or test_target["dependencies"] == [owner]):
                    add(test_target["name"].removesuffix("Tests"), "changed owner: " + owner)
            if owner in {"Shell", "PixelUI", "DataUI"}:
                add("chrome", "changed interface owner: " + owner)
            text = path.read_text() if path.suffix == ".swift" and path.exists() else ""
            declared = DECLARATION.findall(text + "\n" + previous.get(name, ""))
            symbols.update(declared)
            if not declared:
                imported = re.compile(r"^\s*(?:@testable\s+)?import\s+" + re.escape(owner) + r"\b", re.M)
                for test_owner, _, test_text, classes in tests:
                    if imported.search(test_text):
                        for test_class in classes:
                            add(selector(test_owner, test_class), "changed input or free function in " + owner)
            continue
        if name.startswith("Modules/Shell/Tests/"):
            text = previous.get(name, "")
            test_symbols.setdefault("StructuraTests", set()).update(TEST_DECLARATION.findall(text) + FUNCTION.findall(text))
            add("chrome", "changed hosted test input: " + name)
        elif name.startswith("App/"):
            owners.add("App")
            add("opening", "changed application entry")
            add("chrome", "changed application entry")
        elif path.suffix == ".swift":
            unknown.append(name)

    patterns = {}
    for owner, _, text, classes in tests:
        if owner not in patterns:
            names = symbols | test_symbols.get(owner, set())
            patterns[owner] = re.compile(r"\b(?:" + "|".join(map(re.escape, sorted(names))) + r")\b") if names else None
        pattern = patterns[owner]
        used = sorted(set(pattern.findall(text))) if pattern else []
        if used:
            for test_class in classes:
                add(selector(owner, test_class), "mentions " + ", ".join(used))
    for target in targets.values():
        alias = target["name"].removesuffix("Tests")
        if target["test"] and alias in reasons:
            for name in list(reasons):
                if name.startswith(target["name"] + "."):
                    reasons[alias].update(reasons.pop(name))
    return {
        "selection": sorted(reasons),
        "reasons": {name: sorted(values) for name, values in sorted(reasons.items())},
        "owners": sorted(owners),
        "unmapped_swift": unknown,
        "tool_changes": tool_changes,
        "coverage": "Owner tests and textual references are a heuristic; add scenario tests for indirect behavior.",
    }
