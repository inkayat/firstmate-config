## 2. Before delegating

Pi and OMP do not share one native discovery contract - their instruction
search roots, override support, and skill precedence differ. "The harness
discovers project instructions natively" is not a complete guarantee across
harnesses by itself: it discovers *something*, not necessarily the specific
resolution already computed in section 1. Never hand a worker a generic
"follow project instructions and use appropriate skills" sentence and call
that sufficient.

**Role handoff.** The Captain's only capability choice per task is the role
(section 4). Name its absolute `ROLE.md` path in the brief with a
read-and-apply requirement, and hand over the skills that role carries: every
entry of its frontmatter `autoloadSkills` (section 5), by exact shared skill
path, each with the same requirement. `bin/fm-role-handoff <role>` in this
repository prints exactly that block from the role's frontmatter; paste it into
`## Firstmate spec` unchanged. The Captain never adds, drops, swaps or names a
skill of its own for a task: a different skill set is a different role, and a
skill-less role (`scout`, `chore`, `tenth-man`, `risk-classifier`) hands over
none. Official FirstMate's
`bin/fm-brief.sh` has no `--worker-role`, `--skill` or `--skill-root` option
and does not reject unknown arguments, so never pass them: nothing would be
selected or recorded. The worker's first input carries these paths and
requirements, never role or skill bodies. Nothing is inlined before the first
model call, nothing resolves `autoloadSkills` automatically, a missing or
malformed path does not refuse the launch (the worker reports it under step
4), and no selection or provenance record is written. This is a handoff, not
native agent selection or proof of application.

**Continuation versus role change.** Same-role continuation within the
original authorized scope may keep its existing worker; within an assignment-aware
workflow it must keep that worker and session. Selecting a different role
requires a fresh task/worker whose brief carries that role's handoff,
even when the harness/model/effort stay the same. An ordinary `fm-send` steer
or an appended "read this role/skill" brief is not a role change, and
`fm-control relaunch` carries the task's existing brief into a fresh agent; it
is not a role change either. Preserve the old identity and its brief, launch
and result evidence; never rewrite them retroactively. Carry needed source
into a new task-owned artifact/copy under explicit authority, preserving
uncommitted work and prior evidence. An exact-source request does not justify
skipping the role handoff: if no authorized safe copy or supported transition
fits it, report the constraint instead.

For every delegated task, resolved against the worker's own isolated task
worktree - its instructions and skills, never the primary checkout the task
started from - make the following an explicit, compact part of that task's
`## Firstmate spec`:

1. the selected project and task subtree;
2. the applicable instruction paths, relative to the worktree root, and
   which one wins at each scope under section 1's precedence - name
   `AGENTS.override.md`, root/nested `AGENTS.md`, and `CLAUDE.md`
   explicitly wherever more than one exists, so the worker never has to
   guess which contradictory file is authoritative;
3. the role handoff block printed by `bin/fm-role-handoff <role>`: the
   absolute `ROLE.md` path and each autoloaded skill path, every one with a
   read-and-apply requirement, for example:

       Assigned role: refactorist
       Role source:
         /path/to/firstmate-config/roles/refactorist/ROLE.md
       Requirement:
         Read and apply this role file in full before substantive work.
       Role skill:
         /home/me/.agents/skills/code-simplification/SKILL.md
       Requirement:
         Read and apply this skill in full before the first edit and before
         any shell work; follow its procedure step by step and name the steps
         you applied in your final report.

   Project-local skills are not part of this block and the Captain does not
   select them. A worker applies an applicable project-local skill where the
   project's own instructions require it, under section 1's precedence, which
   this section does not change; where a project-local skill covers the same
   ground as a role skill, the project-local one wins and the conflict is
   worth one sentence in the brief. A companion file a role skill itself makes
   mandatory is read by the worker when that skill requires it, never named or
   chosen by the Captain;
4. a pre-work requirement: before substantive work, confirm `pwd -P`
   equals `git rev-parse --show-toplevel` (standing at the worker's own
   isolated worktree root, not a parent or the primary checkout), then
   read every path named above - instruction paths relative to that root,
   the role and skill paths as given - and report a missing, unreadable, or
   conflicting path instead of silently falling back to a different scope
   or a global default. Each role skill is read with the harness's own file
   read tool before the first edit and before any work done through the
   shell, continuing any truncated or elided output until every line has
   been shown;
5. guidance for target discovery and subtree changes: revisit steps 1-3
   for each newly selected scope and read the newly applicable instructions
   and project-local skills before substantive work there. This applies to
   the parent worker and bounded internal helpers alike; the parent remains
   responsible for checking a helper's findings rather than assuming its
   claim that no nested instruction exists is correct;
6. for a ship task, its delivery path: direct-PR or local-only,
   never `no-mistakes`, with or without a workflow (a trivial chore,
   docs-only work and `captain-none` included), and that the worker never
   invokes `no-mistakes`. When the request, the project's registered mode,
   the official default for an unregistered project, or an older
   `data/captain.md` resolves to `no-mistakes`, brief and spawn nothing:
   section 7 ("No `no-mistakes`") applies - never substitute a path
   silently, and ask the captain this one question, verbatim, launching
   nothing before the answer: "Should I open a pull request, or keep the
   change local?"

This is an advisory handoff contract, not a pre-tool barrier or a completion
gate. Name paths and the resolution, never paste file or skill bodies into
the brief, and never enumerate every installed global skill. Worker reports
can describe discovery, but cannot independently prove read order or skill
application; the harness's generic native loader alone cannot either.

Official FirstMate internal skills (`$FIRSTMATE_ROOT/.agents/skills/*`) are
never part of a role's `autoloadSkills` and never belong in the handoff: they
are Captain/FirstMate-only. Role skills live at the shared worker root
(`~/.agents/skills`, both Pi- and OMP-visible); project-local skills live
under the project's own tracked directories inside the worktree.

Never copy project knowledge into this configuration repository. It resolves
per task, in place.
