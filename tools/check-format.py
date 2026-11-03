import argparse
import os
import subprocess
from pathlib import Path


ROOT = Path(__file__).resolve().parent.parent


def git(*arguments):
    return subprocess.run(["git", *arguments], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def changes(staged=False):
    arguments = ["diff", "--name-only", "--diff-filter=ACMR", "-z"]
    arguments += ["--cached"] if staged else ["HEAD"]
    paths = set(git(*arguments, "--", "Modules/**/*.swift").stdout.decode().strip("\0").split("\0"))
    if not staged:
        paths.update(git("ls-files", "--others", "--exclude-standard", "-z", "--", "Modules/**/*.swift").stdout.decode().strip("\0").split("\0"))
    for path in sorted(paths - {""}):
        current = git("show", ":" + path) if staged else None
        if current is not None and current.returncode:
            raise ValueError(f"Cannot read staged Swift source: {path}")
        value = current.stdout if staged and current.returncode == 0 else (ROOT / path).read_bytes()
        yield path, value


def check(values, lint):
    checked = 0
    problems = []
    for path, current in values:
        checked += 1
        problems.extend(lint(path, current))
    return checked, problems


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--staged", action="store_true")
    arguments = parser.parse_args()

    def lint(path, source):
        result = subprocess.run(["xcrun", "swift-format", "lint", "--strict", "--configuration", str(ROOT / ".swift-format"), "--assume-filename", path, "-"],
                                cwd=ROOT, input=source, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        return [result.stderr.decode() or f"{path}: swift-format failed"] if result.returncode else []

    checked, problems = check(changes(arguments.staged or os.environ.get("STRUCTURA_FORMAT_STAGED") == "1"), lint)
    for problem in problems:
        print(problem.rstrip())
    print(f"Swift formatting: {checked} changed files checked")
    return int(bool(problems))


if __name__ == "__main__":
    raise SystemExit(main())
