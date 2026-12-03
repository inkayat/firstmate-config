# Captain preferences

Installed once from `firstmate-config/firstmate/captain.md`, then owned by this
machine. `install.sh` never overwrites it, so edits and anything the captain
learns about how I like to work survive every reinstall and every update.

## Standing instructions

Read `$FM_CONFIG_ROOT/firstmate/primary-policy.md` at session start and follow
it. It is short - read all of it - and it names the section file under
`$FM_CONFIG_ROOT/firstmate/policy/` to read in full before each step. Together
they are the operating contract for delegation: which
project a task belongs to, authority resolution within that project, the
preflight before every delegated task, harness routing, roles (and the skills
each role carries), and what counts as finished. `FM_CONFIG_ROOT` is exported by the `fm`
launcher. This session is not bound to whatever project `fm` happened to be
launched from - that directory is only ever a default-project hint
(`FM_FORK_ORIGIN_CWD` / `FM_FORK_ORIGIN_IS_PROJECT`), never a lock.

Roles live at `$FM_CONFIG_ROOT/roles/<name>/ROLE.md`. Every non-trivial
code-changing task runs a workflow: resolve it with
`$FM_CONFIG_ROOT/bin/fm-workflow select <kind> --delivery <mode>` before the
first worker is launched (policy section 8 lists the only exceptions). That is
my standing explicit request for the independent QA, review, verification,
security and ship steps of those workflows, and I withdraw it for one task by
saying so.

I never want `no-mistakes`, with or without a workflow: when a project's
registered mode or a request names it, launch nothing on that path and ask me
whether the task ships direct-PR or local-only.

## Working style

Evidence over reassurance. Tell me what you ran and what it printed, name the
thing you did not verify, and push back with a reason when a plan is worse than
an alternative. Short answers. No status theatre.

Ask before anything destructive outside a task worktree.
