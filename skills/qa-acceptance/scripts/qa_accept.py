#!/usr/bin/env python3
"""Run directory, step recorder, terminal screenshotter, report builder and validator
for the qa-acceptance skill. Stdlib only.

Subcommands:
  init     --task TITLE [--out DIR] [--budget-seconds N] [--previous VERDICT_JSON]
           (default out: $QA_ACCEPTANCE_OUT or ${TMPDIR:-/tmp}/qa-acceptance/<repo-name>)
  reqs     RUN_DIR [--file REQS.json]      (JSON list of requirements; stdin if no --file)
  shot     RUN_DIR --req R1 --action TEXT [--observed TEXT] --image PATH
  run      RUN_DIR --req R1 --action TEXT [--observed TEXT] [--timeout S] [--cwd DIR] -- CMD...
  note     RUN_DIR --step N --observed TEXT
  verdict  RUN_DIR --req R1 --verdict PASS|FAIL|BLOCKED [--observed T] [--expected T]
                   [--confirmation replay-confirmed|observed-once] [--reason T]
  status   RUN_DIR
  report   RUN_DIR
  validate RUN_DIR
"""
import argparse, html, json, os, re, shutil, subprocess, sys, time
from datetime import datetime, timezone

SCHEMA = "qa-acceptance/v1"
VERDICTS = {"PASS", "FAIL", "BLOCKED"}
OVERALL = {"ACCEPTED", "REJECTED", "INCOMPLETE"}
CONFIRMATIONS = {"replay-confirmed", "observed-once"}
VISUAL_EXT = (".png", ".jpg", ".jpeg", ".webp", ".gif", ".svg")

SECRET_PATTERNS = [
    re.compile(r"(?i)(?P<keep>authorization:\s*bearer\s+)[A-Za-z0-9._\-]+"),
    re.compile(r"(?i)(?P<keep>(?:api[_-]?key|token|secret|password|passwd)[\"']?\s*[:=]\s*[\"']?)[^\s\"',;}]+"),
    re.compile(r"sk-[A-Za-z0-9_\-]{16,}"),
    re.compile(r"gh[pousr]_[A-Za-z0-9]{20,}"),
    re.compile(r"AKIA[0-9A-Z]{16}"),
]
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")


def now():
    return datetime.now(timezone.utc)


def git(*args):
    try:
        return subprocess.run(["git", *args], capture_output=True, text=True, timeout=10).stdout.strip()
    except Exception:
        return ""


def redact(text):
    for pat in SECRET_PATTERNS:
        text = pat.sub(lambda m: (m.groupdict().get("keep") or "") + "[REDACTED]", text)
    return text


def jload(path):
    with open(path) as f:
        return json.load(f)


def jsave(path, data):
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write("\n")
    os.replace(tmp, path)


def steps_of(run_dir):
    p = os.path.join(run_dir, "steps.jsonl")
    if not os.path.exists(p):
        return []
    with open(p) as f:
        return [json.loads(l) for l in f if l.strip()]


def write_steps(run_dir, steps):
    with open(os.path.join(run_dir, "steps.jsonl"), "w") as f:
        for s in steps:
            f.write(json.dumps(s, ensure_ascii=False) + "\n")


def remaining(run_dir):
    run = jload(os.path.join(run_dir, "run.json"))
    if not run.get("deadline"):
        return None
    return datetime.fromisoformat(run["deadline"]).timestamp() - time.time()


def find_req(verdict, rid):
    for r in verdict.get("requirements", []):
        if r.get("id") == rid:
            return r
    return None


def safe_id(rid):
    return re.sub(r"[^A-Za-z0-9_-]", "_", rid)


def add_step(run_dir, req, kind, action, observed, files, extra=None):
    steps = steps_of(run_dir)
    n = len(steps) + 1
    step = {"n": n, "req": req, "kind": kind, "action": action, "observed": observed or "",
            "evidence": files, "at": now().isoformat(timespec="seconds")}
    if extra:
        step.update(extra)
    steps.append(step)
    write_steps(run_dir, steps)
    vpath = os.path.join(run_dir, "verdict.json")
    v = jload(vpath)
    r = find_req(v, req)
    if r is None:
        print(f"WARNING: requirement {req} is not in verdict.json yet; step recorded anyway", file=sys.stderr)
    else:
        r.setdefault("evidence", [])
        for fpath in files:
            if fpath not in r["evidence"]:
                r["evidence"].append(fpath)
        jsave(vpath, v)
    return n


# ---------------------------------------------------------------- terminal SVG

def terminal_svg(cmd, cwd, out, err, code, duration, max_cols=110, max_lines=48):
    def wrap(line):
        line = line.replace("\t", "    ")
        return [line[i:i + max_cols] for i in range(0, max(len(line), 1), max_cols)] or [""]

    rows = [("prompt", f"{cwd}$ {cmd}")]
    body = []
    for l in ANSI.sub("", out).splitlines():
        body += [("out", w) for w in wrap(l)]
    for l in ANSI.sub("", err).splitlines():
        body += [("err", w) for w in wrap(l)]
    if len(body) > max_lines:
        hidden = len(body) - max_lines
        body = body[:max_lines] + [("meta", f"... {hidden} more lines (full output in stdout.txt / stderr.txt)")]
    rows += body
    rows.append(("exit", f"[exit {code}] {duration:.2f}s"))

    lh, cw, pad, bar = 18, 8.4, 14, 28
    width = int(pad * 2 + cw * max(60, min(max_cols, max(len(t) for _, t in rows))))
    height = bar + pad * 2 + lh * len(rows)
    colors = {"prompt": "#7ee787", "out": "#e6edf3", "err": "#ff7b72", "meta": "#8b949e",
              "exit": "#7ee787" if code == 0 else "#ff7b72"}
    parts = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}">',
        f'<rect width="{width}" height="{height}" rx="8" fill="#0d1117"/>',
        f'<rect width="{width}" height="{bar}" rx="8" fill="#161b22"/>',
        f'<rect y="{bar - 8}" width="{width}" height="8" fill="#161b22"/>',
        '<circle cx="16" cy="14" r="5" fill="#ff5f56"/><circle cx="32" cy="14" r="5" fill="#ffbd2e"/>'
        '<circle cx="48" cy="14" r="5" fill="#27c93f"/>',
        f'<text x="{width / 2}" y="18" fill="#8b949e" font-family="monospace" font-size="12" '
        f'text-anchor="middle">terminal - {html.escape(now().strftime("%Y-%m-%d %H:%M:%S UTC"))}</text>',
        f'<g font-family="DejaVu Sans Mono, Menlo, Consolas, monospace" font-size="14" xml:space="preserve">',
    ]
    y = bar + pad + 13
    for kind, text in rows:
        weight = ' font-weight="bold"' if kind in ("prompt", "exit") else ""
        parts.append(f'<text x="{pad}" y="{y}" fill="{colors[kind]}"{weight}>{html.escape(text)}</text>')
        y += lh
    parts.append("</g></svg>")
    return "\n".join(parts)


# ---------------------------------------------------------------- commands

def default_out():
    if os.environ.get("QA_ACCEPTANCE_OUT"):
        return os.environ["QA_ACCEPTANCE_OUT"]
    top = git("rev-parse", "--show-toplevel") or os.getcwd()
    tmp = os.environ.get("TMPDIR") or "/tmp"
    return os.path.join(tmp, "qa-acceptance", os.path.basename(top.rstrip("/")) or "run")


REQ_FIELDS = ("id", "statement", "source", "kind", "surface", "check", "interpretation")


def cmd_reqs(a):
    raw = open(a.file).read() if a.file else sys.stdin.read()
    try:
        items = json.loads(raw)
    except json.JSONDecodeError as e:
        sys.exit(f"requirements are not valid JSON: {e}")
    if isinstance(items, dict):
        items = items.get("requirements", [])
    if not isinstance(items, list) or not items:
        sys.exit("give a non-empty JSON list of requirements")
    vpath = os.path.join(a.run_dir, "verdict.json")
    v = jload(vpath)
    existing = {r["id"]: r for r in v.get("requirements", [])}
    errs = []
    for it in items:
        if not isinstance(it, dict) or not it.get("id"):
            errs.append(f"entry without id: {it!r}"[:120]); continue
        for k in ("statement", "check", "surface"):
            if not it.get(k):
                errs.append(f"{it['id']}: missing {k}")
        if it.get("kind", "explicit") not in ("explicit", "implied"):
            errs.append(f"{it['id']}: kind must be explicit or implied")
        r = existing.setdefault(it["id"], {"evidence": []})
        for k in REQ_FIELDS:
            if k in it:
                r[k] = it[k]
        r.setdefault("kind", "explicit")
        for k, val in it.items():
            if k not in REQ_FIELDS and k not in r:
                r[k] = val
    if errs:
        sys.exit("\n".join(errs))
    order = [r["id"] for r in v.get("requirements", [])]
    order += [it["id"] for it in items if it["id"] not in order]
    v["requirements"] = [existing[i] for i in order]
    recompute(v)
    jsave(vpath, v)
    print(f"requirements={len(v['requirements'])}: " + ", ".join(order))


def cmd_init(a):
    a.out = a.out or default_out()
    os.makedirs(a.out, exist_ok=True)
    base = os.path.join(a.out, now().strftime("run-%Y%m%dT%H%M%SZ"))
    run_dir, i = base, 1
    while os.path.exists(run_dir):
        i += 1
        run_dir = f"{base}-{i}"
    os.makedirs(os.path.join(run_dir, "evidence"))
    started = now()
    run = {"task": a.task, "started_at": started.isoformat(timespec="seconds"),
           "revision": {"branch": git("rev-parse", "--abbrev-ref", "HEAD"),
                        "commit": git("rev-parse", "--short", "HEAD"),
                        "dirty": bool(git("status", "--porcelain"))},
           "deadline": (datetime.fromtimestamp(started.timestamp() + a.budget_seconds, timezone.utc)
                        .isoformat(timespec="seconds") if a.budget_seconds else None)}
    jsave(os.path.join(run_dir, "run.json"), run)
    verdict = {"schema": SCHEMA, "task": a.task, "mode": "reverify" if a.previous else "full",
               "previous": a.previous, "revision": run["revision"], "started_at": run["started_at"],
               "drivers": {}, "verdict": None, "counts": {"PASS": 0, "FAIL": 0, "BLOCKED": 0},
               "requirements": [], "observations": [], "setup_notes": [], "limits": [],
               "report": "report.md"}
    if a.previous:
        prev = jload(a.previous)
        for r in prev.get("requirements", []):
            verdict["requirements"].append({k: r.get(k) for k in
                                            ("id", "statement", "source", "kind", "surface", "check", "interpretation")
                                            } | {"previous_verdict": r.get("verdict"), "evidence": []})
    jsave(os.path.join(run_dir, "verdict.json"), verdict)
    open(os.path.join(run_dir, "steps.jsonl"), "w").close()
    print(f"RUN_DIR={run_dir}")


def cmd_shot(a):
    if not os.path.exists(a.image):
        sys.exit(f"image not found: {a.image}")
    ext = os.path.splitext(a.image)[1].lower() or ".png"
    if ext not in VISUAL_EXT:
        sys.exit(f"not an image file: {a.image}")
    n = len(steps_of(a.run_dir)) + 1
    rel = os.path.join("evidence", safe_id(a.req), f"{n:02d}-shot{ext}")
    os.makedirs(os.path.dirname(os.path.join(a.run_dir, rel)), exist_ok=True)
    shutil.copyfile(a.image, os.path.join(a.run_dir, rel))
    add_step(a.run_dir, a.req, "shot", a.action, a.observed, [rel])
    print(f"STEP={n} EVIDENCE={rel}")


def cmd_run(a):
    left = remaining(a.run_dir)
    if left is not None and left <= 0:
        sys.exit("budget expired: not starting a new step (mark untested requirements BLOCKED)")
    if not a.cmd:
        sys.exit("give the command after --")
    cmd = a.cmd
    timeout = a.timeout if left is None else min(a.timeout, max(1, int(left)))
    cwd = a.cwd or os.getcwd()
    t0 = time.time()
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, cwd=cwd,
                           stdin=subprocess.DEVNULL if a.stdin is None else None,
                           input=a.stdin)
        out, err, code = p.stdout, p.stderr, p.returncode
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b"").decode() if isinstance(e.stdout, bytes) else (e.stdout or "")
        err = ((e.stderr or b"").decode() if isinstance(e.stderr, bytes) else (e.stderr or "")) + f"\n[timeout after {timeout}s]"
        code = 124
    except FileNotFoundError as e:
        out, err, code = "", str(e), 127
    dur = time.time() - t0
    out, err = redact(out), redact(err)
    shown = " ".join(subprocess.list2cmdline([c]) for c in cmd)
    shown = redact(shown)
    n = len(steps_of(a.run_dir)) + 1
    d = os.path.join("evidence", safe_id(a.req))
    os.makedirs(os.path.join(a.run_dir, d), exist_ok=True)
    stem = os.path.join(d, f"{n:02d}-run")
    files = {"svg": stem + ".svg", "stdout": stem + ".stdout.txt", "stderr": stem + ".stderr.txt"}
    with open(os.path.join(a.run_dir, files["stdout"]), "w") as f:
        f.write(out)
    with open(os.path.join(a.run_dir, files["stderr"]), "w") as f:
        f.write(err)
    short_cwd = os.path.basename(os.path.abspath(cwd)) or "/"
    with open(os.path.join(a.run_dir, files["svg"]), "w") as f:
        f.write(terminal_svg(shown, short_cwd, out, err, code, dur))
    add_step(a.run_dir, a.req, "run", a.action, a.observed, [files["svg"]],
             {"command": shown, "cwd": cwd, "exit_code": code, "duration_s": round(dur, 3),
              "stdout": files["stdout"], "stderr": files["stderr"]})
    print(f"STEP={n} EXIT={code} EVIDENCE={files['svg']}")
    tail = (out[-1500:] + ("\n--- stderr ---\n" + err[-800:] if err.strip() else ""))
    print(tail)


def cmd_note(a):
    steps = steps_of(a.run_dir)
    for s in steps:
        if s["n"] == a.step:
            s["observed"] = a.observed
            write_steps(a.run_dir, steps)
            print(f"STEP={a.step} observed updated")
            return
    sys.exit(f"no step {a.step}")


def cmd_verdict(a):
    vpath = os.path.join(a.run_dir, "verdict.json")
    v = jload(vpath)
    r = find_req(v, a.req)
    if r is None:
        sys.exit(f"requirement {a.req} not in verdict.json; add it to requirements first")
    r["verdict"] = a.verdict
    for k in ("observed", "expected", "confirmation", "reason", "carried_from"):
        val = getattr(a, k)
        if val is not None:
            r["blocked_reason" if k == "reason" else k] = val
    recompute(v)
    jsave(vpath, v)
    print(f"{a.req}={a.verdict} overall={v['verdict']} counts={v['counts']}")


def recompute(v):
    counts = {"PASS": 0, "FAIL": 0, "BLOCKED": 0}
    pending = 0
    for r in v.get("requirements", []):
        if r.get("verdict") in counts:
            counts[r["verdict"]] += 1
        else:
            pending += 1
    v["counts"] = counts
    if pending or not v.get("requirements"):
        v["verdict"] = None
    elif counts["FAIL"]:
        v["verdict"] = "REJECTED"
    elif counts["BLOCKED"]:
        v["verdict"] = "INCOMPLETE"
    else:
        v["verdict"] = "ACCEPTED"
    return pending


def cmd_status(a):
    v = jload(os.path.join(a.run_dir, "verdict.json"))
    pending = recompute(v)
    left = remaining(a.run_dir)
    print(f"time_left={'unbounded' if left is None else f'{max(0, int(left))}s'} "
          f"requirements={len(v['requirements'])} pending={pending} counts={v['counts']} "
          f"steps={len(steps_of(a.run_dir))}")


def md_cell(s):
    return (s or "").replace("|", "\\|").replace("\n", " ")


def cmd_report(a):
    vpath = os.path.join(a.run_dir, "verdict.json")
    v = jload(vpath)
    recompute(v)
    jsave(vpath, v)
    run = jload(os.path.join(a.run_dir, "run.json"))
    steps = steps_of(a.run_dir)
    icon = {"PASS": "✅ PASS", "FAIL": "❌ FAIL", "BLOCKED": "⛔ BLOCKED", None: "… pending"}
    rev = v.get("revision") or {}
    L = [f"# Acceptance QA: {v.get('task')}", "",
         f"**Verdict: {v.get('verdict') or 'PENDING'}** · "
         f"PASS {v['counts']['PASS']} · FAIL {v['counts']['FAIL']} · BLOCKED {v['counts']['BLOCKED']}", "",
         f"- Run: `{os.path.basename(os.path.normpath(a.run_dir))}` · started {run.get('started_at')} · mode {v.get('mode')}",
         f"- Revision: {rev.get('branch') or '-'} @ {rev.get('commit') or '-'}{' (dirty)' if rev.get('dirty') else ''}"]
    if v.get("drivers"):
        L.append("- Drivers: " + ", ".join(f"{k}: {val}" for k, val in v["drivers"].items()))
    if v.get("previous"):
        L.append(f"- Re-verify of: `{v['previous']}`")
    L += ["", "## Requirements", "", "| ID | Requirement | Kind | Surface | Verdict |", "|---|---|---|---|---|"]
    for r in v["requirements"]:
        L.append(f"| [{r['id']}](#{r['id'].lower()}) | {md_cell(r.get('statement'))} | {r.get('kind') or 'explicit'} | "
                 f"{r.get('surface') or '-'} | {icon.get(r.get('verdict'), r.get('verdict'))} |")
    for r in v["requirements"]:
        L += ["", f"### {r['id']}", "", f"**{r.get('statement')}** — {icon.get(r.get('verdict'), r.get('verdict'))}", ""]
        if r.get("source"):
            L.append(f"- Source: “{r['source']}”")
        if r.get("check"):
            L.append(f"- Pass check: {r['check']}")
        if r.get("interpretation"):
            L.append(f"- Interpretation tested: {r['interpretation']}")
        if r.get("verdict") == "FAIL":
            L.append(f"- Expected: {r.get('expected') or '-'}")
            L.append(f"- Observed: {r.get('observed') or '-'}")
            L.append(f"- Confirmation: {r.get('confirmation') or 'observed-once'}")
        elif r.get("observed"):
            L.append(f"- Observed: {r['observed']}")
        if r.get("verdict") == "BLOCKED":
            L.append(f"- Blocked because: {r.get('blocked_reason') or '-'}")
        if r.get("carried_from"):
            L.append(f"- Carried forward from `{r['carried_from']}` (not re-tested this run)")
        rs = [s for s in steps if s["req"] == r["id"]]
        if rs:
            L += ["", "Steps:", ""]
            for s in rs:
                line = f"{s['n']}. **{s['action']}**"
                if s.get("command"):
                    line += f" — `{s['command']}` → exit {s.get('exit_code')}"
                if s.get("observed"):
                    line += f"  \n   Observed: {s['observed']}"
                L.append(line)
                for e in s.get("evidence", []):
                    L.append(f"\n   ![step {s['n']}]({e})")
    if v.get("observations"):
        L += ["", "## Observations (outside the requirements, do not affect the verdict)", ""]
        for o in v["observations"]:
            if isinstance(o, dict):
                ev = ", ".join(f"[{p}]({p})" for p in o.get("evidence", []))
                L.append(f"- {o.get('title')}" + (f" ({ev})" if ev else ""))
            else:
                L.append(f"- {o}")
    if v.get("setup_notes"):
        L += ["", "## Setup notes", ""] + [f"- {s}" for s in v["setup_notes"]]
    if v.get("limits"):
        L += ["", "## Limits", ""] + [f"- {s}" for s in v["limits"]]
    with open(os.path.join(a.run_dir, "report.md"), "w") as f:
        f.write("\n".join(L) + "\n")
    print(f"REPORT={os.path.join(a.run_dir, 'report.md')}")


def cmd_validate(a):
    errs, warns = [], []
    vpath = os.path.join(a.run_dir, "verdict.json")
    try:
        v = jload(vpath)
    except Exception as e:
        sys.exit(f"FAIL: cannot read verdict.json: {e}")
    if v.get("schema") != SCHEMA:
        errs.append(f"schema must be {SCHEMA}")
    reqs = v.get("requirements") or []
    if not reqs:
        errs.append("no requirements listed")
    steps = steps_of(a.run_dir)
    ids = [r.get("id") for r in reqs]
    if len(ids) != len(set(ids)):
        errs.append("duplicate requirement ids")
    for r in reqs:
        rid = r.get("id")
        for k in ("statement", "check", "surface"):
            if not r.get(k):
                errs.append(f"{rid}: missing {k}")
        if not r.get("source") and r.get("kind") != "implied":
            warns.append(f"{rid}: no source quote")
        vd = r.get("verdict")
        if vd not in VERDICTS:
            errs.append(f"{rid}: verdict must be PASS/FAIL/BLOCKED (got {vd!r})")
            continue
        for p in r.get("evidence") or []:
            if not os.path.exists(os.path.join(a.run_dir, p)):
                errs.append(f"{rid}: evidence path missing: {p}")
        visual = [p for p in (r.get("evidence") or []) if p.lower().endswith(VISUAL_EXT)]
        if vd in ("PASS", "FAIL") and not r.get("carried_from"):
            if not visual:
                errs.append(f"{rid}: {vd} without any screenshot/terminal image evidence")
            if not any(s["req"] == rid for s in steps):
                errs.append(f"{rid}: {vd} without any recorded action step")
        if vd == "FAIL":
            for k in ("expected", "observed"):
                if not r.get(k):
                    errs.append(f"{rid}: FAIL needs '{k}'")
            if r.get("confirmation") not in CONFIRMATIONS:
                warns.append(f"{rid}: FAIL confirmation not set (replay-confirmed | observed-once)")
        if vd == "BLOCKED" and not r.get("blocked_reason"):
            errs.append(f"{rid}: BLOCKED needs a reason")
    known = set(ids)
    for s in steps:
        if s["req"] not in known:
            warns.append(f"step {s['n']} references unknown requirement {s['req']}")
        if not s.get("observed"):
            warns.append(f"step {s['n']} ({s['req']}) has no 'observed' text")
        for p in s.get("evidence", []):
            if not os.path.exists(os.path.join(a.run_dir, p)):
                errs.append(f"step {s['n']}: evidence missing: {p}")
    stated = v.get("verdict")
    recompute(v)
    if stated != v["verdict"]:
        errs.append(f"overall verdict {stated!r} does not match requirements (should be {v['verdict']!r}); run 'report' to recompute")
    rpath = os.path.join(a.run_dir, "report.md")
    if not os.path.exists(rpath):
        errs.append("report.md missing; run 'report'")
    elif os.path.getmtime(rpath) < max(os.path.getmtime(vpath), os.path.getmtime(os.path.join(a.run_dir, "steps.jsonl"))):
        errs.append("report.md is older than verdict.json or steps.jsonl; run 'report' again")
    for w in warns:
        print("WARN:", w)
    for e in errs:
        print("ERROR:", e)
    if errs:
        sys.exit(f"FAIL: {len(errs)} error(s)")
    print(f"OK verdict={v['verdict']} counts={v['counts']}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="sub", required=True)
    p = sub.add_parser("init"); p.add_argument("--out"); p.add_argument("--task", required=True)
    p.add_argument("--budget-seconds", type=int); p.add_argument("--previous"); p.set_defaults(f=cmd_init)
    p = sub.add_parser("reqs"); p.add_argument("run_dir"); p.add_argument("--file"); p.set_defaults(f=cmd_reqs)
    p = sub.add_parser("shot"); p.add_argument("run_dir"); p.add_argument("--req", required=True)
    p.add_argument("--action", required=True); p.add_argument("--observed"); p.add_argument("--image", required=True)
    p.set_defaults(f=cmd_shot)
    p = sub.add_parser("run"); p.add_argument("run_dir"); p.add_argument("--req", required=True)
    p.add_argument("--action", required=True); p.add_argument("--observed"); p.add_argument("--timeout", type=int, default=120)
    p.add_argument("--cwd"); p.add_argument("--stdin", help="text to feed on stdin")
    p.set_defaults(f=cmd_run)
    p = sub.add_parser("note"); p.add_argument("run_dir"); p.add_argument("--step", type=int, required=True)
    p.add_argument("--observed", required=True); p.set_defaults(f=cmd_note)
    p = sub.add_parser("verdict"); p.add_argument("run_dir"); p.add_argument("--req", required=True)
    p.add_argument("--verdict", required=True, choices=sorted(VERDICTS)); p.add_argument("--observed")
    p.add_argument("--expected"); p.add_argument("--confirmation", choices=sorted(CONFIRMATIONS))
    p.add_argument("--reason"); p.add_argument("--carried-from", dest="carried_from"); p.set_defaults(f=cmd_verdict)
    for name, fn in (("status", cmd_status), ("report", cmd_report), ("validate", cmd_validate)):
        p = sub.add_parser(name); p.add_argument("run_dir"); p.set_defaults(f=fn)
    argv = sys.argv[1:]
    cmd = []
    if "--" in argv:
        i = argv.index("--")
        argv, cmd = argv[:i], argv[i + 1:]
    a = ap.parse_args(argv)
    a.cmd = cmd
    a.f(a)


if __name__ == "__main__":
    main()
