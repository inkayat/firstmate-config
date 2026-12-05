# legacy-verifier.jq - test fixture, never a shipped definition. Rebuilds, on a resolved code-review
# workflow definition, the shape a run started before the verifier steps were removed still embeds:
# review and security fail into verify-review and verify-security (role finding-verifier), which
# route confirmed findings to the fix step; the implementer, QA and ship read the verifiers' feedback.
# Engine tests use it to prove those in-flight runs keep their pinned routing. Those runs were serial
# unless opted into the two-member qa/review group, so the judge group is removed; a test that needs
# the opted-in shape adds `.parallel.steps = ["qa", "review"]` back.
def vstep($judged; $on): {
  kind: "work", role: "verifier",
  instruction: "Try to disprove each finding in the feedback input before it goes back to the implementer. Every handed id appears exactly once, in feedback (confirmed) or in dropped. You add no findings of your own. Record the head commit.",
  input: [{name: "task", from: "task"}, {name: "change", from: "change"}, {name: "feedback", from: "feedback", steps: [$judged]}],
  output: "verdict", verifies: [$judged],
  on: {pass: $on.pass, fail: $on.fail, blocked: "@escalate", "change-direction": "redirect"}
};
def legacy_steps($self):
  if $self == "review" then . + ["verify-review"]
  elif $self == "security" then . + ["verify-security"]
  elif $self == "step-back" then [.[] | if . == "review" then ., "verify-review" elif . == "security" then ., "verify-security" else . end]
  else map(if . == "review" then "verify-review" elif . == "security" then "verify-security" else . end) end;
.steps.review.on as $review
| .steps.security.on as $security
| .version -= 1
| del(.parallel)
| .roles.verifier = "finding-verifier"
| .steps |= with_entries(.key as $self
    | .value.input |= (if . == null then null else map(if .from == "feedback" or .from == "feedback-all" then .steps |= legacy_steps($self) else . end) end)
    | if .value.input == null then .value |= del(.input) else . end)
| .steps.review.on.fail = "verify-review"
| .steps.security.on.fail = "verify-security"
| .steps["verify-review"] = vstep("review"; $review)
| .steps["verify-security"] = vstep("security"; {pass: $security.pass, fail: $security.fail})
