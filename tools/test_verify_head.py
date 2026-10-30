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

import verify_head
import dev


class ExactCommitVerificationTests(unittest.TestCase):
    def setUp(self):
        names = subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).splitlines()
        self.environment = patch.dict(os.environ, {key: value for key, value in os.environ.items() if key not in names}, clear=True)
        self.environment.start()
        self.addCleanup(self.environment.stop)
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name) / "project"
        self.root.mkdir()
        self.git("init", "-q")
        self.git("config", "user.name", "Test")
        self.git("config", "user.email", "test@example.invalid")
        self.value = self.root / "Modules/Engine/WorldModel/Sources/Value.swift"
        self.value.parent.mkdir(parents=True)
        self.value.write_text("good\n")
        (self.root / ".gitignore").write_text("build/\n")
        executable = self.root / "dev"
        executable.write_text('#!/bin/sh\nset -eu\nmkdir -p build\nprintf "%s\\n" "$*" >> build/actions\nif [ "$1" = build ] && [ "$(cat Modules/Engine/WorldModel/Sources/Value.swift)" = bad ]; then\nexit 4\nfi\n')
        executable.chmod(0o755)
        self.commit()

    def git(self, *arguments):
        return subprocess.check_output(["git", *arguments], cwd=self.root, stderr=subprocess.DEVNULL, text=True).strip()

    def commit(self):
        self.git("add", ".")
        self.git("commit", "-qm", "Fixture")
        return self.git("rev-parse", "HEAD")

    def run_verification(self, revision="HEAD"):
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return verify_head.verify(self.root, revision)

    def test_committed_failure_is_not_hidden_by_a_working_tree_fix(self):
        self.value.write_text("bad\n")
        commit = self.commit()
        self.value.write_text("good\n")
        self.assertEqual(self.run_verification(), 4)
        reports = list((self.root / "build/dev/head-verification").glob("*/verification.json"))
        self.assertEqual(len(reports), 1)
        report = json.loads(reports[0].read_text())
        self.assertEqual(report["commit"], commit)
        self.assertFalse(report["passed"])
        source = Path(report["source"])
        self.assertFalse(source.exists())
        self.assertFalse(report["source_retained"])
        run = json.loads((Path(report["run_directory"]) / "run.json").read_text())
        self.assertEqual(run["steps"][-1]["exit_code"], 4)
        self.assertEqual(self.value.read_text(), "good\n")

    def test_dev_dry_run_reports_the_exact_commit_without_creating_a_copy(self):
        output = io.StringIO()
        with patch.object(dev, "ROOT", self.root), patch.object(sys, "argv", ["dev", "verify-head", "HEAD", "--dry-run"]), contextlib.redirect_stdout(output):
            self.assertEqual(dev.main(), 0)
        report = json.loads(output.getvalue())
        self.assertEqual(report["commit"], self.git("rev-parse", "HEAD"))
        self.assertEqual(report["commands"], [["./dev", "check", "--quick"], ["./dev", "build"]])
        self.assertFalse((self.root / "build").exists())

    def test_verification_source_is_removed_when_preparation_validation_raises(self):
        commit = self.git("rev-parse", "HEAD")
        with patch.object(verify_head, "resolve_commit", side_effect=[commit, ValueError("validation failed")]):
            with self.assertRaisesRegex(ValueError, "validation failed"):
                self.run_verification()
        self.assertFalse(list((self.root / "build/dev/head-verification").glob("*/source")))

    def test_dirty_index_and_untracked_files_are_preserved_and_not_verified(self):
        commit = self.git("rev-parse", "HEAD")
        self.value.write_text("staged\n")
        self.git("add", str(self.value))
        self.value.write_text("bad\n")
        (self.root / "untracked.txt").write_text("local\n")
        staged = self.git("diff", "--cached")
        self.assertEqual(self.run_verification(), 0)
        self.assertEqual(self.git("rev-parse", "HEAD"), commit)
        self.assertEqual(self.git("diff", "--cached"), staged)
        self.assertEqual(self.value.read_text(), "bad\n")
        self.assertEqual((self.root / "untracked.txt").read_text(), "local\n")
        report = json.loads(next((self.root / "build/dev/head-verification").glob("*/verification.json")).read_text())
        self.assertFalse(Path(report["source"]).exists())
        run = json.loads((Path(report["run_directory"]) / "run.json").read_text())
        self.assertEqual([step["command"][1:] for step in run["steps"]], [["check", "--quick"], ["build"]])
        self.assertEqual(run["head"], commit)

    def test_foreign_hook_git_environment_does_not_change_verified_commit_or_receipt(self):
        first = self.git("rev-parse", "HEAD")
        self.value.write_text("bad\n")
        second = self.commit()
        environment = {"GIT_DIR": str(self.root / ".git"), "GIT_WORK_TREE": str(self.root),
                       "GIT_INDEX_FILE": str(self.root / ".git/index")}
        with patch.dict(os.environ, environment):
            self.assertEqual(self.run_verification(first), 0)
            for name, value in environment.items():
                self.assertEqual(os.environ[name], value)
        report = json.loads(next((self.root / "build/dev/head-verification").glob("*/verification.json")).read_text())
        run = json.loads((Path(report["run_directory"]) / "run.json").read_text())
        self.assertEqual(run["head"], first)
        self.assertEqual(self.git("rev-parse", "HEAD"), second)

    def test_copy_cache_is_bounded_and_foreign_directories_are_preserved(self):
        folder = self.root / "build/dev/head-verification"
        folder.mkdir(parents=True)
        foreign = folder / "notes"
        foreign.mkdir()
        for _ in range(4):
            self.assertEqual(self.run_verification(), 0)
        self.assertTrue(foreign.is_dir())
        self.assertEqual(len(list(folder.glob("*/preparation.json"))), 2)

    def test_busy_runner_refuses_to_report_verification(self):
        folder = self.root / "build/dev"
        folder.mkdir(parents=True)
        with (folder / "runner.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            self.assertEqual(self.run_verification(), 1)
        self.assertFalse((folder / "head-verification").exists())

    def test_ref_updates_skip_deletions_deduplicate_and_fail_closed(self):
        first = "1" * 40
        second = "2" * 40
        zero = "0" * 40
        lines = [f"refs/heads/main {first} refs/heads/main {zero}\n",
                 f"refs/tags/a {first} refs/tags/a {zero}\n",
                 f"refs/heads/old {zero} refs/heads/old {second}\n"]
        self.assertEqual(verify_head.pushed_commits(lines), [first])
        self.assertRaises(ValueError, verify_head.pushed_commits, ["malformed\n"])
        with patch.object(verify_head, "resolve_commit", side_effect=lambda _, value: value), patch.object(verify_head, "verify", return_value=4) as verify:
            with contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(verify_head.run(self.root, updates=lines), 4)
            verify.assert_called_once_with(self.root, first, False)

    def test_real_pre_push_hook_rejects_broken_commit_and_accepts_a_fixed_commit(self):
        tools = self.root / "tools"
        tools.mkdir()
        origin = Path(verify_head.__file__).parent
        for name in ["verify_head.py", "dev_runs.py"]:
            shutil.copy2(origin / name, tools / name)
        hook = self.root / ".git/hooks/pre-push"
        shutil.copy2(origin / "hooks/pre-push", hook)
        hook.chmod(0o755)
        self.value.write_text("bad\n")
        self.commit()
        self.value.write_text("good\n")
        remote = Path(self.temporary.name) / "remote.git"
        subprocess.run(["git", "init", "--bare", "-q", str(remote)], check=True)
        self.git("remote", "add", "origin", str(remote))
        result = subprocess.run(["git", "push", "origin", "HEAD:refs/heads/main"], cwd=self.root, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Push blocked: exact commit", result.stderr)
        refs = subprocess.run(["git", "--git-dir", str(remote), "show-ref"], capture_output=True, text=True)
        self.assertEqual(refs.stdout, "")
        self.assertEqual(self.value.read_text(), "good\n")
        commit = self.commit()
        self.value.write_text("bad\n")
        result = subprocess.run(["git", "push", "origin", "HEAD:refs/heads/main"], cwd=self.root, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        remote_commit = subprocess.check_output(["git", "--git-dir", str(remote), "rev-parse", "refs/heads/main"], text=True).strip()
        self.assertEqual(remote_commit, commit)
        self.assertEqual(self.value.read_text(), "bad\n")


if __name__ == "__main__":
    unittest.main()
