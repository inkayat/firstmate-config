## 8. Workflows, continued: copies, teardown and archives

The third part of section 8. Read `8-workflows.md` and `8-workflows-running.md`
first. This part governs every pool copy a workflow run holds and every
unowned copy left in a pool. It names no project, role or path of its own:
projects, live task records, roles and the archive remote come from
configuration (`$FM_HOME/projects/`, `$FM_HOME/state/`, the run's embedded
definition, `$FM_HOME/config/archive-remotes`).

### Who holds a copy

- The ship is the alias whose steps commit (`assignment.commits`). It keeps one
  task and session while its run is running; its later rounds are sends.
- A judge is every other alias. A judge gets a fresh task for every round:
  `next` offers `launch` with no worker, and the engine refuses a task or
  session that already served the run. The only send to a judge asks it to
  correct its own refused report.
- When the engine has recorded a judge's report (the state holds its decision
  inventory and the snapshot beside it holds the report), the run's `released`
  list names that judge: tear it down once the engine has recorded its report.
  Never keep a judge for a later round.
- A run is terminal when it is complete, closed, escalated or stopped. Stop a
  run you abandon or replace with `next ... --stop --reason <why>`, naming the
  new state file when it is superseded. Every judge of a terminal run is
  released. A ship is released only when its run is closed or stopped: an
  escalated run's ship waits for the captain, a complete run's ship for merge.
- A released id is acted on only while its live record carries the session the
  run recorded for it (`spawn_gen`); a reused task id belongs to another task.

### Merge-pending ships

Delivery completes the run; the merge stays with the merge authority. Official
teardown of a merge-pending ship closes its backlog item and its merge poll,
which would record the work as finished, so the engine lists such a ship under
`mergePending`, never `released`, and reconcile retires it only through the
official public path, `fm-park.sh park <task>`: the agent stops, and the task,
PR, merge poll and copy stay. Retirement is not completion. Official review
activity resumes a parked ship in the same copy, and official landing tears it
down after the merge. A parked copy stays leased until then: releasing it
while the work stays open needs an upstream FirstMate change, so report that
gap rather than tearing the ship down. If a delivered change needs more work
after its ship is gone, `next ... --reopen --reason <why>` reopens the run at
its committing step with the slots cleared; the engine offers a fresh ship
launch whose Round checkout creates the branch at the carried head. Make that
commit available in the project first, from origin or from its `fm-archive`
remote.

### Reconcile

Run `$FM_CONFIG_ROOT/bin/fm-reconcile run` at every session start and right
after recording any result that releases a task: each judge round, and every
transition that ends a run. Relay every `refused` line with its reason to the
captain; never retry with force or clean by hand. Reconcile
never passes `--force` to `fm-teardown.sh` and never touches a copy that a
live task record or a lease holds. It:

1. Tears down each released task through official `fm-teardown.sh <task>`. A
   ship head on no remote is first pushed without force to
   `refs/heads/fm-archive/<task>` on the archive remote, verified (the ref holds
   the exact head and every object is reachable from it) and fetched into the
   project's `fm-archive` remote, so ordinary teardown sees it landed. It parks
   each merge-pending ship as above, and reports a refused park as `kept`.
2. Archives and returns each unowned dirty copy (no live record, no lease, no
   running process): its tracked and untracked files over HEAD (never the
   branches, tags or stashes it shares with other lanes), and every nested
   repository with its uncommitted files and, when it has its own Git
   directory, all its ref tips, are pushed under
   `refs/heads/fm-archive/unowned/<project>/<slot>-<time>/` and verified. It
   then takes the slot's lease, confirms ownership and the copy's content
   again, runs `git clean -ffdq`, and returns the slot with
   `treehouse return --force --if-lease-id <its lease>`. That is the only forced
   call. Ignored files are not archived: they are regenerable or seeded, and can
   hold credentials.
3. Leaves untouched, reported as `kept`, a copy whose HEAD carries commits that
   are on no remote and not in the archive, one with a running process, a task
   whose live record has another session, and the tasks of a run this engine
   cannot read (an older engine's state): reconcile those by hand.

It refuses, with the reason, an archive remote that is origin by any spelling,
alias (`insteadOf`/`pushInsteadOf`), fetch or push URL, before anything is
pushed; a push or verification that fails; an unreadable
nested repository (its history would be unchecked); an `fm-archive` remote that
names another repository (a mismatched destination); a lease or owner that
appeared after the scan; a copy that changed after its archive; uncommitted or
nested work in a ship copy; and every `fm-teardown.sh` refusal.

### Archive remote

The default archive is `$FM_HOME/archive/<project>.git`, created bare on first
use. `$FM_HOME/config/archive-remotes` can name a shared one instead: a line
`<project> <url>` for one project, or `* <url>` for every project of the home.
Origin is never an archive remote.
An archive ref is recoverability, not publication: it never counts as a
pushed PR branch, a merge or task completion, and a PR is opened only through
the delivery step. Delete
`refs/heads/fm-archive/<task>` by hand only after its work is merged; reconcile
never deletes archive refs. `fm-reconcile archive-remote <project>` prints the
resolved remote.

### Worker copies

Test fixtures and every other scratch file live in the round's directory under
the worker's task data folder, never in the worktree. The round spec has the
worker confirm before reporting that no nested Git repository exists below its
worktree root; if one does, the worker reports blocked with its path and
preserves it.
