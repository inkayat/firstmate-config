## 4. Roles

Roles live at `$FM_CONFIG_ROOT/roles/<name>/ROLE.md`. Each file opens with
OMP task-agent frontmatter - `name: fm-<name>`, a `description`, optional
`autoloadSkills`, an explicit `tools` list and, for a role that calls
sub-agents, `spawns` - so the same file is both the role a brief points at and
a valid OMP agent definition. `install.sh` links each one into OMP's user agent
root as `~/.omp/agent/agents/fm-<name>.md`, so every OMP session can spawn
`fm-<name>`; it never replaces an entry there that is not its own. A role's
`autoloadSkills` is its whole skill set (section 5); choosing the role is the
only way a task gets a skill. `roles/manifest.json` is the one place that
records each role's mode, what it may change, which final block it can end with
and which roles it may call; `bin/fm-workflow check` validates it against the
role files, the workflows and the call-graph rule of section 6.

Core roles:

- `senior-fullstack` - ordinary delivery work; mixed/no-specialist fallback
- `architecture` - structural decisions, not implementation ownership
- `tenth-man` - deliberate adversarial challenge of a plan, design, finding or
  completion claim; risk-triggered or explicitly requested, never routine
  outside a workflow that binds it as a standing step (`research-decide`)

Specialist roles - a starting set, not a closed list. Adding one is a new
role file plus its line here and its entry in the manifest, never a new
dispatch category:

- `security-engineer` - finds, evidences, and ranks security weaknesses in a
  named scope; report-only, never exploits; a blocking gate when a workflow
  asks
- `code-reviewer` - read-only review of a handed diff in fresh context,
  including a review the captain explicitly requests (section 7)
- `refactorist` - one small, behavior-preserving improvement per task, proven
  by the same checks before and after
- `debugger` - source-read-only diagnosis anchored on a red-capable
  reproduction; explicitly authorized local/test reproductions and a causal
  handoff, never source fixes
- `technical-writer` - scoped documentation of settled behavior/decisions;
  no code/config or behavior-defining policy edits merely because it is
  Markdown
- `planner` - turns an unclear or oversized request into a written spec and
  an ordered task list; never implements
- `qa` - independent verification of a change against the task's acceptance
  by running it; never edits it, and ends with a machine-readable verdict
  (section 8)
- `ui-qa` - independent verification of browser-visible behavior by driving
  the real running app, with screenshot or snapshot evidence; ends with a
  verdict
- `test-engineer` - writes the verifiers (failing regression, property,
  differential, end-to-end tests) and proves they fail for the intended reason;
  never edits production source
- `risk-classifier` - reads the change and sets its risk tier, whether a
  security review is required and the diff-triggered checklist items that
  match; ends with a risk block
- `finding-verifier` - tries to disprove each review or security finding
  before it reaches the implementer; only confirmed findings go back
- `release-engineer` - decides ship-readiness for the head commit and prepares
  the delivery package (verification stamp, risk, rollback); never pushes or
  merges
- `researcher` - answers a question from high-trust primary sources with cited
  findings and confidence; distinct from `scout` (facts about this codebase)
- `perf-engineer` - measure-first optimisation: baseline, one change at a
  time, keep-or-revert, the limiter named
- `lead` - owns one large, already-scoped deliverable inside one task worktree:
  decomposes it, fans bounded slices to sub-agents, integrates and verifies; it
  never replaces a workflow's independent QA or review steps
- `improver` - turns recorded failure patterns into proposed role, rule or
  skill changes through a PR; never self-applies (section 8, self-improvement)

Skill-less roles (`tenth-man`, listed above, is one too) - choosing one of
these is how a task gets no skill; the Captain never decides "no skill"
separately:

- `scout` - read-only fact gathering over a codebase or a handed PR, reported
  with evidence and limits; never reviews, judges, or changes anything
- `chore` - fully specified mechanical work (a rename, a one-file edit, a
  format pass, collecting a listed fact) with no methodology; it hands
  anything needing design, diagnosis, new logic or judgment back. It is the
  role for QUICK work that is purely mechanical; a QUICK task that needs
  judgment goes to a narrower or `senior-fullstack` role instead

Name the role and its absolute source path in the brief through section 2's
role handoff. A role describes how to work; it never outranks the project.
