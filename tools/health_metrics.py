from collections import Counter, defaultdict
import hashlib
import re

from package_targets import ROOT, read_targets, source_files


def ownership_metrics():
    owners, sources = {}, {}
    for target in read_targets().values():
        if target["test"] or target["name"] == "TestSupport":
            continue
        files = source_files(target)
        owners[target["name"]] = {"files": len(files), "lines": sum(len(path.read_text().splitlines()) for path in files)}
        sources.update({path: path.read_text() for path in files})
    app = sorted((ROOT / "App").glob("*.swift"))
    owners["App"] = {"files": len(app), "lines": sum(len(path.read_text().splitlines()) for path in app)}
    sources.update({path: path.read_text() for path in app})
    return owners, sources


def duplicate_candidates(sources, length=6):
    windows = defaultdict(list)
    for path, text in sources.items():
        lines = [(number, line.strip()) for number, line in enumerate(text.splitlines(), 1)
                 if line.strip() and not line.lstrip().startswith(("import ", "//"))]
        for index in range(len(lines) - length + 1):
            section = lines[index:index + length]
            if sum(len(line) for _, line in section) < 300:
                continue
            digest = hashlib.sha256("\n".join(line for _, line in section).encode()).digest()
            windows[digest].append((path, section[0][0]))
    candidates, covered = [], set()
    for matches in windows.values():
        if len({path for path, _ in matches}) < 2 or any((path, line) in covered for path, line in matches):
            continue
        candidates.append([{"path": str(path.relative_to(ROOT)), "line": line} for path, line in matches])
        covered.update((path, line + offset) for path, line in matches for offset in range(length))
    return candidates


def test_only_candidates(sources, tests):
    production = "\n".join(sources.values())
    test_text = "\n".join(path.read_text() for path in tests)
    production_tokens = Counter(re.findall(r"\b\w+\b", production))
    test_tokens = set(re.findall(r"\b\w+\b", test_text))
    result = []
    declaration = re.compile(r"^(?:@\w+(?:\([^\n]*\))?\s+)*(?:(?:package|public|internal|final)\s+)*(?:struct|class|enum|actor|protocol)\s+(\w+)", re.M)
    for path, text in sources.items():
        for name in declaration.findall(text):
            if production_tokens[name] == 1 and name in test_tokens:
                result.append({"type": name, "path": str(path.relative_to(ROOT))})
    return result
