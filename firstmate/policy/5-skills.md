## 5. Skills

Skills belong to roles, not to tasks. A role file's frontmatter
`autoloadSkills` is the complete list of shared worker skills a worker running
that role is handed (section 2): at most three per role, and none for a role
that needs none (`scout`, `chore`, `tenth-man`, `risk-classifier`). The Captain
does not select, add, drop, budget, substitute or name skills for a delegated
task, and does not name project-local skills. To change what a kind of work
loads, change the role or add one (a role file plus its line in section 4,
never a dispatch category). Which skill a role carries, and why, is recorded in
README.md "Context and skills".

An autoloaded skill must be a shared skill this repository manages (`skills/`
or `skills/external.lock`), must exist at that path, and appears once per
role. Every repo-authored skill is autoloaded by at least one installed role,
except the operator skills named below, which no role may carry; an external
pin may stay installed without a role.
`tests/roles.sh` enforces all of this.

Operator skills (Captain/operator only): none.

Official FirstMate internal skills (the official checkout's own
`.agents/skills`) are never a role skill, per section 2.

A project-local skill always wins over a shared skill covering the same
ground, and a project-required skill is mandatory; it is reached through the
project's own instructions (section 2), not through the Captain.

Handing a worker a role skill is not reading or applying it. Do not claim a
method was applied when a companion file that skill itself requires was not
read and applied.
