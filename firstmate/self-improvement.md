# Frozen core and self-improvement

[`frozen-core.txt`](frozen-core.txt) is the only protected-path list. It covers
itself, its checker and contract tests, the scoring and evidence inputs, the
improver's role and permissions, the reserved `self-improve` workflow and
supporting paths, and the authority and self-improvement rules including this
file. Paths are literal, case-sensitive, and repository-relative. A row
matches that path and paths below it at a `/` boundary, including reserved
paths that do not yet exist. Blank lines and lines beginning with `#` are
ignored; the remaining lines are ASCII paths without whitespace or patterns.

## Read-only classification

```sh
python3 -B "$trusted_tools/bin/fm-frozen-core" "$trusted_git_repo" "$target_sha" "$head_sha"
```

Run the checker from a separately trusted target copy, not the proposed tree.
The attended operator supplies a trusted local Git repository/object store
and verifies the live canonical PR URL, target branch, and both full lowercase
40-hex commit SHAs independently of the proposed change. Git must support
`--no-lazy-fetch`; the local history must be complete. The checker reads the
list from the **exact target commit**, not the merge base, head, or worktree.
It reads changed paths from the unique merge base to the head, not a merge
preview. A rename is treated as a deletion and an addition; both paths are
checked. Only Git metadata and the target policy blob are read; nothing from
the head is checked out, sourced, or executed. The checker makes no network
requests and writes no repository or approval state.

The report is one JSON object. `status` is `clear` (exit 0), `protected`
(exit 1), or `unknown` (exit 2). The latter two have `protected: true`.
`protected_paths` lists matching changed paths when known; an empty list in
an `unknown` report does not mean clear. A report binds the supplied SHAs
when valid and records the merge base when determined. Missing or invalid
inputs, a missing or unusable target list, and a diff that cannot be
established are unknown and must be treated as protected. In particular, a
target predating the list cannot establish policy for its own bootstrap.
`clear` says only that the checked diff has no listed path; it says nothing
about safety, eligibility, or approval.

## Attended approval for a frozen-core amendment

A self-improvement proposal that touches the frozen core (or is unknown) may
be reported, not taken up by the self-improvement workflow. An intentional
amendment uses a separate, human-directed change and the ordinary exact-head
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

Before acting, re-read the live PR and target tip from the forge and match
that record. If the URL, head, target branch, target SHA, or approval evidence
changes or cannot be verified, stop: obtain fresh evidence and a new explicit
approval. Do not copy a new SHA into an old approval. An approval to prepare
an amendment does not itself authorize publication, merge, or gate activation.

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

## Task 5: enforcement prerequisites for the repository owner

**Task 5 stays observation-only** until the owner actually separates bot and
human identities, installs and verifies effective CODEOWNERS and `main`
branch protection, tests the controls, and explicitly authorizes switching to
enforce. Task 2 does not set up GitHub, create an account or credentials,
schedule a run, admit proposals, or turn on enforcement.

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
   or mechanically mirror `.github/CODEOWNERS` from the exact list above. Map
   each literal row to a root-anchored `/<path>` pattern with eligible human
   owner(s), including ownership of the mirror itself. Keep generated coverage
   in sync in the same human-approved change as any list amendment; do not
   maintain a second path list. GitHub uses the PR target branch's file,
   prioritizes `.github/` over the root and `docs/`, uses case-sensitive paths
   and the last matching line, skips invalid lines, and accepts a review from
   any matching owner. Check for errors, shadowed rows, and effective owners
   for both existing and reserved paths. Every owner for these paths must be
   an eligible human with explicit write access; no bot or bot-containing team.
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
