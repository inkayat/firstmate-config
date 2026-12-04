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
  A merge-pending ship seen by reconcile under its run's session has its
  `pr=` and copy bound to that run (`data/<task>/merge-bound`). An official
  relaunch by review activity (a new `spawn_gen` with the same `pr=` and copy)
  stays that ship, even after a rebase. Any other record of that id is only
  counted as `identity unverified` while its PR is open; it is never aged,
  archived or torn down by this run, and a run that recorded its session
  settles it.
- No run releases a task that another run still holds (an open round, an
  unreleased ship, a run the engine cannot read) or lists as merge pending:
  the same task and session can serve more than one run.

### Merge-pending ships

Delivery completes the run; the merge stays with the merge authority. A
merge-pending ship keeps its task and its copy until its PR merges: official PR
tracking is bound to the worker task, and official teardown of an open PR
closes its backlog item and its merge poll, which would record the work as
finished. The engine lists such a ship under `mergePending`, never `released`.
Official park-on-review owns its lifecycle: `install.sh` creates the
home-local `config/park-on-review` flag when it is absent, `fm-park.sh` parks
the idle worker once the PR only awaits review (task, PR, merge poll and copy
stay), review activity resumes it in the same copy, and merge-time cleanup
tears it down and returns the copy. Retirement is not completion. If a
delivered change needs more work after its ship is gone,
`next ... --reopen --reason <why>` reopens the run at its committing step with
the slots cleared; the engine offers a fresh ship launch whose Round checkout
creates the branch at the carried head. Make that commit available in the
project first, from origin or from its `fm-archive` remote.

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
   project's `fm-archive` remote, so ordinary teardown sees it landed.
2. Reads each merge-pending ship's recorded `pr=` from the forge, fresh, once:
   - open: the ship keeps its copy. One `waiting <n> merge-pending PR(s)
     holding a copy:` line lists each PR with its age, measured from the run's
     delivery (its last `complete` event in `retro.jsonl` beside the state),
     else from the official park record's `parked_at`; with neither it says
     `age unknown` (an age is never guessed). A wait over 7 days prints one
     `notify` line per task and PR; relay it to the captain.
   - merged: official merge-time cleanup, `fm-park.sh land <task>
     --if-eligible`, tears a parked lane down and returns its copy.
   - closed without merge (abandoned, or replaced by another PR): the exact
     forge head is pushed to `refs/heads/fm-archive/<task>-pr<n>` and verified
     like a ship head, the forge is read again and must still report that PR
     closed at that head, and only then is the ship torn down as in step 1
     (an unpublished local head is archived there too). The replacement's
     own task and record are separate and untouched.
   - no `pr=`, an unreadable forge, or any other answer: `kept`; nothing is
     released.
3. Archives and returns each unowned dirty copy (no live record, no lease, no
   running process): its tracked and untracked files over HEAD (never the
   branches, tags or stashes it shares with other lanes), and every nested
   repository with its uncommitted files and, when it has its own Git
   directory, every ref tip and stash entry, are pushed under
   `refs/heads/fm-archive/unowned/<project>/<slot>-<time>/` and verified. It
   then takes the slot's lease, confirms ownership, the nested repository list,
   each nested repository's files and ref tips, and the copy's content again,
   runs `git clean -ffdq`, and returns the slot with
   `treehouse return --force --if-lease-id <its lease>`. That is the only forced
   call. Ignored files are not archived: they are regenerable or seeded, and can
   hold credentials.
4. Leaves untouched, reported as `kept`, a copy whose HEAD carries commits that
   are on no remote and not in the archive, one with a running process, a task
   whose live record has another session, a task another run still holds, and
   the tasks of a run this engine cannot read (an older engine's state):
   reconcile those by hand.

It refuses, with the reason, an archive remote that is origin by any spelling,
alias (`insteadOf`/`pushInsteadOf`), fetch or push URL, before anything is
pushed; a push or verification that fails; a closed PR whose state or head
changed after its archive; an unreadable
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
