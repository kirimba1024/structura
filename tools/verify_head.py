import argparse
import fcntl
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from dev_runs import execute, write_json


def git_environment():
    names = subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).splitlines()
    return {name: value for name, value in os.environ.items() if name not in names}


def resolve_commit(root, revision):
    return subprocess.check_output(["git", "rev-parse", "--verify", "--end-of-options", revision + "^{commit}"],
                                   cwd=root, env=git_environment(), text=True).strip()


def pushed_commits(lines):
    result = []
    for line in lines:
        values = line.split()
        if len(values) != 4 or not all(re.fullmatch(r"[0-9a-fA-F]{40}|[0-9a-fA-F]{64}", values[index]) for index in [1, 3]):
            raise ValueError("Invalid pre-push ref update")
        oid = values[1]
        if values[2].startswith("refs/heads/") and set(oid) != {"0"} and oid not in result:
            result.append(oid)
    return result


def verification_commands(root, build):
    commands = [["check", "--quick"]] + ([["build"]] if build else [])
    for arguments in commands:
        plan = json.loads(subprocess.check_output([str(root / "dev"), *arguments, "--dry-run"], cwd=root, text=True))
        if not isinstance(plan, list) or not plan:
            raise ValueError("The dev command returned an empty verification plan")
        for name, command, inconclusive in plan:
            if not isinstance(name, str) or not re.fullmatch(r"[a-z0-9-]+", name) or not command or not all(isinstance(item, str) for item in command):
                raise ValueError("The dev command returned an invalid verification plan")
            yield "head-" + name, command, inconclusive


def clean_commit(root, commit):
    status = subprocess.check_output(["git", "status", "--porcelain"], cwd=root, env=git_environment(), text=True)
    if resolve_commit(root, "HEAD") != commit or status:
        raise ValueError("Verification requires the current clean checkout at the requested commit. No copy, checkout, or build was started.")


def verify(root, revision="HEAD", dry_run=False, build=True):
    root = Path(root).resolve()
    commit = resolve_commit(root, revision)
    commands = [["./dev", "check", "--quick"]] + ([["./dev", "build"]] if build else [])
    if dry_run:
        print(json.dumps({"commit": commit, "source": "current clean checkout; no source copy", "commands": commands}, indent=2))
        return 0
    clean_commit(root, commit)
    folder = root / "build/dev"
    folder.mkdir(parents=True, exist_ok=True)
    with (folder / "runner.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("Another dev run is active. Exact-commit verification was not performed.", file=sys.stderr)
            return 1
        environment = git_environment()
        inherited = {name: value for name, value in os.environ.items() if name not in environment}
        for name in inherited:
            del os.environ[name]
        report = {"commit": commit, "source": str(root), "source_copy": False,
                  "scope": "quick and native build" if build else "quick checks; native build not performed"}

        def steps(run_dir):
            report["run_directory"] = str(run_dir)
            write_json(run_dir / "exact-commit.json", report)
            clean_commit(root, commit)
            yield from verification_commands(root, build)

        try:
            result = execute(root, folder, "verify-head " + commit + ("" if build else " --quick"), steps)
            clean_commit(root, commit)
            report.update({"exit_code": result, "passed": result == 0})
            write_json(Path(report["run_directory"]) / "exact-commit.json", report)
            return result
        finally:
            os.environ.update(inherited)


def run(root, revision="HEAD", updates=None, dry_run=False):
    revisions = pushed_commits(updates) if updates is not None else [revision]
    verified = set()
    for value in revisions:
        commit = resolve_commit(root, value)
        if commit in verified:
            continue
        result = verify(root, commit, dry_run, build=updates is None)
        if result:
            print("Push blocked: exact commit " + commit + " has not passed the required verification.", file=sys.stderr)
            return result
        verified.add(commit)
    return 0


def arguments(parser):
    parser.add_argument("revision", nargs="?", default="HEAD")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--pre-push", action="store_true", help=argparse.SUPPRESS)


def main():
    parser = argparse.ArgumentParser(description="Verify the current clean commit in place, reusing the shared build cache.")
    arguments(parser)
    options = parser.parse_args()
    try:
        return run(Path(__file__).resolve().parents[1], options.revision,
                   sys.stdin if options.pre_push else None, options.dry_run)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print("Exact-commit verification failed: " + str(error), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
