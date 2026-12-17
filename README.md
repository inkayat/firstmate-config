# firstmate-config

A thin configuration layer for official
[FirstMate](https://github.com/kunchenguid/firstmate) on its `main` branch:
the `fm` launcher and its Captain startup modes, `fm update`, crew routing, the
Captain preference template and machine-local setup. FirstMate itself runs as
upstream designed it - its lifecycle, briefs, supervision and ship-landing are
the process. Crewmates do the work with [alter](https://github.com/inkayat/alter),
a separate, self-improving worker agent.

Project instructions stay project-owned; credentials and operational state stay
outside this repository.

## Install

Use a persistent standalone checkout: the installer links live commands and
configuration back to it. **Do not install from a disposable task worktree.**

Have `git`, `pi`, and `omp` on `PATH`, plus Python 3 for the documented
replay and verification commands. On macOS, Apple's `/usr/bin/python3` may
require Xcode Command Line Tools; install them with `xcode-select --install`.
A separately installed, working Python 3 does not require Apple's tools solely
to provide `python3`. An unpinned installation selects FirstMate's experimental
`hc` backend: it needs Herdr Core 0.1.14 or newer, `jq`, and `treehouse`. A
classic `herdr` pin instead needs `herdr`, `jq`, and `treehouse`. See
[upstream's hc setup](https://github.com/kunchenguid/firstmate/blob/main/docs/hc-backend.md#setup)
for Core installation and binary resolution. `gh` and `bun` are needed for
full fleet behavior. Configure provider authentication in the harness you
intend to use; this installer installs no runtime tools and stores no credentials.

```sh
git clone https://github.com/inkayat/firstmate-config.git
cd firstmate-config
./install.sh
```

[`install.sh`](install.sh) creates the operational home, records the backend
in `~/.config/firstmate-config/env` and `$FM_HOME/config/backend`, links the
routing profile, clones alter into `ALTER_ROOT` at its reviewed commit if it is
missing and, once that checkout passes alter's identity check (below), runs its
installer, and installs the `fm` link
under `~/.local/bin`. Add that directory to `PATH`. Installation requires this
directory to be the Git root; a nested dotfiles copy is refused before machine
state is touched.

If FirstMate is missing, installation clones the manifest's official branch at
the validated commit and tracks that branch. An existing checkout is reported,
never updated or switched by the installer. Re-running installation reconciles
machine state; foreign links are reported as failures and never overwritten.

Reconciliation preserves an existing backend pin, including classic `herdr`.
If only one file has a pin, it supplies the backend for both. If the pins
disagree, the installer names both and stops without rewriting either.
The installer reads literal assignments in the generated env file without
executing it. Reconciliation removes obsolete vault fields from older
installer-generated files; custom shell code is refused rather than replaced.
The installer and launcher use FirstMate's tool presence checks for the
selected backend. A missing tool is an error, not a reason to choose a
different backend. The Core version and protocol checks happen upstream at
spawn, not during install or `fm --check`.

```sh
./install.sh --verify   # read-only drift report
fm --check                                      # resolve startup without launching
fm
```

`--check` and `--print-command` do not start a Captain, but their preflight can
create missing operational-home directories.

## Daily commands

| Command | Purpose |
| --- | --- |
| `fm` | Start the Pi Captain from any directory, preferring GPT-6.2 Sol medium |
| `fm --harness omp` | Use OMP explicitly; harness fallback is not automatic |
| `fm --model claude` | Choose a model preset for this launch only; also accepts `codex` or `grok` |
| `fm --check` / `fm --print-command` | Inspect startup resolution / the resolved command without launching |
| `fm update` | Fast-forward official FirstMate, then firstmate-config, then alter, then reconcile (cloning alter if it is missing) and verify this machine |

Startup `--model` and `--harness` flags work in either order; `--model` is not
an `update` option.

## Architecture

```text
fm → Pi Captain (default) or OMP Captain (--harness omp)
   → official FirstMate → selected runtime backend → Pi / OMP workers
```

FirstMate owns task lifecycle, delegation and worktree isolation. Classic
Herdr and Herdr Core provide separate runtime sessions and do not share
endpoints. Captain harness/model selection and worker routing are independent.

The Captain runs inside the FirstMate distribution checkout, not the launch
directory. It is multi-project: each task resolves its project separately from
an explicit path/name, the FirstMate registry, then the launch directory as a
hint if it is a Git project. Project instructions and skills are not preloaded
as global authority at startup; FirstMate's own `AGENTS.md` owns project
resolution.

### Captain startup model

[`captain-startup-models.tsv`](firstmate/captain-startup-models.tsv) owns the
ordered chain: GPT-6.2 Sol medium, then a harness-specific Sonnet medium fallback.
Rows for a different harness are ignored. Only an authoritative `UNAVAILABLE`
skips a candidate; `UNKNOWN` remains eligible. Launch output explains fallback
decisions.

The Sonnet fallback is `anthropic/claude-sonnet-5-5` on OMP and the unversioned
`pi-claude-code-provider/sonnet` alias on Pi. Claude Code resolves that alias;
it is not a version-pinned Sonnet selector. Its availability uses the provider's
`claude auth status` preflight because Pi's broker does not load extension
providers. OMP probes use `models --json --no-extensions` to avoid writing
FirstMate extension-load markers.

`fm --model codex|claude|grok` selects, respectively,
`openai-codex/gpt-6.2-sol`, `anthropic/claude-sonnet-5-5`, or `xai/grok-4.7`,
all at medium effort. A preset requires `AVAILABLE` for that exact model/effort.
Invalid, unavailable or unverifiable presets warn and use the unchanged default
chain on the same harness. Raw model ids are not accepted; nothing is persisted.
[`fm-captain-lib.sh`](firstmate/fm-captain-lib.sh) is the shared harness and
availability owner.

### Runtime backend

The launcher sources the env file before preflight, so its `FM_BACKEND`
assignment takes precedence over the caller's environment. With no non-empty
`FM_BACKEND`, the launcher uses the home pin, then `hc` if unpinned. If the
effective `FM_BACKEND` disagrees with the home pin, the launcher stops rather
than picking one. At spawn, upstream's separately authorized per-task
`--backend` ranks ahead of `FM_BACKEND`, then `config/backend`, then runtime
auto-detection and upstream's `tmux` default.

`hc` is experimental: upstream refuses `--secondmate` spawns on `hc`; it does
not advertise relaunch or verified liveness for this backend. `/afk` is
unavailable when the Captain itself runs in an hc terminal. Workers appear in
Herdr.app only when the app is bound to the same core session (`HC_SESSION`,
or `default` if unset). See [upstream limits](https://github.com/kunchenguid/firstmate/blob/main/docs/hc-backend.md#limits).

## Routing and the worker

[`crew-dispatch.json`](firstmate/crew-dispatch.json) has seven rules plus a
default, in FirstMate's own [schema](https://github.com/kunchenguid/firstmate/blob/main/docs/configuration.md#crew-dispatch-profiles-configcrew-dispatchjson):

| Rule | Profile |
| --- | --- |
| QUICK - trivial edit or in-repo lookup | OMP Haiku low, or GPT-6 Luna low |
| RESEARCH - answer lives outside the repo | OMP Sonnet 5.5 medium |
| IMPLEMENT - bounded feature, fix, tests, UI | OMP Sonnet 5.5 high, or GPT-6.2 Sol high |
| IMPLEMENT-SUBSTANTIVE - multi-component, structural, subtle | OMP Opus 5.5 high, or GPT-6.2 Sol high |
| CRITICAL - security, payments, migrations, data, races | OMP Opus 5.5 xhigh |
| REVIEW of Claude-built work | Pi GPT-6.2 Sol high |
| REVIEW of OpenAI-built work | OMP Opus 5.5 high |
| default | OMP Opus 5.5 high |

The Captain template ([`captain.md`](firstmate/captain.md), seeded into
`$FM_HOME/data/captain.md`) adds four things to stock FirstMate: every brief
points the crewmate at alter's skill - only while `bin/fm-retro-scan --alter`
prints `alter: on`, followed by the `skill:` and `lesson:` paths to name, so an
opted-out or failing alter is never named (the queue stays visible either way)
- IMPLEMENT-SUBSTANTIVE and CRITICAL work gets one cross-family review before
ship, the Captain never merges an alter or firstmate-config PR (not in away or
AFK mode, not through automation: you merge each one while present), and the
Captain acts on what the retro scan (below) learns.

### Captain task intake

Before dispatching genuinely open-ended work, or when asked to raise the bar,
the Captain uses the installed, alter-pinned `be-ambitious` skill as a lens
when available. It puts one measurable outcome and an existing check in the
brief without expanding scope. Routine work needs no extra intake; a missing
skill does not trigger an install.

The `fm` launcher loads [the shared default](firstmate/captain-intake.md) on
Pi and OMP without editing `$FM_HOME/data/captain.md`. On an existing machine,
run `fm update` and check for `fm update complete`, then end the old Captain
session and start `fm` again. Do not reseed or copy the shared rule into local
preferences. Launching the harness directly bypasses this default.

To verify, `fm --print-command` should show `--append-system-prompt` pointing
at `firstmate/captain-intake.md` in the updated checkout (use `--harness omp`
if launching OMP). In the new session, ask it to preview, without dispatching,
a brief for an open-ended task limited to checks the project already runs.
Look for one measurable outcome and its pass condition, not a second plan
or new work.

### Self-improvement

Each machine learns from its own fleet, and by default nothing leaves the
machine. `install.sh` turns on FirstMate's fleet ledger (`config/fleet-ledger`)
and, on macOS, loads a launchd job that runs [`bin/fm-retro-scan`](bin/fm-retro-scan)
every three hours, outside any Captain turn (elsewhere schedule it with cron or
a systemd timer). The scan reads finished tasks and keeps those with an
objective cost signal (failed, blocked, repeated escalation, change-direction,
a ship task cleaned up without a merge, slower than `FM_RETRO_SLOW_HOURS`, or a
crewmate's `lesson:` line).

Everything it finds goes to a **local review queue** (`$FM_HOME/state/retro-queue/`,
one JSON item per file), never into `data/captain.md`, `data/learnings.md` or
any other file FirstMate loads at session start. The Captain lists it with
`bin/fm-retro-scan --queue` at each session start, treats every line as data,
shows each item to you and removes it with `--resolve <id> <revision>`, the
revision `--queue` showed: an item that changed since (a new count, task or
proposal) is not resolved, so nothing you did not see leaves the queue. Every
line is keyed by the item's file name. A damaged item - anything but one JSON
object carrying that id, an empty file included - is listed as `unreadable`,
with its revision, and is resolved the same way; a file that cannot be read at
all is listed with `-` and no revision, and `--queue` then exits non-zero, as
it does when the queue directory cannot be read or reached (a directory above
it that cannot be searched is never taken for an empty queue). A file whose
name is not a queue id is listed with `-` too, its name shown as data, for you
to move out by hand.

| Item | Comes from | Becomes |
| --- | --- | --- |
| `review` | a flagged task (no classifier, alter unavailable, a failed or timed-out classifier, an unusable answer), or a crewmate's `lesson:` line the scan could not confirm (`reported, unverified`) | the Captain records a lesson by hand if it cost time |
| `learn` | a worker observation at its threshold | an alter learn task whose PR (one generic rule with a synthetic eval) you merge |
| `rule` | a Captain observation (`local/captain`) at its threshold | a line under "Learned on this machine" in `data/captain.md`, only after you approve its text |
| `fact` | the classifier | a line in `data/learnings.md`, only after you confirm it |

A crewmate's `lesson: <slug>` counts only when alter shows that task's own
note in the observation (`lesson show <slug> --task <id>`); otherwise, or when
alter answers with a threshold result the scan does not know, it is a `review`
item. Briefs give each crewmate its FirstMate task id for `--task`, so one miss
is one note. Resolving a `learn` or `rule` item keeps its count
(`$FM_HOME/state/retro-resolved/`): the same slug comes back only once the
observation has more distinct tasks, and then says `recurred`.

**Classification is an explicit opt-in.** With `FM_RETRO_MODEL=off` (the
default) no model is called and flagged tasks wait as `review` items.
`FM_RETRO_MODEL=claude ./install.sh` records the opt-in: each flagged task's
signals, kind, duration, harness, model and at most 8 status excerpts of 200
characters, plus the class names (slugs) of up to 40 worker and 40 captain
observations already recorded here, are then sent to Claude, off this machine.
URLs, absolute paths and e-mail addresses are masked and project and task names
are left out; masking is best effort, so treat the excerpts as sent. Claude runs
with no tools (`--tools ''`), no MCP servers, no session persistence and in safe
mode, from an empty directory. Every classifier is stopped at
`FM_RETRO_MODEL_TIMEOUT` seconds (default 120: TERM, then KILL 5 seconds later),
and only the answer of one that exited 0 is used. An absolute path to your own
classifier (reading the prompt on stdin) gets the same input. Its answer is
validated and stored as bounded JSON fields, never executed.

**What the Captain's model sees.** Whatever the Captain reads - queue items,
and observations it shows you with `lesson show` - goes to the Captain's own
model provider like the rest of its session, whether or not the classifier is
on. Keep secrets and customer data out of lesson notes.

alter is always called by path, only after it passes alter's identity check,
and always in local mode (`ALTER_LESSON_LOCAL=1`, whatever your environment
says): no fleet-owned call publishes an observation. Sharing one is a person's
explicit `bin/alter lesson ... --shared`. A task is marked seen only after its
result is stored; a failed write is retried on the next run. A scan setting
other than `on` or `off` stops the scan before it reads or writes anything.

### Coming from the workflow-engine layout

The previous layout (workflow engine, policy sections, seventeen roles, frozen
core) is in this repository's history before the reset commit. Move one
machine at a time, in this order:

1. Let in-flight tasks finish (or drain them), then end the Captain session. A
   Captain still running the old instructions would look for files the reset
   deletes.
2. If the machine already has a tool, directory or FirstMate project named
   `alter` (a different program), leave it exactly as it is: alter runs from
   `ALTER_ROOT` by path and keeps its data under `~/.local/share/alter-agent`
   and `~/.local/state/alter-agent`, so nothing collides. Choose an `ALTER_ROOT`
   that is not that tool's directory (the default `~/Developer/tools/alter` is
   fine when it is free).
3. Run `FM_RETRO_SCAN=off fm update` from the persistent checkout - or
   `FM_RETRO_SCAN=off ./install.sh` for the first run, since the setting is
   recorded from then on. It clones alter at its reviewed commit if missing,
   removes the role-agent and skill links it used to own that no longer
   resolve (only names the old layout really installed, each under exactly
   the path it gave them), hands the old pinned-pack links over to alter (and
   puts every one back if alter's install fails, even partway; anything else
   alter changed before failing is recorded for `--rollback`, not undone),
   records each of these link changes for `--rollback`, and warns when
   `data/captain.md` still names the retired policy layer. Then run
   `./install.sh --verify` and read its last line yourself: it must be
   `verify: 0 drift item(s), 0 failure(s)`. If this machine still runs the
   `fm update` of the previous layout, that older command knows neither alter
   nor its pin; run `FM_RETRO_SCAN=off ./install.sh` and `./install.sh --verify`
   from the updated checkout afterwards and read the last line.
4. Run `./install.sh --reseed-captain` (the old file is kept as
   `data/captain.md.bak-<timestamp>`, and the first such backup is recorded as
   the one a rollback restores) and re-add your personal lines from that
   backup.
5. Start `fm`.
6. If learn tasks should run here, register `https://github.com/inkayat/alter.git`
   as a FirstMate project under a name no other project uses (this repository's
   docs use `alter-agent`), as a checkout separate from `ALTER_ROOT`. Never
   rename, re-point or replace an existing project that is called alter.
7. Only then, when you want it, turn the scan on (`FM_RETRO_SCAN=on ./install.sh`)
   and, separately, decide whether to opt into the classifier.

A machine that ran an earlier alter (pack cache in `~/.local/share/alter`,
observations in `~/.local/state/alter`) is handled by alter's own installer:
links it made into that cache are handed over under exactly their name and
skill, nothing else there is touched, and earlier observations are copied only
when you run `bin/alter lesson import ~/.local/state/alter/observations`
yourself (see alter's README).

### Where alter lives, and opting out

`ALTER_ROOT` defaults to `~/Developer/tools/alter`. To use another path, or to
keep alter off a machine, run the installer once with it set
(`ALTER_ROOT=~/tools/alter-agent ./install.sh` or `ALTER_ROOT=none ./install.sh`).
The choice is recorded in `~/.config/firstmate-config/env`, so `fm update` and
the scheduled scan follow it. `FM_RETRO_SCAN=on|off` and `FM_RETRO_MODEL` are
recorded the same way. A value you set on the command line wins over the
recorded one for `./install.sh`, `fm update` and the scan, and `install.sh`
records it: `FM_RETRO_SCAN=off fm update` turns the scan off and keeps it off.
The env file stores each value in double quotes and is read back by the shell,
so `./install.sh` refuses an `ALTER_ROOT` or `FM_RETRO_MODEL` containing `$`,
`` ` ``, `"`, `\` or a control character before it writes anything; spaces,
quotes, `&` and `<` are kept exactly. Under `fm update` the same check runs in
the installer it calls during reconcile, after any fast-forwards, so a refusal
there can leave a partial update (see [Updating](#updating)). A relative
`FM_CONFIG_ENV` names a file in the directory `./install.sh` runs from and is
used as that absolute path, also in the scheduled job. While the scan is
scheduled, `FM_HOME` and `FM_BIN_DIR` must be absolute (the job runs from
another directory, where a relative one names something else); `./install.sh`
refuses a relative one before it writes anything.
The stop switches need no classifier: `FM_RETRO_SCAN=off` and `ALTER_ROOT=none`
work even when a recorded classifier no longer exists, which is checked only
when the scan is on. A Captain session keeps the environment it started with,
so an opt-out reaches the Captain's `--alter` check from its next session.

**Identity before anything runs.** `install.sh` (install, `--verify` and
`--rollback`), `fm update` and the scan run alter only from a checkout that
passes one check ([`stack_alter_check`](firstmate/fm-stack-manifest.sh)): an
absolute path outside `FM_HOME`, the root of a Git checkout whose origin is
exactly `alter_repo` in [`stack-manifest.tsv`](firstmate/stack-manifest.tsv), on
`alter_branch` tracking origin, clean (untracked files count, whatever
`status.showUntrackedFiles` says), with no commit missing from origin,
containing `alter_validated_commit` - the alter revision this configuration
was reviewed with, so an older alter is refused even from the right origin -
and shipping an executable `install.sh`, `bin/alter` and lesson wrapper
`skills/alter/scripts/lesson` and a `skills/alter/SKILL.md`, each a regular
file. A checkout that fails is never recorded, linked, scheduled for or run.
`fm update` runs no alter code before it moves alter, so it checks the
checkout's identity, origin, branch and clean status there, and the same
files and modes in the alter revision it is about to fast-forward to; an older
checkout, even one from before the lesson wrapper existed (alter's `main`
before https://github.com/inkayat/alter/pull/1), is fast-forwarded, and
anything that fails refuses the update before any repository moves. On such
a checkout `./install.sh` says `fm update` fast-forwards it. `ALTER_ROOT=none`
turns the scan off, and `bin/fm-retro-scan --alter` then prints `alter: off`,
so the Captain leaves the alter line out of briefs (it does the same on
`alter: unavailable`).

**The pin is a floor, and it must be on alter's `main`.** `alter_validated_commit`
must be an ancestor of alter's `origin/main` on every machine; HEAD may be
newer. A firstmate-config change that raises the pin is therefore usable only
after the alter commit it names is on alter's `main` with that exact SHA: merge
the alter change in a way that keeps its commit (a merge commit), or, if it
lands under a new SHA (squash or rebase), re-point the pin to the landed SHA in
the firstmate-config change and treat that as a new head (classify, review and
approve it again). Before merging the firstmate-config change, check
`git merge-base --is-ancestor <pin> origin/main` in an alter checkout. Which
merge method alter uses is the owner's decision. `fm update` reads the pin from
the firstmate-config revision it is about to move to and refuses before moving
anything when alter's `origin/main` lacks it; `fm update --check` reports it
from local refs (`ALTER_VALIDATED_COMMIT: ... (NOT in local origin/main ...)`;
local refs can be stale, so it is a diagnostic, not proof). An incoming
manifest `fm update` cannot read (a newer schema, say) also stops it before
anything moves; moving to that revision is then an attended step, which the
refusal spells out.

**Turning the scan off.** `FM_RETRO_SCAN=off ./install.sh` records the choice,
unloads this installer's launchd job, removes its plist (a plist it did not
write, or a loaded job with that label that no plist of ours backs, is reported
and left alone; if it is yours, `launchctl bootout gui/$(id -u)/com.firstmate-config.retro-scan`
removes it) and confirms with `launchctl print` that the job is gone; it
turns the fleet ledger back off if this installer turned it on. A `launchctl`
query that fails is a failure, never read as "not loaded". With the scan on,
verify reports a job that is installed but not loaded - or loaded from another
definition - as drift; the next run unloads the old registration first and
writes the new plist only once launchd confirms it is gone. The plist is
written as valid XML, so paths holding `&`, `<` or trailing spaces are kept
exactly; a path with a newline or tab, which launchd's line-based listing
cannot show, is refused by `./install.sh` before it writes anything (under `fm
update`, during reconcile after any fast-forwards, as above). "Current" means that the
definition `launchctl print` shows has exactly this plist's values, decoded:
the argument vector, `PATH` and `FM_CONFIG_ENV`, both log paths and the
interval, each compared as a whole value and shown once - and nothing else
that changes what runs: no other environment variable (launchd's own
`XPC_SERVICE_NAME` and `OSLogRateLimit` aside) and no program other than `/bin/bash`. The check
reads plist XML or launchd's `key = value` listing, chosen by the
definition's first line (never by text inside a value), top-level fields
only; only stubs printing those two forms were used to test it. If a real
launchd did not show one of those fields, or showed more, the job would be
reloaded or reported as failed, never reported as current.

### Rolling back

`./install.sh --rollback` undoes what this layout added to the machine. On
macOS it first unloads the retro scan job and checks that launchd no longer has
it; if that cannot be confirmed (a failed query, a stuck unload, a job it cannot
prove is its own), rollback stops there and changes nothing else, so a job that
is still loaded never outlives its settings. Run it from the logged-in macOS
session: elsewhere (over SSH without a console login, say) launchd's answer
can be an error, and rollback then stops safely. Off macOS it needs no `launchctl`.
Then it turns the fleet ledger back off if this installer turned it on, and
replays the link changes this layout recorded in
`$FM_HOME/config/.links-by-firstmate-config`, newest first: links it or alter's
installer created are removed only while they still have that exact text, and
links it removed or replaced (retired role and skill links, old pinned-pack
links) are put back where nothing else is now. It runs no alter code; links
that existed before this layout, the alter checkout and its observations stay,
under custom roots too. It restores `data/captain.md` from the backup the first
`--reseed-captain` recorded (whatever it contains; this layout's file is kept
as `data/captain.md.reset-<timestamp>`), once. It does not need the recorded
classifier to exist. Then check out the older firstmate-config commit, run its
`./install.sh`, and restart `fm`.

Rolling the fleet back by reverting this repository's `main` is an attended
step on every machine, not an `fm update`: the reverted revision's manifest
predates alter, and `fm update` refuses a manifest it cannot read before it
moves anything. In this order: end the Captain; run `./install.sh --rollback`
(the older installer refuses links that alter now owns); then
`git -C <this checkout> fetch origin`, read what changes
(`git -C <this checkout> log HEAD..origin/main`), and
`git -C <this checkout> merge --ff-only origin/main`; run that revision's
`./install.sh`, then its `./install.sh --verify`, and read the last line; then
start `fm`.

## Updating

```sh
fm update
```

[`bin/fm-update`](bin/fm-update) checks **both** repositories before changing
either, then fast-forwards the FirstMate checkout's explicit `main` branch,
fast-forwards this standalone firstmate-config checkout, and runs its
`install.sh` and `install.sh --verify`. Configuration updates target this
checkout itself, never a dotfiles parent or another project. A nested config
root is refused. Update and reconciliation do not switch a pinned backend or
install or update runtime tools.

Both working trees must be clean and fast-forwardable with configured
upstreams. FirstMate must
use the manifest's exact official origin
([`stack-manifest.tsv`](firstmate/stack-manifest.tsv)), check out `main`, track
`origin/main`, and set local `origin/HEAD` to that same branch. No unfinished
Git operation or local-only commits are accepted. `fm update --check` verifies
local guards and prints the source, branch, target and pins without fetching,
updating or installing, including whether the local `origin/main` of alter
contains the reviewed alter revision.

Updates never force, stash, reset, rebase, push, or update project/secondmate
checkouts. If the FirstMate checkout moved and a later stage fails, the command
reports `PARTIAL UPDATE`; there is no multi-repository rollback. Fix the stated
error and re-run. Only `fm update complete` means every stage succeeded.

A running Captain is not restarted or notified. Instructions and skills it has
already loaded stay as they are; end that session and run `fm` again to adopt
updates.

**alter.** When alter is installed at `ALTER_ROOT` (default
`~/Developer/tools/alter`), `fm update` checks it in the same first step with the
same guards plus alter's identity check - against the pin of the
firstmate-config revision it is moving to - so a problem there also refuses the
update before anything moves. After firstmate-config it fast-forwards alter on
its branch; the `install.sh` run that follows checks it again and invokes
alter's own installer. An absent alter is cloned by that `install.sh` run (and
checked only then); `ALTER_ROOT=none` skips alter entirely. Running
crewmates keep the alter skill they loaded; new tasks get the updated one.
`bin/alter update` (by path) does the same for alter alone, and alter's shared skill pins
live in alter. `fm update` is verified only when the last line of
`install.sh --verify` is exactly `verify: 0 drift item(s), 0 failure(s)`.

### Switching an existing home (separate maintenance)

Updating firstmate-config does not authorize or perform a switch. For an
explicitly approved switch, schedule a maintenance window, confirm the new
backend's prerequisites and limits, and back up the two pin files. Set
`$FM_HOME/config/backend` to `hc` and `FM_BACKEND="hc"` in the machine-local
env file for that same home. From the persistent checkout, run
`./install.sh --verify` and `fm --check`; confirm no drift and
`FM_BACKEND=hc`. The next Captain launch picks up the new default; an existing
Captain keeps its launch environment.

To roll back the default, restore both pin files and verify again. Either
direction affects future launches and spawns only. Historical tasks keep
their recorded backend and endpoint; keep its tools available until those
tasks finish. Do not migrate endpoints or stop workers as part of the switch.

### Moving a fork installation to official

Installations that followed the retired `https://github.com/inkayat/firstmate.git`
fork retain that origin and `inkayat-main`. `fm update` refuses that layout
before contacting any remote; `install.sh` only warns and leaves it unchanged.
There is no `--migrate`, `--bootstrap` or automatic source conversion. Changing
an existing FirstMate source is separate, explicitly authorized maintenance,
with no Captain or worker using that checkout. This source port does not
perform or authorize that conversion.

## Machine-local state

| Location | Purpose |
| --- | --- |
| This standalone checkout | Tracked routing, Captain template and launchers |
| `FIRSTMATE_ROOT` (default `~/Developer/tools/firstmate`) | Official FirstMate distribution checkout |
| `FM_HOME` (default `~/.firstmate`) | Project registry, preferences, task/runtime/session state and local data |
| `~/.config/firstmate-config/env` | Machine-local path resolution and launcher backend pin |
| `ALTER_ROOT` (default `~/Developer/tools/alter`) | The alter worker agent checkout: cloned by `install.sh` at its reviewed commit when missing, linked by its own `install.sh` after the identity check (`none` opts out) |
| `$FM_HOME/state/retro-queue/` | The retro scan's local review queue: data for the Captain, never loaded as instructions |

Do not commit credentials, host paths, project knowledge or runtime data here.
Project instructions outrank global defaults.

## Changing this repository

A change to this repository reaches every machine on its next `fm update`, so
nothing here merges itself and no automation approves anything: there is no
auto-merge, no bot approval and no merge job. A human merges each PR while
present; a Captain never merges one, in away or AFK mode included, and the
same holds for alter's PRs.

The reset that introduced this layout deletes the previous layout's protected
self-improvement paths, and it adds a scheduled self-improvement entry point
(`bin/fm-retro-scan`, its launchd job in `install.sh`, `tests/retro-scan.sh`).
Under the previous `main`'s rules (`firstmate/frozen-core.json` and
`firstmate/self-improvement/README.md` at that commit, "Attended approval for a
frozen-core amendment") such a change is a frozen-core amendment, and those
rules govern its merge:

- Classify it with that base commit's own checker, never the head's. The PR
  body names it as a frozen-core amendment and includes the trusted checker
  output; the private record below stays out of the PR.
- Present to the approving human the protected paths, the trusted
  classification, and QA, review and security evidence for the exact head,
  with any declared limits.
- The human approves that amendment explicitly in the attended channel. Keep
  a private record outside the repository: the approving human, the time and
  their verbatim instruction including its scope; the full PR URL, full
  lowercase head SHA, target branch `main` and full lowercase target SHA; and
  references to the classification and the QA, review and security evidence
  presented.
- Immediately before merging, re-run the trusted classification and match the
  live PR and target tip against the record. If the checker output, URL, head,
  target branch, target SHA or evidence changed or cannot be verified, stop:
  fresh evidence and a new explicit approval; never copy a new SHA into an old
  approval.
- An approval to prepare the amendment does not authorize publishing or
  merging it. A forge review, comment or account match from the shared owner
  credential, a passing CI run or an agent's report is not approval; no worker
  or bot may issue, enter or accept one.

Later changes to the self-improvement loop (`bin/fm-retro-scan`, the scan's
schedule and settings in `install.sh`, `tests/retro-scan.sh`, the
self-improvement section of `firstmate/captain.md`) and to alter's pinned
revision in `firstmate/stack-manifest.tsv` deserve the same exact-head human
approval.

## Tests

Offline, fixture-isolated, macOS `/bin/bash` 3.2 compatible; CI runs them on
Ubuntu and macOS:

```sh
/bin/bash tests/install-launch.sh       # install, idempotence, alter identity, retired links, scan state, rollback, launch
/bin/bash tests/update.sh               # fm update stages, refusals and the exact verify summary against local Git origins
/bin/bash tests/standalone-contract.sh  # standalone-root guards, read-only verify, machine state kept
/bin/bash tests/retro-scan.sh           # the retro scan: candidates, local-only alter calls, the review queue, opt-in classifier
```
