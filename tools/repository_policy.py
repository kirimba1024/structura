import argparse
from pathlib import Path
import subprocess


LIMIT = 512 * 1024
CODE_SUFFIXES = {".swift", ".metal", ".py", ".sh", ".c", ".cpp", ".h", ".m", ".mm", ".js", ".ts"}
KNOWN_INPUTS = {
    "measurements/retired-variants-2026-10-30.patch": 6 * 1024 * 1024,
    "Modules/Engine/Assets/Sources/ObjectModels.json": 8 * 1024 * 1024,
    "Modules/Engine/Formats/Sources/JavaHistorical.json.gz": 1024 * 1024,
    "Modules/Engine/Meshing/Tests/Fixtures/NativeCamelPoses.json": 2 * 1024 * 1024,
}


def check(root, revision=None):
    root = Path(root)
    diff = ["git", "diff-tree", "--root", "--no-commit-id", "-r", "--name-only", "--diff-filter=ACMR", "-z", revision] if revision else ["git", "diff", "--cached", "--name-only", "--diff-filter=ACMR", "-z"]
    names = [value.decode() for value in subprocess.check_output(diff, cwd=root).split(b"\0") if value]
    problems = []
    for name in names:
        key = revision + ":" + name if revision else ":" + name
        kind = subprocess.check_output(["git", "cat-file", "-t", key], cwd=root, text=True).strip()
        if kind != "blob":
            continue
        size = int(subprocess.check_output(["git", "cat-file", "-s", key], cwd=root, text=True))
        if name.startswith("docs/") and Path(name).suffix.lower() in CODE_SUFFIXES:
            problems.append(name + ": keep executable code in its module or tools; Git preserves historical harnesses")
        elif name.startswith(("measurements/", "docs/")) and Path(name).suffix.lower() in {".zip", ".xcresult", ".trace"}:
            problems.append(name + ": generated archives do not belong in Git; preserve the useful compact result")
        elif size > KNOWN_INPUTS.get(name, LIMIT):
            problems.append(f"{name}: {size:,} bytes exceeds its limit; keep a smaller result or document a necessary input in KNOWN_INPUTS")
    return problems


def main():
    parser = argparse.ArgumentParser(description="Reject new bulky repository artifacts without reading their contents.")
    parser.add_argument("--revision")
    args = parser.parse_args()
    problems = check(Path(__file__).resolve().parents[1], args.revision)
    for problem in problems:
        print(problem)
    if not problems:
        print("Repository artifact budget passed")
    return int(bool(problems))


if __name__ == "__main__":
    raise SystemExit(main())
