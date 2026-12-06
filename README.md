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
routing profile, clones alter into `ALTER_ROOT` if it is missing and runs its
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
`$FM_HOME/data/captain.md`) adds three things to stock FirstMate: every brief
points the crewmate at alter's skill, IMPLEMENT-SUBSTANTIVE and CRITICAL work
gets one cross-family review before ship, and the Captain acts on what the
retro scan (below) learns.

### Self-improvement

Each machine learns from its own fleet. `install.sh` turns on FirstMate's fleet
ledger (`config/fleet-ledger`) and, on macOS, loads a launchd job that runs
[`bin/fm-retro-scan`](bin/fm-retro-scan) every three hours, outside any Captain
turn (`FM_RETRO_SCAN=off` opts out; elsewhere schedule it with cron or a
systemd timer). The scan reads finished tasks, keeps those with an objective
cost signal (failed, blocked, repeated escalation, change-direction, a ship task
cleaned up without a merge, slower than `FM_RETRO_SLOW_HOURS`, or a crewmate's
`lesson:` line) and asks one headless model call (`FM_RETRO_MODEL_CMD`, default
`claude -p`) where the lesson belongs:

| Lesson | Recorded as | Becomes |
| --- | --- | --- |
| worker craft | a local alter observation | a learn task whose PR (one rule with its eval) you merge |
| Captain routing, briefing, supervision | a local observation (`local/captain`) | a line under "Proposed rules" in `data/captain.md`; it binds only after you approve it |
| machine or project fact | a line in `data/learnings.md` | context at the next session start |

Observations never leave the machine (alter's GitHub-backed store is opt-in and
off here), nothing learned binds until you approve it, and alter is always
called by path: an `alter` on PATH may be another tool.

Thresholds that need a learn task appear under "Pending learn tasks" in
`data/captain.md`, which FirstMate prints in every session-start digest. Without
a model command, the candidates are listed there for the Captain instead.

### Coming from the workflow-engine layout

The previous layout (workflow engine, policy sections, seventeen roles, frozen
core) is in this repository's history before the reset commit. After pulling
the reset:

1. Run `fm update` (or `./install.sh`). It clones alter if it is missing, removes the role-agent and skill links it used to own
   that no longer resolve, retires links into its old pinned-pack cache once
   alter is present, and warns when `data/captain.md` still names the retired
   policy layer.
2. Run `./install.sh --reseed-captain` (the old file is kept as
   `data/captain.md.bak-<timestamp>`), re-add any personal lines, end the old
   Captain session and start `fm` again.

### Where alter lives, and opting out

`ALTER_ROOT` defaults to `~/Developer/tools/alter`. To use another path, or to
keep alter off a machine, run the installer once with it set
(`ALTER_ROOT=~/tools/alter-agent ./install.sh` or `ALTER_ROOT=none ./install.sh`).
The choice is recorded in `~/.config/firstmate-config/env`, so `fm update` and
the scheduled scan follow it. A directory at `ALTER_ROOT` that is not an alter
checkout (an older tool with the same name, say) is never touched: install
fails and `fm update` refuses before moving any repository.

### Rolling back

`./install.sh --rollback` undoes what this layout added to the machine: it
unloads the retro scan job, turns the fleet ledger back off if this installer
turned it on, removes alter's links (`alter/install.sh --uninstall`; the alter
checkout and its observations stay), and restores the newest
`data/captain.md.bak-*`. Then check out the older firstmate-config commit, run
its `./install.sh`, and restart `fm`.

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
local guards and prints the source, branch, target and pin without fetching,
updating or installing.

Updates never force, stash, reset, rebase, push, or update project/secondmate
checkouts. If the FirstMate checkout moved and a later stage fails, the command
reports `PARTIAL UPDATE`; there is no multi-repository rollback. Fix the stated
error and re-run. Only `fm update complete` means every stage succeeded.

A running Captain is not restarted or notified. Instructions and skills it has
already loaded stay as they are; end that session and run `fm` again to adopt
updates.

**alter.** When alter is installed at `ALTER_ROOT` (default
`~/Developer/tools/alter`), `fm update` checks it in the same first step with the
same guards (Git root, a branch with an upstream, clean, no unfinished operation,
no local-only or diverged commits), so a problem there also refuses the update
before anything moves. After firstmate-config it fast-forwards alter; the
`install.sh` run that follows invokes alter's own installer. An absent alter is
cloned by that `install.sh` run; `ALTER_ROOT=none` skips alter entirely. Running crewmates keep the alter skill they loaded; new
tasks get the updated one. `alter update` does the same for alter alone, and
alter's shared skill pins live in alter.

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
| `ALTER_ROOT` (default `~/Developer/tools/alter`) | The alter worker agent checkout: cloned by `install.sh` when missing, linked by its own `install.sh` (`none` opts out) |

Do not commit credentials, host paths, project knowledge or runtime data here.
Project instructions outrank global defaults.

## Tests

Offline, fixture-isolated, macOS `/bin/bash` 3.2 compatible; CI runs them on
Ubuntu and macOS:

```sh
/bin/bash tests/install-launch.sh       # install, idempotence, retired links, captain reseed, launch
/bin/bash tests/update.sh               # fm update stages and refusals against local Git origins
/bin/bash tests/standalone-contract.sh  # standalone-root guards, read-only verify, machine state kept
```
