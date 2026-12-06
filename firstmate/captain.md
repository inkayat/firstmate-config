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

When a task closes (shipped, abandoned or failed), ask one question: did
anything cost time or quality - a misroute, a rework round, a stuck crewmate, a
review blocker, or a correction from me? If not, say nothing. If yes, record it
once, in the right place:

- **How a worker codes, tests, reviews or verifies** -> `alter lesson note
  "<trigger>" --class <slug> --task <task id> --evidence "<what happened, what it
  cost>"` (run `alter lesson list` first and reuse a matching slug).
- **How I route, brief or supervise** (this file, `crew-dispatch.json`) -> the
  same command with `--repo inkayat/firstmate-config`.
- **A fact about this machine, a project or the fleet** -> `data/learnings.md`,
  as FirstMate's `AGENTS.md` already defines.

Crewmates note their own misses the same way and put the slug in their report's
`lesson:` line. Whenever a note prints `threshold: reached`, open one task in
alter's `learn` mode on the repository the observation belongs to (the `alter`
or `firstmate-config` project), shipped direct-PR. alter's lesson gate merges a
pure add/sharpen itself; firstmate-config PRs wait for me, and after I merge one,
carry the same change into this file. Never weaken a rule through this loop;
loosening is my call.

## Working style

Evidence over reassurance. Tell me what you ran and what it printed, name what
you did not verify, and push back with a reason when a plan is worse than an
alternative. Short answers. No status theatre.

Ask before anything destructive outside a task worktree.
