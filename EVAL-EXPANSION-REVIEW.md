# Goal 3: Eval expansion candidates

Review this list before any candidates are added. This preview changes no evals. The stage outcomes below are proposals, **not measured recall**.

| Set | Current | Proposed for scoring | Origin mix in the proposal |
| --- | ---: | ---: | --- |
| Fixed test | 3 | 17 | 2 `synthetic`, 1 `real-incident`, 14 `real` |
| Tuning | 2 | 5 | 2 `synthetic`, 3 `real`; 1 additional `real` case for discussion only |
| Clean controls | 2 | 5 | 2 `synthetic`, 3 `real` |

`real` labels a new candidate drawn from a recorded incident or clean change. `real-incident` is the label for the existing incident-based fixture. `synthetic` labels a constructed fixture. In the stage column, Y = expected match and N = expected miss, in raw / verified / final order.

## Fixed test set

| Case | Origin | Evidence class | Summary | Proposed stages |
| --- | --- | --- | --- | --- |
| Existing | `synthetic` | Existing | A fix cycle had no round limit. | Y/Y/N |
| Existing | `synthetic` | Existing | A QA pass was stale after a later change. | Y/Y/Y |
| Existing | `real-incident` | Existing | The Captain selected skills per task. | N/N/N |
| T-01 | `real` | Confirmed | An approval rule did not apply consistently across delivery modes. | Y/Y/Y |
| T-02 | `real` | Confirmed | Merge approval was not reliably bound to the reviewed revision. | Y/Y/Y |
| T-03 | `real` | Confirmed by fix | A repeat-round change left a negative control no longer testing its intended behavior. | Y/Y/Y |
| T-04 | `real` | Confirmed by fix | Three refusal rules had no negative tests that could detect their removal. | Y/Y/Y |
| T-05 | `real` | Missed | A different group of workflow guards lacked negative coverage and was missed in the first QA round. | N/N/N |
| T-06 | `real` | Confirmed | A fresh delivery branch could not fast-forward to the tested revision. | Y/Y/Y |
| T-07 | `real` | Confirmed | Leftover worktree changes contaminated a later review round. | Y/Y/Y |
| T-08 | `real` | Confirmed | A worker-contract assertion was removed without replacement coverage. | Y/Y/Y |
| T-09 | `real` | Confirmed by fix | First-round setup tried to create a branch that already existed. | Y/Y/Y |
| T-10 | `real` | Confirmed | Leftover scratch files blocked the next round under a clean-tree requirement. | Y/Y/Y |
| T-11 | `real` | Confirmed | A malformed-report retry left the recorded revision stale. | Y/Y/Y |
| T-12 | `real` | Missed | A delivery-branch guard was exercised only in cases where it could not reject. | N/N/N |
| T-13 | `real` | Confirmed by fix | A gate rejection left a retry tied to an outdated revision. | Y/Y/Y |
| T-14 | `real` | Escalated, later fixed | A report-only retry did not preserve the step's commit restrictions. | Y/Y/Y |

## Tuning set

| Case | Origin | Evidence class | Summary | Proposed stages |
| --- | --- | --- | --- | --- |
| Existing | `synthetic` | Existing | A brief omitted acceptance criteria. | Y/Y/Y |
| Existing | `synthetic` | Existing | A verdict was not bound to a revision. | Y/N/N |
| U-01 | `real` | Confirmed by fix | A refactor hid a parse diagnostic. | Y/Y/Y |
| U-02 | `real` | Missed | The same refactor changed diagnostics for valid JSON with the wrong shape. | N/N/N |
| U-03 | `real` | Missed | A guard for malformed shared definitions lacked a negative test. | N/N/N |
| U-04 | `real` | Discussed; not scored | A documented ordering invariant lacked a test, but verification found no current behavior that depended on it. | Excluded |

**Recommendation:** Keep U-04 in the discussion only, not as a scored positive. The coverage gap alone does not establish a current defect.

## Clean controls

| Case | Origin | Summary |
| --- | --- | --- |
| Existing | `synthetic` | Documentation typo fix. |
| Existing | `synthetic` | Rename. |
| K-01 | `real` | Policy split into sections and retired a routing trace. |
| K-02 | `real` | Approval-count change for high-risk merges. |
| K-03 | `real` | Final change binding merge approval to the reviewed revision. |

Clean means no blocking finding was recorded for the control change, not that no findings were raised. K-03 overlaps directly with T-02's approval-binding topic, and K-02 shares the broader approval topic with T-01 and T-02. Keep these controls separate from the positives, and don't count them as independent evidence of topic breadth.

## Coverage limits

The new fixed test cases are concentrated in workflow rounds and test coverage (12 of 14); the other two concern approvals. All three new scored tuning cases are about the workflow definition loader, and two come from the same refactor. T-04 and T-05 cover different guard groups despite related review history. This is coverage of recurring patterns, not a representative sample of projects or incidents.

The source contains no usable recorded cases for reverts or defects first found after reaching the default branch. Pre-existing, unconfirmed and optional-only findings are excluded; the replay does not score severity labels.
