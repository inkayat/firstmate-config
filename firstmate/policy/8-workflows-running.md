## 8. Workflows, continued: running a workflow

The second part of section 8. Read the first part, `8-workflows.md`, before
this one; together they are section 8.

### Running

At intake, state once that approving the job covers the selected workflow's
required steps within the agreed scope: validation, ordinary review and
re-review, fix rounds, and PR preparation where the delivery path permits it.
Once the job is approved, continue those steps without asking again.

Extra review outside the selected workflow requires an explicit request
under section 7.
Escalate unresolved scope or authority, and obtain any required explicit
authorization for the specific protected action (for example, deleting
shared data or making a real payment). Workflow approval does not override
higher-priority instructions or grant publication authority. Merge remains
separate; for firstmate-config, obtain explicit approval for the exact PR
head under section 1.

1. Start with `bin/fm-workflow next <workflow> $FM_HOME/data/<task-id>/workflow.json --task <the captain's intent>`.
   The state file lives only in the task's data folder, never in a repository;
   it embeds the definition it started with, so editing `workflows/` never
   changes a task in flight. Beside it the engine appends `retro.jsonl` (see
   Self-improvement). Every code-review workflow runs its same-head judge group
   by default: after classify, QA, review, any browser verification and (when
   classify requires it) security start together. Local runs use engine 4, or 3
   without a group or for a serial run in flight. Engine-2 state files keep
   their original dispatch and report flags. For new direct-PR code-review runs,
   bind `--repo <project-root>` and `--base-ref <authorized-tracking-ref>`
   (normally `refs/remotes/origin/main`). New runs use engine 6 in both review modes;
   do not migrate in-flight engine-5 runs. Without binding, new code-review runs
   are local-only. Match any custom `--branch-prefix` to the brief and spawn.
2. Every `work` step belongs to one **role alias within this workflow run**,
   even across fix loops, format redos and a reshape. Different aliases use
   different tasks and sessions, even if both map to the same role.
   A separate workflow run starts with its own workers, even for the same
   project and role. Do not look outside this run for an assignment.
   Read `next`'s `assignment` and `branchOwner`. Claim the exact round with
   `next ... --worker <task-id> --round '<step>#<run>'` and act only on the
   claim's returned `assignment.next`:
   - `launch`: launch that id once. Use the returned `spec` for its brief.
     The assignment is a ship task if `assignment.commits` is true; otherwise
     use `--scout` for both `fm-brief.sh` and `fm-spawn.sh`.
     For workflow scouts, replace the scaffold's worktree-as-laboratory line
     with the instruction to keep the worktree clean and put round scratch
     in a new directory under the scout's task data folder. In Rules item 2
     authorize only that additional path for round scratch; retain the
     report, status and attestation rules. Do not change the official scaffold.
     For **every first ship launch**, replace the scaffold's `1. First action:
     create your branch:` line in `# Setup` with the engine's `shipSetup` line
     verbatim, whether or not a commit is carried. Keep the isolation check
     and the `Ship branch:` declaration unchanged. The spec's Round checkout
     is the sole branch creator; do not retain the generic checkout command.
     When a first ship launch carries a change, verify that `branchOwner`'s
     recorded branch tip is the change head and make that commit available in
     the selected project. Keep the delivery base unchanged; do not pass the
     source branch as `--base-branch`. The Round checkout must create the new
     task branch at the exact carried head, not at the spawn checkout's
     default tip. Do not reset an existing branch.
     Route the first assignment by section 3: use IMPLEMENT or
     IMPLEMENT-LARGE for implementation, REVIEW for classify, qa,
     ui-verify, review, verify-*, security and ship, TENTH-MAN for challenge,
     ARCHITECTURE for options, and route plan, diagnose and research by their
     semantics. Read the original `spawn_gen` from this task's metadata after
     launch and bind it by repeating the claim with `--session <spawn_gen>`.
   - `send`: claim with the **bound** task id and its original `--session`
     after verifying the session is still available. Send that round's `spec`
     to the exact task id with official `bin/fm-send.sh`, setting
     `FM_SEND_EXPECTED_SPAWN_GEN` to the bound generation. Capture the send
     diagnostics: enqueue is not proof the session processed the round.
   - `await`: the round was claimed already. Check the same task's status
     and durable inbox (including acknowledged messages), not another worker.
     If dispatch was interrupted, reconcile whether the original launch or
     inbox write happened before retrying only a proven unsent action on the
     original assignment. Capacity refusal before any launch is a wait, not
     a reason to pick another task id. If the original session is unavailable,
     has changed, or cannot be verified, surface that fact and stop dispatch.
     A relaunch is a replacement, not reuse. Do not reassign or edit state.

   When `next` shows `fork`, use `fork.members[]` instead of the singular
   inspection `assignment`. Claim each member that is not held by its own
   `--round`, task id and session, and use that claim's complete `spec` (not the
   unqualified inspection spec). Dispatch every member without waiting for any
   result; they are read-only scouts in separate worktrees at `fork.head`. Keep
   services, ports, databases and caches isolated; worktree isolation alone does
   not isolate those resources. If a member session is lost, stop dispatch as
   usual; never reassign or fall back to serial. Retry a state-lock refusal only
   after the other writer has finished.

   For either launch or send, paste the COMPLETE `spec` unchanged (JSON
   `spec`, or `next ... --spec` after the claim), with section 2's project and
   pre-work lines before it. It carries the role handoff and round inputs.
   Every round acts on these inputs, not the session's memory. Before a judge
   or delivery, verify that `branchOwner`'s branch tip is the exact recorded head.
   Every round must refuse dirty worktrees without cleanup (including tracked and
   untracked carryover). Judges check out the exact head detached. An already
   assigned ship fast-forwards only its own existing branch and verifies HEAD.
   Only a committing step retrying its immediately preceding report in the
   same assigned session is report-only, whether the report was malformed
   or an enforced gate returned it. Verify the clean assigned branch, check
   that its HEAD contains the last accepted head (in a direct workflow, the
   pinned rebase target or recorded base) when there is one, and report actual
   HEAD without moving the branch. The accepted head does
   not change until the corrected report is accepted; all other rounds
   retain the exact-head check.
   In `bug-fix` the tester owns the regression commit until the implementer
   records the fix on its own branch.

   Keep each round's scratch outside the worktree in a new directory under
   the worker's own task data folder, including ignored build/probe outputs.
   Do not carry scratch forward as an input. Before reporting or pausing,
   verify the worktree is clean; if not, report blocked with the remaining
   paths and preserve them. A worker saves the round report, announces
   `paused` with the exact round and report path, and awaits the next inbox round.
   This is not task `done`;
   it does not latch a local-only completion head or authorize teardown or
   publication. Keep all assigned tasks until the run is terminal; use its
   `slots` to reconcile them through ordinary FirstMate completion/teardown,
   preserving reports and any unlanded work. The branch owner handles task
   completion under the selected delivery mode, not on an intermediate result.
3. Record each result. A work result on engines 3, 4, or 5 names the dispatched
   `--worker`, `--round` and `--session`; the engine saves a copy of the
   submitted report beside the state so continuing the worker cannot overwrite
   history. A `result`, `verdict` or `risk` step takes `--report <the worker's
   final report file>`; the outcome is parsed from its final fenced block by the
   engine, never read, inferred or overridden by the Captain. Record fork
   reports one at a time as they arrive, whether they pass or fail; a missing
   member is neither a FAIL nor a PASS: ship needs every member's PASS on the
   fork head, and a BLOCKED or CHANGE-DIRECTION member escalates or redirects
   after the join. A malformed or wrong-head member/verifier report in the join
   is returned as a worker failure to the same worker, at most twice, then
   blocked. A BLOCKED verdict need not name a commit, but if it does, it must be
   the fork head. In serial, a malformed review or QA verdict is a FAIL. Other
   malformed verify-step verdicts, results and risk blocks are sent back twice,
   then blocked (a verifier's report never silently loses the findings it was
   handed). A `report` step (plan, diagnose, research, options): `--outcome
   done|blocked|change-direction` with `--report`, the status being the first
   line of the worker's report. Decision step: `--decide <choice> --reason
   <why>`, by the criteria the step prints; no worker is launched and the reason
   is kept in the state. Delivery step: Firstmate delivers through the task's
   own delivery mode (for direct-PR the branch owner pushes exactly the verified
   head and opens the PR ready for review, with the ship step's package as the
   body); it never merges, and `--outcome done` records delivery once observed.
   No worker is assigned to the delivery step. The engine tracks the change from
   `base` and `commit`. For repository-bound runs refresh the target before
   recording implementer, classification, review and security-path reports.
   Refresh again immediately before `next ... --prepare-delivery`; publish only
   the exact gated SHA on fresh `deliveryReady: true`. If delayed, refresh and
   prepare again. Include the engine's verification and any rebase-cap
   disclosure verbatim. Later upstream movement is not covered; merge authority
   remains separate. An error never authorizes publication.
4. Feedback travels verbatim. The next step's spec carries the feedback list
   exactly as the verdict recorded it: pasted unchanged, never summarised,
   merged, reordered, softened, or added to by the Captain. Blocking QA,
   review and security findings go straight to the implementer, which
   reproduces or traces each before accepting it; OPTIONAL and PRE-EXISTING
   items stay delivery notes. It answers every handed id fixed, rejected, or
   holds (real but over-graded, proposed severity), with reason and evidence;
   only the raising judge's next verdict closes a rejected or held finding
   (withdrawn in `dropped` with evidence, or kept). QA and the re-review get the
   same ids, the re-review only the delta and the findings already posted.

   The one exception is a parallel join: the engine hands the implementer a
   single same-head packet with every member's blocking findings in group order
   (QA first). Items preserve the originating wording and disposition, qualified
   ids (e.g. `qa/QA-1`, `review/REV-1`, `security/SEC-1`) and previous answers.
   Paste the packet unchanged. The implementer independently validates each
   item, fixes QA first, then re-checks review and security findings on the
   changed source and answers every id with evidence. A rejection includes its
   reason and evidence; it does not close the finding. Firstmate sends the
   engine's next-round spec, including disagreements, to the reporting source.
   Never resolve or rephrase the disagreement yourself. Every member judges the
   next round's delta; loops are spent once per joined round.
5. Every fix is a new commit, so classify and the judge group run again on it; a
   pass is valid only for the commit it ran on (a verdict names its commit; the
   verification stamp marks a stale one). A rebase is not a fix: on engine 6 a deterministic checker
   (no model) sets which gates the rebased head reruns and carries the rest with provenance; rows 2
   and 3 always reclassify and add security if the tier rises. Only code or rule-file conflicts or
   changes, checker errors and indeterminate inputs take the full path. A clean base sync, even of a delivered head, stays in the same run, never spends the 3-request rebase budget and stays available at 3/3; only checker-confirmed conflicts handed back count. Conflicts are checked before
   the judge group (or a serial run's QA); never substitute host execution for the isolated runner ([prechecks](../../docs/deterministic-prechecks.md)).

### Convergence, risk and direction

- Round cap. The QA loop and the review loop allow 3 rounds. When a loop is
  exhausted the author does not take a fourth fix round: the role assigned
  to `step-back` reconsiders the approach from every accumulated finding and
  ends with change-direction or escalation to the captain, with the feedback attached. An escalated
  or closed state is terminal; continuing is the captain's decision, never an
  edit of the state file.
- Risk tiers are set by the change, not the author. `classify` sets low,
  medium or high, whether a security review is required (a sensitive surface or
  a high tier requires it) and the matched diff-triggered checklist items. A
  required security review joins that round's judge group and blocks like any gate. The delivery step prints the
  required human approvals: low needs none, medium and high need one each.
  Official merge authority (the captain's approval, or `yolo` for green
  in-scope work) still governs the merge. A high tier requires explicit human
  approval to merge and escalates to the captain even under `yolo`. An agent's
  verdict - QA, review, security, release or the Captain's own - never replaces
  a human's required approval, and the workflow never merges.
- Change of direction. A worker, reviewer or plan that finds the approach
  wrong ends with change-direction as soon as it is established, never as a
  blocking comment on finished work. The `redirect` decision then reshapes (a
  re-plan, at most twice), closes the task, or escalates to the captain. Raised
  early, a wrong approach costs a closed task.
- Verification stamp. The delivery step derives, from the recorded results,
  which gates ran on which commit (or none): it goes into the delivery.

### Gates: observe before enforce

The engine's gates over the structured blocks - `evidence` (a done result shows
commands with observed output), `answers` (every handed id answered), `commit`
(a verdict names the head commit it judged), `coverage` (a judge or verifier
accounts for every disputed or handed finding) - start in observe mode: a would-block is recorded in the
retro log and shown to the next worker, nothing is blocked. A definition flips
a gate to enforce, by a normal PR, after the log shows its would-blocks were
true positives; an enforced gate sends the step back with the problems, and
the third attempt is let through (recorded escaped), so no gate wedges a run.

### Self-improvement

`bin/fm-retro` keeps and reads the loop's log (bash and jq; no service, no network). The engine appends a record for every finding,
confirmation, dropped finding, answer, gate result, round cap, escalation, change of direction and completion to `retro.jsonl` in the
task's data folder, outside every repository; `bin/fm-retro record` adds what it cannot see: a reverted PR, and the `route` of every
worker launch (section 8, Forcing). `report` aggregates recurring classes per role, rounds-to-pass per workflow, escalation, noise and
the adjudication of disputed findings per workflow (`--since`/`--until` bound the window); `propose` prints PROPOSALS only (a class in
two or more tasks) and the route prune candidates (unused roles, misrouted work). The `improver` role turns proposals into a change
through a normal PR approved by a human, never auto-applied and never by editing a role from inside a running task; the frozen-core
policy's [application ring](../self-improvement/README.md#application-ring) routes its surviving proposals.
At Workflow complete, run `$FM_CONFIG_ROOT/bin/fm-self-improve-trigger <task-id>` and open one proposals-only improver task per `queued:` line, under the task id it names; keep the improver's final report in that task's data folder.
The improver writes no ledger record; record each outcome yourself with `$FM_CONFIG_ROOT/bin/fm-self-improve-ledger`, only on its evidence: `proposed` (a `status: done` report whose
final `proposals` block has one entry for the class that fewer than 2 of 3 helpers refuted, in the data folder of an improver task queued since its last outcome), `rejected` (a tenth-man FAIL verdict naming it and no commit, written after the proposal was recorded, or `--by captain --reason`; add `--report` for an entry 2 of 3 helpers refuted), `merged`
(its merge commit on this checkout's fetched `origin/HEAD` branch, naming `[PROP-n] class <c>` (the ring PR's title) and `#<number>`). A failed run or one without a proposal id records nothing.
`tests/evals.sh` scores role or workflow changes.

The [frozen-core policy](../self-improvement/README.md) governs protected and
unknown changes and the automated gate's enforcement prerequisites. Neither
ordinary workflow approval nor the gate escape above can authorize a
frozen-core amendment or enable enforcement.

Routine workflow edits belong in JSON under `workflows/`, checked with
`bin/fm-workflow validate` and `check`. Swapping the
agent for every task of a kind of work is one edit of the definition's `roles`
map (a PR); for one task, `next ... --role <alias>=<role>` at the start (for
example `implementer=test-engineer` for one tests-only step) swaps it in that
task's embedded definition, validated like any definition. Bump
`version` on a behavior change. The engine proves sequence, handoff, loop and
routing mechanics; it cannot prove that the Captain chose the right workflow or
that a worker read and applied its role.
