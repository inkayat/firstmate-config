#!/usr/bin/env bash
# evals.sh - offline eval of the army against past failure patterns. A role or workflow
# change is scored here before it lands; nothing calls a model, the network or a real home.
#
#   1. the failure patterns (tests/evals/patterns.json): every pattern is still protected by the
#      roles and workflows as they are; the score is printed for the fixed test set and the tuning
#      set apart
#   2. mutations: a change that loses a pattern's protection fails the eval and names the pattern
#   3. replay (tests/evals/cases, outputs): recorded finder outputs scored against known-incident
#      fixtures - recall of raw findings, post-verification and the final review apart, tuning and
#      test sets never pooled, clean controls counted for false positives - against the recorded
#      baseline (a ratchet: it moves only by editing tests/evals/baseline.txt in a PR)
#   4. the self-improvement loop end to end on a fixture: two scripted workflow runs that hit the
#      same finding class are recorded by the engine, aggregated and turned into a PROPOSAL, and
#      nothing in the repository changes
# shellcheck source=tests/fixture.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"

R="$FIX_SRC/bin/fm-retro"
W="$FIX_SRC/bin/fm-workflow"
EV="$FIX_SRC/tests/evals"
export FM_CONFIG_ROOT="$FIX_SRC" FM_SKILLS_ROOT="$T/skills-root"
# shellcheck source=../workflows/load-definition.sh
. "$FIX_SRC/workflows/load-definition.sh"

# --- 1. the failure patterns ---------------------------------------------------------------
out=$("$R" eval patterns 2>&1); rc=$?
check '1: every recorded failure pattern is still protected by the roles and workflows' "$rc" 0
nt=$(jq '[.patterns[] | select(.set == "test")] | length' "$EV/patterns.json")
nu=$(jq '[.patterns[] | select(.set == "tuning")] | length' "$EV/patterns.json")
has '1: the score is printed for the fixed test set and the tuning set apart' "$out" "score: test $nt/$nt, tuning $nu/$nu"
check '1: every pattern names its source and a description' "$(jq '[.patterns[] | select((.source | length) == 0 or (.pattern | length) == 0)] | length' "$EV/patterns.json")" 0
check '1: pattern ids are unique' "$(jq '[.patterns[].id] | length == (unique | length)' "$EV/patterns.json")" true
check '1: the fixed test set is larger than the tuning set (the tuning set stays small)' "$([ "$nt" -gt "$nu" ] && echo yes || echo no)" yes
check '1: patterns cover the article rules: convergence, delta-only, verified findings, commit binding, base-branch gates, human approval, change-direction, evidence, observe mode' \
  "$(jq -r '[.patterns[].source] | map(select(test("fifty review rounds|59%|verified by other agents|out-of-date commit|check that judges it|human one|change direction|show the output|observe mode"))) | length' "$EV/patterns.json")" 9

# --- 2. mutations: losing a protection fails the eval -------------------------------------------
CFG="$T/cfg"
fresh_cfg() { rm -rf "$CFG"; mkdir -p "$CFG"; cp -R "$FIX_SRC/roles" "$FIX_SRC/workflows" "$CFG/"; mkdir -p "$CFG/tests"; cp -R "$EV" "$CFG/tests/evals"; }
mutant() { # <label> <pattern-id> <workflow-file-or-"-"> <jq-edit>   (a workflow mutation)
  fresh_cfg
  workflow_definition "$CFG/workflows/$3.json" | jq -e "$4" > "$CFG/w" && mv "$CFG/w" "$CFG/workflows/$3.json"
  out=$("$R" eval patterns --config-root "$CFG" 2>&1); rc=$?
  check "2: a change that $1 fails the eval" "$rc" 1
  has "2: ... and names pattern $2" "$out" "FAIL - $2"
}
mutant 'routes a review finding to the implementer outside the bounded review-fix round' P-003 build-test-review '.steps.review.on.fail = "implement"'
mutant 'lets the implementer act on a finding it never reproduced or traced' P-003 build-test-review '.steps.implement.instruction |= sub("before you accept any finding, reproduce it"; "apply each finding")'
mutant 'lets the implementer close a finding it rejected (no return to the judge)' P-003 build-test-review '.steps.implement.instruction |= sub("does not close the finding"; "closes the finding")'
mutant 'stops the reviewer from seeing its own disputed findings' P-003 build-test-review '.steps.review.input |= map(select(.name != "feedback"))'
mutant 'drops the judge re-evaluation of disputed security findings' P-003 build-test-review '.steps.security.instruction |= sub("re-evaluate it yourself"; "accept it")'
mutant 'lets the bug-fix fixer act on unreproduced findings' P-003 bug-fix '.steps.fix.instruction |= sub("before you accept any finding, reproduce it"; "apply each finding")'
mutant 'removes the coverage gate that observes an unaccounted dispute' P-003 build-test-review 'del(.gates.coverage)'
mutant 'raises the review round cap to 5' P-001 build-test-review '.loops["review-fix"].maxIterations = 5'
mutant 'sends an exhausted loop to the captain with no step-back' P-001 build-test-review '.loops["qa-fix"].onExhausted = "escalate"'
mutant 'drops the early change-direction outcome from QA' P-008 build-test-review 'del(.steps.qa.on["change-direction"])'
mutant 'ships a gate in enforce mode' P-018 build-test-review '.gates.commit = "enforce"'
mutant 'ships a gate in enforce mode in bug-fix' P-018 bug-fix '.gates.commit = "enforce"'
mutant 'ships a gate in enforce mode in ui-build-verify-review' P-018 ui-build-verify-review '.gates.evidence = "enforce"'
mutant 'lets the fixer also write the regression test' P-010 bug-fix '.roles.tester = "senior-fullstack"'
mutant 'removes the security gate from the review route' P-007 build-test-review '.steps.review.on.pass = "ship"'
mutant 'removes the delta from the re-review' P-002 build-test-review '.steps.review.input |= map(select(.from != "delta"))'
mutant 'removes the browser verification before review' P-012 ui-build-verify-review '.steps.qa.on.pass = "review"'
fresh_cfg; sed -i.bak '/BASE/d' "$CFG/roles/qa/ROLE.md"; rm -f "$CFG/roles/qa/ROLE.md.bak"
out=$("$R" eval patterns --config-root "$CFG" 2>&1); rc=$?
check '2: a role body that stops reading its rules from the base branch fails the eval' "$rc" 1
has '2: ... and names pattern P-005' "$out" 'FAIL - P-005'
fresh_cfg; sed -i.bak 's/^  - bash$/  - bash\n  - task/' "$CFG/roles/scout/ROLE.md"; rm -f "$CFG/roles/scout/ROLE.md.bak"
out=$("$R" eval patterns --config-root "$CFG" 2>&1); rc=$?
check '2: a leaf role that gains the task tool fails the eval' "$rc" 1
has '2: ... and names pattern P-014' "$out" 'FAIL - P-014'
fresh_cfg; sed -i.bak '/^  - task$/d' "$CFG/roles/planner/ROLE.md"; rm -f "$CFG/roles/planner/ROLE.md.bak"
out=$("$R" eval patterns --config-root "$CFG" 2>&1); rc=$?
check '2: a spawning role that loses the task tool fails the eval' "$rc" 1
has '2: ... and names pattern P-014' "$out" 'FAIL - P-014'
fresh_cfg; sed -i.bak 's/^  - bash$/  - bash\n  - edit/' "$CFG/roles/improver/ROLE.md"; rm -f "$CFG/roles/improver/ROLE.md.bak"
out=$("$R" eval patterns --config-root "$CFG" 2>&1); rc=$?
check '2: an improver that gains the edit tool fails the eval' "$rc" 1
has '2: ... and names pattern P-017' "$out" 'FAIL - P-017'
fresh_cfg; sed -i.bak 's/^  - bash$/  - bash\n  - write/' "$CFG/roles/improver/ROLE.md"; rm -f "$CFG/roles/improver/ROLE.md.bak"
out=$("$R" eval patterns --config-root "$CFG" 2>&1); rc=$?
check '2: an improver that gains the write tool fails the eval too' "$rc" 1
has '2: ... and names pattern P-017' "$out" 'FAIL - P-017'
# every role-body check can fail: delete the lines its regex matches and its pattern must fail
role_checks=$(jq -r '.patterns[] | .id as $id | .checks[] | select(.kind == "role") | [$id, .role, .regex] | @tsv' "$EV/patterns.json")
while IFS="$(printf '\t')" read -r pid prole pre; do
  fresh_cfg
  grep -vE -- "$pre" "$CFG/roles/$prole/ROLE.md" > "$CFG/r" ; mv "$CFG/r" "$CFG/roles/$prole/ROLE.md"
  out=$("$R" eval patterns --config-root "$CFG" 2>&1)
  has "2: deleting what $pid checks in roles/$prole fails the eval" "$out" "FAIL - $pid"
done <<EOF
$role_checks
EOF
fresh_cfg
out=$("$R" eval patterns --config-root "$CFG" 2>&1); rc=$?
check '2: the unchanged copy still passes (the mutants fail because of their change)' "$rc" 0

# --- 3. replay against the recorded baseline -------------------------------------------------------
out=$("$R" eval replay "$EV/cases" "$EV/outputs" --min-final-recall 0.25 --min-final-blocking-recall 0.1875 --max-control-fp 0 2>&1); rc=$?
check '3: replay passes its thresholds on the shipped fixtures' "$rc" 0
check '3: both recall metrics and the replay diagnostics equal the recorded baseline' \
  "$out" "$(grep -v '^#' "$EV/baseline.txt")"
has '3: tuning and test recall are scored apart' "$out" 'tuning: recall'
has '3: ... the test set apart' "$out" 'test: recall'
has '3: a bug lost between raw and verified is flagged' "$out" 'LOST: verdict-no-commit-binding between raw and verified'
has '3: a bug lost between verified and final is flagged' "$out" 'LOST: loop-without-limit between verified and final'
has '3: only blocking control findings are counted for false positives' "$out" 'control findings raw 0, verified 0, final 0'

out=$("$R" eval replay "$EV/cases" "$EV/outputs" --family negative-coverage 2>&1); rc=$?
check '3: family reporting scores the shipped fixtures' "$rc" 0
has '3: family reporting retains overall test recall' "$out" 'test: recall raw 5/16, verified 5/16, final 4/16'
has '3: family reporting counts all three held-out cases' "$out" 'family "negative-coverage" test: recall raw 1/3, verified 1/3, final 1/3; blocking recall raw 1/3, verified 1/3, final 1/3'
has '3: family reporting scores tuning separately' "$out" 'family "negative-coverage" tuning: recall raw 0/1, verified 0/1, final 0/1'
has '3: family reporting identifies its sole tuning example and caveat' "$out" 'tuning cases: ["U-03"]; indicative only until more independent cases are added'
out=$("$R" eval replay "$EV/cases" "$EV/outputs" --family unknown-family 2>&1); rc=$?
check '3: an unknown family is refused rather than reported as zero recall' "$rc" 1
has '3: unknown family refusal names the requested family' "$out" 'no test or tuning cases for family "unknown-family"'
out=$("$R" eval replay "$EV/cases" "$EV/outputs" --min-final-recall 0.9 2>&1); rc=$?
check '3: a final-recall threshold the fixtures do not meet exits 1' "$rc" 1
check '3: the tuning set and the fixed test set share no case' "$(for f in "$EV"/cases/*/case.json; do jq -r '[.set, .id] | @tsv' "$f"; done | awk -F'\t' '$1 != "control" {print $2}' | sort | uniq -d | wc -l | tr -d ' ')" 0
check '3: there are five clean controls (merged-stable changes) against over-flagging' "$(for f in "$EV"/cases/*/case.json; do jq -r '.set' "$f"; done | grep -c control)" 5
integrity="$EV/replay-integrity.sh"
out=$(/bin/bash "$integrity" "$EV/cases" "$EV/outputs" 2>&1); rc=$?
check "3: shipped replay fixture integrity ($out)" "$rc" 0

# Compare parsed recordings: whitespace, key order and empty stage encodings
# do not change identity. Finding contents and list order do.
GI="$T/replay-integrity"
mkdir -p "$GI/cases/test-a" "$GI/cases/tuning-b" "$GI/outputs"
printf '%s\n' '{"id":"test-a","set":"test","key":"first report","keywords":["first","report"],"origin":"synthetic","source":"synthetic"}' > "$GI/cases/test-a/case.json"
printf '%s\n' '{"id":"tuning-b","set":"tuning","key":"second report","keywords":["second","report"],"origin":"synthetic","source":"synthetic"}' > "$GI/cases/tuning-b/case.json"
printf '%s\n' '{"raw":[],"final":[{"what":"first report","severity":"IMPORTANT"}]}' > "$GI/outputs/test-a.json"
printf '%s\n' '{' '  "final": [{"severity":"IMPORTANT", "what":"first report"}],' '  "raw": []' '}' > "$GI/outputs/tuning-b.json"
out=$(/bin/bash "$integrity" "$GI/cases" "$GI/outputs" 2>&1); rc=$?
check '3: differently formatted identical outputs across test and tuning fail' "$rc" 1
has '3: the overlap diagnostic identifies both cases' "$out" 'identical output across test and tuning: test-a, tuning-b'
overlap='identical output across test and tuning: test-a, tuning-b'
record='{"what":"first report","severity":"IMPORTANT"}'
for stage in raw verified final recheck; do
  # Hold another stage nonempty and identical so only $stage varies.
  shared=final
  [ "$stage" != final ] || shared=raw
  jq -n --arg stage "$stage" --arg shared "$shared" --argjson record "$record" \
    '{($shared):[$record], ($stage):[]}' > "$GI/outputs/test-a.json"
  for empty_form in absent null; do
    jq --arg stage "$stage" --arg form "$empty_form" \
      'if $form == "absent" then del(.[$stage]) else .[$stage] = null end' \
      "$GI/outputs/test-a.json" > "$GI/outputs/tuning-b.json"
    out=$(/bin/bash "$integrity" "$GI/cases" "$GI/outputs" 2>&1); rc=$?
    check "3: $stage $empty_form is equivalent to an empty list" "$rc:$out" "1:$overlap"
  done
  jq --arg stage "$stage" --argjson record "$record" '.[$stage] = [$record]' \
    "$GI/outputs/test-a.json" > "$GI/outputs/tuning-b.json"
  out=$(/bin/bash "$integrity" "$GI/cases" "$GI/outputs" 2>&1); rc=$?
  check "3: a nonempty $stage distinguishes the recordings ($out)" "$rc" 0
done
printf '%s\n' '{"raw":[],"final":[{"what":"first report","severity":"IMPORTANT"}]}' > "$GI/outputs/test-a.json"
printf '%s\n' '{"raw":[],"final":[{"what":"second report","severity":"IMPORTANT"}]}' > "$GI/outputs/tuning-b.json"
out=$(/bin/bash "$integrity" "$GI/cases" "$GI/outputs" 2>&1); rc=$?
check "3: different recordings with only a generic synthetic source label pass ($out)" "$rc" 0

jq '.family = "shared-family" | .source = "run-a"' "$GI/cases/test-a/case.json" > "$GI/test-run.json"
jq '.family = "shared-family" | .source = "run-b"' "$GI/cases/tuning-b/case.json" > "$GI/tuning-run.json"
cp "$GI/test-run.json" "$GI/cases/test-a/case.json"
cp "$GI/tuning-run.json" "$GI/cases/tuning-b/case.json"
out=$(/bin/bash "$integrity" "$GI/cases" "$GI/outputs" 2>&1); rc=$?
check "3: one family may span distinct runs in test and tuning ($out)" "$rc" 0
jq '.source = "run-a" | .family = "different-family"' "$GI/tuning-run.json" > "$GI/cases/tuning-b/case.json"
out=$(/bin/bash "$integrity" "$GI/cases" "$GI/outputs" 2>&1); rc=$?
check '3: one run cannot span test and tuning even with different recordings and families' "$rc" 1
has '3: run overlap identifies the run and both cases' "$out" 'same source run across test and tuning: run-a (test-a, tuning-b)'
jq '.origin = "real" | del(.source)' "$GI/tuning-run.json" > "$GI/cases/tuning-b/case.json"
out=$(/bin/bash "$integrity" "$GI/cases" "$GI/outputs" 2>&1); rc=$?
check '3: a real case cannot bypass run provenance by omitting it' "$rc" 1
has '3: missing run provenance names the case' "$out" 'missing source run: tuning-b'
cp "$GI/tuning-run.json" "$GI/cases/tuning-b/case.json"
mkdir -p "$GI/cases/test-copy"
jq '.id = "test-copy"' "$GI/cases/test-a/case.json" > "$GI/cases/test-copy/case.json"
cp "$GI/outputs/test-a.json" "$GI/outputs/test-copy.json"
out=$(/bin/bash "$integrity" "$GI/cases" "$GI/outputs" 2>&1); rc=$?
check "3: sharing one run and recording within a split is allowed ($out)" "$rc" 0

jq '.id = "test-copy" | .keywords[0] = "unrelated"' "$GI/cases/test-a/case.json" > "$GI/cases/test-copy/case.json"
out=$(/bin/bash "$integrity" "$GI/cases" "$GI/outputs" 2>&1); rc=$?
check '3: a keyword absent from its case key fails' "$rc" 1
has '3: the out-of-key diagnostic names the case' "$out" 'keyword not in case key: test-copy'
mkdir -p "$GI/cases/control"
printf '%s\n' '{"id":"control","set":"control","origin":"synthetic"}' > "$GI/cases/control/case.json"
printf '%s\n' '{"recheck":[{"what":"second report","severity":"OPTIONAL"}]}' > "$GI/outputs/control.json"
out=$(/bin/bash "$integrity" "$GI/cases" "$GI/outputs" 2>&1); rc=$?
has '3: a control collision is named even in a nonblocking re-check note' "$out" 'control output matches tuning-b: control'
check '3: fixture integrity rejects key and control collisions' "$rc" 1

# --- 4. the loop end to end on a fixture -------------------------------------------------------------
export FM_HOME="$T/fmhome"; D="$FM_HOME/data"; mkdir -p "$D/task-one" "$D/task-two"
BTR=build-test-review
run_task() { # <task> <class>: implement, classify, the judge group (QA fails with the class, review passes), fix, ...
  local task=$1 cls=$2 st="$D/$1/workflow.json" f n=0
  rep() { n=$((n + 1)); f="$T/ev-$task-$n.md"; printf '%s' "$1" > "$f"; fixture_work_result "$W" "$BTR" "$st" --report "$f" >/dev/null; }
  "$W" next $BTR "$st" --task "demo $task" >/dev/null
  rep $'```result\n{"status":"done","base":"aaaaaaa","commit":"bbbbbbb","evidence":[{"command":"bash t.sh","observed":"PASS"}]}\n```\n'
  rep $'```risk\n{"tier":"medium","security":"not-required","commit":"bbbbbbb","reasons":["x"]}\n```\n'
  rep "\`\`\`verdict
{\"verdict\":\"FAIL\",\"commit\":\"bbbbbbb\",\"feedback\":[{\"id\":\"QA-1\",\"severity\":\"BLOCKER\",\"class\":\"$cls\",\"what\":\"the retry hides the timeout\",\"where\":\"src/app.py:12\",\"layer\":\"author\"}]}
\`\`\`
"
  rep $'```verdict\n{"verdict":"PASS","commit":"bbbbbbb","feedback":[]}\n```\n'
}
run_task task-one swallowed-error
run_task task-two swallowed-error
before=$(git -C "$FIX_SRC" status --porcelain | wc -l | tr -d ' ')
rep_out=$("$R" report --root "$D" 2>&1)
has '4: the report aggregates both tasks' "$rep_out" 'fm-retro report: 2 task(s)'
has '4: ... shows the recurring class (two distinct tasks) per role' "$rep_out" 'swallowed-error'
has '4: ... and which layer should have caught it' "$rep_out" 'author'
prop=$("$R" propose --root "$D" 2>&1)
has '4: propose states that it only proposes' "$prop" 'PROPOSALS ONLY'
has '4: ... names the recurring class with its two tasks as evidence' "$prop" 'swallowed-error'
has '4: ... points at the artifact to change for that layer' "$prop" 'senior-fullstack'
has '4: ... requires three skeptics to try to disprove it' "$prop" 'fm-tenth-man'
has '4: ... starts the rule in observe mode' "$prop" 'observe mode first'
has '4: ... and needs a human in a PR' "$prop" 'human'
check '4: nothing in the repository changed (proposals are never applied)' "$(git -C "$FIX_SRC" status --porcelain | wc -l | tr -d ' ')" "$before"
check '4: a class seen in only one task is not proposed' "$(FM_HOME="$T/fmhome" "$R" propose --root "$D" --min-cases 3 2>&1 | grep -c 'no proposals')" 1

finish
