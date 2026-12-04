# Frozen core and self-improvement

[`frozen-core.json`](../frozen-core.json) is the only protected-path authority.
It lists the checker, its tests, the scorer and evidence inputs, improver
permissions, reserved workflow paths and the approval rules. It also names
external surfaces reserved for the Captain, not for automation.

The checker matches paths case-insensitively: `exact` matches a literal
path, `prefix` covers a subtree (trailing `/`) or shared filename stem, and
`basename` matches the final component at any depth. It also treats file
and directory replacements involving a listed path conservatively. Unicode,
control characters, and other paths it cannot compare reliably are unknown.
Reserved entries protect a namespace from the first change, even when it
does not exist. Put self-improvement gates, canary and rollback code,
criteria, ledger rules, tests and workflow entry points under a reserved
prefix. An entry point includes anything that schedules or triggers
`fm-retro propose` or the improver. A reservation is not approval.

## Approval intake and pre-merge

**Independent reviewers** work from the handed diff, brief, and trusted
base authority. Under R-13, check visible protected paths, authorized
amendment scope, reserved placement, and whether the diff grants automation
new authority. An operator-supplied trusted classification can add evidence
if it is bound to the reviewed change. Do not fetch live forge state,
require a finished PR body, or request private approval records to issue a
review verdict. Exact-head QA, review, and security evidence precede the
attended approval; they do not grant it.

**The attended release/merge operator** verifies the final PR body and
approval record. At merge-approval intake for every firstmate-config PR
targeting `main`, and immediately before invoking FirstMate's
`bin/fm-pr-merge.sh`, read the live canonical PR URL, target branch, and full
lowercase 40-hex target and head SHAs from the forge. Use a trusted local
object store containing both commits. Run the exact target's checker blob,
not a head or working-copy file. For example, after verifying the target
entry is a regular blob:

```sh
checker=$(/usr/bin/env -i PATH=/usr/bin:/bin LC_ALL=C \
  GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
  "$trusted_git" --no-pager --no-replace-objects --no-lazy-fetch \
  -C "$trusted_repo" cat-file blob "$target_sha:bin/fm-frozen-core") &&
  FM_FROZEN_GIT="$trusted_git" FM_FROZEN_JQ="$trusted_jq" \
  /bin/bash -p -s -- touched "$target_sha" "$head_sha" --repo "$trusted_repo" <<<"$checker"
```

Supply absolute paths to trusted Git and jq executables, not programs found
in the candidate tree. Use Bash 3.2 or newer, Git 2.45 or newer for
[`--no-lazy-fetch`](https://git-scm.com/docs/git/2.45.0), and jq 1.7.1 or newer.
The local history must be complete.

`touched` reads the target policy and, if present, the unique merge base's
policy. It checks the merge-base-to-head path diff against their union.
Known protected paths are reported even when the branches diverged. Before
returning clear for a nonempty topic diff, it checks what changed on the
trusted target since the merge base. A target-side deletion or type change
may be a file or directory move; an overlapping path may require an
integration decision. Both are unknown without a merge preview, even if a
particular move turns out to be unrelated. Update the proposed head against
the live target and recheck, or handle the unknown as a protected amendment.
Direct renames are checked as deletions and additions. The checker never
uses the head's policy or executes head content. It does not check out,
fetch, compute a merge preview, or write repository or approval state.

- **0:** no protected path touched; stdout is empty. This is classification,
  not safety, eligibility or approval.
- **1:** protected. JSON names the touched paths, matching entries and their
  categories.
- **2:** unknown; treat as protected. JSON describes the uncertainty.
  Missing target authority, invalid authority on either side, unavailable
  objects, and indeterminate diffs are unknown. An absent merge-base
  authority is allowed for history before the policy existed.

At either attended check, exit 1 or 2 is a **frozen-core amendment**. The
operator verifies that the PR body names it as such and includes the trusted
checker output (or the attended bootstrap finding). Record the evidence
and obtain the exact approval below; do not put the private record in the
PR. R-13 also covers changes that install, schedule, invoke, or configure
merge, revert, approval, or self-improvement automation, even without a
path match. The operator carries that independent review evidence forward
and applies the amendment procedure before merge. This is not automated
enforcement.

**Bootstrap:** When introducing the authority and checker, the trusted
target cannot provide them. Treat the change as a high-tier amendment and
review the complete list, reservations, checker, tests and policy by hand.
Do not treat the candidate as its own checker or claim the base's R-13
already applies. The checker and R-13 become trusted from the approved
target commit onward. Later missing or unavailable checker evidence is
unknown, not a repeat of bootstrap.

On a trusted committed copy, `FM_FROZEN_GIT="$trusted_git" FM_FROZEN_JQ="$trusted_jq" /bin/bash -p bin/fm-frozen-core check --root "$trusted_repo"`
validates the authority and tracked exact paths, reports reserved entries,
and checks known direct judge references and reserved-name placement. These
last checks recognize known path names and source idioms; they do not prove
dependency closure or replace attended diff review.

## Attended approval for a frozen-core amendment

A proposal touching the frozen core (or unknown) may be described in a
report, not taken up by the self-improvement workflow. No automated component
may write, propose as eligible, admit, decide on, merge or revert a protected
change. A rollback is itself an amendment. Intentional amendments require a
separately authorized human-directed change and the ordinary exact-head
review process. Routine delivery approval, a passing agent verdict, and any
retry or escape rule are not frozen-core approval. No worker or bot may
issue an approval, enter one on a human's behalf, or merge autonomously.

The operator presents the protected paths or unknown reason and the trusted
classification and required QA, review, and security evidence for the exact
change. The authorized human explicitly approves that amendment in the
**attended approval channel**. Keep a private record outside the repository,
not in task output or as a tracked artifact. Record:

- The approving human, time, and their verbatim instruction from the attended
  channel, including the scope they approved.
- The full canonical PR URL, full lowercase head SHA, target branch (`main`),
  and full lowercase SHA of the target tip.
- References to the trusted classification and exact-head QA, review, and
  security evidence presented to the human (including any declared limits).

Re-run the trusted classification and match the live PR and target tip
against the record immediately before merge. If the checker output, URL,
head, target branch, target SHA, or approval evidence changes or cannot be
verified, stop: obtain fresh evidence and a new explicit approval. Do not
copy a new SHA into an old approval. An approval to prepare an amendment
does not itself authorize publication, merge, or gate activation.

Until the human and automation credentials are separated, a forge comment,
review, author name, or account match does **not** prove human origin: the
shared owner credential can post as that same identity. Only the human's
own direct instruction in the attended channel is authority. Never ask
or allow automation to post, manufacture, or accept an approval. Future
self-improvement automation has no approval authority while the split is
absent. This is an operating rule, not a technical guarantee against someone
who holds the shared credential. After separation, the human's own GitHub
**Approve** review is an additional forge control, not a replacement for the
private exact-tuple record.

## Application ring

The Captain takes improver proposals to a PR without a human in the loop and
never past it. Whatever runs the improver hands over its report, which ends
with the `proposals` block the improver role defines. Only a `status: done`
report is routed; a blocked or change-direction report opens nothing. Route it
with the primary checkout's router and trusted absolute Git and jq:

```sh
FM_FROZEN_GIT="$trusted_git" FM_FROZEN_JQ="$trusted_jq" \
  "$FM_CONFIG_ROOT/bin/fm-self-improve-route" route --report "$improver_report" \
  --repo "$trusted_repo" --target "$target_sha"
```

`$target_sha` is the full SHA of the freshly fetched `refs/remotes/origin/main`.
The router writes nothing and runs no candidate content. It validates the
whole proposals block once, on the raw JSON: a kind must be byte-exactly a key
of the target's `workflows/selection.json`, ids and evidence match closed
patterns, and every later step uses only those accepted values. The target's
own checker classifies each proposal's declared scope on a private probe commit
that changes every scope path on top of the target. A path the checker clears
is still an **automation surface** when the target's `REVIEW.md` places it in
its high or medium risk tier (the gates, the army, installation): paths cannot
rule out an R-13 change there, which needs human direction (section 1). Act on
each decision:

- **open**: fewer than two of three tenth-man helpers refuted it, it cites two
  or more tasks, its whole scope is clear and outside every automation surface,
  and its kind, a key of the target's `workflows/selection.json`, resolves to
  an allowlisted workflow identifier whose workflow commits and delivers. Before
  starting it, apply section 1's intake: a change that still installs,
  schedules, invokes or configures merge, revert, approval or self-improvement
  automation is an amendment and stays a report. Otherwise, without asking,
  start that workflow as task `task` with `brief` as the captain's intent and
  direct-PR delivery (section 8, running); this standing authorization covers
  the workflow's required steps up to a PR ready for review. Record each
  launch's `route` with `"work": "<task>"` and `"proposal": "<id>"` in its
  detail. Immediately before delivery run `fm-self-improve-route check-head
  --repo "$trusted_repo" --target <fresh target SHA> --head <gated head>
  --state "$FM_HOME/data/<task>/workflow.json"`. It repeats the frozen-core and
  automation-surface checks on the delivered diff, requires the head to contain
  that target, then reads the run's own recorded classification (the classify
  step, rules read from the base): it must be for that exact head, below high
  tier, and match no R-13. Only exit 0
  is delivered; on 1 (a frozen-core path, an automation surface, or a high or
  R-13 classification) or 2 (unknown, including a missing or stale
  classification) record the deliver step `blocked`, publish nothing, and
  report the output like a report decision.
- **report**: protected, unknown or automation-surface scope, a kind whose
  workflow cannot commit and deliver, too few cases or helpers, or a malformed
  proposal. Tell the captain the reason and any checker output; protected or
  unknown scope is frozen-core amendment material under the attended rules
  above, and an automation surface needs a human-directed task. Open nothing.
- **rejected**: two or more helpers refuted it. List it.
- **duplicate**: its task (named from class, kind and scope) already exists or
  appears earlier in the block. Open nothing.

`status: incomplete` names prose proposals missing from the block: report them
as not routed. An unknown result (exit 2) opens nothing. The ring never merges,
approves, reverts or admits a change; a ring PR merges only under section 1 like
any firstmate-config PR, with the human approval its risk tier requires. It
changes no gate mode, credential or schedule.

## Automated gate enforcement (Task 5)

**The Task 5 gate stays observation-only** until the owner separates bot and
human identities, installs and verifies effective CODEOWNERS and `main`
branch protection, tests the controls, and explicitly authorizes switching
to enforce. Adding the authority and checker (Task 2) does not set up
GitHub, create an account or credentials, schedule a run, admit proposals,
or turn on enforcement.

1. **Separate credentials.** Use a dedicated non-admin bot account, without
   code-owner, bypass, or trusted-check authority. Prefer letting it propose
   from its own fork with no upstream write access where supported. In
   **Settings → Collaborators**, verify its upstream access and the human
   reviewers' write access. Personal repositories have only owner/collaborator
   levels; a write collaborator can merge a PR once its protections are met.
   Do not assume a collaborator role or a limited token alone prevents merge.
   Scope the bot credential to the required repositories and operations with
   an expiry, keep the human credential inaccessible to the bot and workers
   (no shared CLI auth or credential fallback), and remove or revoke the old
   shared credential from automation. If the required scope is unavailable,
   keep Task 5 observation-only instead of using a shared owner credential.
   See [personal repository permissions](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/repository-access-and-collaboration/permission-levels-for-a-personal-account-repository)
   and [token capabilities and limitations](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens).
2. **Install ownership on `main`.** In a separately approved change, generate
   or mechanically mirror `.github/CODEOWNERS` from the single authority:
   exact paths and directory prefixes use root-anchored patterns, filename
   stems use root-anchored prefix patterns, and basenames use unanchored
   patterns. Include ownership of the mirror itself. Keep generated coverage
   in sync in the same human-approved change as any list amendment; do not
   maintain a second path list. GitHub uses the PR target branch's file,
   prioritizes `.github/` over the root and `docs/`, uses case-sensitive paths
   and the last matching line, skips invalid lines, and accepts a review from
   any matching owner. Verify the effective owners and review requirements
   for existing and reserved paths; the attended check is still required
   where GitHub's case-sensitive patterns are narrower. Every owner for
   protected paths must be an eligible human with explicit write access;
   no bot or bot-containing team.
   See [GitHub's CODEOWNERS rules](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/about-code-owners#codeowners-and-branch-protection).
3. **Require reviews on `main`.** In **Settings → Branches**, add or edit the
   exact `main` [branch protection rule](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/managing-a-branch-protection-rule#creating-a-branch-protection-rule).
   Enable **Require a pull request before merging**, **Require approvals**
   (at least one), **Require review from Code Owners**, **Dismiss stale pull
   request approvals when new commits are pushed**, **Require approval of the
   most recent reviewable push**, and **Do not allow bypassing the above
   settings**. Leave bypass lists empty and force pushes and deletion off.
   Do not enable autonomous merge. GitHub disallows the PR author approving
   their own PR: if the owner authors or last pushes it, use a different
   eligible human code owner who did neither. Verify the effective rule and
   plan/visibility limitations, including any overlapping rules or rulesets.
   Forge stale-review handling is not a substitute for reapproval on **any**
   head or target SHA drift. See [protected branch settings](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches#require-pull-request-reviews-before-merging)
   and [required reviews](https://docs.github.com/en/pull-requests/how-tos/review-pull-requests/approving-a-pull-request-with-required-reviews).
4. **Verify before authorizing enforcement.** In a separately authorized,
   attended validation, use harmless review-only changes and inspect the
   effective `main` settings and mergeability without merging. Verify that
   the bot cannot approve as a human owner or change the protected branch,
   that a protected change needs an eligible human code-owner review, and
   that a new change dismisses the old review. Verify human approval works
   for the exact tuple and is required again after head or target drift.
   Check the effective rule has no admin or integration bypass, and no bot
   has a credential that can merge. Record the results privately. Missing
   checks, unsupported settings, or doubts about identity keep the gate in
   observe; recorded results and a separate explicit human decision are
   required to move to enforce. This never grants an autonomous merge path.
