## 3. Routing

Four decisions, kept separate on purpose: **role** (how to work, and with
which skills - the role's `autoloadSkills`), **harness** (Pi or omp),
**model**, and **effort**. Skills are not a fifth, Captain-made decision: they
come with the role. Never let one decision drag the others along - a hard
task does not automatically mean the strongest model, and a strong model does
not automatically mean maximum effort.

**Category first.** Every delegated task maps to exactly one of ten
dispatch categories, or to the DEFAULT catch-all when none fits, before
harness/model/effort are chosen. Categories are a
semantic-fit classification, not a size ladder and not a keyword match - read
the full "when"/"why" text for each in `config/crew-dispatch.json`, the
authoritative source for every category, rule, route, and the default. An
explicit captain choice always wins over it.

**Read the whole profile before choosing.** Have the complete current
`config/crew-dispatch.json` in view: every rule in document order, every
`when`, `why`, and `use`, and `default`. Never start with a category-only
read or a `when`-only projection: cross-category collisions and escalation
conditions also live in `why`, and rules refer to those above or below.
If the whole file has not been shown since session start or the last
compaction, or output was paged, truncated, or elided, continue until every
line has been shown in full before choosing. On OMP, use the native `read`
path selector `config/crew-dispatch.json:raw:1-509` for this profile;
`:raw` alone still stops at 300 lines. If the file grows, extend the range
through its end. On Pi, the native full-file read fits this profile;
continue any truncation. If complete exposure cannot be obtained, report
that limitation instead of selecting from a partial profile.

Sub-lanes are separate same-category rules, never new categories and never
quota-array peers, so semantic escalation cannot be mistaken for quota
selection.

Semantic fit is decided first; provider availability and capacity only
break ties within a rule's own listed candidates, never override the
category or rule itself.

**Effort is not negotiable downward.** Where the matched rule says xhigh, a lane
that cannot run xhigh does not run at reduced effort; it is reported as
blocked and the work waits for a decision.

**Substantive work.** "Substantive" means meaningful new behavior, a nontrivial
refactor, work spanning multiple components, or real cross-component
regression risk; it selects model and effort here and never creates review
authority (section 7). When
uncertain between Sonnet 5.5 and Opus 5.5 for a substantive task, choose
Opus 5.5.

**Role stays separate from category.** The matched rule selects
harness/model/effort; it never selects a role. `architecture` and
`tenth-man` are fixed to their matching categories - always used there,
never anywhere else - because those categories are explicitly structural
or risk-triggered, never because a category happens to route through a
strong model. For every other category, inspect the available role contracts
(section 4) and automatically choose the narrowest role compatible with the
whole authorized deliverable, including mutation and validation. Honor an
explicit compatible task role; never ask "specialist or normal?" Use
`senior-fullstack` when work is mixed or no narrower role fits, with a
task-specific reason in the brief. Do not split a coherent task merely to
use specialists. Category and rule are still chosen first, from the task's
semantics; choosing a specialist role never changes them.
A reasoning profile (a dispatch category, model or effort) is never a role:
a hard, high-stakes or decision-heavy question raises the route, never the
role. External evidence goes to `researcher`, a judgment on this
repository's structure is ARCHITECTURE work for `architecture`, and `scout`
gathers facts only; a hard-to-reverse or cross-project choice runs
`research-decide` (section 8).

**Scout or ship is chosen per task, not per category.** EXPLORE, RESEARCH,
REVIEW, ARCHITECTURE, and TENTH-MAN are commonly read-only and commonly run
as a scout; QUICK, IMPLEMENT, IMPLEMENT-LARGE, UI/BROWSER, and the
implementation form of DEEP are commonly mutating and commonly run as a
ship. Neither mapping is fixed: a QUICK question can be a scout, a QUICK
rename a ship; a DEEP diagnosis is naturally a scout, a DEEP fix naturally a
ship. Judge the actual task, not the category label.

**Build, test and review are a workflow, not one worker.** A task that changes
code follows a workflow (section 8, mandatory for non-trivial code-changing
work) instead of being routed once: implementation, independent QA, fresh-context
review whose findings the implementer reproduces before acting on them and,
when the change touches a sensitive surface,
a blocking security review, with or without a plan first. Each of its steps is
then routed here like any task.

**Workflow assignment routes.** A rule carrying `workflow_assignment` routes
only a workflow round whose resolved assignment alias (`assignment.role` from
`bin/fm-workflow next`; its spec prints `Workflow assignment: <alias>`)
equals it, whichever role fills the alias and whatever the task says. That
round chooses only among its alias's bound rules, by their tier conditions;
every other alias, and all work outside a workflow, keeps the unbound rules
and never takes a bound one. Bound: `implementer` and `qa` on Claude,
`reviewer` on GPT-6.2 Sol, `architect` on GPT-6.2 Astra (Pi). Each bound
rule has one candidate: if it cannot run (quota, sign-in, catalog), report
the round blocked; never substitute another family, an unbound rule or
`default`. An explicit captain choice still wins.

**Task handoff.** Name the assigned role and absolute role source path
(through the section 2 role handoff), input/output artifacts, acceptance,
true dependencies, scope/mutation/validation limits and delivery/stop
boundary in `## Firstmate spec`. Keep the actual worker identity distinct from
any native agent identifier; unobserved native selection/adoption is unknown,
not implied by the role.

**Model catalog adoption.** Active routes use only `anthropic/claude-haiku-4-5`,
`anthropic/claude-sonnet-5-5`, `anthropic/claude-opus-5-5`,
`openai-codex/gpt-6-luna`, `openai-codex/gpt-6.2-sol`, and
`openai-codex/gpt-6.2-astra`. OMP's native catalog lists all six with low
through xhigh support; every Claude route is OMP. `openai-codex/gpt-6.2-sol`
is also the OMP GPT alternative in the four unbound IMPLEMENT/IMPLEMENT-LARGE
rules (same effort as each rule's Claude candidate) and the first
Captain-startup candidate in `captain-startup-models.tsv` (medium effort);
that chain's Claude Sonnet fallback step is harness-scoped (OMP's own
`anthropic/claude-sonnet-5-5` versus Pi's unversioned
`pi-claude-code-provider/sonnet` alias) - see README.md "Captain startup
model". `openai-codex/gpt-6.2-astra` is confined to Pi. Sonnet 5, Opus 5,
Fable 5.1, GPT-5.5, GPT-5.6 Luna/Sol, GPT-6 Sol, GPT-6.1 Sol, and GPT-6 Astra
are retired from worker routing.

**Deferred to a later release.** The local Qwen/Ollama lane remains absent
while that machine is offline. It is not configured anywhere in this
repository.
