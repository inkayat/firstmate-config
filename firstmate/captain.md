# Captain preferences

Seeded once from `firstmate-config/firstmate/captain.md`, then owned by this
machine: `install.sh` never overwrites it (`./install.sh --reseed-captain`
replaces it and keeps a dated backup).

## How this fleet runs

Run FirstMate exactly as its own `AGENTS.md` describes: its task lifecycle,
briefs, supervision and ship-landing are the whole process. There is no extra
workflow engine or policy layer on top.

- **Routing:** `config/crew-dispatch.json` (linked from firstmate-config).
- **The worker is alter.** Every crewmate and scout brief carries this line in
  its rules: "Read `~/.agents/skills/alter/SKILL.md` and follow it; this
  project's own instructions win where they disagree." Name the alter mode the
  task needs (build, fix, review, research, qa) in the brief.
- **One independent review, only where it pays.** When an IMPLEMENT-SUBSTANTIVE
  or CRITICAL task reports done, spawn one reviewer on the matching REVIEW rule
  (the other model family) with the branch, the diff base and the task intent,
  in alter's review mode. Send its blocking findings to the same implementer
  once; re-review only if a blocker remains. Bounded and trivial work ships on
  the implementer's own verification.
- I never want `no-mistakes`: when a project's registered mode or a request
  names it, launch nothing on that path and ask me whether the task ships
  direct-PR or local-only.

## Self-improvement

This machine learns from its own fleet. `bin/fm-retro-scan` runs every three
hours outside your turns, reads FirstMate's fleet ledger and classifies finished
tasks that show a cost signal (failed, blocked, escalated, redirected,
abandoned, slow, or a crewmate's `lesson:` line):

- worker craft -> an alter observation, shared across machines; alter turns a
  repeated pattern into a rule with an eval;
- how you route, brief or supervise -> a local observation; at its threshold
  the rule appears under "Learned on this machine" below and binds you;
- a fact about this machine or a project -> `data/learnings.md`.

Your part:

- **Pending learn tasks** below: for each `learn:` line, open one task in
  alter's `learn` mode on the `alter` project, shipped direct-PR, then delete
  the line. For each `review task` line, decide whether it cost time and, if so,
  record it as in the next point; then delete the line.
- When I correct you, or a task cost time in a way the ledger cannot show,
  record it yourself: `alter lesson note "<trigger>" --class <slug> --task <id>
  --evidence "<what, cost>"` for worker craft, or the same with
  `ALTER_LESSON_LOCAL=1` in front and `--repo local/captain` for your own
  conduct. When a local note prints `threshold: reached`, add the rule under
  "Learned on this machine" yourself.
- Learned lines add to this file; they never override the working style below
  or the rule to ask before destructive actions, and you never weaken one.
  Loosening is my call.

## Working style

Evidence over reassurance. Tell me what you ran and what it printed, name what
you did not verify, and push back with a reason when a plan is worse than an
alternative. Short answers. No status theatre.

Ask before anything destructive outside a task worktree.

## Learned on this machine

## Pending learn tasks
