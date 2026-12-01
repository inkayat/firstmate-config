"""Exercise the offline CLI, real verdict parser and frozen replay scorer."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]
EVAL = ROOT / "tests" / "evals"
RUNNER = Path(__file__).with_name("live_replay.py").resolve()


class OfflineReplayTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.scratch = Path(temporary.name).resolve()
        self.out = self.scratch / "run"
        # Test subprocesses must not inherit the caller's Git or FirstMate context.
        self.clean_env = {
            "PATH": os.environ.get("PATH", os.defpath),
            "HOME": str(self.scratch),
            "GIT_CONFIG_NOSYSTEM": "1",
        }

    def cli(self, out, *options, env=None):
        return subprocess.run(
            [sys.executable, "-B", RUNNER, "run", "--out", out, *options],
            cwd=ROOT, env=self.clean_env if env is None else env, text=True, capture_output=True,
        )

    def replay(self, out=None):
        result = self.cli(out or self.out)
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(((out or self.out) / "summary.json").read_text())

    def test_tracer_keeps_paired_verdicts_separate_and_repeatable(self):
        first = self.replay()
        second = self.scratch / "repeat"
        self.assertEqual(first, self.replay(second))
        self.assertEqual(first["mode"], "offline-stub")
        for arm, expected in (("control", "PASS"), ("treatment", "FAIL")):
            self.assertEqual(first["arms"][arm]["verdict"], expected)
            artifact = Path("private") / arm / "rep-1" / "outputs" / "worksheet-total.json"
            self.assertEqual((self.out / artifact).read_bytes(), (second / artifact).read_bytes())
            output = json.loads((self.out / artifact).read_text())
            self.assertEqual(output["recheck"], [])
            if arm == "control":
                self.assertEqual(output["raw"], [])
            else:
                self.assertEqual(output["raw"][0]["severity"], "IMPORTANT")
                self.assertEqual(output["raw"][0]["where"], "worksheet.txt:4")
            self.assertEqual(output["raw"], output["verified"])
            self.assertEqual(output["raw"], output["final"])

    def test_scorer_identity_and_distinct_scores(self):
        summary = self.replay()
        for arm, hits in (("control", "0/1"), ("treatment", "1/1")):
            outputs = self.out / "private" / arm / "rep-1" / "outputs"
            scored = subprocess.run(
                [ROOT / "bin" / "fm-retro", "eval", "replay", self.out / "private" / "cases", outputs],
                check=True, text=True, capture_output=True, env=self.clean_env,
            ).stdout
            self.assertEqual(summary["arms"][arm]["score"], scored)
            self.assertIn(f"test: blocking recall raw {hits}, verified {hits}, final {hits}", scored)

    def qa_instruction(self, env):
        definition = subprocess.run(
            [ROOT / "bin" / "fm-workflow", "show", "plan-build-test-review"],
            check=True, text=True, capture_output=True, env=env,
        )
        return json.loads(definition.stdout)["steps"]["qa"]["instruction"]

    def test_prompt_spec_ignores_ambient_workflow_overrides(self):
        workflows = self.scratch / "workflows"
        workflows.mkdir()
        alternate = "Check the synthetic orchard inventory."
        (workflows / "plan-build-test-review.json").write_text(
            json.dumps({"steps": {"qa": {"instruction": alternate}}}), encoding="utf-8",
        )
        overrides = {"FM_CONFIG_ROOT": str(self.scratch), "FM_WORKFLOWS_ROOT": str(workflows)}
        override_env = {**self.clean_env, **overrides}
        self.assertEqual(self.qa_instruction(override_env), alternate)
        expected = self.qa_instruction(self.clean_env)
        result = self.cli(self.out, env=override_env)
        self.assertEqual(result.returncode, 0, result.stderr)
        prompt = (self.out / "private" / "prompt.md").read_text()
        self.assertIn(expected, prompt)
        self.assertNotIn(alternate, prompt)
        self.assertIn("Change: synthetic-base..synthetic-anchor", prompt)

    def test_out_refusals_do_not_create_or_overwrite(self):
        repo = self.scratch / "repo"
        subprocess.run(["git", "init", "-q", repo], check=True, env=self.clean_env)
        nested = repo / "nested"
        nested.mkdir()
        repo_alias = self.scratch / "alias"
        repo_alias.symlink_to(repo, target_is_directory=True)
        existing = self.scratch / "existing"
        existing.mkdir()
        sentinel = existing / "summary.json"
        sentinel.write_text("keep this\n")
        broken_link = self.scratch / "broken"
        broken_link.symlink_to(self.scratch / "missing")
        env = dict(self.clean_env, GIT_CEILING_DIRECTORIES=str(repo))
        for out, diagnostic in (
            (Path("tests/evals/outputs"), "absolute"),
            (existing, "already exists"),
            (broken_link, "already exists"),
            (EVAL / "outputs", "outside"),
            (nested / "must-not-be-created", "outside"),
            (repo_alias / "nested" / "must-not-be-created", "outside"),
            (repo / ".git" / "must-not-be-created", "outside"),
        ):
            with self.subTest(out=out):
                result = self.cli(out, env=env)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(diagnostic, result.stderr)
                if diagnostic == "outside" and out != EVAL / "outputs":
                    self.assertFalse(out.exists())
        self.assertEqual(sentinel.read_text(), "keep this\n")
        self.assertFalse((self.scratch / "missing").exists())

    def test_corpus_untouched(self):
        sources = [ROOT / "bin" / "fm-retro", EVAL / "baseline.txt", EVAL / "patterns.json",
                   EVAL / "replay-integrity.sh"]

        def snapshot():
            files = [*sources, *(EVAL / "cases").rglob("*"), *(EVAL / "outputs").rglob("*")]
            return {p: hashlib.sha256(p.read_bytes()).digest() for p in files if p.is_file()}

        before = snapshot()
        self.replay()
        self.assertEqual(before, snapshot())

    def test_live_request_refused_even_with_live_optin_and_no_harness_called(self):
        omp = self.scratch / "omp"
        omp.write_text('#!/bin/sh\ntouch "$0.called"\n')
        omp.chmod(0o700)
        called = self.scratch / "omp.called"
        env = dict(self.clean_env, PATH=f"{self.scratch}{os.pathsep}{self.clean_env['PATH']}",
                   FM_LIVE_REPLAY="1")
        result = self.cli(self.out, "--live", env=env)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("--live", result.stderr)
        self.assertFalse(self.out.exists())
        result = self.cli(self.out, env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("OFFLINE STUB", result.stdout)
        self.assertFalse(called.exists())


if __name__ == "__main__":
    unittest.main()
