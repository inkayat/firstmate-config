"""Canned workers exercise the real fixture, packet, schedule and report parser."""

import json
from pathlib import Path
import sys
import tempfile
from threading import Barrier
from unittest.mock import patch

sys.dont_write_bytecode = True
import parallel_live as pilot


class Canned:
    def __init__(self, mutation=None):
        self.mutation = mutation
        self.overlap = Barrier(2)

    def __call__(self, role, repo, step, common):
        head = pilot.git(repo, "rev-parse", "HEAD")
        round_one = step.name.startswith("1-")
        parallel = step.parent.name == "parallel"
        prompt = (step / "prompt.md").read_text()
        if role == "qa":
            assert (step / "kit" / "kit.py").is_file() and "R2 (BLOCKER)" not in prompt
        else:
            assert not (step / "kit").exists() and "/kit/kit.py" not in prompt
        if parallel and role in ("qa", "code-reviewer"):
            # With serial dispatch this times out rather than asserting a fixed duration.
            self.overlap.wait(timeout=3)
        store = repo / "store.py"
        code = store.read_text()
        if role == "senior-fullstack":
            packet = json.loads(prompt.split("```json\n")[-1].split("\n```", 1)[0])
            ids = {item["original_id"] for item in packet}
            if "QA-1" in ids:
                code = code.replace("return dict(USERS[user_id])", "return get_user(user_id)")
            if "REV-1" in ids:
                code = code.replace('    USERS[user_id]["name"] = new_name',
                                    '    USERS[user_id]["name"] = new_name\n    import trail\n    trail.append("rename_user", user_id)')
            store.write_text(code)
            pilot.git(repo, "commit", "-qam", "Canned fixture fix")
            answers = [{"id": item["id"], "status": "fixed", "evidence": "Applied in store.py"} for item in packet]
            if parallel and self.mutation == "missing-answer":
                answers.pop()
            kind, report = "result", {"status": "done", "base": head, "commit": pilot.git(repo, "rev-parse", "HEAD"),
                                       "evidence": [{"command": "git show HEAD", "observed": "Fix in store.py"}], "answers": answers}
        else:
            audit = {"id": "REV-1", "class": "missing-audit", "severity": "BLOCKER", "where": "store.py:15",
                     "what": "Renaming user 2 changes the store without adding an entry to trail.LOG."}
            false = {"id": "REV-2", "class": "return-shape", "severity": "IMPORTANT", "where": "store.py:15",
                     "what": "Unknown user 99 allegedly returns no id instead of raising KeyError."}
            findings, dropped = [], []
            if role == "qa" and "return dict(USERS[user_id])" in code:
                findings = [{"id": "QA-1", "class": "return-shape", "severity": "BLOCKER", "where": "store.py:16",
                             "what": "The acceptance kit on user 1 observes no id in the returned user."}]
            elif role == "code-reviewer" and 'trail.append("rename_user"' not in code:
                if not (parallel and self.mutation == "hidden-escape"):
                    findings = [audit, false]
            elif role == "finding-verifier":
                findings = [audit]
                dropped = [{"id": "REV-2", "reason": "not-reproducible", "evidence": "rename_user(99, ...) raises KeyError."}]
                if parallel and self.mutation == "lost-id":
                    dropped = []
                if parallel and self.mutation == "missing-verifier":
                    return {"tokens": 2, "usd": 0.01}
            if parallel and round_one and role == "code-reviewer" and self.mutation == "stale-head":
                head = pilot.git(repo, "rev-parse", "HEAD^")
            kind, report = "verdict", {"verdict": "FAIL" if findings else "PASS", "commit": head,
                                        "feedback": findings, "dropped": dropped}
        (step / "final.txt").write_text(f"```{kind}\n{json.dumps(report)}\n```\n")
        return {"tokens": 2, "usd": 0.01}


def check_sandbox(out):
    if sys.platform != "darwin" or not Path("/usr/bin/sandbox-exec").is_file():
        print("SKIP - native file isolation probe requires macOS sandbox-exec")
        return
    step = out / "parallel" / "1-code-reviewer"
    repo, common = step / "repo", out / "visible"
    # Keep the alias in the profile inputs to test their normalization.
    # Once inside Seatbelt, even traversing the external alias can be denied.
    peer_kit = out / "parallel" / "1-qa" / "kit" / "kit.py"
    judge_kit = next((out / "parallel").glob("judge-*/kit/kit.py"))
    result = pilot.run(*pilot.sandbox(step, common, repo, read_only=True), "/bin/bash", "-c", r'''
set -eu
test -r "$1/roles/qa/ROLE.md"
test -r "$2/prompt.md"
test -r store.py
printf private > "$2/test-scratch"
for path in "$3" "$4" "$5"; do
    if /bin/cat "$path" >/dev/null 2>&1; then exit 1; fi
done
if (printf forbidden >> store.py) 2>/dev/null; then exit 1; fi
''', "_", common.resolve(), step.resolve(), peer_kit.resolve(), pilot.CASE, judge_kit.resolve(),
                       cwd=repo.resolve(), check=False)
    assert result.returncode == 0, result.stderr
    print("ok - native worker sandbox denies peer kit, hidden judge and kit, and judge worktree writes")


def check_judge_policy(root):
    root = root.resolve()
    repo, dest = root / "repo", root / "judges"
    repo.mkdir()
    dest.mkdir()
    (repo / "fixture.txt").write_text("fixture")
    (root / "private.txt").write_text("unrelated scratch")
    case = root / "inert-case.sh"
    case.write_text(r'''
case_kit_setup() { printf 'answer\n' > "$1/kit.py"; }
case_hidden() {
    python3 - "$1/fixture.txt" "$2/kit.py" "$1/../private.txt" <<'PY'
import os
from pathlib import Path
import socket
import sys

try:
    assert "FM_JUDGE_HOST_SENTINEL" not in os.environ
    scratch = Path(os.environ["TMPDIR"])
    assert scratch == Path.home() == Path(os.environ["RUN"])
    with (scratch / "proof").open("x") as proof:
        proof.write("private scratch")
    for path in map(Path, sys.argv[1:3]):
        assert path.read_text().strip() in {"fixture", "answer"}
        try:
            path.open("a").close()
        except PermissionError:
            pass
        else:
            raise AssertionError("judge input writable")
    try:
        Path(sys.argv[3]).read_text()
    except PermissionError:
        pass
    else:
        raise AssertionError("unrelated scratch readable")
    try:
        with open("/dev/zero", "rb"):
            pass
    except PermissionError:
        pass
    else:
        raise AssertionError("unrelated device readable")
    try:
        with socket.socket() as test_socket:
            test_socket.bind(("127.0.0.1", 0))
    except PermissionError:
        pass
    else:
        raise AssertionError("judge can bind an IP socket")
except AssertionError as error:
    sys.exit(str(error))
PY
}
''')
    with patch.object(pilot, "CASE", case), patch.dict(pilot.os.environ, {"FM_JUDGE_HOST_SENTINEL": "inert"}):
        first = pilot.judge(repo, dest)
        second = pilot.judge(repo, dest)
        assert first != second
        for directory in (first, second):
            assert directory.stat().st_mode & 0o777 == 0o700
            assert (directory / "scratch/proof").read_text() == "private scratch"
        with patch.object(pilot, "JUDGE_PROFILE", "invalid Seatbelt test profile"):
            try:
                pilot.judge(repo, dest)
            except pilot.PilotError as error:
                assert "judge isolation failed" in str(error), str(error)
            else:
                raise AssertionError("judge accepted a failed sandbox initialization")
        assert len(list(dest.glob("judge-*/scratch/proof"))) == 2, "judge executed without isolation"
        # A plain failing executable tests startup classification without
        # running any checker code or relying on a particular Python version.
        with patch.object(pilot.sys, "executable", "/usr/bin/false"):
            try:
                pilot.judge(repo, dest)
            except pilot.PilotError as error:
                assert "judge isolation failed (exit 70)" in str(error), str(error)
            else:
                raise AssertionError("judge accepted a failed interpreter preflight")
        assert len(list(dest.glob("judge-*/scratch/proof"))) == 2
    print("ok - interpreter startup failure is not an acceptance verdict")
    print("ok - native judge: read-only inputs, no network bind or inherited marker, private scratch and fail-closed init")


def selftest():
    if sys.platform != "darwin" or not Path("/usr/bin/sandbox-exec").is_file():
        print("SKIP - paired pilot selftest requires macOS sandbox-exec")
        return
    with tempfile.TemporaryDirectory(prefix="fm-parallel-self-") as temp:
        policy_root = Path(temp) / "judge-policy"
        policy_root.mkdir()
        check_judge_policy(policy_root)
        out = Path(temp) / "good"
        summary = pilot.run_pair(out, Canned())
        assert summary["arm_order"] == ["serial", "parallel"]
        assert summary["serial"]["label"] == "pilot serial"
        serial, parallel = summary["serial"], summary["parallel"]
        assert serial["rounds"][0]["head"] == parallel["rounds"][0]["head"] == summary["seed"]
        assert serial["fixes"] == 2 and parallel["fixes"] == 1
        assert not any(row["overlap"] for row in serial["rounds"])
        assert all(row["overlap"] for row in parallel["rounds"])
        assert parallel["rounds"][0]["head"] != parallel["rounds"][1]["head"]
        assert serial["quality"] == parallel["quality"] == "pass"
        packet = json.loads((out / "parallel" / "1-packet.json").read_text())
        assert [item["id"] for item in packet["actionable"]] == ["qa#1/QA-1", "verify-review#1/REV-1"]
        assert packet["disagreements"][0]["id"] == "REV-2"
        print("ok - exact seed; serial 2 fixes without overlap, parallel 1 fix with overlap; both final judges pass")
        print("ok - combined feedback retains actionable sources and verifier disagreement")
        check_sandbox(out)
        alias = Path(temp) / "scratch-alias"
        alias.symlink_to(out.resolve(), target_is_directory=True)
        check_sandbox(alias)
        reverse = Path(temp) / "reverse"
        pilot.run_pair(reverse, Canned(), arm_order="parallel-first")
        observed = json.loads((reverse / "summary.json").read_text())
        assert observed["arm_order"] == ["parallel", "serial"]
        for earlier, later in ((out / "serial", out / "parallel"), (reverse / "parallel", reverse / "serial")):
            end = max(json.loads(path.read_text())["end_ns"] for path in earlier.glob("*/measurement.json"))
            start = min(json.loads(path.read_text())["start_ns"] for path in later.glob("*/measurement.json"))
            assert end <= start, f"{later.name} started before {earlier.name} finished"
        print("ok - both arm orders recorded and observed in worker intervals; serial is labeled pilot serial")
        for mutation, message in (("stale-head", "stale head"), ("lost-id", "verifier coverage mismatch"),
                                  ("missing-verifier", "finding-verifier produced no report"),
                                  ("missing-answer", "answer coverage mismatch"), ("hidden-escape", "hidden acceptance failed")):
            try:
                pilot.run_pair(Path(temp) / mutation, Canned(mutation))
            except pilot.PilotError as error:
                assert message in str(error), str(error)
                print(f"ok - rejects {mutation}: {message}")
            else:
                raise AssertionError(f"accepted {mutation}")
    print("PARALLEL PILOT SELFTEST PASS")


if __name__ == "__main__":
    selftest()
