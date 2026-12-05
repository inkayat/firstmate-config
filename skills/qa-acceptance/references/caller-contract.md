# Caller contract (workflow mode)

Any orchestrator (firstmate, tlw, a PR/release pipeline, a scheduled job, another agent)
can run this skill as its QA acceptance gate. Three parts: the request the caller sends,
the files written to disk, and the final block the caller parses. The shape mirrors the
qa-only contract so a workflow can call both the same way.

## 1. Request block (caller → skill)

Only `task` is required. Put it in the prompt as a fenced block:

````
```acceptance-request
task: |                                  # the task as given to the implementer (verbatim is best)
  T-12: Add a settings page where users can change their display name.
  Name is required, max 40 chars. Show an inline error on invalid input.
context: |                               # optional: ticket links, PR description, extra acceptance criteria
  PR #42. Reachable from the avatar menu.
target: http://localhost:5173            # optional: URL, CLI command, app path; omit = discover from repo docs
surfaces: [browser]                      # optional: browser | cli | api | macos (list); omit = infer per requirement
previous: qa-acceptance/run-.../verdict.json   # optional: switch to re-verify mode
changed: "settings form validation"      # optional hint for re-verify: what the implementer changed
out_dir: /tmp/qa-acceptance/myrepo       # optional caller-fixed output dir (default: outside the repo)
budget_seconds: 900                      # optional hard stop
allow_mutations: local-only              # none | local-only | listed
allowed_actions: []                      # with "listed": exact actions allowed on non-local targets
language: tr                             # report language
```
````

Rules in workflow mode:
- Never ask questions. Ambiguity → most literal reading of `task`, written into the
  requirement's `interpretation`, plus a line in `limits`.
- `allow_mutations: none` = only read-only interactions, even locally (requirements that
  need a write become BLOCKED with that reason). `local-only` (default) allows creating /
  saving on localhost, 127.0.0.1, `*.localhost`, `*.test`, and temp dirs. `listed` allows
  exactly `allowed_actions`.
- Stay inside `out_dir`. Don't write memory, learnings or files elsewhere.

## 2. Files on disk

```
<out_dir>/run-YYYYMMDDTHHMMSSZ/
  run.json            # task, revision, start, deadline (qa_accept.py init)
  verdict.json        # machine-readable verdict (schema below) — the single source of truth
  steps.jsonl         # every action: n, req, kind (shot|run), action, observed, evidence, command, exit_code
  report.md           # human report generated from verdict.json + steps.jsonl
  evidence/<REQ>/     # NN-shot.png (browser/macOS), NN-run.svg + .stdout.txt/.stderr.txt (CLI/API)
  probes/             # scratch Playwright/AppleScript scripts and raw captures
```

### verdict.json (`qa-acceptance/v1`)

```json
{
  "schema": "qa-acceptance/v1",
  "task": "T-12 settings page: change display name",
  "mode": "full",
  "previous": null,
  "revision": {"branch": "feat/settings", "commit": "abc1234", "dirty": false},
  "started_at": "2026-12-05T18:20:00+00:00",
  "drivers": {"browser": "playwright chromium 1280x800 headless"},
  "verdict": "REJECTED",
  "counts": {"PASS": 3, "FAIL": 1, "BLOCKED": 0},
  "requirements": [
    {
      "id": "R1",
      "statement": "Settings page is reachable from the avatar menu",
      "source": "Reachable from the avatar menu",
      "kind": "explicit",
      "surface": "browser",
      "check": "Clicking avatar → 'Settings' opens /settings with a Display name field",
      "interpretation": null,
      "verdict": "PASS",
      "observed": "Menu item present; /settings opens with the field (steps 1-2)",
      "evidence": ["evidence/R1/01-shot.png", "evidence/R1/02-shot.png"]
    },
    {
      "id": "R4",
      "statement": "Names longer than 40 characters are rejected with an inline error",
      "source": "max 40 chars. Show an inline error on invalid input",
      "kind": "explicit",
      "surface": "browser",
      "check": "41-char name + Save → inline error visible, stored name unchanged after reload",
      "verdict": "FAIL",
      "expected": "Inline error and no save (task text)",
      "observed": "No error shown; 41-char name saved and still present after reload (steps 9-10)",
      "confirmation": "replay-confirmed",
      "evidence": ["evidence/R4/09-shot.png", "evidence/R4/10-shot.png"]
    }
  ],
  "observations": [{"title": "Avatar menu overlaps header on 375px width", "evidence": ["evidence/R1/03-shot.png"]}],
  "setup_notes": [],
  "limits": [],
  "report": "report.md"
}
```

Field rules:
- `verdict` per requirement: `PASS | FAIL | BLOCKED`. Overall: `ACCEPTED` (all PASS),
  `REJECTED` (any FAIL), `INCOMPLETE` (no FAIL, some BLOCKED). The script computes it.
- `kind`: `explicit` (stated in the task) or `implied` (clearly required by it; see
  SKILL.md step 1). A caller may choose to gate only on explicit ones.
- PASS/FAIL need at least one image in `evidence` and a recorded step, unless
  `carried_from` is set (re-verify mode, not re-tested).
- FAIL needs `expected`, `observed`, `confirmation`. BLOCKED needs `blocked_reason`.
- Paths are relative to the run dir and must exist (`qa_accept.py validate` checks).

## 3. Result block (skill → caller)

The very last thing in the reply:

````
```acceptance-result
verdict: REJECTED
run_dir: qa-acceptance/run-20261205T182000Z
verdict_json: qa-acceptance/run-20261205T182000Z/verdict.json
report: qa-acceptance/run-20261205T182000Z/report.md
counts: {PASS: 3, FAIL: 1, BLOCKED: 0}
failed: [R4]                 # requirement ids with FAIL
blocked: []                  # requirement ids with BLOCKED
next: "R4: 41-char names are saved without error; see steps 9-10"
```
````

`failed` + `blocked` give the caller a ready gate: send `failed` back to the implementer
with `report.md`, and resolve `blocked` (setup, permissions) before trusting the gate.
For the fix round, call again with `previous:` set to this run's `verdict.json`.

## 4. When the caller owns the final block

Many orchestrators already parse their own verdict format. Then the skill is the method
and the evidence, and the caller's block is the output. Do everything else the same (run
dir, requirement list, steps, `report` + `validate`), skip `acceptance-result`, and map:

| qa-acceptance | caller concept |
|---|---|
| overall `ACCEPTED` | pass |
| overall `REJECTED` | fail |
| overall `INCOMPLETE` (BLOCKED, no FAIL) | blocked / could not evaluate |
| requirement `FAIL`, `kind: explicit` | blocking finding (broken acceptance) |
| requirement `FAIL`, `kind: implied` | important (non-blocking) finding, unless the caller treats it as acceptance |
| requirement `BLOCKED` | a "what is missing / what unblocks it" item |
| `observations` | a real defect is a finding at the caller's own severity; a nit is optional; pre-existing when it predates the change |

Keep finding ids stable across rounds by deriving them from requirement ids (`QA-R4`), so
a re-run reports the same id as fixed or still failing. Put the evidence in the finding:
step numbers, screenshot paths, the replay command.

### Example: firstmate `qa` role

firstmate's `qa` role ends with one fenced `verdict` JSON block (`verdict`, `commit`,
`feedback[]` with `id`, `severity`, `what`, `where`), parsed by `bin/fm-workflow verdict`.
Mapping:

- `verdict`: ACCEPTED → `PASS`, REJECTED → `FAIL`, INCOMPLETE → `BLOCKED`. A wrong or
  unreachable acceptance is the role's `CHANGE-DIRECTION`, not a requirement FAIL.
- `commit`: the head sha the run tested (`run.json → revision.commit`, full sha preferred).
- Each FAIL → `{"id": "QA-R4", "severity": "BLOCKER" (explicit) | "IMPORTANT" (implied),
  "what": "<observed vs expected, step N>", "where": "<route/command/input> — evidence: <run_dir>/evidence/R4/09-shot.png"}`.
- Each BLOCKED → an item naming what is missing and what would unblock it.
- The role's own extra checks (cheap checks, test audit, boundary probes) add their own
  findings next to these; the skill doesn't replace them.
- The role's rules on severity, re-runs and disputed findings outrank this table.
