import argparse
from pathlib import Path
import re
import sys

from package_targets import ROOT, card_path, map_table, read_targets


def check_map():
    targets = read_targets()
    problems = []
    agents = (ROOT / "AGENTS.md").read_text()
    expected = map_table(targets)
    actual = re.search(r"<!-- generated -->\n(.*?)\n<!-- /generated -->", agents, re.S)
    if not actual or actual[1] != expected:
        problems.append("Root map differs from Package.swift; run python3 tools/agent-map.py --write")
    if len(agents.splitlines()) > 120:
        problems.append("Root AGENTS.md exceeds 120 lines")
    if len((ROOT / "docs/plan.md").read_text().splitlines()) > 60:
        problems.append("docs/plan.md exceeds 60 lines; keep results in commits and dev run reports")
    for target in targets.values():
        if target["test"]:
            continue
        card = card_path(target)
        if not card.exists():
            problems.append(f"Missing card: {card.relative_to(ROOT)}")
        elif len(card.read_text().splitlines()) > 40:
            problems.append(f"Module card exceeds 40 lines: {card.relative_to(ROOT)}")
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
    if args.check:
        problems = check_map()
        for problem in problems:
            print(problem, file=sys.stderr)
        return int(bool(problems))
    show_map(args.module)
    return 0


if __name__ == "__main__":
    sys.exit(main())
