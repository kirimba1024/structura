from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[1]


def read_targets(root=ROOT):
    source = (root / "Modules/Package.swift").read_text()
    targets = {}
    for match in re.finditer(r"\.(target|testTarget|executableTarget)\(", source):
        depth, quoted, escaped, end = 1, False, False, match.end()
        while depth and end < len(source):
            character = source[end]
            if quoted:
                if escaped:
                    escaped = False
                elif character == "\\":
                    escaped = True
                elif character == '"':
                    quoted = False
            elif character == '"':
                quoted = True
            elif character == "(":
                depth += 1
            elif character == ")":
                depth -= 1
            end += 1
        if depth:
            raise ValueError("Unclosed target declaration in Package.swift")
        body = source[match.end():end - 1]
        name = re.search(r'name:\s*"([^"]+)"', body)
        path = re.search(r'path:\s*"([^"]+)"', body)
        if not name or not path:
            raise ValueError("Targets must declare literal names and paths")
        target = {"name": name[1], "path": path[1], "test": match[1] == "testTarget",
                  "has_resources": re.search(r"\bresources\s*:", body) is not None}
        for field in ("dependencies", "sources"):
            array = re.search(r"\b" + field + r":\s*\[([^\]]*)\]", body)
            target[field] = re.findall(r'"([^"]+)"', array[1]) if array else []
            if array and re.sub(r'"[^"]+"|[\s,]', "", array[1]):
                raise ValueError(f"Unsupported {field} expression for {name[1]}")
        if name[1] in targets:
            raise ValueError(f"Duplicate target {name[1]}")
        targets[name[1]] = target
    if not targets:
        raise ValueError("No targets found in Package.swift")
    for target in targets.values():
        unknown = set(target["dependencies"]) - targets.keys()
        if unknown:
            raise ValueError(f"Unknown dependencies of {target['name']}: {sorted(unknown)}")
    topological_targets(targets)
    return targets


def topological_targets(targets):
    ordered, remaining = [], set(targets)
    while remaining:
        ready = sorted(name for name in remaining if not remaining.intersection(targets[name]["dependencies"]))
        if not ready:
            raise ValueError(f"Cyclic targets: {sorted(remaining)}")
        ordered.extend(ready)
        remaining.difference_update(ready)
    return ordered


def source_files(target, root=ROOT):
    base = root / "Modules" / target["path"]
    directories = [base / path for path in target["sources"]] if target["sources"] else [base]
    return sorted({path for directory in directories for path in directory.rglob("*.swift")
                   if not {".build", ".swiftpm"}.intersection(path.parts)})


def card_path(target, root=ROOT):
    base = root / "Modules" / target["path"]
    if target["name"] == "Shell":
        base = root / "Modules/Shell"
    elif base.name == "Sources":
        base = base.parent
    return base / "AGENTS.md"


def map_table(targets, root=ROOT):
    lines = ["| Владелец | Карточка |", "|---|---|"]
    for name in topological_targets(targets):
        target = targets[name]
        if target["test"]:
            continue
        card = card_path(target, root).relative_to(root)
        lines.append(f"| {name} | [{card.parent}]({card}) |")
    return "\n".join(lines)
