import argparse
import os
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parent.parent
CONFIGURATIONS = {".swift": ".swift-format", ".metal": ".clang-format", ".h": ".clang-format", ".c": ".clang-format"}


def git(*arguments):
    result = subprocess.run(["git", *arguments], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode:
        raise ValueError(result.stderr.decode().strip() or "Cannot read Git sources")
    return result


def source_globs(suffixes=CONFIGURATIONS):
    return [f":(glob){folder}/**/*{suffix}" for folder in ("Modules", "App") for suffix in suffixes]


def changes(staged=False):
    arguments = ["diff", "--name-only", "--diff-filter=ACMR", "-z"]
    arguments += ["--cached"] if staged else ["HEAD"]
    sources = [*source_globs(), *sorted(set(CONFIGURATIONS.values()))]
    paths = set(git(*arguments, "--", *sources).stdout.decode().strip("\0").split("\0"))
    configuration_diff = [argument for argument in arguments if not argument.startswith("--diff-filter=")]
    paths.update(git(*configuration_diff, "--", *sorted(set(CONFIGURATIONS.values()))).stdout.decode().strip("\0").split("\0"))
    if not staged:
        paths.update(git("ls-files", "--others", "--exclude-standard", "-z", "--", *sources).stdout.decode().strip("\0").split("\0"))
    affected = [suffix for suffix, configuration in CONFIGURATIONS.items() if configuration in paths]
    if affected:
        paths.update(git("ls-files", "--cached", "-z", "--", *source_globs(affected)).stdout.decode().strip("\0").split("\0"))
    for path in sorted(path for path in paths if Path(path).suffix in CONFIGURATIONS):
        if not staged and not (ROOT / path).is_file():
            continue
        value = git("show", ":" + path).stdout if staged else (ROOT / path).read_bytes()
        yield path, value


def check(values, lint):
    checked = 0
    problems = []
    for path, current in values:
        checked += 1
        problems.extend(lint(path, current))
    return checked, problems


def lint_source(path, source, configuration):
    if Path(path).suffix == ".swift":
        command = ["xcrun", "swift-format", "lint", "--strict", "--configuration", str(configuration), "--assume-filename", path, "-"]
    else:
        command = ["xcrun", "clang-format", "--dry-run", "--Werror", "--ferror-limit=5", "--fail-on-incomplete-format",
                   "--style=file:" + str(configuration), "--assume-filename=" + path]
    result = subprocess.run(command, cwd=ROOT, input=source, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return [result.stderr.decode() or f"{path}: {command[1]} failed"] if result.returncode else []


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--staged", action="store_true")
    arguments = parser.parse_args()
    staged = arguments.staged or os.environ.get("STRUCTURA_FORMAT_STAGED") == "1"

    try:
        with tempfile.TemporaryDirectory(prefix="structura-format-") as directory:
            configurations = {}

            def lint(path, source):
                name = CONFIGURATIONS[Path(path).suffix]
                if name not in configurations:
                    configuration = Path(directory) / name if staged else ROOT / name
                    if staged:
                        configuration.write_bytes(git("show", ":" + name).stdout)
                    configurations[name] = configuration
                return lint_source(path, source, configurations[name])

            checked, problems = check(changes(staged), lint)
    except (OSError, ValueError) as error:
        parser.exit(1, str(error) + "\n")
    for problem in problems:
        print(problem.rstrip())
    print(f"Source formatting: {checked} files checked (Swift / Metal / C); configuration changes include unchanged sources")
    return int(bool(problems))


if __name__ == "__main__":
    raise SystemExit(main())
