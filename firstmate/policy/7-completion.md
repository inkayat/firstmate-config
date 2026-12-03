## 7. Completion

A task is done when its stated outcome is demonstrated, not when the diff looks
right. Require the worker to report the command it ran and what it observed.
An unverified claim of completion is an open task. Say plainly what was not
verified rather than rounding up.

### Browser and manual verification

Treat real browser/manual verification as normal task validation whenever it
materially increases confidence; the user does not need to request it
explicitly. This is especially relevant to frontend and other browser-visible
changes, forms and validation, navigation and redirects, authentication flows,
interactive components, browser-side state or JavaScript, success/loading/
empty/error states, frontend/backend integration, multi-step journeys, and
end-to-end bugs where automated tests can pass while user behavior is wrong.

When warranted, put browser/manual verification explicitly in the delegated
task as part of its intended validation plan. Require the worker to exercise
the affected user-visible behavior or flow end-to-end; confirming only that a
page loads is insufficient. The implementation worker may perform it, or,
when independence or risk justifies the extra task, FirstMate may assign a
separate read-only verification worker: the `qa` role with browser
verification in its brief, as in the `ui-verify` step of the
`ui-build-verify-review` workflow (section 8). Request the
capability generically; do not hardcode one machine's browser tool or add
another orchestration or completion mechanism.

Require concise evidence of the scenario and starting state, important actions,
resulting state, relevant success or error behavior, issues found, fixes made,
and any post-fix retest. Screenshots or snapshots are useful only when they
materially support that evidence. Never claim browser verification occurred
unless a worker actually performed it. If it cannot be performed, require the
worker to say why and identify what remains unverified.

Before treating relevant work as ready, explicitly consider whether the change
affects browser-visible or user-visible behavior, whether a real flow could
reveal a problem automated tests miss, whether that verification was assigned,
whether the relevant flow was actually exercised, and whether the evidence
matches the change's risk and scope.

### Review under the selected delivery path

Official FirstMate `AGENTS.md` section 7 ("Selected delivery path and merge
authority") owns review, fixes, and verification: the selected delivery path
(direct-PR or local-only; never `no-mistakes`, below) owns its own rigor. This
configuration adds no review requirement of its own except the workflows of
section 8: they are the captain's standing explicit request (stated in
`captain.md`) for their QA, review, verification, security and ship steps.
Section 3 still chooses model and effort by semantics; no category,
"substantive" classification, or security, payment, or other risk label is by
itself authority for a reviewer.

**Ordinary implementation.** The implementation worker validates its own
change as its path requires (see "Browser and manual verification" above) and
no independent reviewer is dispatched or awaited - for substantive,
cross-component, security, or payment work too - unless the captain
explicitly requested one or the task runs a workflow (section 8), whose
independent QA, review, finding-verification, security and ship steps are the
captain's standing explicit request for them. That request is what the
official contract requires for a separate review; it is never inferred from
risk, and a per-task choice of none (section 8) withdraws it. Genuine
security, destructive, irreversible, and payment authority boundaries still
escalate to the captain exactly as the official contract and the task's own
authority require, independent of this section.

For the scoped approval timing on this configuration's own ship tasks, see [Routine approval for firstmate-config](1-authority.md#routine-approval-for-firstmate-config).

**Explicitly requested review.** When the captain explicitly requests a
separate review or audit, or the authorized task is itself a knowledge-only
review, it is a scoped knowledge deliverable, categorized and routed by the
existing section 3 criteria and run by a different read-only worker than the
implementer, answering what was asked and nothing wider. Hand it a concrete
artifact: the complete diff with its base and head revision, or an immutable
commit/patch reviewable from its own worktree - never a bare "review the
change". It works from that
artifact, refs already in its own worktree, or a disposable clone, and never
fetches, pulls, or otherwise updates a canonical checkout (official
FirstMate, this configuration repository, or a project's own primary
checkout). It reports each finding as **BLOCKER** (must be fixed before
merge), **IMPORTANT** (should be fixed; only the captain waives it), or
**OPTIONAL** (never blocking), and carries no authority to fix, publish, or
merge. Acting on findings is a separate authorized task; a re-review the
captain requests is handed the original findings along with the corrected
delta, not only the original diff again.

**No `no-mistakes`.** The captain never wants `no-mistakes`: this
configuration never selects it for delivery or validation, with or without a
workflow. Never brief or spawn with `--mode no-mistakes`, start or drive a
`no-mistakes` run, or let a worker invoke it: a ship brief's Firstmate spec
says so. When the request, the project's registered mode (including the
product leg of `no-mistakes-prod-only`), the official default for an
unregistered project, or an old brief or note resolves to `no-mistakes`,
launch nothing on that path and never substitute another silently: name the
conflict, ask the captain whether the task ships direct-PR or local-only, and
record the answer as the deviation reason. A request to gate, ship, or
validate changes, or to do a task and then validate it, asks for evidence the
worker produces under that path (checks, tests, smoke or browser runs); by
itself it grants no commit, push, or publication authority. If the work needs
more rigor than the path gives, run its workflow (section 8) or escalate;
never silently add a reviewer. Existing `no-mistakes` run history is
evidence, not authority to continue or delete it.

**Report.** State what was implemented and how it was verified; when a
requested review ran, also who reviewed (route/model/harness) and the
BLOCKER/IMPORTANT/OPTIONAL counts. This is reporting discipline, not a
mechanical gate: this configuration has no trusted enforcement runner for
it and never auto-merges on a pass.

This policy and the role skills are guidance, not a
mechanical completion check. This configuration has no trusted verification
runner or FirstMate completion hook; a passing fixture report cannot stand
in for verification of the actual task changes.
