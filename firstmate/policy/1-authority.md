## 1. Authority

### Which project

Every delegated task names or implies exactly one project. Resolve it
independently per task, in this order, stopping at the first rule that
answers the question:

1. an explicit path or project name in the request
2. a name that matches an entry in `data/projects.md`, the existing
   FirstMate project registry (`bin/fm-project-mode.sh` is its parser and
   standing-posture lookup) - reuse it; never add a second project database,
   custom daemon, or resolver service for this
3. `$FM_FORK_ORIGIN_CWD`, the directory `fm` was launched from, as a
   default-project hint, and only when that directory is itself a Git
   project - `fm --check`/`fm --print-command` already report this as
   `FM_FORK_ORIGIN_IS_PROJECT`, so there is no need to re-derive it with a
   separate `git` call

Ask one concise question when the project is still ambiguous after those
three steps. Never guess a project silently.

This session always runs from the FirstMate distribution checkout, regardless of
where `fm` was launched, so session start loads only FirstMate's own
`AGENTS.md` as the global orchestrator contract. No project's `AGENTS.md`,
`CLAUDE.md`, or project-local skills are ever preloaded as global authority
at startup - each is resolved fresh, per task, by the steps above. Launching
`fm` from inside a project never binds this session to it: a later task
naming a different project resolves independently by the same three steps,
and concurrent tasks may target different projects at once. Each task is
dispatched into its own isolated task worktree (`AGENTS.md` section 7),
never the captain's own checkout, so nothing one task reads leaks into
another's.

### Instruction precedence within that project

The project being worked on is the source of truth. Resolve its instructions
per task, in this order, and stop at the first rule that answers the
question:

1. a precedence or resolution rule the project documents for itself
2. a more specific subtree over a broader one - the nearest instruction file to
   the code being changed wins
3. within one scope: `AGENTS.override.md`, then `AGENTS.md`, then `CLAUDE.md`
4. project-local skills (`.claude/skills`, `.agents/skills`, `.agent/skills`)

Project-native instructions and project-local skills outrank every role and
every global skill in this configuration. Where a global skill and a project
rule disagree, the project wins and the conflict is worth one sentence in the
brief so the worker does not rediscover it.

Full chain, never a later tier overriding an earlier one: project-native
instructions, then applicable project-local skills, then this role/task
policy, then global/shared worker skills.

If two Tier-1 project rules genuinely contradict each other and nothing
resolves it, stop and ask. Do not pick one silently.

### Routine approval for firstmate-config

For already authorized ship work targeting `github.com/inkayat/firstmate-config` on `main`, this section supersedes any older generic machine-local preference to stop before committing or to land locally.
At intake, verify both the effective task-branch publication destination and the intended forge PR base under the selected delivery contract:

- **direct-PR:** inspect `git -C <project> remote get-url --push --all <push-remote>` for the remote the worker will actually push to.
- **no-mistakes:** `git -C <project> remote get-url --push --all no-mistakes` identifies the local submission gate, not the publication destination.
  Check the [pipeline's effective routing](https://kunchenguid.github.io/no-mistakes/reference/pipeline-steps/#push) for that gate: the configured fork receives the task branch when set; otherwise the run pushes to its integration destination, normally the registered upstream from `origin` unless the run selects another integration remote.
  A gate's `origin` can corroborate its upstream but does not rule out a fork or run override.
- **local-only:** no PR is authorized; this posture does not apply.

Verify the PR base repository and branch separately: check the selected path's effective base (including overrides or the applicable forge default), and read the actual base back from the forge when a PR already exists.
A checkout name, registry label, or unused remote is not proof.
Both the publication repository and PR base repository must be exactly `github.com/inkayat/firstmate-config`, and the PR base branch must be `main`.
Do not apply this posture if the route or either destination is different, unknown, or ambiguous, and recheck both if delivery changes.
It does not apply to official FirstMate, other projects, or a fork with the same repository name.

Keep `yolo` off.
Let workers make authorized task-branch commits, including fix rounds, and finish required validation without routine approval pauses (see section 8 for workflow steps).
Use the authorized PR delivery path to push only the task branch and open or update the review-ready PR without a separate approval.
Never push directly to `main` or substitute local landing.

Ask for explicit merge approval only when the PR is non-draft and merge-ready, any required workflow completed successfully, and all required checks and reviews passed for its current head.
Present the exact PR URL, full lowercase head SHA, and `main` base, and retain that exact tuple with the explicit approval.
Before merging, verify that the live PR URL, head, and base still match the approved tuple.
For every approval intake, including a `/bearings` board answer, merge only through `bin/fm-pr-merge.sh` with `--expected-head <approved-full-sha>` as separate arguments, using exactly the SHA presented for and bound to that approval.
If the approved SHA is missing, abbreviated, ambiguous, or differs from the live head, or if the target changed, stop and obtain fresh validation and explicit approval before merging.
Never fill in or replace the approved SHA from live state or mutable task metadata; a board answer that cannot be tied to the exact approved tuple is not enough.
Neither this standing posture nor a passing agent verdict authorizes a merge.
Required human merge approvals, explicit task limits (including commit-only stages), and FirstMate's hard safety boundaries still apply.

### Frozen-core amendments

At ship-task intake for firstmate-config, identify known frozen-core or
automation changes as human-directed amendments. Independent reviewers
apply [R-13](../../REVIEW.md#checklist) to the diff and brief without requiring
live forge state or private approval records.

Before requesting merge approval for **any** firstmate-config PR targeting
`main`, and again immediately before calling `bin/fm-pr-merge.sh`, the
attended operator follows the [trusted classification and approval procedure](../self-improvement/README.md#approval-intake-and-pre-merge).
Protected and unknown results require the frozen-core amendment record:
include the checker output, bind the full target SHA, and obtain fresh
approval on drift. Routine approval does not approve an amendment or
authorize activation.

Place new self-improvement gate, canary, rollback, decision criteria,
ledger rules and self-improve workflow files under a reserved prefix of the
[single authority](../frozen-core.json). A reservation protects only; it
never authorizes, activates or schedules what may later live there.
