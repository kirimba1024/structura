import json
import re
import subprocess
import unittest

from package_targets import ROOT


class SharedProjectSkillsTests(unittest.TestCase):
    def test_existing_workflows_share_one_body_and_preserve_explicit_invocation_in_both_hosts(self):
        settings = json.loads((ROOT / ".claude/settings.json").read_text())
        for name in ["slop-review", "gc-sweep", "new-feature", "new-format"]:
            with self.subTest(skill=name):
                folder = ROOT / ".agents/skills" / name
                claude = ROOT / ".claude/skills" / name
                self.assertTrue(claude.is_symlink())
                self.assertEqual(claude.resolve(), folder.resolve())
                relative = str(claude.relative_to(ROOT))
                tracked = subprocess.check_output(["git", "ls-files", "--stage", "--", relative], cwd=ROOT, text=True)
                entries = [(line.split()[0], line.split("\t", 1)[1]) for line in tracked.splitlines()]
                self.assertEqual(entries, [("120000", relative)], "Track the shared skill folder as a symlink")
                text = (folder / "SKILL.md").read_text()
                frontmatter = re.match(r"^---\n(.*?)\n---\n", text, re.S)
                self.assertIsNotNone(frontmatter)
                self.assertRegex(frontmatter[1], r"(?m)^name: " + re.escape(name) + r"$")
                self.assertRegex(frontmatter[1], r"(?m)^description: \S.+$")
                self.assertNotIn("disable-model-invocation:", frontmatter[1])
                policy = (folder / "agents/openai.yaml").read_text()
                self.assertRegex(policy, r"\Apolicy:\n  allow_implicit_invocation: false\n\Z")
                self.assertEqual(settings["skillOverrides"][name], "user-invocable-only")


if __name__ == "__main__":
    unittest.main()
