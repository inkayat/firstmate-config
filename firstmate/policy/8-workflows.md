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
which has neither. Seven workflows exist;
`bin/fm-workflow list` prints each with its `when`:

- Workflow `build-test-review`: implement, classify the risk of the change,
  independent QA, a fresh-context review whose findings a second worker
  verifies, a blocking security review when the change touches a sensitive
  surface, a ship-readiness check, delivery. For a task that changes behavior
  or code and whose requirement is clear enough to implement without a plan.
- Workflow `plan-build-test-review`: the same with a planner step first; every
  later step receives the plan. For a requirement a reasonable implementer
  could read two ways that behave differently, or too large to start without an
  ordered task list.
- Workflow `bug-fix`: diagnose to a red-capable reproduction, a failing
  regression test written by the test-engineer, the fix (which may not touch
  that test), then the same gates.
- Workflow `refactor`: one behavior-preserving change proven by the same checks
  before and after, then the same gates.
- Workflow `ui-build-verify-review`: a browser-visible change gets QA and then a
  real-browser verification with screenshot evidence before the review.
- Workflow `research-decide`: research from primary sources, options with one
  recommendation, a challenge, a recorded decision; changes no code.
- Workflow `delegated-build`: implement, then delivery through `no-mistakes`
  (see Composing with no-mistakes).

### Forcing

Every non-trivial code-changing task MUST run a workflow. Before the first
worker is launched, classify the task into one kind of
`workflows/selection.json` and resolve it with
`bin/fm-workflow select <kind> --delivery <direct-pr|local-only|no-mistakes>`
(`--delivery` is required where the delivery path decides the workflow, and
`select` refuses without it);
it prints `workflow: <name>` (start that workflow, below) or the one exception
that applies. Print that result with the section 0 block. The exceptions are a
closed list; nothing else exempts a task:

1. `trivial-chore`: a trivial or mechanical change fully specified in the
   brief (the `chore` role, or the narrowest fitting role, one worker).
2. `question-or-diagnosis`: a pure question, research or diagnosis that changes
   no code and records no decision (the researcher, scout, debugger or
   architecture role alone).
3. `captain-none`: the captain explicitly chose no workflow for this task
   (`bin/fm-workflow select <kind> --none "<the stated choice>"`).

A documentation-only task (`docs`) is outside the rule, not an exception: it
changes no behavior, so it runs no workflow. Resolve it all the same, before
its worker is launched, with `bin/fm-workflow select docs`, which prints the
`none: out-of-scope` result and is the check that the task is really
documentation: a change to a role, skill, workflow or policy file defines
agent behavior and is configuration, so classify it `feature` or `refactor`.

A task whose selected delivery path is `no-mistakes` is not a fourth way out:
it runs `delegated-build`. When unsure whether a task is trivial, it is not.
`bin/fm-workflow check` and `tests/workflows.sh` prove mechanically that every
non-trivial code-changing kind resolves to an existing workflow under every
delivery mode, that every workflow's roles exist and can produce their step's
output, and that every role in `roles/manifest.json` is bound by a workflow,
called by a bound role, or documented adhoc. They cannot prove that the Captain
classified the task correctly or ran `select`; the printed result is the audit
trail.

### Composing with no-mistakes

Official FirstMate (`AGENTS.md` section 7, "Selected delivery path and merge
authority") gives `no-mistakes`, when selected, sole ownership of review,
fixes, tests, documentation, push, PR and CI, and allows a separate review only
on the captain's explicit request. A workflow is that explicit request for its
own QA and review steps (section 7), but never on top of `no-mistakes`. So for
a `no-mistakes` task the forced workflow is `delegated-build`: the implementer
commits and shows what it ran (a result block), then Firstmate instructs that
same branch owner to deliver through `no-mistakes`. Do not send any workflow
round to a worker with an active `no-mistakes` run. It has no QA, review,
verification or security worker; all its
gates are observe-only, so no review gate blocks it; a change of direction can still
be raised early. It adds tracking, an evidence record and an early-exit outcome,
and nothing that holds work outside `no-mistakes` for a manual verdict. If the
change needs more rigor than `no-mistakes` gives, escalate whether to use
another path; never silently add a reviewer. The captain may withdraw the whole
workflow for a task with `captain-none`.

### Choosing

Pick the kind by what the task is: new or changed behavior with a clear
requirement (`feature`), with an ambiguous or oversized one
(`feature-unclear`), a reported defect (`bugfix`), a restructuring that must not
change behavior (`refactor`), a browser-visible change (`ui`), research that
must end in a recorded decision (`decision`). A pure question or diagnosis
(`question`) and trivial work (`trivial`) run no workflow. An explicit captain
choice of workflow, or of none, always wins. Section 7's no-reviewer default
applies to everything that runs no workflow.
