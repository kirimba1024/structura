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

    def test_staged_blob_is_checked_even_if_working_file_is_small(self):
        self.stage("docs/new.png", b"x" * (repository_policy.LIMIT + 1))
        (self.root / "docs/new.png").write_bytes(b"small")
        self.assertEqual(len(repository_policy.check(self.root)), 1)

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
