# Deterministic prechecks for direct delivery

The five code-review workflows apply these checks only to new direct-PR runs.
Local-only runs and already-started workflows do not acquire a new delivery
path.

## What the workflow does

Start with `fm-workflow next <workflow> <state-file> --task <text> --repo
<project-root> --base-ref refs/remotes/origin/main`, substituting the actual
authorized tracking ref. Refresh it from the trusted project checkout before
recording author, classification, or ship-path reports. Repository-bound
runs use engine 5 in either review mode and cannot be resumed with an older
engine. The engine is offline:
it never fetches, rebases, pushes, runs a project command on the host, or opens
or merges a PR. It verifies the recorded owner branch `fm/<worker>` against
the reported SHA. If you spawn committing workers with another
`--branch-prefix`, bind the same prefix at workflow start. Use Git with
`merge-tree --write-tree --quiet` and `range-diff` support (validated with
Git 2.55).

- A Git merge preview checks the accepted head and checks again immediately
  before serial QA or the opt-in parallel QA/review fork. If a conflict
  appears during classification, neither judge is dispatched. The same
  implementer rebases on a pinned target SHA. Git errors are not a clean
  preview. The preview uses a disposable bare object directory without the
  project's local Git drivers, hooks, checkout or index.
- At ship, an outdated branch goes back to the same author; the preview and
  lag check are repeated by `next ... --prepare-delivery` after refreshing the
  tracking ref immediately before publication. Publish only the exact head
  returned by that call with `deliveryReady: true`. Refresh and repeat if
  publication is delayed. A later remote update is outside this observation.
  If review raised blocking findings, ship accepts only a later same-head
  review PASS (a run started on the legacy verifier shape also accepts a
  same-head verifier PASS that accounts for all of them).
- There are at most three rebase requests, separate from ordinary QA/review
  fixes. At the cap a conflict escalates; an exact-head QA/review/ship pass and
  a clean preview can open for review without another rebase. Include the
  engine's cap disclosure verbatim. It does not authorize merge.
- A rebase reruns classification, QA and code review, including a new
  same-head fork in parallel mode. UI and security steps get the same two-part
  evidence when required. Returning judges compare against their own last
  judged base/head. A judge with no prior judgment reviews the full current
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
  classification and approvals from every required judge; none transfer.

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
  "dependencies": { "src/client.ts": ["src/protocol.ts"] }
}
```

The deterministic layer runs declared checks only through the approved
isolated runner, never on the host. A successful rebase with a changed base
requests these checks on the rebased head before QA. `PASS` means a declared
command ran successfully in the guest;
`FAIL` means it ran and failed. Undeclared, unstarted, timed-out, and unavailable
checks are `NOT_RUN`, not pass. All three statuses are reported; `FAIL` and
`NOT_RUN` are observe-only. Independent QA and review still judge the change.

For repository-bound runs the engine attempts the base's `shipChecks` on
the exact candidate head through the same isolated runner. Declare the
project's regular cheap ship commands there (`build`, `lint`, `typecheck`,
`test`). Ship never executes candidate commands on the host, including on a
proposed merge, even when the project requires tests. Those requirements call
for evidence at ship, not a host rerun. Ship prefers approved isolated receipts
bound to the exact head. For a check that did not run there, including in
local-only and older workflow runs without isolation, the recorded QA PASS
stamp is sufficient only if it matches the exact head and names the check and
its result. A bare or stale PASS does not prove coverage, and a QA stamp does
not override an isolated FAIL. Missing mandatory evidence blocks ship; an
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
   on stdout keyed by check name, with `PASS`, `FAIL`, or `NOT_RUN`. Omit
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

Propose enforcement only after at least **30 eligible attempts**, all observed
failures adjudicated, **zero false failures**, and **at most 5% NOT_RUN**.
An attempt is one task/base/head with a valid declaration of at least one check;
an attempt is NOT_RUN for this threshold if any declared check did not run.
Use the raw counts (no rounded cutoff). Promotion requires separate approval;
only after that would a fast-check FAIL send the change back to the author.
`NOT_RUN` must never be treated as PASS. The conflict guard is already enforced.
