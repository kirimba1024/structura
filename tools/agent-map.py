import argparse
import importlib.util
from pathlib import Path
import re
import sys

from decisions import INDEX, decision_index
from package_targets import ROOT, card_path, map_table, read_targets, source_files


spec = importlib.util.spec_from_file_location("architecture", Path(__file__).with_name("check-architecture.py"))
architecture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(architecture)
TYPE = re.compile(r"^(?:@\w+(?:\([^\n]*\))?\s+)*"
                  r"(?:(?:final|private|fileprivate|public|internal|package|open|nonisolated|indirect|distributed)\s+)*"
                  r"(struct|class|enum|actor|protocol|typealias|extension)\s+(\w+(?:\.\w+)*)", re.M)


def code_inventory(target, root=ROOT, limit=3000):
    files = []
    for path in source_files(target, root):
        text = path.read_text()
        code = architecture.code_only(text)
        symbols = []
        for match in TYPE.finditer(code):
            kind, name = match.groups()
            line = code[:match.start()].count("\n") + 1
            symbols.append(("extension " if kind == "extension" else "") + f"{name}:{line}")
        files.append((len(text.splitlines()), str(path.relative_to(root)), symbols))
    files.sort(key=lambda value: (-value[0], value[1]))
    header = f"Files compiled by {target['name']}: {len(files)} files, {sum(value[0] for value in files)} lines (largest first)"
    lines = [header]
    for count, path, symbols in files:
        names = ", ".join(symbols[:4]) or "no top-level types"
        if len(symbols) > 4:
            names += f", +{len(symbols) - 4} declarations"
        row = f"{path} ({count} lines): {names}"
        if len(("\n".join(lines + [row]) + "\n").encode()) > limit - 100:
            break
        lines.append(row)
    omitted = len(files) - len(lines) + 1
    if omitted:
        lines.append(f"… {omitted} more files; inventory capped at {limit} bytes.")
    return "\n".join(lines)


def check_map(root=ROOT):
    targets = read_targets(root)
    problems = []
    agents = (root / "AGENTS.md").read_text()
    expected = map_table(targets, root)
    actual = re.search(r"<!-- generated -->\n(.*?)\n<!-- /generated -->", agents, re.S)
    if not actual or actual[1] != expected:
        problems.append("Root map differs from Package.swift; run python3 tools/agent-map.py --write")
    if len(agents.splitlines()) > 120:
        problems.append("Root AGENTS.md exceeds 120 lines")
    if len((root / "docs/plan.md").read_text().splitlines()) > 60:
        problems.append("docs/plan.md exceeds 60 lines; keep results in commits and dev run reports")
    for name, limit in [("docs/plan.md", 12 * 1024), ("docs/ui.md", 24 * 1024)]:
        path = root / name
        if path.exists() and path.stat().st_size > limit:
            problems.append(f"{name} exceeds {limit // 1024} KiB; keep current rules and link their history")
    for target in targets.values():
        if target["test"]:
            continue
        card = card_path(target, root)
        if not card.exists():
            problems.append(f"Missing card: {card.relative_to(root)}")
        elif len(card.read_text().splitlines()) > 40:
            problems.append(f"Module card exceeds 40 lines: {card.relative_to(root)}")
    try:
        index = root / INDEX
        if not index.exists() or index.read_text() != decision_index(root):
            problems.append("Decision index is missing or stale; run python3 tools/agent-map.py --write")
    except ValueError as error:
        problems.append(str(error))
    return problems


def show_map(name=None):
    targets = read_targets()
    if name is None:
        print(map_table(targets))
        return
    if name not in targets:
        raise ValueError(f"Unknown module: {name}")
    target = targets[name]
    print(card_path(target).read_text())
    print("Dependencies: " + (", ".join(target["dependencies"]) or "none"))
    print(code_inventory(target))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("module", nargs="?")
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    if args.write:
        path = ROOT / "AGENTS.md"
        value = map_table(read_targets())
        text = re.sub(r"(<!-- generated -->\n).*?(\n<!-- /generated -->)",
                      lambda match: match[1] + value + match[2], path.read_text(), flags=re.S)
        path.write_text(text)
        (ROOT / INDEX).write_text(decision_index())
    if args.check:
        problems = check_map()
        for problem in problems:
            print(problem, file=sys.stderr)
        return int(bool(problems))
    show_map(args.module)
    return 0


if __name__ == "__main__":
    sys.exit(main())
