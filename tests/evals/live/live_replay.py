"""Run one paired QA replay on a synthetic case, with no model or historical inputs."""

import argparse
import json
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[3]
WORKFLOW = ROOT / "bin" / "fm-workflow"
SCORER = ROOT / "bin" / "fm-retro"
CASE = "worksheet-total"


def command(*args):
    # Ignore ambient workflow overrides, Git discovery settings and shell startup hooks.
    env = {"PATH": os.environ.get("PATH", os.defpath), "HOME": os.devnull, "LC_ALL": "C",
           "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull,
           "GIT_DISCOVERY_ACROSS_FILESYSTEM": "1"}
    return subprocess.run(args, cwd=ROOT, env=env, encoding="utf-8", capture_output=True)


def claim_output(requested: Path) -> Path:
    if not requested.is_absolute():
        raise ValueError("--out must be an absolute path")
    parent = requested.parent.resolve(strict=True)
    if parent == ROOT or ROOT in parent.parents:
        raise ValueError("--out must be outside the checkout")
    probe = command("git", "-C", parent, "rev-parse", "--git-dir")
    if probe.returncode == 0:
        raise ValueError("--out must be outside any Git repository")
    if not probe.stderr.startswith("fatal: not a git repository (or any of the parent directories):"):
        raise ValueError(f"cannot verify --out is outside Git: {probe.stderr.strip()}")
    out = parent / requested.name
    try:
        out.mkdir(mode=0o700)
    except FileExistsError:
        raise ValueError(f"--out already exists: {out}") from None
    return out


def stub_qa(_prompt: str, arm: str) -> str:
    """Return a canned final QA report; neither arm interprets the prompt."""
    feedback = []
    if arm == "treatment":
        feedback.append({"id": "QA-1", "severity": "IMPORTANT", "where": "worksheet.txt:4",
                         "what": "The worksheet total omits the final data row."})
    verdict = {"verdict": "FAIL" if feedback else "PASS", "feedback": feedback}
    return f"```verdict\n{json.dumps(verdict)}\n```\n"


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")


def replay(out):
    definition = command(WORKFLOW, "show", "plan-build-test-review")
    if definition.returncode:
        raise ValueError(f"cannot read the QA step: {definition.stderr.strip()}")
    instruction = json.loads(definition.stdout)["steps"]["qa"]["instruction"]
    prompt = f"{instruction}\n\nTask: Check the worksheet totals.\nChange: synthetic-base..synthetic-anchor\n"

    private = out / "private"
    cases = private / "cases"
    case = cases / CASE
    case.mkdir(parents=True)
    write_json(case / "case.json", {"id": CASE, "set": "test", "origin": "synthetic",
                                   "key": "The worksheet total omits the final data row.",
                                   "keywords": ["total", "final data row"],
                                   "where": r"^worksheet\.txt:4$"})
    (private / "prompt.md").write_text(prompt, encoding="utf-8")

    arms = {}
    for arm in ("control", "treatment"):
        outputs = private / arm / "rep-1" / "outputs"
        outputs.mkdir(parents=True)
        report = outputs.parent / "verdict.md"
        report.write_text(stub_qa(prompt, arm), encoding="utf-8")
        parsed = command(WORKFLOW, "verdict", report)
        verdict = json.loads(parsed.stdout)
        if verdict["valid"] is not True or verdict["verdict"] not in ("PASS", "FAIL"):
            raise ValueError(f"{arm}: unusable QA verdict: {verdict['problems']}")
        findings = verdict["feedback"]
        write_json(outputs / f"{CASE}.json", {"raw": findings, "verified": findings,
                                              "final": findings, "recheck": []})
        scored = command(SCORER, "eval", "replay", cases, outputs)
        if scored.returncode:
            raise ValueError(f"{arm}: scorer failed: {scored.stderr.strip()}")
        arms[arm] = {"verdict": verdict["verdict"], "score": scored.stdout}

    write_json(out / "summary.json", {"mode": "offline-stub", "case": CASE, "arms": arms})
    print(f"OFFLINE STUB: {CASE} (plumbing only)")
    for arm, result in arms.items():
        print(f"{arm} ({result['verdict']}):\n{result['score']}", end="")
    print(f"Summary: {out / 'summary.json'}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    commands = parser.add_subparsers(dest="command", required=True)
    run = commands.add_parser("run", allow_abbrev=False)
    run.add_argument("--out", type=Path, required=True, help="absent absolute run directory outside Git")
    args = parser.parse_args()
    try:
        replay(claim_output(args.out))
    except (OSError, ValueError) as error:
        parser.exit(1, f"offline replay: {error}\n")


if __name__ == "__main__":
    main()
