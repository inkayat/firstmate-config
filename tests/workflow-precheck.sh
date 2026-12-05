#!/usr/bin/env bash
# Real workflow CLI and Git history; no forge, VM or project commands.
# shellcheck source=tests/fixture.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
set -e
export FM_SKILLS_ROOT="$T/skills-root"
W="$FIX_SRC/bin/fm-workflow"
R="$T/project" S="$T/data/workflow/workflow.json" REP="$T/report.md"
WF=build-test-review
next() { "$W" next "$WF" "$S" "$@"; }
record() { OUT=$(fixture_work_result "$W" "$WF" "$S" --report "$REP"); }
g() { git -C "$R" "$@"; }
view() { jq -er "$1" <<<"$OUT"; }
expect() { check "$1" "$(view "$2")" "$3"; }
commit_all() { g add -A; g commit -qm "$1"; }
write_result() {
  { printf '%s\n' '```result'; jq -nc --arg b "$1" --arg h "$2" \
    '{status:"done",base:$b,commit:$h,evidence:[{command:"fixture",observed:"inert fixture"}]}'; printf '%s\n' '```'; } > "$REP"
}
write_rejection() { # <base> <head> <id>: a result that rejects a finding with evidence, on the same head
  { printf '%s\n' '```result'; jq -nc --arg b "$1" --arg h "$2" --arg id "$3" \
    '{status:"done",base:$b,commit:$h,evidence:[{command:"fixture",observed:"inert fixture"}],
      answers:[{id:$id,status:"rejected",reason:"the cited case is excluded",evidence:"traced dep.txt:1: the cited case cannot occur"}]}'
    printf '%s\n' '```'; } > "$REP"
}
# Runs started before the verifier steps were removed embed this shape (tests/legacy-verifier.jq).
LEGACY_ROOT="$T/wfroot-legacy"
mkdir -p "$LEGACY_ROOT"
for legacy_wf in build-test-review ui-build-verify-review; do
  "$W" show "$legacy_wf" | jq -f "$FIX_SRC/tests/legacy-verifier.jq" > "$LEGACY_ROOT/$legacy_wf.json"
done
# Runs started before the judge group became the default are serial; runs that opted into the earlier
# two-member qa/review group on the legacy shape keep it.
SERIAL_ROOT="$T/wfroot-serial" LEGACY_PAR_ROOT="$T/wfroot-legacy-parallel"
mkdir -p "$SERIAL_ROOT" "$LEGACY_PAR_ROOT"
for serial_wf in build-test-review ui-build-verify-review; do
  "$W" show "$serial_wf" | jq 'del(.parallel)' > "$SERIAL_ROOT/$serial_wf.json"
done
jq --argjson shipped "$("$W" show build-test-review)" \
  '.parallel = {steps: ["qa", "review"], fixInstruction: $shipped.parallel.fixInstruction}' \
  "$LEGACY_ROOT/build-test-review.json" > "$LEGACY_PAR_ROOT/build-test-review.json"
implement() {
  HEAD=$(g rev-parse HEAD)
  write_result "$1" "$HEAD"
  record
}
classify() {
  { printf '%s\n' '```risk'; jq -nc --arg h "$HEAD" --arg s "${1:-not-required}" --arg surface "${2:-}" \
    '{tier:(if $s=="required" then "medium" else "low" end),security:$s,commit:$h,
      sensitive:([$surface] | map(select(length>0))),checklist:[],reasons:["fixture"]}'; printf '%s\n' '```'; } > "$REP"
  record
}
verdict() {
  write_verdict "$1" PASS
  record
}
write_verdict() {
  { printf '%s\n' '```verdict'; jq -nc --arg h "$1" --arg v "$2" --argjson f "${3:-[]}" --argjson d "${4:-[]}" \
    '{verdict:$v,commit:$h,feedback:$f,dropped:$d}'; printf '%s\n' '```'; } > "$REP"
}
claim_member() {
  local step=$1 previous info
  info=$(jq -r --arg s "$step" '.definition.steps[$s].role as $role |
    "\($role) \($s)#\(.runs[$s]) \(.slots[$role].round // "-")"' "$S")
  read -r MEMBER ROUND previous <<<"$info"
  if [ "$previous" = - ]; then next --worker "fixture-$MEMBER" --round "$ROUND" >/dev/null; fi
  OUT=$(next --worker "fixture-$MEMBER" --round "$ROUND" --session "fixture-session-$MEMBER")
}
record_member() {
  OUT=$(next --worker "fixture-$MEMBER" --round "$ROUND" --session "fixture-session-$MEMBER" --report "$REP")
}
judge_member() {
  claim_member "$1"
  write_verdict "$HEAD" "${2:-PASS}" "${3:-[]}"
  record_member
}
conflict_main() {
  g checkout -q main
  printf '%s\n' conflicting two three four five six seven eight nine > "$R/app.txt"
  commit_all conflict
  MAIN=$(g rev-parse HEAD)
  g checkout -q "$TOPIC"
}
advance_main() {
  g checkout -q main
  printf '%s\n' "$1" >> "$R/unrelated.txt"
  commit_all "$1"
  MAIN=$(g rev-parse HEAD)
  g checkout -q "$TOPIC"
}
setup() { # <name> [<branch-prefix>] [serial|serial-security|parallel]: serial modes start from the serial shape
  local prefix=${2:-fm/} root=${FM_WORKFLOWS_ROOT:-}
  local -a options=()
  [ "$#" -lt 2 ] || options=(--branch-prefix "$prefix")
  if [ "${3:-serial}" != parallel ] && [ -z "$root" ]; then root=$SERIAL_ROOT; fi
  TOPIC="${prefix}fixture-implementer"
  R="$T/$1-repo" S="$T/data/$1/workflow.json"
  mkdir -p "$R"
  g init -q -b main
  mkdir -p "$R/.firstmate"
  cat > "$R/.firstmate/precheck.json" <<'JSON'
{
  "checks": {"lint":["fixture-lint"],"typecheck":["fixture-typecheck"],"test":["fixture-test"]},
  "shipChecks": {"build":["fixture-build"],"lint":["fixture-ship-lint"],"test":["fixture-ship-test"]},
  "dependencies": {"app.txt":["dep.txt"]}
}
JSON
  printf '%s\n' one two three four five six seven eight nine > "$R/app.txt"
  printf '%s\n' old > "$R/dep.txt"
  printf '%s\n' old > "$R/literal-dep.js"
  commit_all base
  BASE=$(g rev-parse HEAD)
  g checkout -qb "$TOPIC"
  printf '%s\n' topic two three four five six seven eight nine > "$R/app.txt"
  printf "%s\n" "import './literal-dep.js'" > "$R/client.js"
  commit_all topic
  OUT=$(FM_WORKFLOWS_ROOT="${root:-$FIX_SRC/workflows}" next --task 'inert Git workflow' --repo "$R" --base-ref refs/heads/main "${options[@]+"${options[@]}"}") \
    || { bad 'direct workflow must bind project and upstream at start'; finish; }
}

expect_refused() {
  local name=$1 want=$2 reason=$3 rc=0 had_state=0 unchanged=0
  local before="$T/refusal-before" output="$T/refusal-output"
  shift 3
  if [ -e "$S" ]; then cp "$S" "$before"; had_state=1; fi
  "$@" > "$output" 2>&1 || rc=$?
  if [ "$had_state" -eq 1 ]; then
    cmp -s "$before" "$S" && unchanged=1
  elif [ ! -e "$S" ]; then
    unchanged=1
  fi
  if [ "$rc" -eq "$want" ] && [ "$unchanged" -eq 1 ] && grep -Fq -- "$reason" "$output"; then
    ok "$name"
  else
    printf 'Expected exit %s and %s; got exit %s, state unchanged=%s\n' "$want" "$reason" "$rc" "$unchanged" >&2
    cat "$output" >&2
    bad "$name: refusal contract not met"
  fi
}

refusal_case() {
  local name=$1 bound reported_base reported_head reason ref=refs/heads/main
  local -a start=(--task 'inert refusal fixture')
  setup "refusal-$name"
  bound=$S
  S="${bound%/*}/candidate.json"
  case "$name" in
    unsupported-workflow)
      expect_refused "$name" 1 'this workflow does not use direct prechecks' \
        "$W" next research-decide "$S" "${start[@]}" --repo "$R" --base-ref "$ref" ;;
    short-base-ref)
      expect_refused "$name" 1 '--base-ref must be a full branch or tracking ref' \
        next "${start[@]}" --repo "$R" --base-ref main ;;
    non-root-repo)
      expect_refused "$name" 1 '--repo must name the project root' \
        next "${start[@]}" --repo "$R/.firstmate" --base-ref "$ref" ;;
    unknown-base-ref)
      expect_refused "$name" 1 'unknown delivery base ref refs/heads/not-created' \
        next "${start[@]}" --repo "$R" --base-ref refs/heads/not-created ;;
    invalid-branch-prefix)
      expect_refused "$name" 1 'invalid --branch-prefix' \
        next "${start[@]}" --repo "$R" --base-ref "$ref" --branch-prefix 'not a ref/' ;;
    existing-repo|existing-base-ref|existing-branch-prefix)
      S=$bound
      case "$name" in
        existing-repo) set -- --repo "$R" ;;
        existing-base-ref) set -- --base-ref "$ref" ;;
        existing-branch-prefix) set -- --branch-prefix other/ ;;
      esac
      expect_refused "$name" 1 'repository and branch options only apply when the state file is created' \
        next "$@" ;;
    unbound-engine|local-prepare)
      next "${start[@]}" >/dev/null
      if [ "$name" = unbound-engine ]; then
        jq '.engine = 5' "$S" > "$T/engine-state.json"
        mv "$T/engine-state.json" "$S"
        expect_refused "$name" 1 'engine 5 requires repository-bound prechecks' next
      else
        expect_refused "$name" 1 '--prepare-delivery requires a repository-bound workflow' \
          next --prepare-delivery
      fi ;;
    prepare-with-result)
      S=$bound
      expect_refused "$name" 2 'Usage:' next --prepare-delivery --outcome done ;;
    stale-owner-head|non-commit-base)
      S=$bound
      reported_base=$BASE
      reported_head=$(g rev-parse HEAD)
      if [ "$name" = stale-owner-head ]; then
        g commit --allow-empty -qm 'normal follow-up'
        reason="branch $TOPIC is not at the exact reported head $reported_head"
      else
        reported_base=$(g rev-parse "$BASE:app.txt")
        reason='implementer must report a real base commit'
      fi
      write_result "$reported_base" "$reported_head"
      claim_member implement
      expect_refused "$name" 1 "$reason" next --worker "fixture-$MEMBER" --round "$ROUND" \
        --session "fixture-session-$MEMBER" --report "$REP" ;;
    invalid-direct-precheck)
      local definition="${S%/*}/research-decide.json"
      jq '.directPrecheck = false' "$FIX_SRC/workflows/research-decide.json" > "$definition"
      expect_refused "$name" 1 'directPrecheck must be true' "$W" validate "$definition" ;;
  esac
}

refusal_cases() {
  local only=${1:-} name
  for name in unsupported-workflow short-base-ref non-root-repo unknown-base-ref invalid-branch-prefix \
    existing-repo existing-base-ref existing-branch-prefix unbound-engine local-prepare \
    prepare-with-result stale-owner-head non-commit-base invalid-direct-precheck; do
    [ -z "$only" ] || [ "$only" = "$name" ] || continue
    refusal_case "$name"
    if [ -n "$only" ]; then return; fi
  done
  [ -z "$only" ] || bad "unknown refusal case: $only"
}

focused_rebase_input() {
  local judge=$1 evidence='.inputs[] | select(.from=="rebase-delta")' patch
  expect "$judge receives scoped old/new base and head" \
    "$evidence | [.oldBase,.oldHead,.newBase,.newHead] | join(\" \")" "$BASE $OLD $MAIN $HEAD"
  patch=$(view "$evidence | .rangeDiff") || return 0
  has "$judge receives a topic range-diff" "$(cat "$patch")" topic
  patch=$(cat "$(view "$evidence | .upstreamDiff")")
  has "$judge sees the used authorization policy change" "$patch" 'staff authorization scope'
  lacks "$judge does not see unrelated upstream noise" "$patch" 'unrelated upstream marker'
}

complete_patch_input() {
  local judge=$1 expected="$T/expected-current.diff" patch
  patch=$(view '.inputs[] | select(.from=="rebase-delta") | .currentDiff') || {
    bad "$judge receives a complete current PR patch artifact"
    return
  }
  g diff --binary --full-index --no-color --no-ext-diff --no-textconv --no-renames "$MAIN" "$HEAD" -- > "$expected"
  if cmp -s "$expected" "$patch"; then
    ok "$judge receives the exact full current PR patch"
  else
    bad "$judge receives the exact full current PR patch"
  fi
  has "$judge is told range-diff does not establish coverage" "$(view .spec)" \
    'Use the complete current PR patch'
}

post_rebase_patch() {
  setup post-rebase-patch
  implement "$BASE"
  classify; verdict "$HEAD"
  g checkout -q main
  printf '%s\n' 'updated shared vocabulary' >> "$R/dep.txt"
  printf '%s\n' 'unrelated calendar' > "$R/unrelated.txt"
  commit_all 'update shared vocabulary and calendar'
  MAIN=$(g rev-parse HEAD)
  g checkout -q "$TOPIC"
  verdict "$HEAD"
  g rebase -q "$MAIN"
  printf '%s\n' 'new display label' > "$R/labels.txt"
  commit_all 'add display label'
  implement "$MAIN"
  complete_patch_input 'returning classifier after rebase'
  classify
  complete_patch_input 'returning QA after rebase'
  write_verdict "$HEAD" FAIL '[{"id":"QA-LABEL","severity":"IMPORTANT","what":"use the requested display label","where":"labels.txt:1"}]'
  record
  expect 'QA finding returns to the author' .step implement
  printf '%s\n' 'requested display label' > "$R/labels.txt"
  commit_all 'revise label wording'
  implement "$MAIN"
  complete_patch_input 'returning classifier after same-base fix'
  classify
  complete_patch_input 'returning QA after same-base fix'
  verdict "$HEAD"
  complete_patch_input 'returning code review after same-base fix'
  expect 'code review compares with the base it last judged' \
    '.inputs[] | select(.from=="rebase-delta") | .oldBase' "$BASE"
  local upstream
  if upstream=$(view '.inputs[] | select(.from=="rebase-delta") | .upstreamDiff'); then
    has 'returning code review retains relevant upstream context' "$(cat "$upstream")" 'updated shared vocabulary'
    lacks 'returning code review excludes unrelated upstream context' "$(cat "$upstream")" 'unrelated calendar'
  fi
  verdict "$HEAD"
  expect 'after the fix, exact-head QA and code review reach ship' .step ship
}

required_judges_after_rebase() {
  local case_name initial risk_change
  for case_name in security-new security-ui-existing; do
    WF=build-test-review
    initial=not-required
    if [ "$case_name" = security-ui-existing ]; then
      WF=ui-build-verify-review
      initial=required
    fi
    setup "$case_name"
    implement "$BASE"
    OLD=$HEAD
    classify "$initial"
    verdict "$HEAD"
    if [ "$WF" = ui-build-verify-review ]; then verdict "$HEAD"; fi
    g checkout -q main
    printf '%s\n' 'staff authorization scope' >> "$R/dep.txt"
    printf '%s\n' 'unrelated upstream marker' > "$R/unrelated.txt"
    commit_all 'upstream updates dependency policy and unrelated file'
    MAIN=$(g rev-parse HEAD)
    g checkout -q "$TOPIC"
    verdict "$HEAD"
    if [ "$initial" = required ]; then
      expect 'original security gate sees old head' '[.step,.change.head] | join(" ")' "security $OLD"
      verdict "$HEAD"
    else
      expect 'old classification did not require security' .attrs.security not-required
    fi
    expect "$case_name: ship lag returns to author" .deterministic.request.base "$MAIN"
    g rebase -q "$MAIN"
    implement "$MAIN"
    focused_rebase_input "$case_name classifier"
    has 'classifier is told to reconsider newly sensitive surfaces' "$(view .spec)" 'require security review even when the previous classification did not'
    risk_change=$(view '.inputs[] | select(.from=="rebase-delta") | .upstreamDiff') || risk_change=/dev/null
    if grep -q 'staff authorization scope' "$risk_change"; then
      classify required 'authorization dependency'
    else
      classify "$initial"
    fi
    verdict "$HEAD"
    if [ "$WF" = ui-build-verify-review ]; then
      focused_rebase_input ui-verify
      complete_patch_input 'returning UI review after rebase'
      verdict "$OLD"
      expect 'old UI approval cannot advance a rebased head' .step ui-verify
      verdict "$HEAD"
    fi
    verdict "$HEAD"
    expect "$case_name: current classifier requires security on rebased head" \
      '[.step,.attrs.security,.attrs.commit] | join(" ")' "security required $HEAD"
    if [ "$(view .step)" != security ]; then continue; fi
    focused_rebase_input "$case_name security"
    if [ "$initial" = not-required ]; then
      expect 'first-time security reviews the full current range' \
        '.inputs[] | select(.from=="change") | .value' "$MAIN..$HEAD"
      has 'first-time security gets full scope as the primary instruction' "$(view .spec)" \
        "Review the full current change $MAIN..$HEAD on this exact head."
      has 'first-time security gets only supplemental rebase context' "$(view .spec)" \
        'These artifacts are supplemental; they neither narrow the review nor establish prior approval.'
      lacks 'first-time security does not use a prior-judgment patch fallback' "$(view .spec)" \
        'Use the complete current PR patch'
    else
      lacks 'returning security is not given first-review framing' "$(view .spec)" \
        'These artifacts are supplemental; they neither narrow the review nor establish prior approval.'
    fi
    if [ "$initial" = required ]; then
      verdict "$OLD"
      expect 'old security approval cannot advance to ship' .step security
      complete_patch_input 'returning security after rebase'
      if next --prepare-delivery >/dev/null 2>&1; then
        bad 'stale security does not authorize preparation'
      else
        ok 'stale security does not authorize preparation'
      fi
    fi
    if [ "$initial" = required ]; then
      write_verdict "$HEAD" FAIL '[{"id":"SEC-1","severity":"IMPORTANT","what":"fixture checklist item","where":"dep.txt:1"}]'
      record
      expect 'a current-head security finding goes straight to the implementer' .step implement
      write_rejection "$MAIN" "$HEAD" SEC-1
      record
      classify required
      verdict "$HEAD"
      if [ "$WF" = ui-build-verify-review ]; then verdict "$HEAD"; fi
      verdict "$HEAD"
      expect 'the rejected security finding returns to security on the same head' .step security
      has '... as a disputed finding with the implementer evidence' "$(view .spec)" 'traced dep.txt:1: the cited case cannot occur'
      write_verdict "$HEAD" PASS '[]' '[{"id":"SEC-1","reason":"not-reproducible","evidence":"fixture closes checklist item"}]'
      record
      check 'the security withdrawal leaves no open finding' "$(jq '[.feedback[] | select(.open)] | length' "$S")" 0
    else
      verdict "$HEAD"
    fi
    expect 'only current-head security approval reaches ship' .step ship
    verdict "$HEAD"
    OUT=$(next --prepare-delivery)
    expect 'current-head security permits preparation' .deliveryReady true
  done
  WF=build-test-review
}

if [ "${1:-}" = required-judges ]; then required_judges_after_rebase; finish; fi
if [ "${1:-}" = patch-coverage ]; then post_rebase_patch; finish; fi
if [ "${1:-}" = refusals ]; then refusal_cases "${2:-}"; finish; fi

refusal_cases

setup conflict feature/
conflict_main
implement "$BASE"
expect 'conflict returns to the author without reaching classify or QA' '[.step,.iteration,.deterministic.rebases] | join(" ")' 'implement 2 1'
has 'conflict feedback pins the rebase target' "$(view .spec)" "$MAIN"
check 'a conflict preview never moves the author branch' "$(g rev-parse HEAD)" "$HEAD"
check 'conflict is counted as a prevented review round' "$(jq -r 'select(.event=="merge-conflict")|.detail.preventedRounds' "${S%/*}/retro.jsonl")" 1

for mode in serial parallel; do
  setup "classify-conflict-$mode" fm/ "$mode"
  expect "$mode: deterministic state has its own engine marker" .engine 5
  if [ "$mode" = serial ]; then
    jq '.engine=3' "$S" > "${S%/*}/legacy.json"
    if msg=$("$W" next "$WF" "${S%/*}/legacy.json" 2>&1); then
      bad 'legacy engine identity is refused for deterministic state'
    else
      has 'legacy engine identity is refused for deterministic state' "$msg" 'repository-bound state requires engine 5'
    fi
  fi
  implement "$BASE"
  expect "$mode: classifier is reached when the first preview is clean" .step classify
  conflict_main
  classify
  expect "$mode: late conflict returns to implementer without exposing a fork or judgment" \
    '[.step,.assignment.role,.deterministic.request.base,(.fork==null)] | join(" ")' "implement implementer $MAIN true"
  if next --worker fixture-qa --round 'qa#1' >/dev/null 2>&1; then
    bad "$mode: a conflicting head must not be claimable by QA"
  else
    ok "$mode: QA cannot claim the conflicting head"
  fi
done

setup full-sha
HEAD=$(g rev-parse HEAD)
has 'implementer handoff requires full commit hashes' "$(view .spec)" 'full 40-character'
for short_field in commit base; do
  { printf '%s\n' '```result'; jq -nc --arg b "$BASE" --arg h "$HEAD" --arg field "$short_field" \
    '{status:"done",base:$b,commit:$h} | .[$field] |= .[:7]'; printf '%s\n' '```'; } > "$REP"
  if record; then
    expect "short $short_field is routed back to the same worker" \
      '[.step,.assignment.worker,.assignment.next,(.change==null)] | join(" ")' 'implement fixture-implementer send true'
    has "short $short_field retry is report-only" "$(view .spec)" 'Correct only the report'
  else
    bad "short $short_field must be a recoverable report refusal"
  fi
done
if [ "$FAILED" -eq 0 ]; then
  implement "$BASE"
  expect 'full SHA resubmission reaches the classifier on the unchanged branch' '[.step,.change.head] | join(" ")' "classify $HEAD"
  has 'classifier handoff requires a full commit hash' "$(view .spec)" 'full 40-character'
  classify
  has 'QA handoff requires a full commit hash' "$(view .spec)" 'full 40-character'
  verdict "${HEAD:0:7}"
  expect 'a QA prefix cannot advance the exact-head gate' '[.step,.iteration] | join(" ")' 'qa 2'
  verdict "$HEAD"
  expect 'QA can resubmit the exact head' .step review
fi

setup rebase
implement "$BASE"
OLD=$HEAD
expect 'clean first implementation continues unchanged' .step classify
classify
expect 'first QA sees the implementation' .step qa
verdict "$HEAD"
expect 'first review sees the implementation' .step review
g checkout -q main
printf '%s\n' nine-upstream >> "$R/app.txt"
printf '%s\n' dependency-upstream >> "$R/dep.txt"
printf '%s\n' literal-upstream >> "$R/literal-dep.js"
printf '%s\n' unrelated-upstream > "$R/unrelated.txt"
commit_all advance-main
MAIN=$(g rev-parse HEAD)
g checkout -q "$TOPIC"
verdict "$HEAD"
expect 'ship base lag requests rebase instead of launching ship' '[.step,.deterministic.rebases] | join(" ")' 'implement 1'
if next --outcome 'done' >/dev/null 2>&1; then bad 'direct delivery cannot bypass rebase'; else ok 'direct delivery cannot bypass rebase'; fi
g rebase -q "$MAIN"
implement "$MAIN"
expect 'rebased head goes back to classify' .step classify
expect 'without a launcher all declared checks are NOT_RUN' '[.deterministic.checks.results[] | .status] | unique | join(" ")' NOT_RUN
classify
expect 'rebased head returns to QA' .step qa
for role in qa review; do
  evidence='.inputs[] | select(.from=="rebase-delta")'
  expect "$role receives its own old base and head and the rebased range" \
    "$evidence | [.oldBase,.oldHead,.newBase,.newHead] | join(\" \")" "$BASE $OLD $MAIN $HEAD"
  has "$role receives patch-series comparison" "$(cat "$(view "$evidence | .rangeDiff")")" topic
  upstream=$(cat "$(view "$evidence | .upstreamDiff")")
  has "$role receives same-file upstream changes" "$upstream" nine-upstream
  has "$role receives declared upstream dependency changes" "$upstream" dependency-upstream
  has "$role receives directly referenced upstream module changes" "$upstream" literal-upstream
  lacks "$role does not receive unrelated main changes" "$upstream" unrelated-upstream
  if [ "$role" = qa ]; then
    verdict "$OLD"
    expect 'stale QA pass never advances to review' .step qa
  fi
  verdict "$HEAD"
done
expect 'new QA and review permit ship' .step ship
expect 'without isolation the independent ship check is not run, not passed' \
  '[.deterministic.shipChecks.results.lint.status,.deterministic.shipChecks.results.lint.reason] | join(": ")' \
  'NOT_RUN: isolated launcher unavailable'
has 'project test requirements do not authorize a ship host run' "$(view .spec)" \
  'Do not run candidate commands on the host, including on a proposed merge, even when the project requires tests.'
has 'the direct ship instruction defers cheap checks to its evidence policy' "$(view .instruction)" \
  'Use the ship check policy below'
has 'direct ship is explicit about exact-head QA fallback' "$(view .spec)" \
  'recorded QA PASS stamp for this exact head'
has 'uncovered advisory checks are disclosed, not delivery blockers by themselves' "$(view .spec)" \
  'Mark an uncovered advisory check NOT_RUN with the reason; it is not a pass and does not by itself block delivery.'
has 'missing evidence blocks ship only for a mandatory check' "$(view .spec)" \
  'If evidence for a mandatory check is missing, report BLOCKED and name what is missing.'
verdict "$OLD"
expect 'without isolation, stale ship approval still cannot advance' '[.step,.deliveryReady] | join(" ")' 'ship false'
verdict "$HEAD"
expect 'ship verdict alone does not authorize publication' .deliveryReady false
if next --outcome 'done' >/dev/null 2>&1; then bad 'delivery needs a fresh guard'; else ok 'delivery needs a fresh guard'; fi
advance_main 'target advanced after ship'
OUT=$(next --prepare-delivery)
expect 'final publication guard detects an advance after ship passes' '[.step,.deterministic.rebases,.deliveryReady] | join(" ")' 'implement 2 false'
g rebase -q "$MAIN"
implement "$MAIN"
classify; verdict "$HEAD"; verdict "$HEAD"; verdict "$HEAD"
OUT=$(next --prepare-delivery)
expect 'fresh exact-head delivery is authorized' .deliveryReady true
has 'publication proof reports NOT_RUN explicitly' "$(view .spec)" 'lint: NOT_RUN'
has 'publication proof keeps the missing launcher reason' "$(view .spec)" \
  'lint: NOT_RUN (argv ["fixture-ship-lint"]) (isolated launcher unavailable)'
OUT=$(next --outcome 'done')
expect 'delivery can be recorded after the guard' .status complete

for route in serial serial-security parallel; do
  root=$LEGACY_ROOT; if [ "$route" = parallel ]; then root=$LEGACY_PAR_ROOT; fi
  FM_WORKFLOWS_ROOT="$root" setup "verifier-$route" fm/ "$route"
  implement "$BASE"
  security=not-required
  if [ "$route" = serial-security ]; then security=required; fi
  classify "$security"
  finding='[{"id":"REV-1","severity":"IMPORTANT","what":"fixture finding","where":"app.txt:1"}]'
  if [ "$route" = parallel ]; then
    judge_member qa
    judge_member review FAIL "$finding"
  else
    verdict "$HEAD"
    write_verdict "$HEAD" FAIL "$finding"
    record
  fi
  expect "legacy $route: review finding reaches independent verifier" .step verify-review
  write_verdict "$HEAD" PASS '[]' '[{"id":"REV-1","reason":"not-reproducible","evidence":"fixture excludes the cited case"}]'
  record
  if [ "$security" = required ]; then
    expect 'legacy: verified review routes through required security before ship' .step security
    verdict "$HEAD"
  fi
  expect "legacy $route: same-head verifier closure reaches ship" .step ship
  expect "legacy $route: ship receives the verifier evidence" '.inputs[] | select(.name=="review-verification") | .step' verify-review
  verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  expect "legacy $route: verified review remains valid at the publication guard" .deliveryReady true
done

# Current definitions: the finding goes straight to the implementer; a rejection with evidence on the
# same head returns to the reviewer, whose exact-head withdrawal is what lets the run reach ship.
for route in serial serial-security parallel; do
  setup "direct-$route" fm/ "$route"
  implement "$BASE"
  security=not-required
  if [ "$route" = serial-security ]; then security=required; fi
  classify "$security"
  finding='[{"id":"REV-1","severity":"IMPORTANT","what":"fixture finding","where":"app.txt:1"}]'
  id=REV-1
  if [ "$route" = parallel ]; then
    judge_member qa
    judge_member review FAIL "$finding"
    id=review/REV-1
  else
    verdict "$HEAD"
    write_verdict "$HEAD" FAIL "$finding"
    record
  fi
  expect "direct $route: the review finding goes straight to the implementer" .step implement
  write_rejection "$BASE" "$HEAD" "$id"
  record
  classify "$security"
  if [ "$route" = parallel ]; then
    judge_member qa
    claim_member review
    has "direct $route: the reviewer receives the dispute" "$(view .spec)" 'Disputed findings: you raised these'
    write_verdict "$HEAD" PASS '[]' '[{"id":"REV-1","reason":"not-reproducible","evidence":"fixture excludes the cited case"}]'
    record_member
  else
    verdict "$HEAD"
    has "direct $route: the reviewer receives the dispute" "$(view .spec)" 'Disputed findings: you raised these'
    write_verdict "$HEAD" PASS '[]' '[{"id":"REV-1","reason":"not-reproducible","evidence":"fixture excludes the cited case"}]'
    record
  fi
  if [ "$security" = required ]; then
    expect 'direct: the withdrawn review finding routes through required security before ship' .step security
    verdict "$HEAD"
  fi
  expect "direct $route: the exact-head withdrawal reaches ship" .step ship
  check "direct $route: ship receives no verifier input" "$(view '[.inputs[] | select(.name | endswith("-verification"))] | length')" 0
  verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  expect "direct $route: the withdrawn finding does not block the publication guard" .deliveryReady true
done

setup parallel-rebase fm/ parallel
implement "$BASE"
OLD=$HEAD
classify
expect 'clean head opens one fork for both judges' '.fork.head' "$OLD"
judge_member review
g checkout -q main
printf '%s\n' dependency-upstream >> "$R/dep.txt"
printf '%s\n' unrelated-upstream > "$R/unrelated.txt"
commit_all advance-main
MAIN=$(g rev-parse HEAD)
g checkout -q "$TOPIC"
judge_member qa
expect 'after join, ship guard returns lag to the author' '.deterministic.request.reason' lagging
g rebase -q "$MAIN"
implement "$MAIN"
expect 'classifier sees rebase context before the new parallel fork' \
  '.inputs[] | select(.from=="rebase-delta") | .newHead' "$HEAD"
classify
expect 'parallel review reopens at the reclassified head' .fork.head "$HEAD"
for role in review qa; do
  claim_member "$role"
  evidence='.inputs[] | select(.from=="rebase-delta")'
  expect "new $role fork claim has its own analyzed range" \
    "$evidence | [.oldBase,.oldHead,.newBase,.newHead] | join(\" \")" "$BASE $OLD $MAIN $HEAD"
  has "new $role fork claim receives patch-series comparison" "$(cat "$(view "$evidence | .rangeDiff")")" topic
  upstream=$(cat "$(view "$evidence | .upstreamDiff")")
  has "new $role fork claim sees relevant upstream edits" "$upstream" dependency-upstream
  lacks "new $role fork claim excludes unrelated upstream edits" "$upstream" unrelated-upstream
  complete_patch_input "returning parallel $role after rebase"
  if [ "$role" = review ]; then
    write_verdict "$OLD" PASS
    record_member
    expect 'previous-head fork verdict is rejected without releasing the join' '[.fork.members[1].round,.fork.members[1].held] | join(" ")' 'review#3 false'
    claim_member "$role"
  fi
  write_verdict "$HEAD" PASS
  record_member
done
expect 'both new fork verdicts are required before ship' .step ship

required_judges_after_rebase
post_rebase_patch

# Canned VM result only; the fixture executable never invokes the supplied argv.
runner="$HOME/.local/libexec/firstmate-precheck-vz"
mkdir -p "${runner%/*}"
cat > "$runner" <<'SH'
#!/bin/sh
set -eu
request=$(cat)
[ -f "$1" ] && [ -z "${HOME:-}" ] && [ -z "${FM_HOME:-}" ]
case $request in
  *untrusted-lint*) exit 2 ;;
  *'"fixture-build"'*'"fixture-ship-test"'*) printf '%s\n' '{"build":"PASS","lint":"FAIL","test":"PASS"}' ;;
  *'"fixture-lint"'*) printf '%s\n' '{"lint":"FAIL","typecheck":"PASS","test":"NOT_RUN"}' ;;
  *) exit 2 ;;
esac
SH
chmod +x "$runner"

setup independent-ship
printf '%s\n' '{"shipChecks":{"lint":["untrusted-lint"]}}' > "$R/.firstmate/precheck.json"
commit_all 'candidate tries to replace the ship declaration'
implement "$BASE"
classify; verdict "$HEAD"; verdict "$HEAD"
expect 'a first ship round gets its own trusted-base receipts at the exact head' \
  '[.step,.deterministic.shipChecks.base,.deterministic.shipChecks.head,.deterministic.shipChecks.results.build.status,.deterministic.shipChecks.results.lint.status,.deterministic.shipChecks.results.test.status] | join(" ")' \
  "ship $BASE $HEAD PASS FAIL PASS"
expect 'ordinary ship checks do not substitute for a fast observation' '(.deterministic.checks==null)' true
has 'ship handoff displays ordinary build evidence' "$(view .spec)" 'fixture-build'
lacks 'ship receipts do not raise a deterministic observation event' "$(cat "${S%/*}/retro.jsonl" 2>/dev/null || true)" '"event":"fast-check"'
write_verdict "$HEAD" FAIL '[{"id":"SHIP-1","severity":"IMPORTANT","what":"independent lint failed","where":"fixture-ship-lint"}]'
record
expect 'ordinary ship verdict still returns to the author' .step implement

# Advance upstream at ship three times. On the fourth advance, exercise both cap outcomes.
for cap in clean conflict; do
  setup "cap-$cap"
  printf '%s\n' '{"checks":{"lint":["untrusted-lint"]}}' > "$R/.firstmate/precheck.json"
  commit_all 'candidate tries to change check declaration'
  implement "$BASE"
  for n in 1 2 3 4; do
    classify; verdict "$HEAD"
    if [ "$n" -eq 4 ] && [ "$cap" = conflict ]; then
      g checkout -q main
      printf '%s\n' conflicting two three four five six seven eight nine > "$R/app.txt"
      commit_all final-conflict
      MAIN=$(g rev-parse HEAD)
      g checkout -q "$TOPIC"
    else
      advance_main "main update $n"
    fi
    verdict "$HEAD"
    if [ "$n" -lt 4 ]; then
      expect "cap-$cap: ship sends rebase $n to the author" '[.step,.deterministic.rebases] | join(" ")' "implement $n"
      g rebase -q "$MAIN"
      implement "$MAIN"
      expect "cap-$cap: trusted-base FAIL and NOT_RUN do not stop the workflow" \
        '[.step,.deterministic.checks.results.lint.status,.deterministic.checks.results.typecheck.status,.deterministic.checks.results.test.status] | join(" ")' \
        'classify FAIL PASS NOT_RUN'
    fi
  done
  if [ "$cap" = conflict ]; then
    expect 'at the cap a conflict escalates without a fourth rebase' '[.status,.deterministic.rebases] | join(" ")' 'escalated 3'
    retro=$("$FIX_SRC/bin/fm-retro" report --root "$T/data")
    FM_HOME="$T" "$FIX_SRC/bin/fm-retro" record --event fast-check-adjudication --task cap-conflict \
      --workflow "$WF" --commit "$HEAD" --detail "$(jq -nc --arg b "$(view .deterministic.checks.base)" \
        '{base:$b,verdict:"false-failure",evidence:"canned adjudication"}')" >/dev/null
    has 'retro includes adjudication tied to the checked base and head' "$("$FIX_SRC/bin/fm-retro" report --root "$T/data")" \
      '1 adjudicated false failures'
    has 'retro distinguishes counterfactual and prevented rounds' "$retro" 'counterfactual saved rounds: 6; actual prevented rounds: 3'
  else
    expect 'at the cap a clean branch reaches ship without a fourth rebase' '[.step,.deterministic.rebases] | join(" ")' 'ship 3'
    has 'ship handoff reports observed failures without requiring a host retry' "$(view .spec)" 'lint: FAIL'
    verdict "$HEAD"
    OUT=$(next --prepare-delivery)
    expect 'clean merge preview at the cap authorizes this exact head' .deliveryReady true
    has 'delivery requires including the cap disclosure in the PR body' "$(view .spec)" 'Rebase limit reached'
  fi
done
finish
