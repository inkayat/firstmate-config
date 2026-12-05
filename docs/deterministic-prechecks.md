# Deterministic prechecks for direct delivery

The five code-review workflows apply these checks only to new direct-PR runs.
Local-only runs and already-started workflows do not acquire a new delivery
path.

## What the workflow does

Start with `fm-workflow next <workflow> <state-file> --task <text> --repo
<project-root> --base-ref refs/remotes/origin/main`, substituting the actual
authorized tracking ref. Refresh it from the trusted project checkout before
recording author, classification, or ship-path reports. New repository-bound
runs use engine 6 in either review mode; engine-5 runs already in flight keep
the full post-rebase rerun and have no merge ask. Neither can be resumed with
an older engine. The engine is offline:
it never fetches, rebases, pushes, runs a project command on the host, or opens
or merges a PR. It verifies the recorded owner branch `fm/<worker>` against
the reported SHA. If you spawn committing workers with another
`--branch-prefix`, bind the same prefix at workflow start. Use Git with
`merge-tree --write-tree --quiet` and `range-diff` support (validated with
Git 2.55).

- A Git merge preview checks the accepted head and checks again immediately
  before the judge group (or a serial run's QA). If a conflict
  appears during classification, no judge is dispatched. The same
  implementer rebases on a pinned target SHA. Git errors are not a clean
  preview. The preview uses a disposable bare object directory without the
  project's local Git drivers, hooks, checkout or index.
- At ship, an outdated branch goes back to the same author; the preview and
  lag check are repeated by `next ... --prepare-delivery` after refreshing the
  tracking ref immediately before publication. Publish only the exact head
  returned by that call with `deliveryReady: true`. Refresh and repeat if
  publication is delayed. A later remote update is outside this observation.
  A target that the head contains but that is not the base it was judged on
  (rolled back or rewritten) is never ready: the PR range against it was not
  judged, so the run escalates for revalidation in a fresh run.
  If review raised blocking findings, ship accepts only a later same-head
  review PASS (a run started on the legacy verifier shape also accepts a
  same-head verifier PASS that accounts for all of them).
- On engine 6 only a merge conflict the checker confirms and hands back to the
  author spends the three-request rebase budget, separate from ordinary
  QA/review fixes. A clean base sync is requested whenever the head lags, also
  at 3/3, in delivery and at the merge ask; it never spends the budget. A
  reported head without the requested target is sent back on its own bound of
  three, then escalates. At the cap a further conflict escalates. Engine-5 runs
  in flight keep one shared budget for every request: at that cap an exact-head
  QA/review/ship pass and a clean preview can open for review without another
  rebase. Include the engine's cap disclosure verbatim. It does not authorize
  merge.
- After a rebase, engine 6 sends the head through the [rebase tiers](#rebase-tiers-engine-6):
  a deterministic checker decides which gates rerun. On engine 5, and on the
  full path, a rebase reruns classification and the whole judge group on a new
  same-head fork. UI and security members get the same two-part evidence when
  required. Returning judges compare against their own last judged base/head
  (for a carried verdict, the range it was judged on). A judge with no prior
  judgment reviews the full current
  PR diff on the exact new head; the pre-rebase comparison is supplemental.
  The handoff includes `git range-diff` of the old and new PR ranges plus a
  separate upstream patch for paths the PR touches or uses. Trusted bases
  can declare direct path dependencies. Quoted relative paths in touched
  JS/TS files are also considered; dynamic, aliased and transitive dependencies
  are not inferred. Unrelated upstream changes stay out. Commit pairing in
  `range-diff` cannot establish patch coverage, so returning judges also get
  the complete current PR diff as a fallback, including after a same-base
  follow-up fix. The open findings remain available for context.
  Classification applies the trusted base rules to the new context and can
  require previously unnecessary security review. Ship requires current-head
  classification and approvals from every required judge: judged on this
  head, or carried to it by a rebase tier with the original provenance.

## Rebase tiers (engine 6)

When the implementer reports a head on a new base, the engine compares the
previously accepted change (old base, old head) with the rebased one using Git
and fixed rules only; no model takes part. It reads:

- `git range-diff` of the old and new PR ranges: empty when every commit pairs
  with an identical patch (`=`). A published head may instead be refreshed by
  a merge commit whose parents are exactly the old head and the new base and
  whose tree is Git's own clean merge of the two; its commits are unchanged by
  construction, so it pairs as an empty range-diff and keeps its history;
- the conflicts the author had to resolve: the old change replayed on the new
  base (`git merge-tree --merge-base`);
- the overlap: upstream paths (old base to new base) that the change touches on
  either side, or that are its declared or literal direct dependencies;
- upstream changes to rule files: `REVIEW.md` and `AGENTS.md` at any depth,
  `roles/`, `workflows/`, `firstmate/policy/` and `crew-dispatch.json`, plus
  `CLAUDE.md`, `firstmate/primary-policy.md`, the trusted `.firstmate/`
  declarations, and every path the trusted frozen-core authority
  (`firstmate/frozen-core.json` on the old or new base) protects, the authority
  itself included; an unreadable authority is indeterminate;
- the paths whose own patch changed (ignoring line numbers and blob ids).

| Row | Facts | Gates on the new head |
| --- | --- | --- |
| 1 | Empty range-diff (or a clean merge refresh); no overlap and no rule-file change | Tests and hosted CI only; every earlier verdict, classification included, is carried (`rebase/unchanged`), QA and ship only with proven mandatory coverage |
| 2 | Upstream touched the change's paths or rule files without conflict: an empty range-diff, or only document conflicts beside such a clean change | Tests and a fresh classification, then a review of the overlap only; QA is carried only with proven mandatory coverage (`rebase/overlap-review`) |
| 3 | Only document conflicts were resolved, the patch changed only there, and upstream touched nothing else of the change and no rule file | Tests and a fresh classification, no routine judge; review is carried, and QA and ship only with proven mandatory coverage (`rebase/document-conflict`) |
| 4 | A code or rule-file conflict was resolved, or a code or rule-file patch changed | The full path: tests, classification, QA and review of the resolution |

The strongest condition wins: any code or rule-file conflict or changed code
or rule-file patch is row 4, so a `REVIEW.md` conflict is row 4; a clean
upstream rule-file change is row 2. In rows 2 and 3 the classifier runs again
on the new head. If its tier is unchanged or lower and it requires no new
security review, the row continues. If the tier rises or security becomes
required, the engine records the rise, marks security required
(`attrs.addedJudges`) and routes through the security review before ship (a
run started on the legacy verifier shape also through its verifier); row 2
still reviews the overlap.

Documents are `.md`, `.markdown`, `.rst`, `.adoc`, `.asciidoc`, and `.txt`
under `doc/` or `docs/`; rule files (`AGENTS.md` in every repository included)
and skills are never documents. Only a Git error or an indeterminate or
unclassified input takes the full path with `fallback: true`: for example a
rewritten upstream where the old base is not an ancestor of the new one, a
changed range-diff with no changed path, an unchanged range-diff while a path
patch outside the upstream overlap changed, or document edits outside every
resolved conflict. Nothing is downgraded. When the historical comparison
itself cannot be read (for example pruned old objects), judges review the full
current change instead of the run stopping. Rows 1 to 3 also take the full path
when the old head lacks a complete set of passing verdicts, when an isolated
fast check failed on the rebased head (independent QA then judges it; fast
checks stay observe-only), or when the target moved again during the rebase.

A carried verdict is a record of the original judgment, not a new one: the
history entry is bound to the exact new head and keeps the original judge,
run and report under `carried` (`from` and `fromBase`: the head and base the
judge actually judged, unchanged across repeated carries; `row`; `record`).
The verification stamp marks it as carried and not rerun.

Mandatory coverage is proved only against the project's versioned contract:
the `required` map in `.firstmate/precheck.json` at the trusted new base (see
Trusted declarations). A check's identity is its exact argv, the exact head it
ran on and, when the contract names one, its platform; never its name. Each
mandatory check needs a `PASS` receipt from the isolated runner on the exact
new head whose argv is exactly the contract's argv, from the named platform
when one is given, and no stage may report `FAIL` for that argv: a fast-stage
pass never masks a ship-stage failure (`mandatory.coverage`, status `failed`
with `failedIn`), and a same-named check with other argv (a fast `test` beside
a mandatory full `test`) never stands in. Any `FAIL` in an
exact-head receipt, required or not, also blocks the carry, so ship approval
is never carried over a failed ship check. Only with every mandatory check
satisfied and no failure are QA and ship carried (`tested`). `checks` and
`shipChecks` alone are optional runner declarations, not a mandatory inventory:
a passing lint beside an empty ship receipt proves nothing. Without a contract,
with an invalid one, with a failure, or with any mandatory check pending (no
runner, `NOT_RUN`, another platform), QA reenters for tests only
(`rerunTests`) and ship judges the head with its receipts, a failed one
included. QA runs alone, never in
the parallel review fork, and it is told why: with a contract, only the pending
checks and their platforms; without one, the standard QA and CI requirements of
the versioned project rules. Anything it cannot run is reported unverified,
never passed, and receipts on the head (`receipts`) are supporting evidence
only. Judges whose verdicts were carried are passed over after its pass, a
row-2 reviewer is told QA passed only once it has, and ship judges the new head
under its own evidence policy. Every test or
CI failure returns to the implementer. For rows 1 and 3 the delivery and the merge ask carry a
disclosure built from the recorded history of the exact head: the verdicts
actually carried and the head they were judged on, the judgments made on this
head (a fresh row-3 classification, a test rerun and any added security
review; a step judged again supersedes its carried verdict), any
classification rise, and the residual risk: a semantic interaction through
paths neither side touches is not reviewed. Each decision is logged to `retro.jsonl` as a
`rebase-tier` event with the row, rationale, paths and carried steps; a fresh
row-2 or row-3 classification adds a `rebase-tier-route` event with any rise.

A candidate already in delivery, or delivered and awaiting the merge ask, is
moved to the new head in the same run when the target advances: the delivery
guard or the merge ask returns a sync request, the author's new head is
recorded, and the tier decides the gates. A row-1 refresh with proven
mandatory coverage returns straight to delivery with every verdict carried and
attributed (without it, QA reruns for tests only). A required security verdict
recorded on the judged head carries with that head as its source; if the
judged head lacks one (no complete passing set), the full path asks for a
fresh security verdict on the new head. Receipts, delivery and hosted CI never
carry: the isolated mandatory tests rerun on the exact new head, and the merge
ask requires hosted CI to have passed on it. Nothing is carried to a head whose
content changed.

## Merge ask (engine 6)

There is no merge order: the first PR that is ready may be proposed. Before
asking a human for merge approval, and only for the PR being proposed, refresh
the authorized target ref, read the live PR head and its required hosted CI
result, and run `next <workflow> <state> --merge-ask --head <live PR head> --ci
<passed|failed|pending>` on the delivered engine-6 run. Ask only on
`mergeAskReady: true` from that call, for that exact head and target tip. A
later plain read never reports a stored ask as ready; ask again first.

- A live PR head other than the delivered head, or a moved branch, is refused.
- A target the head contains but that is not its judged base (rolled back or
  rewritten) withholds the ask and escalates: revalidate in a fresh run.
- A head that does not contain the current target is stale: the ask is
  withheld, a non-executing merge preview runs, and the run returns to the same
  author with a sync request (conflict or clean refresh); only a conflict
  spends the three-request budget, and only a conflict at the cap escalates. A
  clean refresh stays available at 3/3. The author updates only its own `fm/`
  branch, then the tiers, delivery guard and merge ask run again.
- Pending CI withholds the ask without moving the run. Failed CI returns
  the run to the implementer with a `CI-1` finding through the review-fix loop.
- Other PRs are not refreshed until they are proposed. Nothing here merges;
  merge authority and the exact-head approval stay with the human.

## Trusted declarations

The optional `.firstmate/precheck.json` is read from the pinned base commit,
not the candidate tree. Commands are argv arrays, not host shell strings.
`dependencies` maps touched repository-relative files to direct dependency
files. Include both paths in a rename when needed. Example:

```json
{
  "checks": {
    "lint": ["npm", "run", "lint"],
    "typecheck": ["npm", "run", "typecheck"],
    "test": ["npm", "run", "test:fast"]
  },
  "shipChecks": {
    "build": ["npm", "run", "build"],
    "lint": ["npm", "run", "lint"],
    "test": ["npm", "test"]
  },
  "required": {
    "test": { "argv": ["npm", "test"] },
    "build": { "argv": ["npm", "run", "build"], "platform": "linux-arm64" }
  },
  "dependencies": { "src/client.ts": ["src/protocol.ts"] }
}
```

`required` is the project's versioned mandatory-check contract: each key
(`build`, `lint`, `typecheck`, `test`) labels a check the project requires,
with the exact `argv` that is its identity and an optional `platform` its
evidence must come from. The label is not the identity: in the example the fast
`checks.test` (`npm run test:fast`) shares the name `test` but never satisfies
the mandatory `npm test`. Only the isolated runner proves a mandatory check, so
declare each required argv under `checks` or `shipChecks` too: one no runner
request carries stays pending and blocks ship. A declared but invalid map
(another key, a non-object value, a missing or empty argv, an empty platform,
an unreadable precheck.json, or one that holds no JSON value or more than one)
proves nothing and is never read as no
contract: QA and ship are not carried, and a ship PASS is recorded `BLOCKED`
with the declaration error, even beside well-formed entries. Only an absent
`required` means no contract. No host path, installed tool or launcher is ever
the source of what a project requires: the contract is read only from the
trusted base.

The deterministic layer runs declared checks only through the approved
isolated runner, never on the host. A successful rebase with a changed base
requests these checks on the rebased head before QA. `PASS` means a declared
command ran successfully in the guest;
`FAIL` means it ran and failed. Undeclared, unstarted, timed-out, and unavailable
checks are `NOT_RUN`, not pass. All three statuses are reported; `FAIL` and
`NOT_RUN` are observe-only. Independent QA and review still judge the change.

Who runs the tests is separate from the gates that consume the results:

| Runs the tests | Where | Consumed by |
| --- | --- | --- |
| The operator's isolated launcher, when installed | A disposable guest, from a `git archive` of the exact candidate tree, using argv from the trusted base | The rebase tier (mandatory coverage) and ship (receipts) |
| The QA worker | Its own exact-head checkout, under the versioned project rules and the workflow's QA instructions, each check through `fm-workflow receipt` | QA verdict, then ship (worker-recorded QA receipts; never mandatory coverage) |
| The project's hosted CI | The forge, on the pushed exact head | The merge ask (`--ci passed`) |

The engine itself executes no test. A missing launcher or contract never turns
into a pass: the gate keeps standard QA and CI required and reports the
uncovered check as unverified.

For repository-bound runs the engine attempts the base's `shipChecks` on
the exact candidate head through the same isolated runner. Declare the
project's regular cheap ship commands there (`build`, `lint`, `typecheck`,
`test`). Ship never executes candidate commands on the host, including on a
proposed merge, even when the project requires tests. Those requirements call
for evidence at ship, not a host rerun. Ship prefers approved isolated receipts
bound to the exact head.

Provenance decides what can prove a mandatory check. The engine itself runs the
operator's launcher and writes its stdout into the state (`shipChecks`, the fast
`checks`); only those receipts cover a check of the trusted base's `required`
contract. On a repository-bound run the engine records a ship `PASS` as
`BLOCKED` (`MANDATORY-1`, routed to the captain) while any contract check lacks
a passing isolated receipt of its exact argv on the exact head (and platform),
or any stage failed that argv there, whatever the QA worker recorded. It does
the same while the declared contract itself is invalid.

For other checks that did not run in isolation, including in local-only and
older workflow runs, the QA stamp is an executed record, not a name:
`fm-workflow receipt <state> --check <name> -C <checkout> -- <argv...>` runs
the argv in the QA worker's clean checkout, prints its output and appends
`{mode:"qa", base, head, platform, at, results:{<name>:{status, argv, exit,
outputDigest}}}` (the ship receipt shape) to `<state>.receipts.jsonl`. Ship
matches it only by exact argv, head and any required platform; a check named in
report prose, a same-named check with other argv, a stale head or another
platform does not count, and a QA receipt does not override an isolated FAIL.
These records are worker-written: any process that can write the task data
folder can add a line of the same shape, so they are supporting evidence and
never mandatory coverage. Missing mandatory evidence blocks ship; an
uncovered advisory check is `NOT_RUN` with its reason, not a pass and not by
itself a blocker. This does not change independent QA's execution instructions,
including authorized host runs. The conflict guard on repository-bound runs,
exact-head QA and code review, and any required UI and security verdicts
remain mandatory. Ship receipts do not count as deterministic fast-check attempts.

On repository-bound rounds, report committing `base`/`commit` and judged
`commit` as full 40-character lowercase Git SHAs. An abbreviated committing
report is returned to the same worker for report-only correction, at most
twice, then blocked. No newer head is accepted on a verdict for an old head.

## Mac home server: separate runner setup

The installer does not provision a VM or dependencies. Until a trusted launcher
is installed at `$HOME/.local/libexec/firstmate-precheck-vz`, observations are
`NOT_RUN`. There is no host runner or live package-install fallback.

1. Provision an entitled Apple [Virtualization.framework Linux launcher](https://developer.apple.com/documentation/virtualization/creating-and-running-a-linux-virtual-machine)
   and a pinned, credential-free Linux image. Configure
   [`VZVirtualMachineConfiguration`](https://developer.apple.com/documentation/virtualization/vzvirtualmachineconfiguration)
   with no network, directory-sharing, socket, or USB devices. Do not copy host
   keychains, SSH agents, environment credentials, package-manager auth, home
   directories, or working-tree metadata. Import the source archive through a
   read-only staging disk and run on a disposable guest disk. Never unpack the
   candidate tar on the host. A narrow, bounded console channel may return
   results; the host must not interpret guest output as commands or paths.
2. Prepare and pin a read-only dependency disk by project, toolchain and trusted
   lockfile digest. Populate it separately using approved, credential-free
   inputs (for example a separate provisioner with network access and install
   scripts disabled), verify the artifact and mount it read-only in the check
   guest. A prebuilt cache keeps network access and dependency acquisition
   out of candidate execution, and avoids spending the check deadline on setup.
   If dependencies or required material (such as submodules) are unavailable,
   return `NOT_RUN`; do not provision them during a check.
3. Install the trusted launcher outside project checkouts. It receives one
   absolute tar path as argv and a JSON request on stdin with `protocol: 1`,
   `timeoutSeconds: 300`, `base`, `head`, and `checks`. Launch the guest and
   execute only the requested argv in its source directory. Use an overall
   **five-minute wall-clock cap** including boot, then stop/destroy the guest
   and discard its writable disk. Keep the VM in the launcher process (no
   detached VM), so the host watchdog can bound it too. Return one JSON object
   on stdout keyed by check name, with `PASS`, `FAIL`, or `NOT_RUN`, plus an
   optional `platform` string naming the guest platform (matched against a
   `required` check's platform). Omit
   unfinished checks rather than claiming success. The machine owner must
   verify the VM boundary before deployment; fixture receipts do not verify it.

## Retro and promotion

`fm-retro report` distinguishes actual prevented QA/review rounds (a conflict
before QA) from counterfactual saved rounds (a fast-check failure observed
before QA, which still ran). Count at most one counterfactual per attempt, not
one per failing command. Record false or confirmed failures against the exact
commit and base with `fm-retro record --task <workflow-task-id> --workflow
<workflow> --event fast-check-adjudication --commit <head> --detail '<json>'`.
The detail contains `base`, `verdict` (`true-failure` or `false-failure`), and
`evidence` (what independently settled the outcome).

Rebase tiers (`rebase-tier`) and merge asks (`merge-ask`, with `ready` and
`reason`) are logged too; `fm-retro report` counts tiers by row, full-path
fallbacks, and ready, stale and CI-withheld asks.

Propose enforcement only after at least **30 eligible attempts**, all observed
failures adjudicated, **zero false failures**, and **at most 5% NOT_RUN**.
An attempt is one task/base/head with a valid declaration of at least one check;
an attempt is NOT_RUN for this threshold if any declared check did not run.
Use the raw counts (no rounded cutoff). Promotion requires separate approval;
only after that would a fast-check FAIL send the change back to the author.
`NOT_RUN` must never be treated as PASS. The conflict guard is already enforced.
