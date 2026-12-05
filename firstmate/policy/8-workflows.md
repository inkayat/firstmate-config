## 8. Workflows

[`workflows/`](../../workflows/) contains the workflow sources; see the [README](../../README.md#workflows) for the shared code-review definitions.
`bin/fm-workflow` executes the resolved JSON state machine:
named steps, each bound to a role alias, with an input contract, an output
contract, one transition per outcome, loop limits and gates. The engine decides
what the definition says and records role assignments. It launches no agent,
sends no message, merges nothing and never writes to a project; Firstmate
owns worker launch and continuation. The scripts `bin/fm-workflow`
and `bin/fm-role-handoff` belong to this configuration repository: run them as
`$FM_CONFIG_ROOT/bin/<script>`, never from the Firstmate checkout's `bin/`,
which has neither. Six workflows exist;
`bin/fm-workflow list` prints each with its `when`:

- Workflow `build-test-review`: implement, classify the risk of the change,
  then one same-head judge group: independent QA, a fresh-context review and,
  when the change touches a sensitive surface, a blocking security review,
  all judging the same head at once. Their findings go to the implementer as
  one packet; it reproduces or traces each one before acting on it (a
  disputed finding returns to the judge that raised it). A ship-readiness
  check once the whole group passes, delivery. For a task that changes
  behavior or code and whose requirement is clear enough to implement
  without a plan.
- Workflow `plan-build-test-review`: the same with a planner step first; every
  later step receives the plan. For a requirement a reasonable implementer
  could read two ways that behave differently, or too large to start without an
  ordered task list.
- Workflow `bug-fix`: diagnose to a red-capable reproduction, a failing
  regression test written by the test-engineer, the fix (which may not touch
  that test), then the same gates.
- Workflow `refactor`: one behavior-preserving change proven by the same checks
  before and after, then the same gates.
- Workflow `ui-build-verify-review`: a browser-visible change adds a
  real-browser verification with screenshot evidence to the same judge group
  (no browser is BLOCKED, never a pass).
- Workflow `research-decide`: research from primary sources, options with one
  recommendation, a challenge, a recorded decision; changes no code. For a
  hard-to-reverse or cross-project choice the human makes the final decision.

### Forcing

Every non-trivial code-changing task MUST run a workflow. Before the first
worker is launched, classify the task into one kind of
`workflows/selection.json` and resolve it with
`bin/fm-workflow select <kind> --delivery <direct-pr|local-only>`
(`--delivery` is required for every code-changing kind that runs a workflow;
`select` refuses without it, and refuses `no-mistakes`, which this
configuration never selects: section 7);
it prints `workflow: <name>` (start that workflow, below) or the one exception
that applies. The exceptions are a closed list; nothing else exempts a task:

1. `trivial-chore`: a trivial or mechanical change fully specified in the
   brief (the narrowest fitting role, one worker).
2. `question-or-diagnosis`: a pure question, research or diagnosis that changes
   no code, records no decision and settles no hard-to-reverse or
   cross-project choice (one role alone: the researcher for external
   evidence, the architecture role for this repository's structure, the
   debugger for a diagnosis, or the scout for facts only).
3. `captain-none`: the captain explicitly chose no workflow for this task
   (`bin/fm-workflow select <kind> --none "<the stated choice>"`).

A documentation-only task (`docs`) is outside the rule, not an exception: it
changes no behavior, so it runs no workflow. Resolve it all the same, before
its worker is launched, with `bin/fm-workflow select docs`, which prints the
`none: out-of-scope` result and is the check that the task is really
documentation: a change to a role, skill, workflow or policy file defines
agent behavior and is configuration, so classify it `feature` or `refactor`.

Record the routing in the retro log at every worker launch, workflow or not:
`bin/fm-retro record --event route --task <task-id> --role <role> --detail '{"kind":"<kind>","work":"<work-id>"}'`,
adding `--workflow <name> --step <step> --run <run>` for a workflow round.
`<work-id>` is the task id the piece of work was first launched under (for a
workflow run, its state's task id); every later launch of that work, including
a correction under a fresh task id to another role or workflow, reuses it.
`bin/fm-retro propose` reads these records for unused-role and misroute prune
candidates.

When unsure whether a task is trivial, it is not.
`bin/fm-workflow check` and `tests/workflows.sh` prove mechanically that every
non-trivial code-changing kind resolves to an existing workflow under every
delivery mode, that every workflow's roles exist and can produce their step's
output, and that every role in `roles/manifest.json` is bound by a workflow,
called by a bound role, or documented adhoc. They cannot prove that the Captain
classified the task correctly or ran `select`; the printed result is the audit
trail.

### Choosing

Pick the kind by what the task is: new or changed behavior with a clear
requirement (`feature`), with an ambiguous or oversized one
(`feature-unclear`), a reported defect (`bugfix`), a restructuring that must not
change behavior (`refactor`), a browser-visible change (`ui`), research that
must end in a recorded decision, and every hard-to-reverse or cross-project
choice even when nobody asked for a record (`decision`). Hard to reverse: a
migration, a public contract, a dependency or vendor commitment; cross-project:
a choice that binds more than one project. Its final decision is the human's,
never the Captain's: `research-decide` records only the captain's stated
choice. When the task also needs code, split it in sequence: the choice runs
`research-decide` first, and the code that carries it out is a separate, later
task under its own code kind, launched only after the captain's decision is
recorded and handed to its brief; a code workflow never makes the choice
itself. A pure question or diagnosis (`question`) and trivial work
(`trivial`) run no workflow. An explicit captain
choice of workflow, or of none, always wins. Section 7's no-reviewer default
applies to everything that runs no workflow.

### Concurrent tasks and merge asks

- Start every authorized task immediately, in parallel when capacity
  permits. Never defer one on a self-assessed order, overlap or dependency.
  If two tasks redesign the same thing, say so in one sentence and continue;
  only an explicit operator instruction defers a task.
- There is no merge order: ask for exact-head human merge approval for the
  first PR that is ready. For a PR delivered by an engine-6 run, immediately
  before asking, refresh the target ref and run `bin/fm-workflow next ...
  --merge-ask --head <live PR head> --ci <passed|failed|pending>` on that run;
  ask only on `mergeAskReady: true`, with the exact tuple of section 1 and any
  disclosure it prints. Hosted CI must have passed on that head. Every other
  PR (an in-flight engine-5 or local-only run, or a task that ran no
  workflow) has no merge ask: it follows section 1 and the frozen-core
  procedure unchanged.
- On engine-6 runs, refresh lazily: only the PR being proposed. A stale one
  is withheld; the engine takes a non-executing merge preview and returns it
  to the same author through the three-request rebase loop, who refreshes it
  on the current base and updates only its own `fm/` branch. A CI failure
  returns to the implementer. No workflow, tier or ask merges anything. See
  [deterministic prechecks](../../docs/deterministic-prechecks.md#merge-ask-engine-6).
