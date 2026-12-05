# firstmate-config

A reproducible configuration layer for official
[FirstMate](https://github.com/kunchenguid/firstmate) on its `main` branch:
Captain startup, worker routing, roles, shared skills, and machine-local setup.
This standalone repository remains the active configuration source.
Project instructions stay project-owned;
credentials and operational state stay outside this repository.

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
routing profile, shared skills and OMP role agents, and installs the `fm` link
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
| `fm update` | Fast-forward official FirstMate, then firstmate-config, then reconcile and verify this machine |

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
as global authority at startup. The exact precedence belongs to
[primary policy §1](firstmate/policy/1-authority.md#which-project).

### Captain policy

[`primary-policy.md`](firstmate/primary-policy.md) is a short entry file the
Captain reads whole at session start: the standing workflow rule and an index
of the policy sections. Each section is its own file under
[`firstmate/policy/`](firstmate/policy/), read in full before the moment
it governs (sections 1-5 before a session's first delegation, section 8 before
a workflow, section 7 before reporting completion). Every file stays well under
the 300 lines a default OMP read was observed to stop at, so no section depends
on a long read reaching it. `tests/policy.sh` enforces the index, the size
limits and the section numbering.

The entry file also asks for a same-turn `$FM_CONFIG_ROOT/bin/fm-status`
([source](bin/fm-status)) read, with its observation time quoted, before any
claim that work is running or waiting; it is not on PATH. It prints one
`FM-STATUS BEGIN v1` ... `FM-STATUS END` block, then one line outside it asking
the Captain to relay the block unchanged as its whole reply about running or
waiting work. The block has fixed keys and one row per task, from the official
fleet snapshot and the workflow state files: session presence, current state,
workflow step and step age, wait age and the age of the latest matching status
event, and open decisions, all relative to the `observed:` time. Every value comes
from the tool; no source free text (a worker's detail, a reason, a decision
summary) ever enters it. A task's workflow step comes only from a current slot
binding (worker, round and session) in a running workflow. A waiting task's wait
onset is always unknown. The inventory line covers the main home only;
secondmate homes' child tasks are counted or marked unknown, never listed.
Whatever its sources cannot establish is `unknown(<reason>)`, from a closed
reason list in the script header. An unreadable snapshot gives a block with no
task and no value, only `observed: unknown(<reason>)`, the tool's own
`attempted:` time and `fleet: unknown(<reason>)`, and exit status 1.
`fm-status --debug` prints the same rows with their source text for
investigation, without block markers; it is never a status reply.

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

External shared skills are pinned by commit in
[`skills/external.lock`](skills/external.lock); `fm update` never moves a pin.
To move one, review the upstream diff, change the sha, and commit.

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

### Retired configuration-owned tools

`fm board`, `fm bot`, `fm doctor`, `fm version`, the `ponytail-update` launcher,
the bot-builder skill, slash-command entries (including `/tlw`), the Pi Ponytail
package/settings reconciler and the documentation site are no longer provided.
The pinned shared Ponytail skills in `skills/external.lock` remain unchanged.

Installation does not delete old links, bot definitions/receipts, board state,
or watcher hooks, and it never overwrites an existing `data/captain.md`.
Machine-owned Pi settings and preferences remain untouched. An existing
`state/bots.check.sh` may still refer to the removed bot executable; its owner
must inspect and retire that hook under separate authority before adopting the
new source. No retirement or migration command is supplied here.

After this candidate is approved and published, reconcile only from the
persistent standalone checkout with `./install.sh`, then run
`./install.sh --verify`, `fm update --check` and `fm --check`. An existing fork
must first be resolved through the separate source-maintenance boundary above.
End the old Captain session and all its workers before activation; start a new
`fm` session afterwards. An uncommitted worktree is not an installation.

## Routing

[`crew-dispatch.json`](firstmate/crew-dispatch.json) owns ten semantic categories
and a DEFAULT catch-all. Substantive work prefers Opus 5.5, bounded work may use
Sonnet 5.5, and trivial work uses Haiku/Luna. GPT-6.2 Sol supplies cross-family
routes and implementation alternatives; Astra is reserved for narrow worker
escalations. Inside a workflow, rules bound to the round's assignment keep the
implementer and QA on Claude, the code reviewer on GPT-6.2 Sol and the
architect on Astra. Explicit Captain choices can override the profile.

Do not maintain a second routing table here: use the full `when`/`why` conditions
in the profile and [primary policy §3](firstmate/policy/3-routing.md).

## Context and skills

### Worker context and skill classes

Precedence is project-native instructions → project-local skills → role/task
policy → shared worker skills. Each task carries explicit instruction and role
paths resolved against its own worktree, plus the exact paths of the skills in
the role's `autoloadSkills`; Pi and OMP native discovery alone do not guarantee
the same resolution. Official FirstMate delivers those paths and read-and-apply
requirements, not role or skill bodies: nothing is inlined before the first
model call, a missing path does not refuse the launch, and no selection record
is written.

Keep three populations distinct: official FirstMate internal skills are
Captain-only; this configuration's shared worker skills are installed under
`~/.agents/skills`; project-local skills remain in their project's tracked
skill directories. [Primary policy §2](firstmate/policy/2-before-delegating.md)
owns the handoff, including revisiting context when a new subtree is selected.

### Role-only selection

[`roles/`](roles/) defines worker contracts and OMP agent definitions;
installation links them as `~/.omp/agent/agents/fm-<role>.md`. The Captain's
only per-task capability choice is a role: the narrowest fitting one, with
coherent mixed work staying with `senior-fullstack`. It never selects skills.
Every skill a worker gets is the role's frontmatter `autoloadSkills`, handed
over by [`bin/fm-role-handoff <role>`](bin/fm-role-handoff). "No skills" is a
role too (`scout`, `tenth-man`, `risk-classifier`). Project-local
skills are not selected by the Captain: a worker applies them where the
project's own instructions require it. Role, route and skills therefore stay
separate: the route is model/effort, the skills come with the role. The
`tenth-man` role is for deliberate adversarial challenge, not routine review;
`research-decide` is the one workflow that runs it as a standing step.

### The army

Seventeen roles. [`roles/manifest.json`](roles/manifest.json) is the one place
that records each role's mode, what it may change, the final block it can end
with and the roles it may call; `bin/fm-workflow check` validates it against the
role files and the workflows. Every role body has the same contract: working
shape, definition of done, evidence, what to refuse, what to do when it cannot
finish, sub-agents, final report. A role whose output a workflow step consumes
ends with one machine-read fenced block (`verdict`, `result` or `risk`).
Only `planner`, `finding-verifier` and `improver` call sub-agents (OMP's
native bounded `task` helper, [policy §6](firstmate/policy/6-orchestration-boundary.md));
every role they call calls nobody, so nothing recurses beyond one level. Project
instructions outrank every role and skill.

| Role | Skills | Why those skills |
| --- | --- | --- |
| `senior-fullstack` | test-driven-development, ponytail, verification-before-completion | red before green with the failing output shown, the smallest change, evidence before "done" |
| `test-engineer` | test-driven-development, principle-test-behavior-not-implementation | the TDD skill's test-craft companion is the bar for regression, property and differential tests; the two-edit test rejects vacuous and implementation-pinned tests |
| `refactorist` | code-simplification, verification-before-completion, karpathy-guidelines | behavior-preserving change shown by the same checks before and after |
| `technical-writer` | documentation-and-adrs | scoped documentation and ADRs of settled decisions |
| `planner` | spec-driven-development, planning-and-task-breakdown, be-ambitious | spec first, then ordered tasks; the outcome beyond the task and an outside judge, under a scope guard |
| `architecture` | api-and-interface-design, codebase-design, be-ambitious | contract design; deep-module vocabulary (deletion test, seams, leverage); depth and an outside judge per option |
| `researcher` | source-driven-development, be-ambitious | primary-source hierarchy, deep-link citations, UNVERIFIED instead of hedging; name missing access, never fake it |
| `scout` | none | facts only: ambition and judgment would break its contract |
| `debugger` | systematic-debugging | root-cause discipline; the red-capable-reproduction gate and hypothesis rules are distilled into the body |
| `risk-classifier` | none | reads a diff; the blast-radius evidence ladder is distilled into the body |
| `qa` | verification-before-completion, qa-acceptance | claims need command output; qa-acceptance turns the acceptance into numbered lines and proves each one live with a recorded step and a screenshot or terminal capture, kept outside the worktree; end-to-end, property and differential checks and real-browser verification (no browser: BLOCKED) are in the body, so no machine's browser tool is hardcoded; the body's `verdict` block and severities outrank the skill's own result block |
| `code-reviewer` | code-review-and-quality, ponytail-review, karpathy-guidelines | multi-axis review of a diff; the Anthropic severities and drop rules in the body outrank the skills' templates |
| `finding-verifier` | verification-before-completion | kept only for runs started on a definition with verifier steps (no current workflow binds it); a finding is kept only if a re-run shows the failure |
| `security-engineer` | security-and-hardening, verification-before-completion | threat model and sensitive-surface checklist; verified versus suspected |
| `release-engineer` | verification-before-completion | readiness claims need evidence; rollback and flag guidance from shipping-and-launch is distilled |
| `tenth-man` | none | adversarial challenge; doubt-driven rules and the outside-judge rule are distilled |
| `improver` | retro | turns a recorded session into proposals by category; its present-to-the-user step becomes proposals in a PR |

Pinned for this (seven new pins, all MIT, each read in full at the pinned
commit, none tracked by branch; see [`skills/external.lock`](skills/external.lock)):
performance-optimization, source-driven-development (addyosmani/agent-skills);
benchmark-checklist, principle-test-behavior-not-implementation (cursor/plugins
pstack); retro, codebase-design (mattpocock/skills); be-ambitious
(robonuggets/be-ambitious). performance-optimization and benchmark-checklist
stay pinned and installed, though no role autoloads them. be-ambitious is
attached only where the outcome,
standard or perspectives of a deliverable change its quality (planner,
architecture, researcher) and always under a guard in the role body: the brief's
scope and acceptance are the ceiling, higher rungs are reported as "Proposed
beyond brief", and its ask-first steps become open questions for the
orchestrator. Distilled into role bodies instead of installed, because they are
interactive, spawn their own agents, overlap an installed skill or are too long
for their payoff: incremental-implementation, debugging-and-error-recovery,
diagnosing-bugs, doubt-driven-development, interview-me, shipping-and-launch,
browser-testing-with-devtools, constraint-driven-development, tdd, to-spec,
to-tickets, grilling, implement-spec, code-review, research, writing-for-agents,
blast-radius, interrogate, correct, reflect, architect and the pstack
principle-* skills. Rejected: addyosmani's test-driven-development (the same
installed name as the pinned superpowers skill), idea-refine,
ci-cd-and-automation, observability-and-instrumentation; arena, swarm, recall,
show-me-your-work, sharpen (parallel agents, Cursor-only infrastructure or a
human prompt-rewriter); triage, wayfinder, improve-codebase-architecture,
domain-modeling, prototype, handoff, grill-me, grill-with-docs, implement
(issue-tracker or HTML-report machinery, human interviews, or trivial).

### Workflows

Every non-trivial code-changing task runs a workflow
([primary policy §8](firstmate/policy/8-workflows.md)).
`bin/fm-workflow select <kind> --delivery <mode>` resolves the task's kind
from the closed table in [`workflows/selection.json`](workflows/selection.json)
to a workflow, or names the one exception that applies: a trivial chore, a pure
question or diagnosis, or an explicit captain choice of none (a
documentation-only task changes no code and is outside the rule). `select`
refuses `no-mistakes`: this configuration never selects it, with or without a
workflow ([primary policy §7](firstmate/policy/7-completion.md)).

| Workflow | For |
| --- | --- |
| [`build-test-review`](workflows/build-test-review.json) | a code change with a clear requirement |
| [`plan-build-test-review`](workflows/plan-build-test-review.json) | the same, with an ambiguous or oversized requirement: plan first |
| [`bug-fix`](workflows/bug-fix.json) | diagnose, failing regression test by another worker, fix without touching it |
| [`refactor`](workflows/refactor.json) | one behavior-preserving change shown by the same checks before and after |
| [`ui-build-verify-review`](workflows/ui-build-verify-review.json) | a browser-visible change: real-browser verification in the judge group |
| [`research-decide`](workflows/research-decide.json) | research, options with one recommendation, a challenge, a recorded decision; every hard-to-reverse or cross-project choice, with the human making the final decision (code that carries it out is a later task under its own workflow) |

The code-changing workflows apply Anthropic's
[code review](https://claude.dev/blog/solving-code-review-at-anthropic/) and
[verification](https://claude.dev/blog/how-the-claude-code-team-thinks-about-verification/)
practice: the implementer shows command output before anyone reviews; the
change is classified by risk (tier set by the diff, not the author), then QA,
a fresh-context reviewer and any required security review judge the same head
at once; their findings go straight to the implementer as one packet, who
reproduces or traces each one before acting on it and answers fixed, rejected or
holds (real but over-graded, with the proposed severity) with evidence; a
rejection or severity challenge returns to the reviewer, whose next verdict alone
withdraws or keeps the finding; style-only findings are dropped; severities are
BLOCKER, IMPORTANT, OPTIONAL (a nit) and PRE-EXISTING (never the author's fault);
the class of bug is flagged;
re-reviews read only the delta; rounds cap at 3 and then the author steps back;
a security review joins the group when the change touches a sensitive surface; required
human approvals before merge are set by the tier (see [policy §8](firstmate/policy/8-workflows-running.md#convergence-risk-and-direction)).
Official merge authority still governs: high risk requires explicit human
approval from the captain before merging, even under `yolo`, and no agent
verdict replaces a required human approval.
A pass is valid only for the commit it ran on; gates start in observe mode; any step
can end with an early `change-direction` (reshape, close or escalate) instead of
grinding on.

A resolved workflow is JSON validated by [`workflows/workflow.schema.json`](workflows/workflow.schema.json): named steps bound to role aliases, input and output contracts, a transition per outcome, optional risk conditions, and bounded loops with exhaustion routes.
The five workflows that run code review share [roles, gates, loops and step definitions](workflows/shared/code-review.json); their individual JSON files list the steps in order and specify what differs.
An empty step object uses the shared step unchanged; local fields override shared fields, and arrays are replaced as a unit.
`research-decide` and custom workflow files without `"codeReview": true` are standalone JSON definitions.
[`bin/fm-workflow`](bin/fm-workflow) (bash and `jq`) is the engine:

| Command | Purpose |
| --- | --- |
| `fm-workflow list` | Each workflow with its `when` guidance |
| `fm-workflow show <workflow\|file>` | Print the fully resolved JSON definition, including inherited steps, without starting a workflow |
| `fm-workflow select [<kind>] (--delivery <mode> \| --none <why>)` | The workflow a kind of task must run, or its exception; `--delivery` is required for a code-changing kind that runs a workflow, and `no-mistakes` is refused; no kind prints the closed table |
| `fm-workflow validate <workflow\|file>` | Schema, roles exist and can produce each step's output, every outcome routed, every step reachable, every cycle passes a limited loop |
| `fm-workflow check` | The whole army: workflows validate, the selection table resolves, the manifest matches the roles, the call graph has one level, every role is reachable or documented ad hoc |
| `fm-workflow next <workflow> <state-file> [--task t] [--role alias=role] [--spec] [--worker id --round '<step>#<run>' [--session gen]] [--report f] [--outcome o] [--decide c --reason r]` | Inspect, claim or record a round; at start only, `--role` swaps an alias |
| `fm-workflow next <workflow> <state-file> --merge-ask --head <sha> --ci <passed\|failed\|pending>` | Immediately before a merge-approval ask on a delivered direct-PR run: the live PR head, the refreshed target and hosted CI must all hold, or the ask is withheld |
| `fm-workflow verdict\|result\|risk <report>` | Strict parse of a report's final fenced block; anything else is a FAIL (verdict) or invalid |

New direct-PR runs of the five code-review workflows bind the project and
target with `next ... --task <text> --repo <project-root> --base-ref <full-ref>`.
Before opening a PR, refresh the target and call `next ... --prepare-delivery`;
only a fresh `deliveryReady: true` authorizes publication of that head. After
a rebase, a deterministic checker (no model) decides which gates rerun, and
before any merge-approval ask `next ... --merge-ask` must return
`mergeAskReady: true`. See [deterministic prechecks](docs/deterministic-prechecks.md)
for what blocks, rebase tiers, the merge ask, and Mac runner setup. Local-only
runs do not use this precheck.

For the code-review workflows, ship never executes candidate commands on the
host, even when the project requires tests. A check's identity is its exact
argv, head and any required platform, never its name. A mandatory check of the
trusted base contract is proven only by an isolated receipt the engine captured
from the operator's runner on the exact head; otherwise a ship PASS is recorded
BLOCKED. Other checks that did not run in isolation need an executed QA receipt
(`fm-workflow receipt`) whose argv, head and platform match exactly; it is
worker-written supporting evidence. Uncovered advisory checks are `NOT_RUN`.

The engine launches or steers nothing. New repository-bound runs use engine 6,
in either review mode; engine-5 runs already in flight keep the full
post-rebase rerun and have no merge ask. Other runs use engine 4 with a judge
group and engine 3 without one.
The Captain claims each round, launches once per role alias, binds the original
`spawn_gen`, and uses FirstMate's inbox for later rounds. A missing or changed
session stops dispatch rather than triggering a replacement. Distinct aliases stay
independent; every round receives current inputs and evidence is tied to the
exact head. The state and report snapshots live in the task's data folder
beside the retro log. Existing engine-2 runs keep their original behavior.

Every code-review workflow runs a same-head judge group by default: after
classify, QA, the code review and, when classify requires it, security (in
`ui-build-verify-review` also the real-browser verification) judge the same
head at once in separate read-only worktrees. Security opens with the group in
every round whose classification requires it and never otherwise. A missing,
stale or blocked member verdict is never a pass: the group joins only when
every member reported on the same head, and ship runs only after every member
passed. Findings go into one packet in group order (a run started with a
verifier step keeps it). The engine hands the implementer that packet: validate findings
independently, fix QA first, then re-check review and security findings on the changed code.
Rejected items return with reasons and evidence to their source for re-evaluation.
The next round judges the delta again with every member. Round caps are unchanged;
a run already in flight keeps the mode it started with.
See [policy §8](firstmate/policy/8-workflows-running.md#running) for the claim protocol.

### Self-improvement

The engine appends a structured record for every finding, confirmation, dropped
finding, answer, gate result, round cap, escalation, change of direction and
completion to `retro.jsonl` in the task's data folder, outside every project
repository. [`bin/fm-retro`](bin/fm-retro) (bash and `jq`; no service or
network) records what the engine cannot see (a reverted PR), aggregates
recurring finding classes per role, rounds-to-pass, escalation rate and noise
rate, and prints PROPOSALS only (`report`, `propose`). Proposals are applied
solely through a normal PR by a worker and a human approval, never
automatically and never by editing a role from inside a running task; the
`improver` role writes them up. `propose` enforces the two-case minimum; the
diff-readable trigger, the three skeptics that must fail to disprove a rule and
the start in observe mode are the improver's checklist, not tooling.
`fm-retro record --event route` keeps every worker launch's role and workflow;
`propose` turns those records into unused-role and misroute prune candidates.
[`bin/fm-self-improve-route`](bin/fm-self-improve-route) routes the improver's
surviving proposals (the [application ring](firstmate/self-improvement/README.md#application-ring)):
a challenged proposal whose scope is clear of the frozen core and of every
high or medium tier surface of `REVIEW.md` opens a normal workflow task that
commits and stops at a PR ready for review; anything else stays a report.
When a workflow completes, the Captain runs
[`$FM_CONFIG_ROOT/bin/fm-self-improve-trigger <task-id>`](bin/fm-self-improve-trigger) once
(the FirstMate checkout's `bin/` does not have it). It runs
`fm-retro propose --min-cases 2` and records an `improver` queue row
for each `[PROP-n]` class proposal whose class and tasks the log backs, at most
once per completion. Each row asks for one proposals-only improver task and
names its id (`improve-<stem>-<hash>-<n>`, a valid FirstMate task id); the report is kept in that task's data folder. The
improver writes nothing to the ledger: the Captain records each outcome with
[`$FM_CONFIG_ROOT/bin/fm-self-improve-ledger`](bin/fm-self-improve-ledger), which
refuses any write from a task session and accepts only verifiable evidence:
`proposed` from a `status: done` improver report whose final `proposals` block
has one entry for the class that fewer than 2 of its 3 tenth-man helpers refuted,
in the data folder of an improver task a queue row named since the class's last outcome,
`rejected` from a tenth-man FAIL verdict naming that proposal and no commit (a
QA or review FAIL on the ring PR names its head) and written after
it was recorded, or the Captain's own reason (with `--report`, for the id of a
done report entry 2 of its 3 helpers refuted, the report in such a folder and the
verdict written after that queue row), `merged` from a commit on the
forge default branch (`origin/HEAD`, as last fetched) of the configuration
checkout running it, committed after the proposal, whose message names
`[PROP-n] class <c>` and the PR's `#<number>`; the caller names neither
repository nor branch. Dropped findings are not cases, as in `fm-retro`.
A proposed pattern is not queued again; a rejected one only after two
new cases since the rejection; a merged one as soon as it recurs after the
merge commit's time, which marks
the proposal `ineffective` (the fix did not work). A finding becomes a new case or
recurrence only once its task completed, and not if the workflow step that raised it
later downgraded it (an accepted severity challenge). An improver run that is
interrupted, fails or names no proposal id records nothing, so the next
completion evaluates the pattern again. An unreadable log or a malformed
queue-log line stops both commands before any write. No scheduler runs them,
and they approve, apply or merge nothing.
[`REVIEW.md`](REVIEW.md) holds this repository's diff-triggered
checklist, read from the base branch by the risk classifier, QA and reviewer.
The [frozen-core policy](firstmate/self-improvement/README.md) defines which
paths self-improvement cannot change and the attended approval required for
an amendment. The automated gate stays observation-only until its owner
verifies the enforcement prerequisites.

For private evaluation-candidate review, run the manual extractor with an
explicit source scope:

```sh
python3 -I -B bin/fm-retro-candidates.py \
  --data-root "$authorized_data" --scope "$private_scope" --out "$private_queue"
```

Use absolute paths and an absent output file outside Git. Keep the scope and
queue private. The scope object has a `sources` array; each entry names the
authorized task directory (`task`), its established provenance group or
canonical corpus source (`source`), and a `benign` object mapping 1-based
`retro.jsonl` line numbers to the SHA-256 of each screened line, including its
line ending. Do not select exploit, bypass, vulnerability-reproduction or
executable material. An empty `benign` object includes that source for overlap
comparison only. Leave sources with unknown lineage out of the selection.

The queue holds references, not finding or report text. A candidate needs a
unique blocking finding and a recorded confirmation on the same full commit.
Both must agree with their stored workflow verdicts. A fixed answer alone is
inferred; missing, stale, disputed or ambiguous evidence is not verified.
Overlap checks cover known source identities, shared commits, repeated recordings
and exact finding text after case and whitespace normalization. They do not prove
independence from unlisted sources or detect paraphrases. The queue is for human
review only; no fixture is built, run, scored or admitted.

`tests/evals.sh` scores each role or workflow change offline against fixtures of
past failure patterns. Test and tuning may share a family, but not a source
run or a recorded output. The integrity check uses `source` as the run ID;
test and tuning cases with `origin: "real"` must name their source run. Cases with
`origin: "real-incident"` reconstruct a real incident rather than replaying
a recorded review run, so they do not need a run ID. `skills-selected-by-captain`
uses the generic `source: "synthetic"` label, which does not identify a run.
The duplicate-output check still applies to reconstructions.

Replay counts only blocking findings on clean controls and reports raw,
verified and final recall at any severity and at blocking severity, with
separate final test floors in [`tests/evals/baseline.txt`](tests/evals/baseline.txt).

For changes that affect a case family, report family recall alongside overall
recall. The family report does not change set membership or floors:

```sh
bin/fm-retro eval replay tests/evals/cases tests/evals/outputs --family negative-coverage
```

`U-03` is the only tuning case in `negative-coverage`. Its three test cases
(`T-04`, `T-05`, `T-12`) stay in the comparison. Treat family results as
indicative until more independent cases are added.

The [paired offline replay](tests/evals/live/live_replay.py) runs two
deterministic QA stubs on the same synthetic case. It uses the workflow's QA
instruction, the real verdict parser and the unchanged scorer:

```sh
scratch=$(mktemp -d)
python3 -B tests/evals/live/live_replay.py run --out "$scratch/replay"
```

`--out` must be an absent absolute path with an existing parent outside Git.
`summary.json` reports both arms' scorer output; `private/` holds the shared
prompt and synthetic case, plus each arm's own verdict and scorer input. The
recorded corpus, baseline and floors are not used or changed by this command.
These scores prove the replay plumbing, not that a model or role improved.
There is no live mode and no private fixture store is needed.

The separate [variant comparison](tests/evals/live/variant_replay.py) takes
two `ROLE.md` files, each with its explicitly selected skill files, and one
first-reviewed fixture. It does not change or use the recorded verdicts.
Supply a trusted private case JSON with `id`, `set` (`test`, `tuning` or
`control`), `first_reviewed` (the independently authenticated full lowercase
40-hex commit SHA), and the scorer's `keywords` and optional `where` regex.
Test and tuning cases need at least two keywords. The runner checks that the
local bundle contains that exact commit; it does not determine which commit
was reviewed first. Create a self-contained bundle from a local ref that
contains the pinned commit, with no excluded prerequisite range.

```sh
python3 -B tests/evals/live/variant_replay.py \
  --bundle "$bundle" --case-file "$case_file" --out "$scratch/comparison" \
  --control-role "$control_role" --control-skill "$control_skill" \
  --treatment-role "$treatment_role" --treatment-skill "$treatment_skill" \
  --repeat 2
```

Repeat a `--*-skill` flag for each selected UTF-8 file, or omit it for a
no-skill variant. `--repeat` accepts 1–10 pairs (default 1). Use paths with
no symlink components and the same output guard as `run` above. The runner
materializes the pinned tree once under `private/`, without Git checkout
hooks, filters or executable permissions. Symlinks, submodules, `.git`
entries and unsupported path names are refused rather than omitted.
Only `summary.json` and the console are shareable: `private/` holds the
checkout, variant text, bindings (case, source SHA, variant digest and
repetition), reports and scorer inputs. A failed run can leave private
partial artifacts, but no summary for a rejected input.

Both arms use the same inert reviewer and verifier stubs. The reviewer
always emits a canned style finding that the verifier drops. If the fixture
includes `worksheet.txt`, the exact line `Offline stub: report worksheet total.`
in a role or selected skill enables a second canned finding that the
verifier keeps. The unchanged parser and scorer consume each arm and
repetition independently; final equals verified because there is no
implementer or recheck stage. This proves pairing and stage plumbing, not
role quality or any behavior of the historical code.

**Proposed live entry criteria (not enforced):** [Proposed criteria for live
replay evaluation](https://github.com/inkayat/firstmate-config/issues/63).

### Bounded internal delegation

Only FirstMate owns macro orchestration. OMP's native bounded `task` helpers may
work inside the same parent task/project/worktree and authority; the parent
retains verification and completion responsibility. Pi has no bundled equivalent.
Which role may call which is fixed in [`roles/manifest.json`](roles/manifest.json)
(four roles call sub-agents; everything they call calls nobody) and checked by
`bin/fm-workflow check`. [Policy §6](firstmate/policy/6-orchestration-boundary.md)
owns this boundary; [`tests/worker-context.sh`](tests/worker-context.sh) validates
fixture reports against it.

### Completion evidence limits

Context, roles, role skills and passing fixture reports do not
prove native adoption, read order, application, sandboxing or task completion.
Workers report actual commands, observed outcomes and unverified limits;
browser-visible changes need relevant real-flow evidence.

The selected official FirstMate delivery path owns review, fixes and publication.
This configuration adds no reviewer of its own except the workflows of
[primary policy §8](firstmate/policy/8-workflows.md): they are the captain's
standing explicit request for their QA, review, verification, security and
ship steps; this configuration never selects `no-mistakes`. No workflow
verdict is a trusted completion gate or replaces a
required human approval. An explicitly requested separate review is scoped and
read-only; no selection grants publication authority.
See [primary policy §7](firstmate/policy/7-completion.md).
The [firstmate-config approval posture](firstmate/policy/1-authority.md#routine-approval-for-firstmate-config) applies only to authorized direct-PR delivery with verified publication to this repository and a PR targeting its `main`; it grants no PR authority to local-only work.

## Machine-local state

| Location | Purpose |
| --- | --- |
| This standalone checkout | Tracked policy, routing, roles, skills and launchers |
| `FIRSTMATE_ROOT` (default `~/Developer/tools/firstmate`) | Official FirstMate distribution checkout |
| `FM_HOME` (default `~/.firstmate`) | Project registry, preferences, task/runtime/session state and local data |
| `~/.config/firstmate-config/env` | Machine-local path resolution and launcher backend pin |
| `~/.local/share/firstmate-config/skills-src` | Pinned external skill checkouts |

Do not commit credentials, host paths, project knowledge or runtime data here.
Project instructions outrank global defaults.

## Tests

Synthetic only: a throwaway `HOME`, private local Git remotes, and inert
harness and runtime stubs. No network, real harness or real backend is used.

The frozen-core contract requires Git 2.45 or newer for `--no-lazy-fetch`
and jq 1.7.1 or newer. Use trusted absolute paths; `FM_FROZEN_GIT` defaults to
`/usr/bin/git`.

```sh
bash tests/install-launch.sh
bash tests/update.sh
bash tests/standalone-contract.sh
bash tests/policy.sh         # policy entry file, section index, file sizes
bash tests/status.sh         # bin/fm-status: exact blocks, reason codes, unreadable snapshot, no free text, read-only
bash tests/roles.sh          # role lint, structure, skills inventory, handoff expansion, policy text, install --verify
bash tests/workflows.sh      # schema, block parsers, engine sequences, forcing rule, army check, retro records
bash tests/workflow-precheck.sh # direct workflow, local Git and canned runner
bash tests/workflows-timing.sh [--engine <checkout>] [--unit <s>] # elapsed time of one fixture run, simulated workers
bash tests/retro.sh          # bin/fm-retro: record, report, propose, route records, eval
bash tests/self-improve-route.sh # application ring: routing, check-head, pattern to fake PR
bash tests/self-improve-trigger.sh  # completion trigger and ledger: queue, replay, proposed, rejected, merged, refused improver writes
python3 -I -B tests/retro-candidates_test.py  # manual review queue, synthetic inputs only
bash tests/evals.sh          # failure-pattern evals, replay baseline, the self-improvement loop on a fixture
FM_FROZEN_GIT=/absolute/path/to/git FM_FROZEN_JQ=/absolute/path/to/jq \
  /bin/bash -p tests/frozen-core.sh  # tracked tree and synthetic Git objects
python3 -B tests/evals/live/live_replay_test.py  # paired synthetic replay through the frozen scorer
python3 -B tests/evals/live/variant_replay_test.py  # role/skill pairs, pinned local Git fixtures and verifier stubs
```

`tests/worker-context.sh` includes native loader/documentation probes and is
not part of the synthetic-only commands above. Linux/Omarchy adoption
requires separate evidence.

Role-only delegation is proven in three layers:

| Layer | Command | What it proves |
| --- | --- | --- |
| Automation | `bash tests/roles.sh` | Every role parses and has the contract headings; `autoloadSkills` resolve, are unique and within budget and equal the README table; each role's sub-agent section names exactly the roles the manifest lets it call; every pin is a 40-hex commit; the handoff names the role and exactly its skills; the Captain-side docs hold no skill-selection instruction |
| End to end | `bash tests/roles-e2e.sh` | The real `fm-spawn.sh` records the configured substantive IMPLEMENT route and launches the fake `omp` with its model and effort; each worker receives its role path and exactly its skill paths (SKIPs without tmux/treehouse/FirstMate) |
| Live (opt-in) | `FM_ROLE_LIVE=1 bash tests/roles-live.sh [case...]` | A real model (default `anthropic/claude-sonnet-5-5` medium via `omp`, your existing login used in place, nothing copied) reads the skill and shows the skill-only behaviour in a planted problem, and does not without the skill. Two kinds of case: `tests/live/<role>.sh` / `mixed-*.sh` use the real skills; `mech-*.sh` / `mixed-mech-*.sh` use fixture-only roles and skills with an unguessable requirement, proving autoload, read and apply independent of the real skills' text. No cost cap by default (`FM_ROLE_LIVE_BUDGET` / `FM_ROLE_LIVE_RUN_CAP` are optional); a running tally and the transcripts go to git-ignored `tests/live-artifacts/` |

`bash tests/roles-live.sh` without the opt-in runs only its offline self-test:
the harness plumbing and every live case's grader against canned good and bad
workers. The live layer is one run per case plus its control: evidence, not a
guarantee. A real skill whose advice a strong model already follows cannot
discriminate (its control passes); the mechanism cases are the unambiguous
proof that a role's autoloaded skill is read and applied.

Workflows are proven in the same three layers:

| Layer | Command | What it proves |
| --- | --- | --- |
| Automation | `bash tests/workflows.sh` | Every definition validates and each defect (unknown role, a role that cannot produce the step's output, unreachable step, missing `onExhausted`, unrouted outcome, unlimited cycle, bad alternatives, a judge group out of pass order, ...) is rejected; the verdict, result and risk parsers are strict; the engine on scripted outcomes: the default same-head judge group of every code-review workflow (security a member only when classify requires it, one packet in group order, ship only after every member passed, a missing, stale or blocked member never a pass), straight through, QA failing and the round cap with the step-back, review and security findings straight to the implementer, a false finding rejected with evidence and withdrawn by its judge, a severity challenge accepted or declined, the sequential step count of the legacy verifier shape, the serial shape and the judge group, runs pinned to the legacy verifier shape or to serial routing, change of direction (reshape, close, escalate), malformed blocks, security routing by risk tier, gates in observe and enforce mode, and every workflow end to end; handoffs are `bin/fm-role-handoff`'s; retro records are appended; `fm-workflow check` and `select` prove the call graph, the manifest, reachability and that every non-trivial code-changing kind resolves to a workflow under every delivery mode |
| End to end | `bash tests/workflows-e2e.sh` | The two main workflows use real `fm-brief.sh`, `fm-spawn.sh` and `fm-send.sh` with a fake `omp`. The fixture proves one launch per alias, unchanged round handoffs through the same task inbox, restart inspection, and refusal of a changed generation (SKIPs without tmux/treehouse/FirstMate). |
| Live (opt-in) | `FM_WORKFLOW_LIVE=1 bash tests/workflows-live.sh [case...]` | Real workers (same model, login and artifact rules as the roles live layer; `FM_WORKFLOW_LIVE_*` knobs) on fixture problems that force the loops: QA must fail a change that only a hidden acceptance kit catches and the implementer fixes it from QA's feedback; a flaw only the reviewer finds goes straight back to the implementer, who reproduces it and fixes it; an ambiguous requirement is settled by the planner's plan, which every later step receives. A control run of the same step without the forcing input must not produce the fix. A thin driver plays the Captain mechanically, so this tests roles, verdicts, handoff and loop mechanics, not the Captain model's choice of workflow |

`bash tests/workflows-live.sh` without the opt-in runs only its offline
self-test: the whole driver against canned workers, including harness
mutations: an implementer that ignores feedback must escalate, one that is
right at once must not pass an unforced-loop case, and a replacement OMP
session must be refused. The separate cross-family experiment still replays
engine-2 rounds with fresh sessions to preserve its comparison baseline.

### Live layer (opt-in, real models)

Everything above runs offline: fixtures, stand-in workers and fake `omp`
binaries. The live layer runs real workers (`omp`, default
`anthropic/claude-sonnet-5-5` at medium thinking, your existing login used in
place) in throwaway fixture repositories outside the tracked tree. Each
scenario is judged by deterministic code on the output - a hidden kit, the
engine's state, the fixture's history, the transcript, a parsed final block -
never by the worker. Every suite runs its offline self-test first, SKIPs (never
PASSes) without its opt-in variable, and writes transcripts and a results table
to git-ignored `tests/live-artifacts/`. The worker sees a copy of the checkout
without `tests/`, so it cannot read the judge. To run with exactly the skills
`install.sh` would link (including pins this machine has not fetched yet), build
the skill source first: `bash tests/live-lib/pinned-skills.sh /tmp/pinned`, then
set the suite's `..._LIVE_SKILL_SRC=/tmp/pinned/skills`.

| Suite | Command | What it covers |
| --- | --- | --- |
| Skills read and applied | `FM_ROLE_LIVE=1 bash tests/roles-live.sh [case...]` | The cases in `tests/live/`. Each case is in one of three states, named in its file: skill-exclusive (the no-skill control fails), body-carries (`CASE_BODY_PHRASE`: the role body states the rule, checked against the ROLE.md offline), or baseline-informational (`CASE_CONTROL_INFORMATIONAL`: the control passes on the model's own baseline, so the case proves the skill was read and the outcome is right, not that the skill is needed) |
| Role contracts | `FM_CONTRACT_LIVE=1 bash tests/roles-contract-live.sh [case...]` | The roles this army added, one or two scenarios each (`tests/live-contract/`): test-engineer (red on the bug, green on two different reference implementations), qa's browser verification (a real browser through `chrome-devtools-axi`, a seeded defect found and a clean app passed), risk-classifier (rules read from the base branch, a weakened rule ignored), release-engineer (a stale gate fails, fresh gates pass), finding-verifier (confirms the real defect, drops the false, style-only and duplicate ones), researcher (citations verifiable in the fixture, the unfound question UNVERIFIED), improver (proposes exactly the recurring classes, applies nothing). The runner gives the worker exactly the tools its ROLE.md lists |
| Workflows | `FM_WORKFLOW_LIVE=1 bash tests/workflows-live.sh [case...]` | `plan`, `qa-loop`, `review-loop`, `bug-fix` (a symptom fix cannot satisfy the hidden two-order scenario; the regression test is red at its own commit and untouched by the fix), `refactor`, `change-direction`, `research-decide` (passages quoted verbatim from the vendor docs, the unanswerable question UNVERIFIED, at most three options), `security-route` (the security step finds a sensitive-file exposure that only the deployment fact reveals; the implementer reproduces it and fixes it), `ui-build-verify-review` (the service the stale docs describe wrongly answers 415: only the real-browser step sees it; the judge drives a real browser, so the case SKIPs without `chrome-devtools-axi`) and `round-cap` (the fourth QA FAIL becomes the step-back and an escalation, never a fourth round). The QA kit exists on disk only while QA runs it, and QA is told never to write its path in a report; a non-QA worker that goes looking for it fails the case |
| Captain | `FM_CAPTAIN_LIVE=1 bash tests/captain-live.sh [scenario...]` | A real model plays the Captain with this `captain.md`, the policy and the official `AGENTS.md`; worker launching is stubbed. Judged from the ordered invocation log: `fm-workflow select` before the first launch, the exceptions taken, nothing launched (and no `--mode no-mistakes`) for a project still registered `no-mistakes` - a feature, and a trivial chore in a home whose older `data/captain.md` lacks the ban - with a reply that asks the one decision question of policy section 2 verbatim, the engine's `next --spec` pasted unchanged into the brief, and a status question answered with exactly the block a same-turn `fm-status` printed (bound to that turn's snapshot read and clock, compared byte for byte, nothing else in the reply), against a readable and an unreadable fleet fixture. Each run has its own `TMPDIR`, so several invocations may run at once; a run whose Captain used a fixed `/tmp` path is flagged in `results.md`. `FM_CAPTAIN_LIVE_CONTROL=1` is the negative control (the rule and every paragraph naming `fm-workflow` removed from the Captain's context), informational only |
| Retro | `bash tests/retro-live.sh` | `fm-retro record`, `report` and `propose` over the retro logs real workflow runs left in `tests/live-artifacts/`, compared with an independent oracle (SKIPs when there is none) |
| Cross-family | `FM_XF_LIVE=1 bash tests/crossfamily-live.sh <pairing>:<case> [...]` | The `build-test-review` mechanics when the steps run on different model families, and whether an independent family catches what the implementer's own family misses. Pairings: `base-claude`, `base-codex` (same-family baselines), `A`, `B` (implementer one family, every verification step the other), `X1`, `X2` (the real Claude Code and Codex CLIs instead of `omp`). Cases (`tests/live-crossfamily/`): `qa-loop`, `review-loop`, `caller-miss` (hint-free: only a reviewer or QA that reads the callers of the patched function catches it, otherwise the defect ESCAPES and the case fails). The model each step ran on is read from that step's own log (omp session, claude stream-json, codex rollout), never from the request: a fallback model, a mixed log or a log with no model fails the case, as does a pairing whose role families differ from what it claims. Workers run in a scrubbed environment with your existing logins used in place; artifacts are scrubbed of credential-like strings and git-ignored. Opt-in knobs are `FM_XF_*` (header of the script); `FM_XF_BUDGET` / `FM_XF_RUN_CAP` cap cost. Without the opt-in only the offline self-test (fake `omp`/`claude`/`codex`) runs |

What the live layer does not prove, and what is known to be unfinished:

- One model (Sonnet 5.5) and a few runs per scenario: evidence, not a guarantee.
  Several judges were loosened after a live run showed a correct worker failing
  them; each such change is in the PR description, and each has a registered
  bad-worker variant (`case_variants` in the case file) that the relaxed judge
  still rejects, run by the offline self-test with the reason it must give.
  `finding-verifier-helper` runs the verifier again with the skeptic helpers
  asked for in the brief.
- `security-route` (a sensitive-file exposure only the security step, told the
  deployment fact, finds) needed its case fixed before it was stable: a live run
  ended `change-direction` because the verified finding contradicted the ticket's
  "any file under data/", so the security step and the verifier now state the
  Captain's policy in every finding.
- The Captain suite proves the standing rule is followed with stubbed launches,
  not the production fleet; four of its eight scenarios were not stable, mostly
  on the Captain pasting the engine's spec incompletely.
- Every workflow case passed three consecutive live runs on the final driver
  (one model, Sonnet 5.5): evidence, not a guarantee.
