"""Build a private review queue from explicitly scoped, benign retro findings."""

import argparse
from collections import Counter, defaultdict
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess

ROOT = Path(__file__).resolve().parents[1]
TOKEN = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")
SHA = re.compile(r"[0-9a-f]{40}")
DIGEST = re.compile(r"[0-9a-f]{64}")
OUT_OF_SCOPE = re.compile(r"\b(?:security|exploit\w*|bypass\w*|vulnerabilit\w*)\b|```|\$\(", re.I)
FINDING_FIELDS = ("id", "severity", "what", "where", "class", "rootCause", "layer")
LIMIT = 8 * 1024 * 1024


class Parser(argparse.ArgumentParser):
    def error(self, _message):
        self.exit(2, "retro candidates: invalid arguments (see --help)\n")


def require(condition):
    if not condition:
        raise ValueError("unsupported or ambiguous input")


def match(pattern, value):
    return isinstance(value, str) and pattern.fullmatch(value) is not None


def open_input(path):
    # Scope and corpus names are data, never shell arguments or arbitrary report paths.
    require(path.is_absolute() and ".." not in path.parts)
    flags = os.O_DIRECTORY | os.O_NOFOLLOW
    parent = os.open(path.anchor, flags)
    try:
        for part in path.parts[1:-1]:
            child = os.open(part, flags, dir_fd=parent)
            os.close(parent)
            parent = child
        fd = os.open(path.name, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=parent)
        mode = os.fstat(fd).st_mode
        if not stat.S_ISREG(mode) or mode & 0o111:
            os.close(fd)
            raise ValueError("not an ordinary data file")
        return os.fdopen(fd, "rb")
    finally:
        os.close(parent)


def read_bytes(file):
    data = file.read(LIMIT + 1)
    require(len(data) <= LIMIT and b"\x00" not in data)
    return data


def read_object(path):
    with open_input(path) as file:
        return object_from(read_bytes(file))


def unique_fields(pairs):
    obj = dict(pairs)
    require(len(obj) == len(pairs))
    return obj


def object_from(data):
    obj = json.loads(data, object_pairs_hook=unique_fields)
    require(isinstance(obj, dict))
    return obj


def text_key(what):
    require(isinstance(what, str))
    return " ".join(what.casefold().split())


def corpus_overlap(corpus):
    sources, commits, text = set(), set(), set()
    cases = sorted((corpus / "cases").glob("*/case.json"))
    require(bool(cases))
    for path in cases:
        case = read_object(path)
        require(case.get("id") == path.parent.name and case.get("set") in ("test", "tuning", "control"))
        source = case.get("source")
        if source and source != "synthetic":
            require(match(TOKEN, source))
            sources.add(source.casefold())
        elif case.get("origin") == "real":
            raise ValueError("real corpus case without source")
        for field in ("commit", "first_reviewed"):
            if field in case:
                require(match(SHA, case[field]))
                commits.add(case[field])
        recording = read_object(corpus / "outputs" / (path.parent.name + ".json"))
        require(any(stage in recording for stage in ("raw", "verified", "final", "recheck")))
        for stage in ("raw", "verified", "final", "recheck"):
            items = recording.get(stage)
            if items is not None:
                require(isinstance(items, list))
                for item in items:
                    require(isinstance(item, dict) and "what" in item)
                    text.add(text_key(item["what"]))
    return sources, commits, text


def load_source(data_root, scope):
    task, source, benign = (scope.get(k) for k in ("task", "source", "benign"))
    require(match(TOKEN, task) and match(TOKEN, source) and source.casefold() != "synthetic")
    require(isinstance(benign, dict) and all(re.fullmatch(r"[1-9][0-9]*", line) and match(DIGEST, digest)
                                             for line, digest in benign.items()))
    directory = data_root / task
    state = read_object(directory / "workflow.json")
    with open_input(directory / "retro.jsonl") as file:
        log = {}
        for line, raw in enumerate(read_bytes(file).splitlines(keepends=True), 1):
            if not raw.strip():
                continue
            record = object_from(raw)
            require(record.get("task") == task and isinstance(record.get("event"), str))
            if record["event"] in ("finding", "confirmed", "dropped", "answer"):
                require(match(TOKEN, record.get("id")))
                log[line] = (record, hashlib.sha256(raw).hexdigest())
    return directory, state, log


def projection(item):
    return tuple(item.get(key) for key in FINDING_FIELDS)


def bind_record(directory, state, line, record, digest):
    step, run = record.get("step"), record.get("run")
    if not match(TOKEN, step) or type(run) is not int or run < 1:
        return None
    if (record.get("workflow"), record.get("version")) != (state.get("workflow"), state.get("version")):
        return None
    definition = state["definition"]
    declared = definition["steps"].get(step, {})
    if declared.get("output") != "verdict" or definition["roles"].get(declared.get("role")) != record.get("role"):
        return None
    slots = [h for h in state["history"] if (h.get("step"), h.get("run")) == (step, run)]
    if len(slots) != 1:
        return None
    slot = slots[0]
    if (slot.get("valid") is not True or slot.get("outcome") != "fail" or record.get("outcome") != "fail"
            or slot.get("commit") != record.get("commit")
            or any(g.get("gate") in ("coverage", "commit", "format") for g in slot.get("gates", []))):
        return None
    report = slot.get("report")
    if not isinstance(report, str):
        return None
    path = Path(report)
    if (path.parent != directory / "workflow.json.reports"
            or not re.fullmatch(rf"{re.escape(step)}#{run}\.[A-Za-z0-9]+", path.name)):
        return None
    if sum(h.get("report") == report for h in state["history"]) != 1:
        return None
    try:
        with open_input(path) as file:
            recording_digest = hashlib.sha256(read_bytes(file)).hexdigest()
            file.seek(0)
            # Use the existing verdict parser on the same open recording, not its historical commands.
            result = subprocess.run(["/bin/bash", "-p", str(ROOT / "bin/fm-workflow"),
                                     "verdict", f"/dev/fd/{file.fileno()}"], pass_fds=(file.fileno(),),
                                    env={"PATH": os.environ.get("PATH", os.defpath), "LC_ALL": "C"},
                                    stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=5)
        verdict = object_from(result.stdout)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return None
    if (result.returncode != 1 or verdict.get("valid") is not True or verdict.get("verdict") != "FAIL"
            or verdict.get("commit") != slot["commit"]
            or verdict.get("feedback") != slot.get("feedback") or verdict.get("dropped") != slot.get("dropped")
            or sum(projection(item) == projection(record) for item in verdict["feedback"]) != 1):
        return None
    return {"step": step, "run": run, "line": line, "record_sha256": digest,
            "recording": str(path.relative_to(directory)), "recording_sha256": recording_digest}


def assess(directory, state, log, by_id, line, expected_digest):
    finding, digest = log.get(line, ({}, None))
    if digest != expected_digest or finding.get("event") != "finding":
        return "unknown", "scope-mismatch"
    related = by_id[finding["id"]]
    if sum(r["event"] == "finding" for _, r, _ in related) != 1:
        return "unknown", "ambiguous-finding"
    if any(r["event"] == "dropped" or (r["event"] == "answer" and r.get("disposition") in ("rejected", "holds"))
           for _, r, _ in related):
        return "unknown", "disputed"
    confirmations = [(n, r, d) for n, r, d in related if r["event"] == "confirmed"]
    if not confirmations:
        fixed = any(n > line and r["event"] == "answer" and r.get("disposition") == "fixed"
                    for n, r, _ in related)
        return "inferred" if fixed else "unknown", "not-verified"
    if len(confirmations) != 1:
        return "unknown", "ambiguous-verification"
    n, confirmation, confirm_digest = confirmations[0]
    if any(r.get("role") not in ("code-reviewer", "qa", "finding-verifier")
           or OUT_OF_SCOPE.search(" ".join(str(r.get(key, "")) for key in FINDING_FIELDS))
           for r in (finding, confirmation)):
        return "unknown", "out-of-scope"
    commit = finding.get("commit")
    verifies = state["definition"]["steps"].get(confirmation.get("step"), {}).get("verifies")
    if (n <= line or not match(SHA, commit) or confirmation.get("commit") != commit
            or finding.get("role") not in ("code-reviewer", "qa") or confirmation.get("role") != "finding-verifier"
            or not match(TOKEN, finding.get("class")) or finding.get("severity") not in ("BLOCKER", "IMPORTANT")
            or confirmation.get("severity") not in ("BLOCKER", "IMPORTANT")
            or not isinstance(verifies, list) or finding.get("step") not in verifies):
        return "unknown", "ambiguous-verification"
    raised = bind_record(directory, state, line, finding, digest)
    verified = bind_record(directory, state, n, confirmation, confirm_digest)
    if raised is None or verified is None:
        return "unknown", "unbound-recording"
    return {"label": "verified", "id": finding["id"], "class": finding["class"], "commit": commit,
            "workflow": finding["workflow"], "version": finding["version"],
            "finding": raised, "verification": verified}


def extract(data_root, scope):
    sources, commits, corpus_text = corpus_overlap(ROOT / "tests/evals")
    entries = read_object(scope).get("sources")
    require(isinstance(entries, list) and bool(entries) and all(isinstance(e, dict) for e in entries))
    tasks, text, by_commit = set(), defaultdict(set), defaultdict(set)
    listed_source_count = Counter()
    candidates, excluded = [], []
    for entry in entries:
        directory, state, log = load_source(data_root, entry)
        task, source = entry["task"], entry["source"]
        require(task.casefold() not in tasks)
        tasks.add(task.casefold())
        listed_source_count[source.casefold()] += 1
        by_id = defaultdict(list)
        for line, (record, digest) in log.items():
            ident = record["id"]
            by_id[ident].append((line, record, digest))
            if record["event"] in ("finding", "confirmed"):
                text[text_key(record["what"])].add((task, ident))
                if match(SHA, record.get("commit")):
                    by_commit[record["commit"]].add(task)
        for line, digest in sorted(entry["benign"].items(), key=lambda item: int(item[0])):
            number = int(line)
            result = assess(directory, state, log, by_id, number, digest)
            if isinstance(result, tuple):
                label, reason = result
                excluded.append({"task": task, "line": number, "label": label, "reason": reason})
            else:
                keys = [text_key(log[result[k]["line"]][0]["what"]) for k in ("finding", "verification")]
                candidates.append((result | {"task": task, "source": source}, keys))

    candidate_source_count = Counter(c["source"].casefold() for c, _ in candidates)
    recording_count = Counter(digest for c, _ in candidates for digest in recording_digests(c))
    queue = []
    for candidate, keys in candidates:
        task, source, commit = (candidate[k] for k in ("task", "source", "commit"))
        group = source.casefold()
        if (sources.intersection((task.casefold(), group)) or commit in commits
                or any(key in corpus_text for key in keys)):
            reason = "corpus-overlap"
        elif any(len(text[key]) != 1 for key in keys) or any(recording_count[d] > 1 for d in recording_digests(candidate)):
            reason = "duplicate-output"
        elif listed_source_count[group] != 1 or candidate_source_count[group] != 1 or len(by_commit[commit]) != 1:
            reason = "shared-provenance"
        else:
            queue.append(candidate)
            continue
        excluded.append({"task": task, "line": candidate["finding"]["line"], "label": "verified", "reason": reason})
    return {"candidates": queue, "excluded": excluded}


def recording_digests(candidate):
    return {candidate[k]["recording_sha256"] for k in ("finding", "verification")}


def write_queue(out, queue):
    parent = out.parent
    require(out.is_absolute() and parent.resolve(strict=True) == parent and parent.is_dir())
    require(not any((p / ".git").exists() or (p / ".git").is_symlink() or
                    ((p / "HEAD").is_file() and (p / "objects").is_dir()) for p in (parent, *parent.parents)))
    data = (json.dumps(queue, indent=2) + "\n").encode()
    fd = os.open(out, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "wb") as file:
        file.write(data)


def main():
    parser = Parser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--data-root", type=Path, required=True, help="absolute authorized retro data directory")
    parser.add_argument("--scope", type=Path, required=True, help="absolute private source and benign-record selection")
    parser.add_argument("--out", type=Path, required=True, help="absent absolute queue path outside Git")
    args = parser.parse_args()
    try:
        queue = extract(args.data_root, args.scope)
        write_queue(args.out, queue)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, RecursionError, RuntimeError):
        parser.exit(1, "retro candidates: invalid input, unavailable provenance, or unsafe output path\n")
    labels = Counter(row["label"] for row in queue["excluded"])
    print(f"REVIEW ONLY: {len(queue['candidates'])} queued; {len(queue['excluded'])} excluded "
          f"(verified={labels['verified']}, inferred={labels['inferred']}, unknown={labels['unknown']})")


if __name__ == "__main__":
    main()
