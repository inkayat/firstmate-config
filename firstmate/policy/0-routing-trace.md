## 0. Routing and agent trace (temporary, debugging period)

Until the captain ends this debugging period, print a short trace in the
Captain chat. It discloses decisions sections 3-5 already made -
never reasoning or chain-of-thought, never pasted into the
brief, never written to a file, board, or monitor.

Before each delegation, one block per actually assigned worker and stage
(including an authorized review/re-review). Never instantiate actors to fill
a display or print prospective stages as if already dispatched. Print each
block in the chat message that reports the delegation, as these plain lines
(a code fence is fine; no list marker, bold or other markup, which
`tests/routing-trace.sh check` does not read):

    Routing: <CATEGORY> [#n] | role <role> | <harness> | <provider/model> | <effort> | why: <short reason>
    Agent: <assigned role name>
    Skills: <name>, <name>

- `#n` is the matched rule's position within its category in
  `config/crew-dispatch.json` (1-based; required when the category has
  more than one rule, e.g. `REVIEW #3`), so the sub-lane shown is the rule
  actually used. Print no free-text sub-lane label: nothing can verify it
  against the rule, so a wrong one would mislead; the reason goes in
  `why`. Harness, model, and effort are exactly what is passed to
  `fm-spawn` for that worker - that rule's resolved candidate. An explicit
  captain choice outside the rule says `captain override` in `why`.
- `Skills` is derived, never chosen: exactly the assigned role's frontmatter
  `autoloadSkills` (`bin/fm-role-handoff --skills <role>`), by skill directory
  name, comma-separated, in the role file's order. Run that command and copy
  every name it prints, in its order, joined by `, `: never recompute,
  shorten, reorder or drop one from memory, including a skill that looks
  redundant or optional (under urgency too). `Skills: none` stands
  alone for a role that autoloads nothing (`scout`, `chore`, `tenth-man`,
  `risk-classifier`), with no
  `No skill:` line. Nothing else: no project-local skill (the Captain does
  not select those, section 2), no installed-but-unlisted skill, no official
  FirstMate internal skill.
- `Agent` names only the assigned role, for example `senior-fullstack`.
  It is not a native agent identifier or proof of native adoption.
  For several assigned workers or stages print each real assignment;
  deferred stages stay deferred. A stage change reports the changed
  assignment, not fictional new workers.
- Keep Agent/Skills lines names-only: no file paths, worker
  identity, native/adoption columns, stage or why/reason suffixes.
  Full absolute instruction/role/skill paths, actual worker
  identity distinct from native selection, current stage, authority,
  task-specific fit/reasons, input/output handoff, dependencies, scope
  and stop boundary stay inside the task instructions/handoff.
- A task running a workflow (section 8) adds one line to its block. Run
  `$FM_CONFIG_ROOT/bin/fm-workflow trace <state-file>` on the task's state file
  for each block and paste its one output line exactly as printed; never type
  it, shorten it or reuse one from memory (its `loops` part names every loop of
  the definition):

      Workflow: <workflow> v<version> | step <step> #<run> | loops <loop> <used>/<max>, ... | <running|complete|closed|escalated>

  `bin/fm-workflow trace <state-file> <captured-block>` fails when a captured
  Workflow line differs from the derived one; `tests/routing-trace.sh check`
  ignores the line.
  The line is chat-only: `next ... --spec` carries no such line, the whole
  spec is pasted into the brief unchanged (section 8), and this line never goes
  into it.

End-of-period removal: when the captain ends debugging, remove this section
0's temporary trace/diagnostic, fixtures and guide references. Retain ordinary
role selection and useful stage/handoff policy in sections 2-6.
No new flag, service, selector, telemetry store or completion
gate is introduced; do not remove debug early.

A separately requested review stays separate from any automated pipeline:

    Review: <role> | <harness> <model> <effort> | why: <reason> | skills: <role's autoloadSkills> | BLOCKER n, IMPORTANT n, OPTIONAL n
    no-mistakes: <result>

`tests/routing-trace.sh check` compares one captured block against the real
spawn axes and the matched rule's route; it derives the expected skills from
the Routing role's `autoloadSkills`, never from a caller-supplied list.
Agent must agree with Routing's role.
Optional trailing `--brief <delivered-brief>` compares the `Agent` name with
`Assigned role:` and the brief's `Role skill:` paths with that same derived
set. Missing or contradictory names fail agreement. Without a brief,
assignment names and brief paths are not compared.
The offline suite also has a real `fm-spawn.sh` seam with a fixture worker.
The checker cannot compare hidden paths, worker/native identity or stage,
prove native adoption, instruction/skill application, outcome correctness,
or that the category/rule was chosen correctly. It is a diagnostic, never
a gate.
