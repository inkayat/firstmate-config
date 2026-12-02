"""Synthetic local bundle tests for the separate offline variant CLI."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

RUNNER = Path(__file__).with_name("variant_replay.py").resolve()
CANARY = "Offline stub: report worksheet total.\n"


def git(repo, *args):
    env = {"PATH": os.environ.get("PATH", os.defpath), "HOME": os.devnull, "LC_ALL": "C",
           "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull}
    return subprocess.check_output(["git", "-C", repo, *args], env=env, stderr=subprocess.PIPE).strip().decode()


def commit_fixture(repo, message, *args):
    git(repo, "-c", "commit.gpgsign=false", "-c", "user.name=Replay", "-c", "user.email=test@example.invalid",
        "commit", "--quiet", *args, "-m", message)


def synthetic_inputs(scratch):
    repo = scratch / "source-private"
    repo.mkdir()
    git(repo, "init", "--quiet", "--template=", "--object-format=sha1")
    (repo / ".gitattributes").write_text("worksheet.txt export-ignore\n", encoding="utf-8")
    (repo / "worksheet.txt").write_bytes(b"first reviewed bytes\r\n")
    (repo / "note.sh").write_text("# Inert historical text\n", encoding="utf-8")
    (repo / "note.sh").chmod(0o755)
    git(repo, "add", ".")
    git(repo, "update-index", "--chmod=+x", "note.sh")
    commit_fixture(repo, "first review")
    first = git(repo, "rev-parse", "HEAD")
    (repo / "worksheet.txt").write_text("later fix, not the fixture\n", encoding="utf-8")
    commit_fixture(repo, "later fix", "-a")
    bundle = scratch / "source-private.bundle"
    git(repo, "bundle", "create", bundle, "HEAD")
    case = scratch / "case-private.json"
    case.write_text(json.dumps({"id": "case-private-id", "set": "test", "first_reviewed": first,
                                "keywords": ["total", "final data row"], "where": r"^worksheet\.txt:4$"}),
                    encoding="utf-8")
    for arm in ("control", "treatment"):
        variant = scratch / arm
        variant.mkdir()
        (variant / "ROLE.md").write_text(f"# {arm} private role\n", encoding="utf-8")
        (variant / "SKILL.md").write_text(CANARY if arm == "treatment" else "# Private skill\n", encoding="utf-8")
    return repo, bundle, case, first


def cli_args(scratch, bundle, case, out):
    return [sys.executable, "-B", RUNNER, "--bundle", bundle, "--case-file", case, "--out", out,
            "--control-role", scratch / "control/ROLE.md", "--control-skill", scratch / "control/SKILL.md",
            "--treatment-role", scratch / "treatment/ROLE.md", "--treatment-skill", scratch / "treatment/SKILL.md"]


class VariantReplayTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.scratch = Path(tmp.name).resolve()
        self.repo, self.bundle, self.case, self.first = synthetic_inputs(self.scratch)
        self.out = self.scratch / "result"

    def cli(self, *args, out=None):
        return subprocess.run(cli_args(self.scratch, self.bundle, self.case, out or self.out) + list(args),
                              capture_output=True, text=True, timeout=15)

    def private(self, path):
        return json.loads((self.out / "private" / path).read_bytes())

    def test_exact_paired_fixture_and_private_provenance(self):
        result = self.cli("--repeat", "2")
        self.assertEqual(result.returncode, 0, f"variant comparison could not run: {result.stderr}")
        fixture = self.out / "private/fixture"
        self.assertEqual((fixture / "worksheet.txt").read_bytes(), b"first reviewed bytes\r\n")
        self.assertEqual((fixture / "note.sh").stat().st_mode & 0o111, 0)
        self.assertFalse((fixture / ".git").exists())
        public = (self.out / "summary.json").read_text() + result.stdout + result.stderr
        for hidden in (str(self.scratch), self.first, "case-private-id", "source-private", "private role", CANARY.strip()):
            self.assertNotIn(hidden, public)
        for arm in ("control", "treatment"):
            digest = hashlib.sha256((self.out / f"private/{arm}/variant.json").read_bytes()).hexdigest()
            for run in (1, 2):
                self.assertEqual(self.private(f"{arm}/rep-{run}/binding.json"),
                                 {"case": "case-private-id", "source_sha": self.first,
                                  "variant": arm, "variant_sha256": digest, "repetition": run})
            self.assertFalse((self.out / f"private/{arm}/rep-3").exists())

    def test_selected_skill_changes_scores_and_verifier_drops_noise(self):
        result = self.cli()
        self.assertEqual(result.returncode, 0, f"variant comparison could not run: {result.stderr}")
        self.assertIn("test: blocking recall raw 0/1, verified 0/1, final 0/1", result.stdout)
        self.assertIn("test: blocking recall raw 1/1, verified 1/1, final 1/1", result.stdout)
        self.assertIn("noise: raw 1, verified 0, final 0", result.stdout)
        self.assertEqual(self.private("treatment/variant.json")["skills"], [CANARY])
        for arm, expected in (("control", []), ("treatment", ["REVIEW-1"])):
            output = self.private(f"{arm}/rep-1/outputs/case.json")
            self.assertEqual([f["id"] for f in output["raw"]], expected + ["REVIEW-2"])
            self.assertEqual([f["id"] for f in output["verified"]], expected)
            self.assertEqual(output["final"], output["verified"])

    def test_role_text_alone_changes_stub_outcome(self):
        skills = (self.scratch / "control/SKILL.md").read_bytes()
        (self.scratch / "treatment/SKILL.md").write_bytes(skills)
        role = (self.scratch / "control/ROLE.md").read_text(encoding="utf-8") + CANARY
        (self.scratch / "treatment/ROLE.md").write_text(role, encoding="utf-8")

        result = self.cli()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.private("treatment/variant.json")["role"], role)
        for arm, expected in (("control", []), ("treatment", ["REVIEW-1"])):
            output = self.private(f"{arm}/rep-1/outputs/case.json")
            self.assertEqual([finding["id"] for finding in output["verified"]], expected)

    def test_removing_worksheet_from_pinned_fixture_changes_stub_outcome(self):
        git(self.repo, "rm", "worksheet.txt")
        commit_fixture(self.repo, "fixture without a worksheet")
        git(self.repo, "bundle", "create", self.bundle, "HEAD")

        with_worksheet = self.cli()
        self.assertEqual(with_worksheet.returncode, 0, with_worksheet.stderr)
        output = self.private("treatment/rep-1/outputs/case.json")
        self.assertEqual([finding["id"] for finding in output["verified"]], ["REVIEW-1"])

        metadata = json.loads(self.case.read_bytes())
        metadata["first_reviewed"] = git(self.repo, "rev-parse", "HEAD")
        self.case.write_text(json.dumps(metadata), encoding="utf-8")
        without = self.scratch / "without-worksheet"
        result = self.cli(out=without)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((without / "private/fixture/worksheet.txt").exists())
        output = json.loads((without / "private/treatment/rep-1/outputs/case.json").read_bytes())
        self.assertEqual([finding["id"] for finding in output["raw"]], ["REVIEW-2"])
        self.assertEqual(output["verified"], [])

    def test_unavailable_or_noncommit_pin_has_no_public_result(self):
        metadata = json.loads(self.case.read_bytes())
        missing_commit = "bundle does not contain the exact first-reviewed commit"
        invalid_sha = "case needs a full first-reviewed commit SHA"
        for sha, diagnostic in (("f" * 40, missing_commit),
                                (git(self.repo, "rev-parse", "HEAD:worksheet.txt"), missing_commit),
                                (self.first[:10], invalid_sha), (8 * 10**39, invalid_sha)):
            with self.subTest(sha=sha):
                self.case.write_text(json.dumps(dict(metadata, first_reviewed=sha)), encoding="utf-8")
                out = self.scratch / f"result-{str(sha)[:10]}"
                result = self.cli(out=out)
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn(diagnostic, result.stderr)
                self.assertNotIn(str(sha), result.stderr)
                self.assertNotIn(str(self.scratch), result.stderr)
                self.assertFalse((out / "summary.json").exists())

    def test_partial_bundle_cannot_admit_first_reviewed_fixture(self):
        self.bundle.unlink()
        git(self.repo, "bundle", "create", self.bundle, f"{self.first}..HEAD")
        result = self.cli()
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("self-contained", result.stderr)
        self.assertNotIn(self.first, result.stderr)
        self.assertFalse((self.out / "summary.json").exists())

    def test_equal_variants_give_equal_clean_control_results(self):
        self.case.write_text(json.dumps({"id": "private", "set": "control", "first_reviewed": self.first}),
                             encoding="utf-8")
        for arm in ("control", "treatment"):
            (self.scratch / arm / "ROLE.md").write_text("# Same role\n", encoding="utf-8")
            (self.scratch / arm / "SKILL.md").write_text("# Same skill\n", encoding="utf-8")
        result = self.cli("--repeat", "10")
        self.assertEqual(result.returncode, 0, result.stderr)
        summary = json.loads((self.out / "summary.json").read_bytes())
        self.assertEqual(summary["arms"]["control"], summary["arms"]["treatment"])
        self.assertEqual([row["repetition"] for row in summary["arms"]["control"]], list(range(1, 11)))
        self.assertIn("control findings raw 1, verified 0, final 0", result.stdout)

    def test_refuses_symlink_inputs_and_symlink_in_pinned_tree(self):
        role = self.scratch / "treatment/ROLE.md"
        role.unlink()
        role.symlink_to(self.scratch / "control/ROLE.md")
        result = self.cli()
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("variant input", result.stderr)
        role.unlink()
        role.write_text("# Safe role\n", encoding="utf-8")
        (self.repo / "linked.txt").symlink_to(self.scratch / "control/ROLE.md")
        git(self.repo, "add", "linked.txt")
        commit_fixture(self.repo, "inadmissible tree")
        git(self.repo, "bundle", "create", self.bundle, "HEAD")
        self.case.write_text(json.dumps({"id": "private", "set": "control",
                                        "first_reviewed": git(self.repo, "rev-parse", "HEAD")}), encoding="utf-8")
        result = self.cli(out=self.scratch / "symlink-result")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("unsafe tree entry", result.stderr)
        self.assertNotIn("linked.txt", result.stderr)
        self.assertFalse((self.scratch / "symlink-result/summary.json").exists())

    def test_refuses_unsupported_regular_fixture_filename(self):
        self.assert_fixture_filename_refused("draft[1].txt")

    def test_refuses_regular_fixture_filename_ending_in_dot(self):
        self.assert_fixture_filename_refused("draft.")

    def assert_fixture_filename_refused(self, name):
        (self.repo / name).write_text("ordinary draft text\n", encoding="utf-8")
        git(self.repo, "add", "--", name)
        commit_fixture(self.repo, "draft with an unsupported filename")
        git(self.repo, "bundle", "create", self.bundle, "HEAD")
        self.case.write_text(json.dumps({"id": "private", "set": "control",
                                        "first_reviewed": git(self.repo, "rev-parse", "HEAD")}), encoding="utf-8")

        result = self.cli()
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("unsafe tree entry: unsupported path", result.stderr)
        self.assertNotIn(name, result.stderr)
        self.assertFalse((self.out / "summary.json").exists())

    def assert_variant_refused(self, *args):
        result = self.cli(*args)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("invalid variant input: supply a ROLE.md and regular UTF-8 skill files", result.stderr)
        self.assertNotIn(str(self.scratch), result.stderr)
        self.assertFalse(self.out.exists())

    def test_refuses_variant_through_linked_directory(self):
        supplied = self.scratch / "treatment"
        real = supplied.rename(self.scratch / "actual-treatment")
        supplied.symlink_to(real, target_is_directory=True)
        self.assert_variant_refused()

    def test_refuses_incorrect_role_filename(self):
        supplied = (self.scratch / "treatment/ROLE.md").rename(self.scratch / "treatment/role-notes.md")
        self.assert_variant_refused("--treatment-role", supplied)

    def test_refuses_oversized_or_null_containing_skill_text(self):
        skill = self.scratch / "treatment/SKILL.md"
        for label, contents in (("oversized", b"x" * (1024 * 1024 + 1)), ("NUL", b"# Skill\x00\n")):
            with self.subTest(kind=label):
                skill.write_bytes(contents)
                self.assert_variant_refused()

    def test_repeat_refusals_do_not_claim_output(self):
        for count in ("0", "-1", "11", "1.5", "oops"):
            with self.subTest(count=count):
                result = self.cli("--repeat", count)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertIn("--repeat must be an integer from 1 to 10", result.stderr)
                self.assertFalse(self.out.exists())

    def test_refuses_live_mode_and_existing_output(self):
        self.out.mkdir()
        sentinel = self.out / "sentinel"
        sentinel.write_text("unchanged", encoding="utf-8")
        for flags, code in (((), 1), (("--live",), 2)):
            result = self.cli(*flags)
            self.assertEqual(result.returncode, code, result.stderr)
            self.assertNotIn(str(self.out), result.stderr)
            self.assertEqual(sentinel.read_text(), "unchanged")
            self.assertFalse((self.out / "summary.json").exists())


if __name__ == "__main__":
    unittest.main()
