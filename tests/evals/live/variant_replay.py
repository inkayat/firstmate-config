"""Compare two role/skill variants against one pinned local fixture using offline stubs."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True  # A run must not write into the checkout.
from live_replay import SCORER, WORKFLOW, claim_output, command, write_json

ARMS = ("control", "treatment")
MAX_REPEAT = 10
CANARY = "Offline stub: report worksheet total."
SAFE_COMPONENT = re.compile(r"[A-Za-z0-9._+@ ,=-]+")


class Refusal(Exception):
    """A diagnostic safe to print without local inputs or subprocess output."""


class Parser(argparse.ArgumentParser):
    def error(self, _message):
        # argparse can echo entire option values; they may be private.
        self.exit(2, "variant replay: invalid arguments (see --help)\n")


def open_input(path):
    """Open a local regular file without following symlinks in any component."""
    path = path.absolute()
    if len(path.parts) < 2 or ".." in path.parts:
        raise OSError("unsafe input path")
    flags = os.O_DIRECTORY | os.O_NOFOLLOW
    parent = os.open(path.anchor, flags)
    try:
        for part in path.parts[1:-1]:
            child = os.open(part, flags, dir_fd=parent)
            os.close(parent)
            parent = child
        fd = os.open(path.name, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=parent)
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            os.close(fd)
            raise OSError("not a regular input file")
        return os.fdopen(fd, "rb")
    finally:
        os.close(parent)


def read_text(path):
    with open_input(path) as file:
        limit = 1024 * 1024
        data = file.read(limit + 1)
    if len(data) > limit or b"\x00" in data:
        raise ValueError("unsupported text input")
    return data.decode("utf-8")


def read_case(path):
    try:
        case = json.loads(read_text(path))
    except (OSError, ValueError, RecursionError):
        raise Refusal("invalid case file") from None
    sha = case.get("first_reviewed") if isinstance(case, dict) else None
    if not isinstance(sha, str) or not re.fullmatch(r"[0-9a-f]{40}", sha):
        raise Refusal("case needs a full first-reviewed commit SHA")
    case_id, split = case.get("id"), case.get("set")
    keywords, where = case.get("keywords", []), case.get("where", "")
    if (not isinstance(case_id, str) or not case_id.strip() or split not in ("test", "tuning", "control")
            or not isinstance(keywords, list) or not all(isinstance(k, str) and k.strip() for k in keywords)
            or (split != "control" and len(keywords) < 2) or not isinstance(where, str)):
        raise Refusal("invalid case scoring fields")
    # The scorer may print the fixture ID (e.g. LOST), so it gets a fixed alias.
    return case_id, sha, {"id": "case", "set": split, "keywords": keywords, "where": where}


def read_variant(role, skills):
    try:
        if role.name != "ROLE.md":
            raise ValueError("role filename")
        return {"role": read_text(role), "skills": [read_text(skill) for skill in skills]}
    except (OSError, ValueError):
        raise Refusal("invalid variant input: supply a ROLE.md and regular UTF-8 skill files") from None


def materialize(bundle, sha, fixture):
    # A config-free object database: no source repo hooks, remotes, alternates or filters.
    env = {"PATH": os.environ.get("PATH", os.defpath), "HOME": os.devnull, "LC_ALL": "C",
           "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull, "GIT_ALLOW_PROTOCOL": "",
           "GIT_NO_LAZY_FETCH": "1", "GIT_NO_REPLACE_OBJECTS": "1"}
    with tempfile.TemporaryDirectory(dir=fixture.parent) as objects:
        git = ["git", "--git-dir", objects]

        def run(*args, stdin=None):
            return subprocess.run([*git, *args], env=env, stdin=stdin, capture_output=True)

        if run("init", "--bare", "--quiet", "--template=", "--object-format=sha1").returncode:
            raise Refusal("could not initialize isolated Git storage")
        with open_input(bundle) as source:
            imported = run("bundle", "unbundle", "/dev/fd/0", stdin=source)
        if imported.returncode:
            raise Refusal("cannot verify the local bundle; use a self-contained SHA-1 Git bundle")
        kind = run("cat-file", "-t", sha)
        if kind.returncode or kind.stdout != b"commit\n":
            raise Refusal("bundle does not contain the exact first-reviewed commit")
        listing = run("ls-tree", "-r", "-t", "-z", "--full-tree", sha)
        if listing.returncode:
            raise Refusal("cannot read the first-reviewed Git tree")
        fixture.mkdir()
        with subprocess.Popen([*git, "cat-file", "--batch"], env=env, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as reader:
            try:
                for entry in listing.stdout.split(b"\0")[:-1]:
                    attrs, name = entry.split(b"\t", 1)
                    mode, kind, oid = attrs.split()
                    parts = name.decode("ascii").split("/")
                    if any(not SAFE_COMPONENT.fullmatch(p) or p.lower() == ".git" or p.endswith((".", " "))
                           for p in parts):
                        raise Refusal("unsafe tree entry: unsupported path")
                    target = fixture.joinpath(*parts)
                    if (mode, kind) == (b"040000", b"tree"):
                        target.mkdir()
                    elif mode in (b"100644", b"100755") and kind == b"blob":
                        write_blob(reader, oid, target)
                    else:
                        raise Refusal("unsafe tree entry: only ordinary files and directories are admitted")
            except (OSError, ValueError) as error:
                raise Refusal("cannot materialize the first-reviewed tree safely") from error
            finally:
                reader.stdin.close()
            if reader.wait() != 0:
                raise Refusal("cannot read first-reviewed Git blobs")


def write_blob(reader, oid, target):
    reader.stdin.write(oid + b"\n")
    reader.stdin.flush()
    header = reader.stdout.readline().split()
    if header[:2] != [oid, b"blob"] or len(header) != 3:
        raise Refusal("missing blob in the first-reviewed Git tree")
    remaining = int(header[2])
    with target.open("xb") as file:
        while remaining:
            chunk = reader.stdout.read(min(remaining, 64 * 1024))
            if not chunk:
                raise Refusal("incomplete blob in the first-reviewed Git tree")
            file.write(chunk)
            remaining -= len(chunk)
    if reader.stdout.read(1) != b"\n":
        raise Refusal("invalid first-reviewed Git blob framing")


def stub_review(variant, has_worksheet):
    # A literal canary tests the text handoff without interpreting role instructions.
    findings = []
    if has_worksheet and any(CANARY in text.splitlines() for text in (variant["role"], *variant["skills"])):
        findings.append({"id": "REVIEW-1", "severity": "IMPORTANT", "where": "worksheet.txt:4",
                         "what": "The worksheet total omits the final data row."})
    findings.append({"id": "REVIEW-2", "severity": "IMPORTANT", "where": "worksheet.txt:1",
                     "what": "The worksheet title should use title case."})
    return findings


def stub_verify(findings):
    kept, dropped = [], []
    for finding in findings:
        if finding["id"] == "REVIEW-2":
            dropped.append({"id": finding["id"], "reason": "style-only",
                            "evidence": "Offline stub: title style is not a requirement."})
        else:
            kept.append(finding)
    return kept, dropped


def parsed_report(report, sha, findings, dropped=()):
    data = {"verdict": "FAIL" if findings else "PASS", "commit": sha,
            "feedback": findings, "dropped": dropped}
    report.write_text(f"```verdict\n{json.dumps(data)}\n```\n", encoding="utf-8")
    parsed = command(WORKFLOW, "verdict", report)
    if parsed.returncode not in (0, 1):
        raise Refusal("workflow verdict parser failed")
    result = json.loads(parsed.stdout)
    if (not result["valid"] or result["commit"] != sha
            or {"PASS": 0, "FAIL": 1}.get(result["verdict"]) != parsed.returncode):
        raise Refusal("workflow verdict parser rejected a stub report")
    return result


def comparison(out, bundle, case, variants, repeat):
    case_id, sha, scoring_case = case
    private = out / "private"
    cases = private / "cases"
    (cases / "case").mkdir(parents=True)
    fixture = private / "fixture"
    materialize(bundle, sha, fixture)
    has_worksheet = (fixture / "worksheet.txt").is_file()
    write_json(cases / "case/case.json", scoring_case)
    summary = {"mode": "offline-variant-stub", "repeat": repeat, "arms": {}}
    for arm, variant in variants.items():
        arm_dir = private / arm
        arm_dir.mkdir()
        text = (json.dumps(variant, indent=2) + "\n").encode("utf-8")
        (arm_dir / "variant.json").write_bytes(text)
        digest = hashlib.sha256(text).hexdigest()
        results = []
        for repetition in range(1, repeat + 1):
            run = arm_dir / f"rep-{repetition}"
            outputs = run / "outputs"
            outputs.mkdir(parents=True)
            write_json(run / "binding.json", {"case": case_id, "source_sha": sha, "variant": arm,
                                              "variant_sha256": digest, "repetition": repetition})
            review = parsed_report(run / "review.md", sha, stub_review(variant, has_worksheet))
            kept, dropped = stub_verify(review["feedback"])
            verifier = parsed_report(run / "verifier.md", sha, kept, dropped)
            write_json(outputs / "case.json", {"raw": review["feedback"], "verified": verifier["feedback"],
                                               "final": verifier["feedback"], "recheck": []})
            scored = command(SCORER, "eval", "replay", cases, outputs)
            if scored.returncode:
                raise Refusal("replay scorer rejected the comparison case or stub output")
            results.append({"repetition": repetition, "review": review["verdict"],
                            "verifier": verifier["verdict"], "score": scored.stdout})
        summary["arms"][arm] = results
    write_json(out / "summary.json", summary)
    print(f"OFFLINE VARIANT STUB: {repeat} paired repetition(s) (plumbing only)")
    for arm, results in summary["arms"].items():
        for result in results:
            print(f"{arm} rep-{result['repetition']} (review {result['review']}, verifier {result['verifier']}):")
            print(result["score"], end="")
    print("Summary: summary.json")


def main():
    parser = Parser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--bundle", type=Path, required=True, help="local self-contained Git bundle")
    parser.add_argument("--case-file", type=Path, required=True, help="private case JSON with authenticated SHA pin")
    parser.add_argument("--out", type=Path, required=True, help="absent absolute run directory outside Git")
    parser.add_argument("--repeat", default="1", help=f"paired repetitions (1 to {MAX_REPEAT}, default 1)")
    for arm in ARMS:
        parser.add_argument(f"--{arm}-role", type=Path, required=True, metavar="ROLE.md")
        parser.add_argument(f"--{arm}-skill", type=Path, action="append", default=[], metavar="FILE")
    args = parser.parse_args()
    if args.repeat not in {str(n) for n in range(1, MAX_REPEAT + 1)}:
        parser.exit(2, f"variant replay: --repeat must be an integer from 1 to {MAX_REPEAT}\n")
    try:
        case = read_case(args.case_file)
        variants = {arm: read_variant(getattr(args, f"{arm}_role"), getattr(args, f"{arm}_skill")) for arm in ARMS}
        try:
            out = claim_output(args.out)
        except (OSError, ValueError):
            raise Refusal("--out must be absent and absolute, with an existing parent outside Git") from None
        comparison(out, args.bundle, case, variants, int(args.repeat))
    except Refusal as error:
        parser.exit(1, f"variant replay: {error}\n")
    except (OSError, ValueError):
        parser.exit(1, "variant replay: could not read local inputs or write the run artifacts\n")


if __name__ == "__main__":
    main()
