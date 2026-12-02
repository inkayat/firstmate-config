"""Exercise the checker with inert files in disposable Git repositories."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
CHECKER = ROOT / "bin/fm-frozen-core"
AUTHORITY = "firstmate/frozen-core.txt"


class FrozenCoreTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="fm-frozen-core-")
        self.addCleanup(scratch.cleanup)
        self.repo = Path(scratch.name)
        self.env = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
        self.env.update(
            GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull,
            GIT_AUTHOR_NAME="Fixture", GIT_AUTHOR_EMAIL="fixture@example.invalid",
            GIT_COMMITTER_NAME="Fixture", GIT_COMMITTER_EMAIL="fixture@example.invalid",
        )
        self.git("init", "-q", "--template=", "--object-format=sha1")
        self.put("tests/evals/old.txt")
        self.put("docs/notes.txt")
        self.before_policy = self.commit("initial notes")
        self.put(AUTHORITY, (ROOT / AUTHORITY).read_bytes())
        self.base = self.commit("initial snapshot")

    def git(self, *args):
        return subprocess.check_output(["git", "-C", self.repo, *args], env=self.env).decode().strip()

    def put(self, path, content=b"fixture text\n"):
        file = self.repo / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(content)

    def commit(self, title):
        self.git("add", "-A")
        self.git("commit", "-qm", title)
        return self.git("rev-parse", "HEAD")

    def classify(self, base, head, status, protected_paths=()):
        run = subprocess.run(
            [sys.executable, "-B", CHECKER, self.repo, base, head], env=self.env,
            capture_output=True, text=True, check=False,
        )
        self.assertEqual(run.returncode, {"clear": 0, "protected": 1, "unknown": 2}[status], run.stdout + run.stderr)
        report = json.loads(run.stdout)
        self.assertEqual(report["status"], status)
        self.assertIs(report["protected"], status != "clear")
        self.assertEqual(report["protected_paths"], sorted(protected_paths))
        return report

    def test_public_contract_protects_its_own_inputs_and_reserved_core(self):
        protected = (
            AUTHORITY, "bin/fm-frozen-core", "tests/frozen_core_test.py",
            "bin/fm-retro", "tests/evals.sh", "tests/evals/baseline.txt",
            "tests/evals/cases/sample/case.json", "tests/evals/outputs/sample.json",
            "tests/evals/replay-integrity.sh", "workflows/load-definition.sh",
            "roles/improver/ROLE.md", "roles/manifest.json", "workflows/self-improve.json",
            "firstmate/policy/1-authority.md", "firstmate/self-improvement.md", ".github/CODEOWNERS",
        )
        for path in protected:
            if path != AUTHORITY:
                self.put(path, b"new fixture text\n")
        self.put(AUTHORITY, (self.repo / AUTHORITY).read_bytes() + b"# Fixture revision\n")
        self.classify(self.base, self.commit("revise core fixture files"), "protected", protected)

    def test_target_policy_at_exact_commit_applies_to_diverged_head(self):
        authority = (self.repo / AUTHORITY).read_bytes()
        self.put(AUTHORITY, authority + b"docs/new-rule.txt\n")
        self.put("tests/evals/target-notes.txt")
        target = self.commit("add a target-only policy entry and notes")
        self.git("checkout", "-qb", "topic", self.base)
        self.put("docs/new-rule.txt")
        head = self.commit("add the rule on the topic branch")
        report = self.classify(target, head, "protected", ("docs/new-rule.txt",))
        self.assertEqual(report["merge_base"], self.base)

    def test_ordinary_head_edit_ignores_target_only_and_worktree_changes(self):
        self.put("tests/evals/target-notes.txt")
        target = self.commit("add target-only notes")
        self.git("checkout", "-qb", "topic", self.base)
        self.put("tests/evals-neighbor/ordinary notes.txt")
        head = self.commit("add unrelated notes")
        self.put("tests/evals/worktree-notes.txt")
        self.classify(target, head, "clear")

    def test_rename_checks_both_old_and_new_paths_and_deletion(self):
        self.put("tests/evals/obsolete.txt")
        base = self.commit("add a core file to retire")
        self.git("mv", "tests/evals/old.txt", "docs/old.txt")
        self.git("mv", "docs/notes.txt", "tests/evals/moved notes.txt")
        self.git("rm", "-q", "tests/evals/obsolete.txt")
        self.classify(base, self.commit("reorganize fixture notes"), "protected", (
            "tests/evals/moved notes.txt", "tests/evals/obsolete.txt", "tests/evals/old.txt",
        ))

    def test_missing_target_authority_is_protected_unknown(self):
        self.classify(self.before_policy, self.base, "unknown")

    def test_unavailable_head_object_is_protected_unknown(self):
        self.classify(self.base, "0" * 40, "unknown")


if __name__ == "__main__":
    unittest.main()
