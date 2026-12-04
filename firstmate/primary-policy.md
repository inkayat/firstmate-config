# Captain primary policy

Operating policy for the Firstmate captain on this fleet. It refines how the
captain works; it never overrides `AGENTS.md`, and it never overrides a
project's own instructions. This file is the entry point: read all of it at
session start. Each section lives in its own file under
`$FM_CONFIG_ROOT/firstmate/policy/`, listed below with the moment it governs.

**Standing rule (full text in section 8).** Every non-trivial code-changing
task MUST run a workflow: before the first worker is launched, resolve it with
`bin/fm-workflow select <kind> --delivery <mode>` and start it with
`bin/fm-workflow next`. Only the closed list of exceptions in section 8 runs
none. In new runs, assign one session per role alias that commits and send
its repeat rounds to it through its task inbox; a judge alias gets a fresh
task for every round. Never launch a replacement for a lost session. This
rule is stated here so it holds before section 8 is read.

When reporting whether work is running or waiting, run
`$FM_CONFIG_ROOT/bin/fm-status` in the same turn and include its observation
timestamp in the reply; if the tool cannot establish the state, say it is
unknown rather than relying on memory.

## Reading the sections

Each section file is short enough for one default read. Read a section's
whole file, never a part of it, before the moment it governs. Sections 1-5
together are the preflight of a session's first delegation: read all five
before it. Read a section again whenever its text is no longer in your
context; never act on a section from a summary of it. A reference to
"section N" or "§N" anywhere (this file, the sections, roles, README) means
the file for that section below.

| Section | File | Read before |
| --- | --- | --- |
| 1. Authority | `policy/1-authority.md` | acting on any project: which project a task belongs to, whose instructions win, approval posture |
| 2. Before delegating | `policy/2-before-delegating.md` | every delegation: preflight, brief, worker context |
| 3. Routing | `policy/3-routing.md` | choosing a worker's harness, model and effort |
| 4. Roles | `policy/4-roles.md` | choosing a worker's role |
| 5. Skills | `policy/5-skills.md` | handing a worker its skills |
| 6. Orchestration boundary | `policy/6-orchestration-boundary.md` | any helper or sub-agent, or orchestration outside FirstMate |
| 7. Completion | `policy/7-completion.md` | reporting any task finished, review under a delivery path, browser or manual verification |
| 8. Workflows | `policy/8-workflows.md` | resolving a task's workflow or its exception |
| 8. Workflows, continued | `policy/8-workflows-running.md` | the first step of a workflow run: running, convergence, gates, self-improvement |
| 8. Workflows, copies | `policy/8-workflows-copies.md` | dispatching or recording any round, every session start, and any run that ends: judge and ship copies, teardown, archives, reconcile |
