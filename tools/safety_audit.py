import argparse
import json
from pathlib import Path
import re
import subprocess

from package_targets import ROOT, read_targets, source_files


REVIEW_RULES = {"NeverForceUnwrap", "NeverUseForceTry"}
DIAGNOSTIC = re.compile(r"(.+):(\d+):(\d+): (warning|error): (.*)")


def sources():
    paths = {ROOT / "Modules/Package.swift", *(ROOT / "App").rglob("*.swift")}
    paths.update((ROOT / "Modules/Shell/Tests").rglob("*.swift"))
    for target in read_targets().values():
        paths.update(source_files(target))
    return sorted(str(path.relative_to(ROOT)) for path in paths)


def review(paths, configuration):
    configuration = json.loads(json.dumps(configuration))
    configuration["rules"] = {name: name in REVIEW_RULES for name in configuration["rules"].keys() | REVIEW_RULES}
    if not paths:
        raise ValueError("No Swift sources to review")
    result = subprocess.run(["xcrun", "swift-format", "lint", "--configuration", json.dumps(configuration), *paths],
                            cwd=ROOT, capture_output=True, text=True)
    if result.returncode:
        raise ValueError(result.stderr or "Swift review failed")
    findings = []
    for line in result.stderr.splitlines():
        match = DIAGNOSTIC.fullmatch(line)
        if match and (rule := re.fullmatch(r"\[([^]]+)\] (.*)", match[5])) and rule[1] in REVIEW_RULES:
            findings.append({"path": match[1], "line": int(match[2]), "column": int(match[3]), "rule": rule[1], "message": rule[2]})
    return {"swift_files": len(paths), "review_only": True, "findings": findings}


def memory_diagnostics(text):
    findings = {}
    for line in text.splitlines():
        match = DIAGNOSTIC.fullmatch(line)
        if not match:
            continue
        path = Path(match[1])
        path = str(path.relative_to(ROOT)) if path.is_absolute() and path.is_relative_to(ROOT) else str(path)
        finding = {"path": path, "line": int(match[2]), "column": int(match[3]), "severity": match[4], "message": match[5]}
        findings[tuple(finding.values())] = finding
    return list(findings.values())


def main():
    parser = argparse.ArgumentParser(description="Report native Swift diagnostics without rewriting sources.")
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--force-review", action="store_true")
    parser.add_argument("--memory-logs", nargs="*", type=Path)
    parser.add_argument("--review-input", type=Path)
    args = parser.parse_args()
    if args.force_review:
        value = review(sources(), json.loads((ROOT / ".swift-format").read_text()))
        print(f"Swift force review: {len(value['findings'])} findings in {value['swift_files']} files; review only")
    else:
        if not args.memory_logs or not args.review_input:
            parser.error("summary requires --memory-logs and --review-input")
        value = json.loads(args.review_input.read_text())
        value["memory_diagnostics"] = memory_diagnostics("\n".join(path.read_text() for path in args.memory_logs))
        print(f"Strict Memory Safety: {len(value['memory_diagnostics'])} unique compiler diagnostics; review only")
    args.output.write_text(json.dumps(value, indent=2) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
