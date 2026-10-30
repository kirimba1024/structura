import contextlib
import fcntl
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import dev
import verify_head


class ExactCommitVerificationTests(unittest.TestCase):
    def setUp(self):
        names = subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).splitlines()
        environment = patch.dict(os.environ, {key: value for key, value in os.environ.items() if key not in names}, clear=True)
        environment.start()
        self.addCleanup(environment.stop)
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name) / "project"
        self.root.mkdir()
        self.git("init", "-q")
        self.git("config", "user.name", "Test")
        self.git("config", "user.email", "test@example.invalid")
        self.value = self.root / "Modules/Engine/WorldModel/Sources/Value.swift"
        self.value.parent.mkdir(parents=True)
        self.value.write_text("good\n")
        (self.root / ".gitignore").write_text("build/\n")
        executable = self.root / "dev"
        executable.write_text("#!" + sys.executable + '''
import json
from pathlib import Path
import sys
args = sys.argv[1:]
if "--dry-run" in args:
    print(json.dumps([[args[0], [sys.executable, __file__, *[a for a in args if a != "--dry-run"]], []]]))
    raise SystemExit(0)
Path("build").mkdir(exist_ok=True)
with Path("build/actions").open("a") as output:
    output.write(" ".join(args) + "\\n")
if args[0] == "build" and Path("Modules/Engine/WorldModel/Sources/Value.swift").read_text().strip() == "bad":
    raise SystemExit(4)
if args[0] == "check" and Path("quick-fails").exists():
    raise SystemExit(5)
''')
        executable.chmod(0o755)
        self.commit()

    def git(self, *arguments):
        return subprocess.check_output(["git", *arguments], cwd=self.root, stderr=subprocess.DEVNULL, text=True).strip()

    def commit(self):
        self.git("add", ".")
        self.git("commit", "-qm", "Fixture")
        return self.git("rev-parse", "HEAD")

    def verify(self, revision="HEAD", build=True):
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return verify_head.verify(self.root, revision, build=build)

    def test_clean_bad_commit_fails_build_without_a_source_copy(self):
        self.value.write_text("bad\n")
        self.commit()
        self.assertEqual(self.verify(), 4)
        report = json.loads(next((self.root / "build/dev/runs").glob("*/exact-commit.json")).read_text())
        self.assertFalse(report["passed"])
        self.assertFalse(report["source_copy"])
        self.assertEqual(report["source"], str(self.root.resolve()))
        self.assertFalse((self.root / "build/dev/head-verification").exists())
        self.assertEqual(self.value.read_text(), "bad\n")

    def test_dirty_index_and_untracked_files_are_preserved_and_refused(self):
        self.value.write_text("staged\n")
        self.git("add", str(self.value))
        self.value.write_text("working\n")
        (self.root / "untracked.txt").write_text("local")
        staged = self.git("diff", "--cached")
        with self.assertRaisesRegex(ValueError, "current clean checkout"):
            self.verify()
        self.assertEqual(self.git("diff", "--cached"), staged)
        self.assertEqual(self.value.read_text(), "working\n")
        self.assertTrue((self.root / "untracked.txt").exists())
        self.assertFalse((self.root / "build").exists())

    def test_historical_revision_does_not_switch_or_copy_the_checkout(self):
        first = self.git("rev-parse", "HEAD")
        self.value.write_text("later\n")
        second = self.commit()
        with self.assertRaisesRegex(ValueError, "current clean checkout"):
            self.verify(first)
        self.assertEqual(self.git("rev-parse", "HEAD"), second)
        self.assertEqual(self.value.read_text(), "later\n")
        self.assertFalse((self.root / "build").exists())

    def test_dry_run_reports_the_commit_without_creating_output(self):
        output = io.StringIO()
        with patch.object(dev, "ROOT", self.root), patch.object(sys, "argv", ["dev", "verify-head", "--dry-run"]), contextlib.redirect_stdout(output):
            self.assertEqual(dev.main(), 0)
        report = json.loads(output.getvalue())
        self.assertEqual(report["commit"], self.git("rev-parse", "HEAD"))
        self.assertIn("no source copy", report["source"])
        self.assertEqual(report["commands"], [["./dev", "check", "--quick"], ["./dev", "build"]])
        self.assertFalse((self.root / "build").exists())

    def test_quick_scope_never_builds_and_is_recorded_honestly(self):
        self.assertEqual(self.verify(build=False), 0)
        self.assertEqual((self.root / "build/actions").read_text().splitlines(), ["check --quick"])
        report = json.loads(next((self.root / "build/dev/runs").glob("*/exact-commit.json")).read_text())
        self.assertEqual(report["scope"], "quick checks; native build not performed")

    def test_foreign_hook_environment_is_ignored_and_restored(self):
        values = {"GIT_DIR": str(self.root / "missing.git"), "GIT_INDEX_FILE": str(self.root / "missing.index")}
        with patch.dict(os.environ, values):
            self.assertEqual(self.verify(build=False), 0)
            for name, value in values.items():
                self.assertEqual(os.environ[name], value)

    def test_busy_runner_refuses_to_start(self):
        folder = self.root / "build/dev"
        folder.mkdir(parents=True)
        with (folder / "runner.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            self.assertEqual(self.verify(), 1)
        self.assertFalse((self.root / "build/actions").exists())

    def test_ref_updates_skip_tags_deletions_and_duplicate_branches(self):
        oid, zero = "1" * 40, "0" * 40
        lines = [f"refs/heads/main {oid} refs/heads/main {zero}\n", f"refs/heads/other {oid} refs/heads/other {zero}\n", f"refs/tags/a {'2'*40} refs/tags/a {zero}\n", f"refs/heads/old {zero} refs/heads/old {oid}\n"]
        self.assertEqual(verify_head.pushed_commits(lines), [oid])
        self.assertRaises(ValueError, verify_head.pushed_commits, ["malformed\n"])
        with patch.object(verify_head, "resolve_commit", side_effect=lambda _, value: value), patch.object(verify_head, "verify", return_value=4) as verify:
            with contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(verify_head.run(self.root, updates=lines), 4)
            verify.assert_called_once_with(self.root, oid, False, build=False)

    def test_real_push_runs_quick_in_place_and_rejects_a_failed_check(self):
        tools = self.root / "tools"
        tools.mkdir()
        origin = Path(verify_head.__file__).parent
        for name in ("verify_head.py", "dev_runs.py"):
            shutil.copy2(origin / name, tools / name)
        hook = self.root / ".git/hooks/pre-push"
        shutil.copy2(origin / "hooks/pre-push", hook)
        hook.chmod(0o755)
        (self.root / "quick-fails").write_text("fail")
        self.commit()
        remote = self.root.parent / "remote.git"
        subprocess.run(["git", "init", "--bare", "-q", str(remote)], check=True)
        self.git("remote", "add", "origin", str(remote))
        result = subprocess.run(["git", "push", "origin", "HEAD:refs/heads/main"], cwd=self.root, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Push blocked", result.stderr)
        (self.root / "quick-fails").unlink()
        commit = self.commit()
        result = subprocess.run(["git", "push", "origin", "HEAD:refs/heads/main"], cwd=self.root, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(subprocess.check_output(["git", "--git-dir", str(remote), "rev-parse", "refs/heads/main"], text=True).strip(), commit)
        self.assertNotIn("build", (self.root / "build/actions").read_text().splitlines())
        self.assertFalse((self.root / "build/dev/head-verification").exists())


if __name__ == "__main__":
    unittest.main()
