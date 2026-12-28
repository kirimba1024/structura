from pathlib import Path
import os
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import repository_policy


class RepositoryPolicyTests(unittest.TestCase):
    def setUp(self):
        names = subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).splitlines()
        environment = patch.dict(os.environ, {key: value for key, value in os.environ.items() if key not in names}, clear=True)
        environment.start()
        self.addCleanup(environment.stop)
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.git("init", "-q")
        self.git("config", "user.name", "Test")
        self.git("config", "user.email", "test@example.invalid")

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.root, text=True).strip()

    def stage(self, name, data):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        self.git("add", name)

    def test_small_result_is_allowed_and_new_archive_is_refused(self):
        self.stage("measurements/result.json", b"{}")
        self.assertEqual(repository_policy.check(self.root), [])
        self.stage("measurements/raw.zip", b"small archive")
        self.assertEqual(len(repository_policy.check(self.root)), 1)

    def test_log_paths_are_ignored_and_forced_additions_are_rejected(self):
        names = [
            "run.log", "docs/run.log.gz", "measurements/run.out", "tools/run.stderr", "run.stdout",
            "docs/logs/frames.json", "log/scan.txt", "run.xcresult/data", "render.trace/info",
            "build.xcactivitylog", "report.crash", "report.ips",
            "actions.jsonl", "actions.1.jsonl", "performance.json", "tools/.env.local", ".env", "signing.p12",
            "docs/recovery/a/initial/processes.json", "measurements/git-signatures-before-2026.json",
            "client.pem", "local.key", "config/id_rsa", "id_ed25519", "id_ecdsa",
        ]
        (self.root / ".gitignore").write_bytes((Path(__file__).parents[1] / ".gitignore").read_bytes())
        self.assertEqual(set(self.git("check-ignore", "--", *names).splitlines()), set(names))
        for name in names:
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("test")
        self.git("add", "-f", "--", *names)
        self.stage("docs/logbook.md", b"Summary")
        self.stage("measurements/catalog.json", b"{}")
        self.stage(".env.example", b"")
        self.assertEqual({problem.split(":")[0] for problem in repository_policy.check(self.root)}, set(names))
        self.git("commit", "-qm", "Log fixtures")
        self.assertEqual(len(repository_policy.check(self.root, "HEAD")), len(names))
        self.git("rm", "--cached", "--", *names)
        self.assertEqual(repository_policy.check(self.root), [])
        self.assertTrue(all((self.root / name).is_file() for name in names))

    def test_only_staged_report_paths_are_checked_without_echoing_them(self):
        name = "measurements/report.json"
        self.stage(name, b'{"path":"/Users/Alice/Project"}')
        (self.root / name).write_bytes(b"{}")
        problems = repository_policy.check(self.root)
        self.assertEqual(len(problems), 1)
        self.assertNotIn("Alice", problems[0])
        self.git("commit", "-qm", "Report")
        self.assertEqual(len(repository_policy.check(self.root, "HEAD")), 1)
        self.stage(name, b'{"path":"<PROJECT>/build"}')
        (self.root / name).write_bytes(b'{"path":"%2fhome%2fAlice%2fProject"}')
        self.assertEqual(repository_policy.check(self.root), [])

    def test_staged_blob_is_checked_even_if_working_file_is_small(self):
        self.stage("docs/new.png", b"x" * (repository_policy.LIMIT + 1))
        (self.root / "docs/new.png").write_bytes(b"small")
        self.assertEqual(len(repository_policy.check(self.root)), 1)

    def test_markdown_and_disguised_credentials_are_checked_without_printing_values(self):
        token = b"github_pat_" + b"x" * 82
        self.stage("README.md", b"See /Users/Example/Desktop/log")
        self.stage("config.dat", b"prefix\x00-----BEGIN OPENSSH " + b"PRIVATE KEY-----")
        self.stage("settings.txt", token)
        self.stage("settings.example", b"export GITHUB_TOKEN=$YOUR_TOKEN")
        (self.root / "settings.txt").write_bytes(b"")
        problems = repository_policy.check(self.root)
        self.assertEqual({p.split(":")[0] for p in problems}, {"README.md", "config.dat", "settings.txt"})
        self.assertNotIn(token.decode(), str(problems))
        self.assertNotIn("Example", str(problems))
        self.git("commit", "-qm", "Fixture")
        self.assertEqual(repository_policy.check(self.root, "HEAD"), problems)

    def test_known_runtime_input_has_an_explicit_limit(self):
        name = "Modules/Engine/Assets/Sources/ObjectModels.json"
        self.stage(name, b"x" * (repository_policy.LIMIT + 1))
        self.assertEqual(repository_policy.check(self.root), [])

    def test_historical_code_copies_are_rejected_but_runtime_tools_and_inputs_are_allowed(self):
        self.stage("docs/research/harness.swift", b"struct OldHarness {}")
        self.stage("tools/capture.py", b"print('capture')")
        self.stage("Modules/Engine/Meshing/Tests/Fixtures/native.json", b"{}")
        self.stage("docs/research/result.md", b"Useful result")
        problems = repository_policy.check(self.root)
        self.assertEqual(len(problems), 1)
        self.assertIn("docs/research/harness.swift", problems[0])

    def test_existing_large_input_is_not_deleted_or_rejected_when_unchanged(self):
        self.stage("fixtures/valuable.nbt", b"x" * (repository_policy.LIMIT + 1))
        self.git("commit", "-qm", "Existing corpus")
        self.stage("docs/result.md", b"Useful finding")
        self.assertEqual(repository_policy.check(self.root), [])
        self.assertTrue((self.root / "fixtures/valuable.nbt").exists())

    def test_committed_artifact_is_checked_and_deletions_are_allowed(self):
        self.stage("docs/raw.zip", b"archive")
        self.git("commit", "-qm", "Fixture")
        self.assertEqual(len(repository_policy.check(self.root, "HEAD")), 1)
        self.git("rm", "docs/raw.zip")
        self.assertEqual(repository_policy.check(self.root), [])


if __name__ == "__main__":
    unittest.main()
