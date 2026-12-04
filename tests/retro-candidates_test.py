"""Exercise the manual extractor with inert, synthetic workflow recordings."""

import hashlib
import json
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "bin" / "fm-retro-candidates.py"
SHA = "a" * 40


class ExtractorTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.data = self.root / "data"
        self.data.mkdir()
        self.out = self.root / "queue.json"
        self.scope = self.root / "scope.json"
        repo = self.root / "fixture-repo"
        self.cli = repo / "bin" / CLI.name
        self.cli.parent.mkdir(parents=True)
        shutil.copyfile(CLI, self.cli)
        (self.cli.parent / "fm-workflow").symlink_to(CLI.parent / "fm-workflow")
        self.corpus = repo / "tests/evals"
        (self.corpus / "cases" / "worksheet").mkdir(parents=True)
        (self.corpus / "outputs").mkdir()
        self.write(self.corpus / "cases/worksheet/case.json", {
            "id": "worksheet", "set": "tuning", "origin": "real", "source": "used-source"
        })
        self.write(self.corpus / "outputs/worksheet.json", {"raw": [{"what": "The heading is clipped."}]})

    def write(self, path, value):
        path.write_text(json.dumps(value) + "\n", encoding="utf-8")

    def source(self, task="sample", source="new-source", kind="confirmed",
               what="The worksheet total omits the last row.", commit=SHA):
        directory = self.data / task
        reports = directory / "workflow.json.reports"
        reports.mkdir(parents=True)
        item = {"id": "REV-1", "class": "fixture-coverage", "severity": "IMPORTANT",
                "what": what, "where": "worksheet.txt:4"}
        history, records = [], []
        for step, role, event in [("review", "code-reviewer", "finding"),
                                  ("verify-review", "finding-verifier", kind)]:
            record = {"task": task, "version": 4, "workflow": "build-test-review", "step": step,
                      "run": 1, "role": role, "event": event, "commit": commit, "outcome": "fail", **item}
            if event == "answer":
                record["disposition"] = "fixed"
            records.append(record)
            if event not in ("finding", "confirmed"):
                continue
            report = reports / f"{step}#1.abc123"
            verdict = {"verdict": "FAIL", "commit": commit, "feedback": [item]}
            report.write_text(f"```verdict\n{json.dumps(verdict)}\n```\n", encoding="utf-8")
            history.append({"step": step, "run": 1, "valid": True, "outcome": "fail", "commit": commit,
                            "report": str(report), "feedback": [item], "dropped": []})
        log = directory / "retro.jsonl"
        lines = [json.dumps(row).encode() + b"\n" for row in records]
        log.write_bytes(b"".join(lines))
        self.write(directory / "workflow.json", {
            "workflow": "build-test-review", "version": 4, "history": history,
            "definition": {"roles": {"reviewer": "code-reviewer", "verifier": "finding-verifier"},
                           "steps": {"review": {"role": "reviewer", "output": "verdict"},
                                     "verify-review": {"role": "verifier", "output": "verdict", "verifies": ["review"]}}}
        })
        return {"task": task, "source": source, "benign": {"1": hashlib.sha256(lines[0]).hexdigest()}}

    def run_cli(self, *sources, success=True):
        self.write(self.scope, {"sources": sources})
        run = subprocess.run([sys.executable, "-I", "-B", str(self.cli), "--data-root", str(self.data),
                              "--scope", str(self.scope), "--out", str(self.out)],
                             capture_output=True, text=True)
        if success:
            self.assertEqual(run.returncode, 0, "offline extractor did not produce the private queue: " + run.stderr)
            self.assertNotIn(str(self.root), run.stdout + run.stderr)
            return json.loads(self.out.read_text(encoding="utf-8"))
        self.assertNotEqual(run.returncode, 0)
        self.assertNotIn(str(self.root), run.stdout + run.stderr)

    def test_verified_candidate_is_traceable_without_copying_text(self):
        row = self.source()
        # An unlisted directory is neither used for provenance nor searched for overlaps.
        self.source(task="unlisted")
        queue = self.run_cli(row)
        candidate, = queue["candidates"]
        self.assertEqual((candidate["source"], candidate["label"], candidate["commit"]),
                         ("new-source", "verified", SHA))
        for key, step, line in [("finding", "review", 1), ("verification", "verify-review", 2)]:
            evidence = candidate[key]
            self.assertEqual((evidence["step"], evidence["run"], evidence["line"]), (step, 1, line))
            report = self.data / "sample" / f"workflow.json.reports/{step}#1.abc123"
            self.assertEqual(evidence["recording_sha256"], hashlib.sha256(report.read_bytes()).hexdigest())
        self.assertEqual(candidate["finding"]["record_sha256"], row["benign"]["1"])
        self.assertNotIn("omits the last row", self.out.read_text(encoding="utf-8"))
        self.assertEqual(stat.S_IMODE(self.out.stat().st_mode), 0o600)
        self.run_cli(row, success=False)
        self.assertEqual(json.loads(self.out.read_text(encoding="utf-8")), queue)

    def test_corpus_and_cross_source_overlaps_are_not_queued(self):
        queue = self.run_cli(
            self.source("used", "used-source", what="The title uses two spaces."),
            self.source("corpus-copy", "other", what="THE heading  is clipped. ", commit="b" * 40),
            self.source("duplicate-a", "a", what="The month column is narrow.", commit="c" * 40),
            self.source("duplicate-b", "b", what="the month column IS narrow.", commit="d" * 40),
            self.source("related-a", "shared", what="The dates are not aligned.", commit="e" * 40),
            self.source("related-b", "shared", what="The name column is too wide.", commit="f" * 40),
            self.source("run-a", "run-a", what="The worksheet is too tall.", commit="1" * 40),
            self.source("run-b", "run-b", what="The worksheet is too wide.", commit="1" * 40),
        )
        self.assertEqual(queue["candidates"], [])
        self.assertEqual({row["task"]: row["reason"] for row in queue["excluded"]}, {
            "used": "corpus-overlap", "corpus-copy": "corpus-overlap", "duplicate-a": "duplicate-output",
            "duplicate-b": "duplicate-output", "related-a": "shared-provenance", "related-b": "shared-provenance",
            "run-a": "shared-provenance", "run-b": "shared-provenance",
        })

    def test_listed_siblings_count_even_when_not_queued(self):
        only_overlap = self.source("overlap-only", "SHARED", what="The header uses two spaces.",
                                   commit="b" * 40) | {"benign": {}}
        excluded = self.source("excluded", "OTHER", kind="answer", what="The footer has an empty cell.",
                               commit="c" * 40)
        queue = self.run_cli(self.source("first", "shared"), only_overlap, excluded,
                             self.source("second", "other", what="The row labels are clipped.", commit="d" * 40))
        self.assertEqual(queue["candidates"], [])
        self.assertEqual({row["task"]: row["reason"] for row in queue["excluded"]}, {
            "first": "shared-provenance", "second": "shared-provenance", "excluded": "not-verified",
        })

    def test_labels_and_ambiguous_evidence_stay_out_of_queue(self):
        stale = self.source("stale", "stale", what="The worksheet uses a stale title.")
        (self.data / "stale/workflow.json.reports/verify-review#1.abc123").unlink()
        repeated = self.source("repeated", "repeated", what="The worksheet uses two headers.")
        log = self.data / "repeated/retro.jsonl"
        log.write_bytes(log.read_bytes() + log.read_bytes().splitlines(keepends=True)[0])
        changed = self.source("changed", "changed", what="The table uses an empty title.")
        log = self.data / "changed/retro.jsonl"
        log.write_bytes(log.read_bytes().replace(b"empty", b"extra"))
        held = self.source("held", "held", "answer", what="The footer repeats the header.")
        log = self.data / "held/retro.jsonl"
        log.write_bytes(log.read_bytes().replace(b'"disposition": "fixed"', b'"disposition": "holds"'))
        queue = self.run_cli(stale, repeated, changed, held,
                             self.source("inferred", "inferred", "answer", what="The cell lacks a line break."),
                             self.source("unknown", "unknown", "dropped", what="The title is wider than the footer."))
        self.assertEqual(queue["candidates"], [])
        self.assertEqual({row["task"]: (row["label"], row["reason"]) for row in queue["excluded"]}, {
            "stale": ("unknown", "unbound-recording"), "repeated": ("unknown", "ambiguous-finding"),
            "changed": ("unknown", "scope-mismatch"), "held": ("unknown", "disputed"),
            "inferred": ("inferred", "not-verified"), "unknown": ("unknown", "disputed"),
        })

    def test_recording_must_match_the_structured_verdict(self):
        row = self.source()
        report = self.data / "sample/workflow.json.reports/review#1.abc123"
        report.write_bytes(report.read_bytes().replace(b"last row", b"first row"))
        queue = self.run_cli(row)
        self.assertEqual(queue["candidates"], [])
        self.assertEqual(queue["excluded"][0]["reason"], "unbound-recording")

    def test_out_of_scope_content_is_not_queued(self):
        queue = self.run_cli(self.source(what="The worksheet heading contains the word security."))
        self.assertEqual(queue["candidates"], [])
        self.assertEqual(queue["excluded"][0]["reason"], "out-of-scope")

    def test_symlink_inputs_and_checkout_outputs_are_not_used(self):
        row = self.source()
        log = self.data / "sample/retro.jsonl"
        moved = log.rename(self.root / "outside.jsonl")
        log.symlink_to(moved)
        self.run_cli(row, success=False)
        self.assertFalse(self.out.exists())
        log.unlink()
        moved.rename(log)
        (self.root / ".git").mkdir()
        self.run_cli(row, success=False)
        self.assertFalse(self.out.exists())


if __name__ == "__main__":
    unittest.main()
