#!/usr/bin/env python3
"""One opt-in review-loop experiment. No production workflow state or delivery.

Offline: python3 -B tests/parallel_live_test.py
After approval, confirm the current Codex login has quota and no paid fallback:
  FM_PARALLEL_LIVE=1 FM_PARALLEL_SUBSCRIPTION_ONLY=1 \
    python3 -B tests/parallel_live.py --arm-order serial-first /absolute/absent/output

One pair (use parallel-first for a second pair if authorized). The pilot
serial arm is not the production workflow engine. Two fixes per arm, 300s per worker and a $0.75
estimated per-session cutoff (not a billing limit). Workers use macOS Seatbelt for
file isolation, not network isolation. The offline acceptance judge also denies network access.
"""

import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
CASE = ROOT / "tests/live-workflows/review-loop.sh"
ENGINE = ROOT / "bin/fm-workflow"
HANDOFF = ROOT / "bin/fm-role-handoff"
MODEL, THINKING = "openai-codex/gpt-6.2-sol", "medium"
ARM_ORDERS = {"serial-first": ("serial", "parallel"), "parallel-first": ("parallel", "serial")}
ROLES = {"qa": "qa", "code-reviewer": "review", "finding-verifier": "verify-review", "senior-fullstack": "implement"}
BLOCKING = {"IMPORTANT", "BLOCKER"}
SEVERITY = ("PRE-EXISTING", "OPTIONAL", "IMPORTANT", "BLOCKER")
ENV = {"HOME": str(Path.home()), "PATH": os.environ["PATH"], "LANG": "C.UTF-8", "TERM": "dumb",
       "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull, "PYTHONDONTWRITEBYTECODE": "1"}


class PilotError(Exception):
    pass


def require(condition, reason):
    if not condition:
        raise PilotError(reason)


def run(*args, cwd=None, env=ENV, check=True):
    return subprocess.run(args, cwd=cwd, env=env, check=check, text=True, capture_output=True)


def git(repo, *args):
    return run("git", "-C", repo, *args).stdout.strip()


def save(path, data):
    path.write_text(json.dumps(data, indent=2) + "\n")


def fixture(command, *args, cwd=None, env=ENV, check=True):
    return run("/bin/bash", "-c", '. "$1"; shift; ' + command, "_", CASE, *args, cwd=cwd, env=env, check=check)


def identity(repo):
    git(repo, "config", "user.name", "Offline Fixture")
    git(repo, "config", "user.email", "fixture@example.invalid")


def seed_fixture(repo):
    repo.mkdir()
    git(repo, "init", "-q", "-b", "fixture")
    identity(repo)
    env = dict(ENV, GIT_AUTHOR_DATE="2026-01-01T00:00:00Z", GIT_COMMITTER_DATE="2026-01-01T00:00:00Z")
    fixture("case_setup && git add -A && git commit -qm 'Existing review-loop fixture'", cwd=repo, env=env)
    base = git(repo, "rev-parse", "HEAD")
    with (repo / "store.py").open("a") as out:
        out.write('\n\ndef rename_user(user_id, new_name):\n    USERS[user_id]["name"] = new_name\n    return dict(USERS[user_id])\n')
    (repo / "tests/test_rename.py").write_text('''import unittest
import store


class Rename(unittest.TestCase):
    def test_renamed_user_name(self):
        previous = store.get_user(1)["name"]
        self.addCleanup(store.USERS[1].__setitem__, "name", previous)
        self.assertEqual(store.rename_user(1, "alicia")["name"], "alicia")
''')
    git(repo, "add", "-A")
    run("git", "-C", repo, "commit", "-qm", "Seed rename implementation and nominal test", env=env)
    return base, git(repo, "rev-parse", "HEAD")


def prepare_roles(common, skill_source):
    handoffs = {}
    copy = common / "firstmate/fm-roles-lib.sh"
    copy.parent.mkdir(parents=True)
    shutil.copyfile(ROOT / "firstmate/fm-roles-lib.sh", copy)
    env = dict(ENV, FM_CONFIG_ROOT=str(common), FM_SKILLS_ROOT=str(common / "skills"))
    for role in ROLES:
        target = common / "roles" / role / "ROLE.md"
        target.parent.mkdir(parents=True)
        shutil.copyfile(ROOT / "roles" / role / "ROLE.md", target)
        if skill_source is not None:
            for name in run(HANDOFF, "--skills", role).stdout.splitlines():
                dest = common / "skills" / name
                require((skill_source / name / "SKILL.md").is_file(), f"missing installed skill: {name}")
                if not dest.exists():
                    shutil.copytree(skill_source / name, dest)
        handoffs[role] = run(HANDOFF, role, env=env).stdout
    return handoffs


def inspect(repo, expected):
    require(git(repo, "rev-parse", "HEAD") == expected, "stale head or unexpected Git mutation")
    require(not git(repo, "status", "--porcelain=v1", "--untracked-files=all", "--ignore-submodules=none", "--ignored"),
            "fixture copy is not clean")
    require(not git(repo, "remote"), "fixture copy has a remote")


def parsed(step, role, head, repo):
    report = step / "final.txt"
    require(report.is_file(), f"{role} produced no report")
    kind = "result" if role == "senior-fullstack" else "verdict"
    result = json.loads(run(ENGINE, kind, report, check=False).stdout)
    save(step / "parsed.json", result)
    require(result["valid"], f"{role} report malformed: {result['problems']}")
    if kind == "verdict":
        inspect(repo, head)
        require(result["commit"] == head, f"{role} reported a stale head")
        require(result["verdict"] in ("PASS", "FAIL"), f"{role} returned {result['verdict']}")
    return result


def feedback(n, head, qa, review, verified):
    if review is not None and review["verdict"] == "FAIL":
        require(verified is not None, "no verifier for failed review")
        raw = {item["id"]: item for item in review["feedback"]}
        require(Counter(raw.keys()) == Counter(item["id"] for item in verified["feedback"] + verified["dropped"]),
                "verifier coverage mismatch")
        require(all(SEVERITY.index(item["severity"]) <= SEVERITY.index(raw[item["id"]]["severity"])
                    for item in verified["feedback"]), "verifier raised a severity")
    items = [dict(item, source=f"{source}#{n}", original_id=item["id"], id=f"{source}#{n}/{item['id']}", commit=head)
             for source, record in (("qa", qa), ("verify-review", verified)) if record is not None
             for item in record["feedback"]]
    return {"head": head, "actionable": [item for item in items if item["severity"] in BLOCKING],
            "nonblocking": [item for item in items if item["severity"] not in BLOCKING],
            "disagreements": [dict(item, source=f"review#{n}", commit=head) for item in verified["dropped"]] if verified else []}


def run_pair(out, launch, skill_source=None, *, arm_order="serial-first"):
    order = ARM_ORDERS[arm_order]
    out = out.resolve()
    require(out != ROOT and ROOT not in out.parents and not out.exists(), "output must be an absent directory outside checkout")
    out.mkdir(mode=0o700)
    seed, common = out / "seed", out / "visible"
    base, initial = seed_fixture(seed)
    handoffs = prepare_roles(common, skill_source)
    task = fixture('printf "%s" "$CASE_TASK"').stdout

    def arm(name):
        start = time.monotonic_ns()
        dest = out / name
        dest.mkdir()
        source, head = seed, initial
        inspect(source, head)
        reports, rounds, metrics = {}, [], []
        for n in range(1, 4):  # Initial validation and at most two fixes.
            def step(role, items=None):
                where = dest / f"{n}-{role}"
                where.mkdir()
                repo = where / "repo"
                git(source, "clone", "-q", "--no-hardlinks", source, repo)
                git(repo, "remote", "remove", "origin")
                inspect(repo, head)
                if role == "senior-fullstack":
                    identity(repo)
                kit = where / "kit"
                if role == "qa":
                    kit.mkdir()
                    fixture('case_kit_setup "$1"', kit)
                extra = fixture('case_extra "$@"', ROLES[role], role, str(n), kit, repo, where).stdout
                prior = reports.get(role)
                instruction = {
                    "qa": "Run the acceptance kit and project tests. Refer to the kit only by that name, not its path.",
                    "code-reviewer": "Review the diff independently; do not run the QA kit.",
                    "finding-verifier": "Try to disprove each handed review finding directly; no helpers. Account for each original ID with evidence; if any cannot be resolved, report BLOCKED. Include the failing observation or trace in each confirmed item's what.",
                    "senior-fullstack": "Fix only the handed packet, commit your fix on this fixture branch, and answer each qualified id exactly once. Set base to the handed head. Do not publish.",
                }[role]
                earlier = (f"Revalidation: delta {prior['commit']}..{head}; first address previously seen findings with evidence:\n"
                           f"{json.dumps(prior['feedback'])}\n") if prior and role != "senior-fullstack" else ""
                handed = f"- feedback:\n```json\n{json.dumps(items)}\n```\n" if items is not None else ""
                (where / "prompt.md").write_text(
                    f"{task}\n\n{handoffs[role]}\n"
                    f"Fixture starting HEAD: {head}. Change: {base}..{head}. Report the full judged SHA.\n"
                    "Verify your isolated clean fixture root first. No remote, installs, peer data or publication. "
                    "Only the implementer may edit the fixture. The scope is a toy in-memory store (medium risk, no separate security gate).\n"
                    f"{instruction}\n{extra}{earlier}{handed}")
                began = time.monotonic_ns()
                usage = launch(role, repo, where, common)
                event = dict(usage, role=role, head=head, start_ns=began, end_ns=time.monotonic_ns())
                save(where / "measurement.json", event)
                result = parsed(where, role, head, repo)
                return result, event, repo

            def review_chain():
                review, r_event, _ = step("code-reviewer")
                verify = step("finding-verifier", review["feedback"]) if review["verdict"] == "FAIL" else None
                return review, r_event, verify

            if name == "parallel":
                with ThreadPoolExecutor(max_workers=2) as pool:
                    qa_job = pool.submit(step, "qa")
                    review_job = pool.submit(review_chain)
                    qa, q_event, _ = qa_job.result()
                    review, r_event, verify = review_job.result()
            else:
                qa, q_event, _ = step("qa")
                review, r_event, verify = review_chain() if qa["verdict"] == "PASS" else (None, None, None)
            overlap = bool(r_event and max(q_event["start_ns"], r_event["start_ns"]) < min(q_event["end_ns"], r_event["end_ns"]))
            require(overlap == (name == "parallel"), f"unexpected QA/review timing in {name} round {n}")
            verified = verify[0] if verify else None
            packet = feedback(n, head, qa, review, verified)
            save(dest / f"{n}-packet.json", packet)
            rounds.append({"head": head, "overlap": overlap})
            metrics.extend(event for event in (q_event, r_event, verify[1] if verify else None) if event)
            if not packet["actionable"]:
                judge(source, dest)
                return {"label": f"pilot {name}", "rounds": rounds, "fixes": n - 1, "quality": "pass",
                        "final_head": head, "workers": len(metrics),
                        "elapsed_s": (time.monotonic_ns() - start) / 1e9,
                        "tokens": sum(row["tokens"] for row in metrics), "usd": sum(row["usd"] for row in metrics)}
            require(n < 3, f"{name} exceeded two fix commits")
            result, event, new_repo = step("senior-fullstack", packet["actionable"])
            metrics.append(event)
            require(result["status"] == "done" and result["base"] == head and result["commit"] != head,
                    f"{name} fix did not report a new head based on {head}")
            ids = {item["id"] for item in packet["actionable"]}
            require(ids == {answer["id"] for answer in result["answers"]}, "answer coverage mismatch")
            inspect(new_repo, result["commit"])
            git(new_repo, "merge-base", "--is-ancestor", head, result["commit"])
            reports.update((role, record) for role, record in
                           (("qa", qa), ("code-reviewer", review), ("finding-verifier", verified)) if record)
            source, head = new_repo, result["commit"]

    summary = {"base": base, "seed": initial, "arm_order": list(order)}
    for name in order:
        summary[name] = arm(name)
    save(out / "summary.json", summary)
    return summary


SANDBOX = '''(version 1) (allow default)
(deny file-read* (subpath (param "ROOT")) (subpath (param "PILOT")) (subpath (param "FM")) (subpath (param "POOL")))
(allow file-read* (subpath (param "OWN")) (subpath (param "COMMON")))
(deny file-write*) (allow file-write* (subpath (param "OWN")) (literal "/dev/null"))'''


def sandbox(step, common, repo, read_only):
    paths = {"ROOT": ROOT, "PILOT": common.parent, "FM": Path.home() / ".firstmate", "POOL": Path.home() / ".treehouse",
             "OWN": step, "COMMON": common, "REPO": repo}
    profile = SANDBOX + ('\n(deny file-write* (subpath (param "REPO")))' if read_only else "")
    return ["/usr/bin/sandbox-exec", *[f"-D{k}={v.resolve()}" for k, v in paths.items()], "-p", profile]


JUDGE_PROFILE = '''(version 1) (allow default)
(deny network*)
(deny file-read*) (allow file-read-metadata)
; Stock macOS Python needs read-only entropy to initialize hash randomization.
(allow file-read*
    (literal "/")
    (subpath "/System") (subpath "/usr/lib") (subpath "/usr/share") (subpath "/bin")
    (literal "/dev/null") (literal "/dev/urandom")
    (literal (param "PYTHON")) (subpath (param "PYTHON_BASE"))
    (literal (param "CASE")) (subpath (param "REPO")) (subpath (param "KIT"))
    (subpath (param "SCRATCH")))
(deny file-write*) (allow file-write* (subpath (param "SCRATCH")) (literal "/dev/null"))'''


def judge(repo, dest):
    seatbelt, shell, timeout = "/usr/bin/sandbox-exec", "/bin/dash", shutil.which("timeout")
    require(sys.platform == "darwin" and shutil.which(seatbelt) and shutil.which(shell) and timeout,
            "judge isolation requires macOS sandbox-exec, dash and timeout")
    directory = Path(tempfile.mkdtemp(prefix="judge-", dir=dest.resolve()))
    kit, scratch = directory / "kit", directory / "scratch"
    kit.mkdir()
    scratch.mkdir(mode=0o700)
    fixture('case_kit_setup "$1"', kit)
    paths = {"PYTHON": Path(sys.executable), "PYTHON_BASE": Path(sys.base_prefix),
             "CASE": CASE, "REPO": repo, "KIT": kit, "SCRATCH": scratch}
    paths = {name: path.resolve() for name, path in paths.items()}
    # Distinguish the checker’s failure from sandbox-exec's sysexits errors.
    command = '''
interpreter=$1; shift
python3() { "$interpreter" -B -S "$@"; }
python3 -c 'pass' || exit 70
. "$1" || exit 70
if case_hidden "$2" "$3"; then exit 0; else exit 10; fi
'''
    # macOS bash 3.2 can create heredoc files outside TMPDIR; dash uses a pipe.
    args = [timeout, "--kill-after=2s", "30s", seatbelt, *[f"-D{k}={v}" for k, v in paths.items()],
            "-p", JUDGE_PROFILE, shell, "-c", command, "_",
            paths["PYTHON"], paths["CASE"], paths["REPO"], paths["KIT"]]
    env = {"HOME": str(scratch), "TMPDIR": str(scratch), "RUN": str(scratch), "PATH": "/usr/bin:/bin", "LANG": "C"}
    with (directory / "judge.stderr").open("w") as stderr:
        result = subprocess.run(args, cwd=paths["REPO"], env=env, stdin=subprocess.DEVNULL,
                                stdout=subprocess.DEVNULL, stderr=stderr)
    require(result.returncode != 10, f"hidden acceptance failed; see {directory}")
    require(result.returncode == 0, f"judge isolation failed (exit {result.returncode}); see {directory}")
    return directory


def live_worker(role, repo, step, common):
    temp, session = step / "tmp", step / "session"
    temp.mkdir()
    session.mkdir()
    tools = "read,grep,glob,bash" + (",edit,write" if role == "senior-fullstack" else "")
    args = ["timeout", "--kill-after=10s", "300s", *sandbox(step, common, repo, role != "senior-fullstack"),
            "omp", "-p", "--model", MODEL, "--thinking", THINKING, "--offline", "--no-tools", "--tools", tools,
            "--no-extensions", "--no-skills", "--no-rules", "--no-context-files", "--no-lsp", "--no-pty", "--no-title",
            "--system-prompt", "Use only the named fixture inputs and working directory. No shell network, installs, forge or endpoint commands.",
            "--session-dir", session, "--max-cost", "0.75", "--auto-approve", "--cwd", repo, f"@{step / 'prompt.md'}"]
    with (step / "stdout").open("w") as stdout, (step / "stderr").open("w") as stderr:
        status = subprocess.run(args, cwd=repo, env=dict(ENV, TMPDIR=str(temp), OMP_SKIP_SETUP="1"), stdout=stdout, stderr=stderr).returncode
    require(status == 0, f"{role} exited {status}; see {step / 'stderr'}")
    run("/bin/bash", "-c", '. "$1"; . "$2"; parse_worker "$3" "$4" "$5"', "_", ROOT / "tests/live-lib/session.sh",
        ROOT / "tests/live-lib/harness.sh", "omp:" + MODEL, session, step)
    require((step / "models.txt").read_text() == f"omp\t{MODEL}\n", f"{role} model not verified as {MODEL}")
    tokens = 0
    for path in session.glob("*.jsonl"):
        with path.open() as stream:
            for line in stream:
                msg = json.loads(line).get("message") or {}
                if msg.get("role") == "assistant":
                    tokens += (msg.get("usage") or {}).get("totalTokens") or 0
    require(tokens > 0, f"{role} produced no token usage evidence")
    return {"tokens": tokens, "usd": float((step / "cost.txt").read_text())}


def main():
    if os.environ.get("FM_PARALLEL_LIVE") != "1":
        print("SKIP - live parallel pilot requires FM_PARALLEL_LIVE=1 and existing subscription-only quota")
        return 0
    require(os.environ.get("FM_PARALLEL_SUBSCRIPTION_ONLY") == "1",
            "confirm existing Codex subscription quota and no paid fallback with FM_PARALLEL_SUBSCRIPTION_ONLY=1")
    missing = [tool for tool in ("omp", "jq", "git", "timeout", "/bin/dash", "/usr/bin/sandbox-exec") if not shutil.which(tool)]
    if sys.platform != "darwin" or missing:
        print(f"SKIP - live parallel pilot needs macOS sandbox-exec and local tools; missing: {', '.join(missing)}")
        return 0
    parser = argparse.ArgumentParser(description="Run one opt-in QA/review pilot pair")
    parser.add_argument("--arm-order", choices=ARM_ORDERS, default="serial-first")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    require(args.output.is_absolute(), "supply an absolute absent output path outside checkout")
    sys.dont_write_bytecode = True
    from parallel_live_test import selftest
    selftest()
    summary = run_pair(args.output, live_worker, Path.home() / ".agents/skills", arm_order=args.arm_order)
    print(json.dumps(summary, indent=2))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (PilotError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"FAIL - parallel pilot: {error}")
