import argparse
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

from dev_runs import execute, write_json, require_storage_budget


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
        if set(oid) != {"0"} and oid not in result:
            result.append(oid)
    return result


def verification_commands(source):
    return [("head-quick", [str(source / "dev"), "check", "--quick"], []),
            ("head-build", [str(source / "dev"), "build"], [])]


def prune_copies(folder):
    owned = []
    for path in folder.iterdir():
        if path.is_symlink() or not path.is_dir():
            continue
        marker = path / "preparation.json"
        try:
            if json.loads(marker.read_text()).get("owner") == "Structura exact-commit verification":
                owned.append(path)
        except (OSError, ValueError):
            continue
    for path in sorted(owned, key=lambda item: item.stat().st_mtime, reverse=True)[1:]:
        shutil.rmtree(path)


def verify(root, revision="HEAD", dry_run=False):
    root = Path(root).resolve()
    commit = resolve_commit(root, revision)
    if dry_run:
        print(json.dumps({"commit": commit, "source": "clean local copy of the committed tree",
                          "commands": [["./dev", "check", "--quick"], ["./dev", "build"]]}, indent=2))
        return 0
    folder = root / "build/dev"
    folder.mkdir(parents=True, exist_ok=True)
    with (folder / "runner.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("Another dev run is active. Exact-commit verification was not performed; retry after it finishes.", file=sys.stderr)
            return 1
        require_storage_budget(root, folder)
        copies = folder / "head-verification"
        copies.mkdir(exist_ok=True)
        prune_copies(copies)
        output = Path(tempfile.mkdtemp(prefix=commit[:12] + "-", dir=copies))
        source = output / "source"
        try:
            preparation = []
            write_json(output / "preparation.json", {"owner": "Structura exact-commit verification", "commit": commit, "steps": preparation})
            environment = git_environment()
            for command in [["git", "clone", "--quiet", "--local", "--shared", "--no-checkout", str(root), str(source)],
                            ["git", "-C", str(source), "-c", "advice.detachedHead=false", "checkout", "--quiet", "--detach", commit]]:
                with (output / "prepare.log").open("a") as log:
                    process = subprocess.Popen(command, cwd=root, env=environment, stdout=log, stderr=subprocess.STDOUT)
                    code = process.wait()
                preparation.append({"command": command, "pid": process.pid, "exit_code": code})
                write_json(output / "preparation.json", {"owner": "Structura exact-commit verification", "commit": commit, "steps": preparation})
                if code:
                    print("Cannot prepare exact commit. Log: " + str(output / "prepare.log"), file=sys.stderr)
                    return code
            actual = resolve_commit(source, "HEAD")
            status = subprocess.check_output(["git", "status", "--porcelain"], cwd=source, env=environment, text=True)
            if actual != commit or status:
                raise ValueError("Verification copy does not match the requested clean commit")
            if not (source / "dev").is_file():
                raise ValueError("The committed tree has no dev command; exact-commit verification is unavailable")
            report = {"commit": commit, "source": str(source), "preparation": str(output / "preparation.json")}

            def steps(run_dir):
                report["run_directory"] = str(run_dir)
                write_json(output / "verification.json", report)
                write_json(run_dir / "exact-commit.json", report)
                yield from verification_commands(source)

            print("Verifying exact commit " + commit + " in " + str(source), flush=True)
            inherited = {name: value for name, value in os.environ.items() if name not in environment}
            for name in inherited:
                del os.environ[name]
            try:
                result = execute(source, folder, "verify-head " + commit, steps)
            finally:
                os.environ.update(inherited)
            nested = Path(report["run_directory"]) / "nested"
            nested.mkdir()
            for run in (source / "build/dev/runs").glob("*/run.json"):
                target = nested / run.parent.name
                target.mkdir()
                for path in run.parent.iterdir():
                    if path.is_file() and path.suffix in {".json", ".log"}:
                        shutil.copy2(path, target / path.name)
            report.update({"exit_code": result, "passed": result == 0, "source_retained": False})
            write_json(output / "verification.json", report)
            return result
        finally:
            if source.exists():
                shutil.rmtree(source)



def run(root, revision="HEAD", updates=None, dry_run=False):
    revisions = pushed_commits(updates) if updates is not None else [revision]
    verified = set()
    for value in revisions:
        commit = resolve_commit(root, value)
        if commit in verified:
            continue
        result = verify(root, commit, dry_run)
        if result:
            print("Push blocked: exact commit " + commit + " has not passed build and quick checks.", file=sys.stderr)
            return result
        verified.add(commit)
    return 0


def arguments(parser):
    parser.add_argument("revision", nargs="?", default="HEAD")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--pre-push", action="store_true", help=argparse.SUPPRESS)


def main():
    parser = argparse.ArgumentParser(description="Build and check an exact committed tree without changing the working checkout.")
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
