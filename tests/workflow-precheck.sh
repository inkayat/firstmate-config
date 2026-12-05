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
record() {
  if [ -n "${WHO:-}" ]; then OUT=$(drive_pr "$S" "$WHO" --report "$REP")
  else OUT=$(fixture_work_result "$W" "$WF" "$S" --report "$REP"); fi
}
# fixture_work_result with per-PR worker ids, so several PRs share one repository;
# an open fork records its first unheld member.
drive_pr() { # <state> <worker prefix> <result flags...>
  local st=$1 who=$2 role round previous
  shift 2
  read -r role round previous < <(jq -r 'select(.status == "running")
    | . as $st
    | (if .fork != null then [(.fork.members // .definition.parallel.steps)[] | select($st.fork.held[.] == null)] | first
       else .current end) as $cur
    | .definition.steps[$cur].role as $role | select($role != null)
    | "\($role) \($cur)#\(.runs[$cur]) \(.slots[$role].round // "-")"' "$st") || role=''
  if [ -n "$role" ]; then
    if [ "$previous" = - ]; then "$W" next "$WF" "$st" --worker "$who-$role" --round "$round" >/dev/null || return; fi
    if [ "$previous" != "$round" ]; then
      "$W" next "$WF" "$st" --worker "$who-$role" --round "$round" --session "session-$who-$role" >/dev/null || return
    fi
    set -- --worker "$who-$role" --round "$round" --session "session-$who-$role" "$@"
  fi
  "$W" next "$WF" "$st" "$@"
}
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
classify() { # [<security>] [<sensitive surface>] [<tier>]
  { printf '%s\n' '```risk'; jq -nc --arg h "$HEAD" --arg s "${1:-not-required}" --arg surface "${2:-}" --arg t "${3:-}" \
    '{tier:(if $t != "" then $t elif $s=="required" then "medium" else "low" end),security:$s,commit:$h,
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
    code_follow_up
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

# --- deterministic rebase tiers (engine 6) ---------------------------------
on_main() { # <message> (<path> <content>)...: one upstream commit on main
  local message=$1
  shift
  g checkout -q main
  while [ "$#" -gt 0 ]; do
    mkdir -p "$(dirname "$R/$1")"
    printf '%s\n' "$2" > "$R/$1"
    shift 2
  done
  commit_all "$message"
  MAIN=$(g rev-parse HEAD)
  g checkout -q "$TOPIC"
}
# Pass every gate on the old head; upstream moves before ship, which returns a
# rebase request to the same author.
pass_to_ship_lag() { # <upstream command...>
  implement "$BASE"
  OLD=$HEAD
  classify; verdict "$HEAD"
  "$@"
  verdict "$HEAD"
  expect "$(basename "${S%/*}"): ship lag returns a rebase request to the author" .step implement
}
rebase_onto_main() { # [<conflicted path> <resolution>]
  if g rebase -q "$MAIN" >/dev/null 2>&1; then return; fi
  printf '%s\n' "$2" > "$R/$1"
  g add "$1"
  GIT_EDITOR=true g rebase --continue >/dev/null 2>&1 || bad "rebase --continue after resolving $1"
}
# A code change after the rebase changes the PR patch series: the full path.
code_follow_up() {
  printf '%s\n' 'follow-up after rebase' > "$R/followup.js"
  commit_all 'follow-up after rebase'
}
carried() { # the steps whose verdicts were carried from $OLD to $HEAD
  jq -r --arg h "$HEAD" --arg o "$OLD" '[.history[] | select(.commit == $h and .carried.from == $o) | .step] | join(" ")' "$S"
}
tier_event() { # <jq over the last rebase-tier retro record>
  jq -s -r "[.[] | select(.event == \"rebase-tier\")] | last | $1" "${S%/*}/retro.jsonl"
}
APP_LINES='one
two
three
four
five
six
seven
eight
nine'

# Canned isolated receipts: every declared check passed on the requested head.
# The fixture executable never invokes the supplied argv.
pass_runner() {
  local runner="$HOME/.local/libexec/firstmate-precheck-vz"
  mkdir -p "${runner%/*}"
  printf '%s\n' '#!/bin/sh' 'cat >/dev/null' \
    "printf '%s\\n' '{\"build\":\"PASS\",\"lint\":\"PASS\",\"typecheck\":\"PASS\",\"test\":\"PASS\"}'" > "$runner"
  chmod +x "$runner"
}
no_runner() { rm -f -- "$HOME/.local/libexec/firstmate-precheck-vz"; }
# Receipts that pass only lint: any other declared check gets no result (NOT_RUN).
lint_only_runner() {
  local runner="$HOME/.local/libexec/firstmate-precheck-vz"
  printf '%s\n' '#!/bin/sh' 'cat >/dev/null' "printf '%s\\n' '{\"lint\":\"PASS\"}'" > "$runner"
  chmod +x "$runner"
}
# Receipts that pass every check and report the guest platform.
platform_runner() {
  local runner="$HOME/.local/libexec/firstmate-precheck-vz"
  printf '%s\n' '#!/bin/sh' 'cat >/dev/null' \
    "printf '%s\\n' '{\"platform\":\"$1\",\"build\":\"PASS\",\"lint\":\"PASS\",\"typecheck\":\"PASS\",\"test\":\"PASS\"}'" > "$runner"
  chmod +x "$runner"
}
# Replace the project's versioned test contract on main and start the topic from it.
declare_on_main() {
  on_main 'versioned test contract' .firstmate/precheck.json "$1"
  g rebase -q "$MAIN"
  BASE=$MAIN
}
# A row-1 refresh of a fully judged topic under the receipts of the current runner.
row1_refresh() {
  pass_to_ship_lag on_main 'unrelated upstream' unrelated.txt 'unrelated upstream'
  rebase_onto_main
  "$@"
  implement "$MAIN"
  pass_runner
}
coverage() { jq -r '.deterministic.tier.mandatory.coverage | map("\(.check):\(.status)") | join(",")' "$S"; }
ship_outcome() { jq -r '[.status,(.history | last | .step + ":" + .outcome)] | join(" ")' "$S"; }
# Receipts that differ by stage: the ship request names the marker (default fixture-ship-test).
stage_runner() { # <fast receipt json> <ship receipt json> [<ship request marker>]
  local runner="$HOME/.local/libexec/firstmate-precheck-vz"
  printf '%s\n' '#!/bin/sh' 'request=$(cat)' 'case $request in' \
    "  *${3:-fixture-ship-test}*) printf '%s\\n' '$2' ;;" "  *) printf '%s\\n' '$1' ;;" 'esac' > "$runner"
  chmod +x "$runner"
}
# A trusted frozen-core authority on main, under the topic.
frozen_authority() {
  on_main 'frozen-core authority' firstmate/frozen-core.json \
    '{"version":1,"entries":[{"path":"firstmate/frozen-core.json","match":"exact"},{"path":"bin/gate","match":"prefix"}]}'
  g rebase -q "$MAIN"
  BASE=$MAIN
}

rebase_tiers() {
  pass_runner
  setup tier-row1
  expect 'new direct runs use the tiered engine marker' .engine 6
  pass_to_ship_lag on_main 'unrelated upstream' unrelated.txt 'unrelated upstream'
  rebase_onto_main
  implement "$MAIN"
  expect 'row 1: an unchanged patch series without overlap needs tests and CI only' \
    '[.deterministic.tier.row,.deterministic.tier.gates,.deterministic.tier.fallback,.step] | join(" ")' '1 tests-and-ci false qa'
  check 'row 1: classification and review carry; QA and ship judge the exact new head' "$(carried)" 'classify review'
  check 'row 1: every carried verdict is recorded as rebase/unchanged' \
    "$(jq -r --arg h "$HEAD" '[.history[] | select(.commit == $h and .carried != null) | .carried.record] | unique | join(" ")' "$S")" rebase/unchanged
  local reviewer
  reviewer=$(jq -r --arg o "$OLD" '[.history[] | select(.step == "review" and .commit == $o)] | last | .worker' "$S")
  check 'row 1: carried verdicts keep their original judge, run and base' \
    "$(jq -r --arg h "$HEAD" '[.history[] | select(.step == "review" and .commit == $h)] | last | [.worker,.run,.carried.fromBase] | join(" ")' "$S")" "$reviewer 1 $BASE"
  expect 'row 1: the carried classification is bound to the new head and names its source' \
    '[.attrs.commit,.attrs.carried.from,.attrs.tier] | join(" ")' "$HEAD $OLD low"
  check 'row 1: tier, rationale and paths are logged to retro' \
    "$(tier_event '[.detail.row,(.detail.rationale | length > 0),(.detail.paths.overlap | length),.detail.newHead] | join(" ")')" "1 true 0 $HEAD"
  has 'row 1: passing receipts never stand in for the QA test rerun' "$(view .spec)" 'supporting evidence only'
  verdict "$HEAD"
  expect 'row 1: the carried review is skipped after the fresh QA pass' .step ship
  has 'row 1: the ship check gets a receipt for the new head' "$(view .spec)" "Independent ship checks (base $MAIN, head $HEAD)"
  verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  expect 'row 1: the carried head is prepared on the current target' .deliveryReady true
  has 'row 1: the stamp says a carried verdict was carried, not rerun' "$(view .spec)" "carried from $OLD"
  lacks 'row 1: the stamp never calls a carried verdict stale' "$(view .spec)" STALE
  has 'row 1: the PR disclosure states the residual semantic interaction risk' "$(view .spec)" 'Residual risk'
  has 'row 1: the disclosure names exactly the carried verdicts and their judged head' "$(view .spec)" \
    "Carried from the judged head $OLD, not rerun: classify, review."
  has 'row 1: the disclosure names the judgments made on this head' "$(view .spec)" 'Judged on this head: qa, ship.'
  OUT=$(next --outcome done)
  expect 'row 1: delivery completes' .status complete
  has 'a complete run tells the Captain to run the merge ask first' "$(view .spec)" '--merge-ask'
  OUT=$(next --merge-ask --head "$HEAD" --ci pending)
  expect 'row 1: no merge ask before hosted CI passes on the exact head' '[.mergeAskReady,.status] | join(" ")' 'false complete'
  OUT=$(next --merge-ask --head "$HEAD" --ci passed)
  expect 'row 1: a fresh exact head with passing CI may be proposed' .mergeAskReady true
  has 'row 1: the merge ask carries the residual-risk disclosure' "$(view .spec)" 'Residual risk'
  has 'the merge ask names the exact head and target tip' "$(view .spec)" "head $HEAD against target tip $MAIN"
  OUT=$(next)
  expect 'a stored merge ask is not replayed as current authority' .mergeAskReady false
  lacks 'a plain read never says to ask now' "$(view .spec)" 'Ask for exact-head human merge approval now'
  has 'a plain read sends the Captain back to a fresh merge ask' "$(view .spec)" 'run the merge ask again'
  # A second refresh re-carries; the record still names the head and base actually judged.
  local judged=$OLD
  on_main 'second unrelated upstream' unrelated2.txt two
  OUT=$(next --merge-ask --head "$HEAD" --ci passed)
  expect 'row 1 chain: a stale ask returns for a refresh' '[.step,.deterministic.request.reason] | join(" ")' 'implement lagging'
  rebase_onto_main
  implement "$MAIN"
  expect 'row 1 chain: the second refresh carries again and reruns QA' '[.deterministic.tier.row,.step] | join(" ")' '1 qa'
  check 'row 1 chain: a re-carried verdict keeps the judged head, base, judge and run' \
    "$(jq -r --arg h "$HEAD" '[.history[] | select(.step == "review" and .commit == $h)] | last | [.carried.from,.carried.fromBase,.worker,.run] | join(" ")' "$S")" \
    "$judged $BASE $reviewer 1"
  expect 'row 1 chain: the re-carried classification keeps its judged head' .attrs.carried.from "$judged"
  verdict "$HEAD"; verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  OUT=$(next --outcome done)
  on_main 'upstream appends to a PR path' app.txt "$APP_LINES
ten-upstream"
  OUT=$(next --merge-ask --head "$HEAD" --ci passed)
  rebase_onto_main
  implement "$MAIN"
  expect 'chain row 2: the classifier reruns first' '[.deterministic.tier.row,.step] | join(" ")' '2 classify'
  classify
  expect 'chain row 2: QA reruns the tests after the fresh classification' .step qa
  verdict "$HEAD"
  expect 'chain row 2: the overlap review follows' .step review
  expect 'chain row 2: the reviewer compares the range it actually judged' \
    '.inputs[] | select(.from=="rebase-delta") | [.oldBase,.oldHead] | join(" ")' "$BASE $judged"

  setup tier-row2
  pass_to_ship_lag on_main 'upstream appends to a PR path' app.txt "$APP_LINES
ten-upstream"
  rebase_onto_main
  implement "$MAIN"
  expect 'row 2: upstream touched a PR path without conflict: fresh classification, then overlap review' \
    '[.deterministic.tier.row,.deterministic.tier.gates,.step,(.deterministic.tier.paths.overlap | join(","))] | join(" ")' \
    '2 tests-and-overlap-review classify app.txt'
  check 'row 2: nothing is carried; classification, QA and review rerun' "$(carried)" ''
  has 'row 2: the classifier is told which row it reruns for' "$(view .spec)" 'Deterministic rebase row 2'
  lacks 'row 2: the classifier is not narrowed to the overlap' "$(view .spec)" 'Review only how'
  classify
  expect 'row 2: an unchanged classification continues to the test rerun' \
    '[.step,(.attrs.addedJudges // [] | length)] | join(" ")' 'qa 0'
  lacks 'row 2: QA is not narrowed to the overlap' "$(view .spec)" 'Review only how'
  verdict "$HEAD"
  expect 'row 2: the overlap review follows the QA pass' .step review
  has 'row 2: the review is scoped to the overlap' "$(view .spec)" 'Review only how these upstream changes interact'
  has 'row 2: the overlap artifact holds the upstream change' "$(cat "$(view .deterministic.tier.overlapDiff)")" ten-upstream
  verdict "$OLD"
  expect 'row 2: an old-head review cannot pass the overlap review' .step review
  verdict "$HEAD"
  expect 'row 2: an exact-head overlap review reaches ship' .step ship

  setup tier-row2-rises
  pass_to_ship_lag on_main 'upstream appends to a PR path' app.txt "$APP_LINES
ten-upstream"
  rebase_onto_main
  implement "$MAIN"
  classify required 'authorization surface'
  expect 'row 2 rise: a fresh classification that requires security adds it' \
    '[.step,.attrs.tier,.attrs.security,.deterministic.tier.escalated.from.tier,.deterministic.tier.escalated.to.tier] | join(" ")' \
    'qa medium required low medium'
  verdict "$HEAD"
  expect 'row 2 rise: the overlap review follows the QA pass' .step review
  verdict "$HEAD"
  expect 'row 2 rise: the overlap review routes to the added security judge' .step security
  verdict "$HEAD"
  expect 'row 2 rise: ship follows only the exact-head security pass' .step ship

  setup tier-rules
  pass_to_ship_lag on_main 'upstream rule files' REVIEW.md '# rules' AGENTS.md '# agents' sub/AGENTS.md '# nested' \
    roles/x/ROLE.md role workflows/w.json '{}' firstmate/policy/9.md policy firstmate/crew-dispatch.json '{}'
  rebase_onto_main
  implement "$MAIN"
  expect 'row 2: rule-file changes upstream need the overlap review' \
    '[.deterministic.tier.row,(.deterministic.tier.paths.rules | sort | join(","))] | join(" ")' \
    '2 AGENTS.md,REVIEW.md,firstmate/crew-dispatch.json,firstmate/policy/9.md,roles/x/ROLE.md,sub/AGENTS.md,workflows/w.json'

  setup tier-row3
  printf '%s\n' 'topic notes' > "$R/notes.md"
  commit_all 'topic notes'
  pass_to_ship_lag on_main 'upstream notes' notes.md 'upstream notes'
  expect 'row 3: the doc conflict is found before ship' .deterministic.request.reason conflict
  rebase_onto_main notes.md 'upstream notes
topic notes'
  implement "$MAIN"
  expect 'row 3: only a document conflict was resolved: tests and a fresh classification' \
    '[.deterministic.tier.row,.deterministic.tier.gates,.step,(.deterministic.tier.paths.conflicts | join(","))] | join(" ")' '3 tests classify notes.md'
  check 'row 3: review carries; classification, QA and ship rerun' "$(carried)" 'review'
  check 'row 3: verdicts carry as rebase/document-conflict' \
    "$(jq -r --arg h "$HEAD" '[.history[] | select(.commit == $h and .carried != null) | .carried.record] | unique | join(" ")' "$S")" rebase/document-conflict
  classify
  expect 'row 3: an unchanged classification continues to the test rerun' .step qa
  verdict "$HEAD"
  expect 'row 3: no routine judge runs before ship' .step ship
  verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  has 'row 3: the PR disclosure states the residual semantic interaction risk' "$(view .spec)" 'Residual risk'
  has 'row 3: the disclosure reports only the truly carried verdicts' "$(view .spec)" \
    "Carried from the judged head $OLD, not rerun: review."
  has 'row 3: the disclosure reports the fresh classification and tests' "$(view .spec)" 'Judged on this head: classify, qa, ship.'
  lacks 'row 3: the disclosure never claims classification was carried' "$(view .spec)" 'Classification, QA and review verdicts were carried'
  lacks 'row 3: an unchanged classification reports no added judge' "$(view .spec)" 'Classification rose'

  setup tier-row3-rises
  printf '%s\n' 'topic notes' > "$R/notes.md"
  commit_all 'topic notes'
  pass_to_ship_lag on_main 'upstream notes' notes.md 'upstream notes'
  rebase_onto_main notes.md 'upstream notes
topic notes'
  implement "$MAIN"
  classify not-required '' medium
  expect 'row 3 rise: a higher tier adds security even when the classifier did not require it' \
    '[.step,.attrs.tier,.attrs.security,(.attrs.addedJudges | join(","))] | join(" ")' 'qa medium required security'
  verdict "$HEAD"
  expect 'row 3 rise: the added security judge follows the QA pass' .step security
  verdict "$HEAD"
  expect 'row 3 rise: ship follows the added security pass' .step ship
  verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  expect 'row 3 rise: delivery is authorized after the added judge' .deliveryReady true
  has 'row 3 rise: the disclosure reports the fresh classification and the added security review' "$(view .spec)" \
    'Judged on this head: classify, qa, security, ship.'
  has 'row 3 rise: the disclosure reports the rise and the added judge' "$(view .spec)" \
    'Classification rose from low/not-required to medium/not-required; added judges: security.'
  has 'row 3 rise: the disclosure keeps the residual semantic interaction warning' "$(view .spec)" 'Residual risk'
  lacks 'row 3 rise: the disclosure never says tests and CI are the only evidence' "$(view .spec)" 'are the only post-rebase evidence'

  setup tier-row3-ship-rise
  printf '%s\n' 'topic notes' > "$R/notes.md"
  commit_all 'topic notes'
  implement "$BASE"
  OLD=$HEAD
  classify; verdict "$HEAD"; verdict "$HEAD"; verdict "$HEAD"
  on_main 'upstream notes' notes.md 'upstream notes'
  OUT=$(next --prepare-delivery)
  expect 'ship-rise: the publication guard returns the doc conflict' '[.step,.deterministic.request.reason] | join(" ")' 'implement conflict'
  rebase_onto_main notes.md 'upstream notes
topic notes'
  implement "$MAIN"
  check 'ship-rise: ship is never carried' "$(carried)" 'review'
  classify not-required '' medium
  verdict "$HEAD"
  expect 'ship-rise: the added security judge follows the QA pass' .step security
  verdict "$HEAD"
  expect 'ship-rise: the added security review reruns ship on the same head' .step ship
  verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  has 'ship-rise: the disclosure lists only verdicts still carried' "$(view .spec)" \
    "Carried from the judged head $OLD, not rerun: review."
  has 'ship-rise: the fresh judgments are reported as judged on this head' "$(view .spec)" 'Judged on this head: classify, qa, security, ship.'

  setup tier-row1-untested
  pass_to_ship_lag on_main 'unrelated upstream' unrelated.txt 'unrelated upstream'
  rebase_onto_main
  no_runner
  implement "$MAIN"
  pass_runner
  expect 'no runner, row 1: QA reruns on the exact head' \
    '[.deterministic.tier.row,.step,.deterministic.tier.rerunTests] | join(" ")' '1 qa qa'
  check 'no runner, row 1: neither QA nor ship is carried' "$(carried)" 'classify review'
  has 'no runner, row 1: QA is told to run every required test on this head' "$(view .spec)" \
    'run every test the versioned project rules require on this exact head'
  lacks 'no runner, row 1: the test rerun is not narrowed to an overlap' "$(view .spec)" 'Review only how'
  verdict "$HEAD"
  expect 'no runner, row 1: a carried review is skipped after the fresh QA pass' .step ship
  verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  has 'no runner, row 1: the disclosure reports the fresh test judgment' "$(view .spec)" 'Judged on this head: qa, ship.'

  # Regression: passing optional lint plus an empty ship receipt cannot skip mandatory tests.
  setup tier-lint-only
  declare_on_main '{"checks":{"lint":["fixture-lint"]}}'
  pass_to_ship_lag on_main 'unrelated upstream' unrelated.txt 'unrelated upstream'
  rebase_onto_main
  lint_only_runner
  implement "$MAIN"
  pass_runner
  check 'lint only: the receipts are a passing lint and an empty ship receipt' \
    "$(jq -r '[.deterministic.checks.results.lint.status,.deterministic.shipChecks.eligible,(.deterministic.tier.receipts | map("\(.kind):\(.check):\(.status)") | join(","))] | join(" ")' "$S")" \
    'PASS false fast:lint:PASS'
  expect 'lint only: mandatory tests still run on the exact head' '[.deterministic.tier.row,.step] | join(" ")' '1 qa'
  check 'lint only: neither QA nor ship is carried' "$(carried)" 'classify review'
  has 'lint only: without a versioned mandatory declaration no receipt proves coverage' "$(view .spec)" \
    'the trusted base declares no mandatory checks (.firstmate/precheck.json required), so no receipt can prove mandatory coverage'
  has 'lint only: unrun required tests are reported unverified, never passed' "$(view .spec)" \
    'report any you cannot run as unverified, never as passed'
  check 'lint only: the tier records no mandatory coverage' "$(coverage)" ''
  has 'lint only: the passing lint receipt is supporting evidence only' "$(view .spec)" \
    'supporting evidence only: lint ["fixture-lint"] (fast receipt PASS)'
  verdict "$HEAD"
  expect 'lint only: ship judges the exact head after QA' .step ship
  verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  expect 'lint only: delivery waits for both fresh judgments' .deliveryReady true
  has 'lint only: the disclosure reports QA and ship as judged on this head' "$(view .spec)" 'Judged on this head: qa, ship.'

  setup tier-required-met
  declare_on_main '{"checks":{"test":["fixture-test"]},"shipChecks":{"test":["fixture-ship-test"]},"required":{"test":{"argv":["fixture-ship-test"]}}}'
  row1_refresh pass_runner
  expect 'versioned contract met: exact-head evidence for every mandatory check carries QA' \
    '[.deterministic.tier.row,.deterministic.tier.tested,.step] | join(" ")' '1 true ship'
  check 'versioned contract met: the mandatory check is satisfied by an exact-head receipt' "$(coverage)" 'test:satisfied'
  check 'versioned contract met: QA is carried with the other verdicts' "$(carried)" 'classify qa review'
  verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  expect 'versioned contract met: the exact head is prepared' .deliveryReady true
  has 'versioned contract met: the disclosure names the carried QA' "$(view .spec)" \
    "Carried from the judged head $OLD, not rerun: classify, qa, review."

  # REV-7: a same-named fast check never stands in for the mandatory full command.
  setup tier-same-name-fast-only
  declare_on_main '{"checks":{"test":["fixture-test"]},"shipChecks":{"test":["fixture-ship-test"]},"required":{"test":{"argv":["fixture-ship-test"]}}}'
  row1_refresh stage_runner '{"test":"PASS"}' '{}'
  expect 'same name, fast only: a passing fast check with the same name proves nothing for the full command' \
    '[.deterministic.tier.row,.deterministic.tier.tested,.step] | join(" ")' '1 false qa'
  check 'same name, fast only: the mandatory full command stays pending' "$(coverage)" 'test:pending'
  has 'same name, fast only: QA is sent the exact mandatory argv' "$(view .spec)" \
    'matching exact-head evidence is still pending for: test ["fixture-ship-test"]'
  check 'same name, fast only: neither QA nor ship is carried' "$(carried)" 'classify review'
  stage_runner '{"test":"PASS"}' '{}'
  verdict "$HEAD"
  pass_runner
  expect 'same name, fast only: ship judges the exact head' .step ship
  has 'same name, fast only: ship sees the mandatory check as pending' "$(view .spec)" \
    '- test ["fixture-ship-test"]: pending'
  verdict "$HEAD"
  check 'same name, fast only: a ship PASS without an exact argv record is BLOCKED' "$(ship_outcome)" 'escalated ship:blocked'
  has 'same name, fast only: the block names the missing exact argv' "$(view .spec)" \
    'no isolated exact-head receipt of the mandatory command: test ["fixture-ship-test"]'

  setup tier-required-platform
  declare_on_main '{"checks":{"test":["fixture-test"]},"required":{"test":{"argv":["fixture-test"],"platform":"linux-arm64"}}}'
  row1_refresh platform_runner linux-x64
  expect 'required platform: a receipt from another platform does not satisfy the check' \
    '[.deterministic.tier.row,.deterministic.tier.tested,.step,.deterministic.checks.platform] | join(" ")' '1 false qa linux-x64'
  check 'required platform: the mandatory check stays pending' "$(coverage)" 'test:pending'
  has 'required platform: QA is sent only the pending mandatory check and its platform' "$(view .spec)" \
    'matching exact-head evidence is still pending for: test ["fixture-test"] on platform linux-arm64'
  check 'required platform: neither QA nor ship is carried' "$(carried)" 'classify review'

  setup tier-required-platform-met
  declare_on_main '{"checks":{"test":["fixture-test"]},"required":{"test":{"argv":["fixture-test"],"platform":"linux-arm64"}}}'
  row1_refresh platform_runner linux-arm64
  expect 'required platform met: a receipt from the required platform satisfies the check' \
    '[.deterministic.tier.row,.deterministic.tier.tested,.step] | join(" ")' '1 true ship'
  check 'required platform met: coverage names the platform it was proved on' \
    "$(jq -r '.deterministic.tier.mandatory.coverage | map("\(.check):\(.status):\(.platform)") | join(",")' "$S")" 'test:satisfied:linux-arm64'

  setup tier-required-norunner
  declare_on_main '{"checks":{"test":["fixture-test"]},"required":{"test":{"argv":["fixture-test"]}}}'
  row1_refresh no_runner
  expect 'declared contract, no runner: the mandatory check stays pending and QA runs' \
    '[.deterministic.tier.row,.deterministic.tier.tested,.step] | join(" ")' '1 false qa'
  check 'declared contract, no runner: coverage is pending, not passed' "$(coverage)" 'test:pending'
  has 'declared contract, no runner: QA reports what it cannot run as unverified' "$(view .spec)" \
    'report any you cannot run as unverified, never as passed'

  setup tier-required-invalid
  declare_on_main '{"checks":{"test":["fixture-test"]},"required":{"test":"yes"}}'
  row1_refresh pass_runner
  expect 'invalid contract: a malformed mandatory declaration proves nothing' \
    '[.deterministic.tier.row,.deterministic.tier.tested,.step] | join(" ")' '1 false qa'
  has 'invalid contract: QA is told the declaration is invalid' "$(view .spec)" \
    'mandatory-check declaration (.firstmate/precheck.json required) is invalid'

  setup tier-required-nameonly
  declare_on_main '{"checks":{"test":["fixture-test"]},"required":{"test":{}}}'
  row1_refresh pass_runner
  expect 'name-only contract: a mandatory check without its exact argv has no identity and proves nothing' \
    '[.deterministic.tier.row,.deterministic.tier.tested,.step] | join(" ")' '1 false qa'
  has 'name-only contract: QA is told the declaration is invalid' "$(view .spec)" \
    'mandatory-check declaration (.firstmate/precheck.json required) is invalid'

  # QA-11: a required check failing in the ship stage is never masked by a fast-stage pass of
  # the same argv; the ship request alone also names fixture-build.
  setup tier-required-ship-fail
  declare_on_main '{"checks":{"test":["fixture-ship-test"]},"shipChecks":{"build":["fixture-build"],"test":["fixture-ship-test"]},"required":{"test":{"argv":["fixture-ship-test"]}}}'
  row1_refresh stage_runner '{"test":"PASS"}' '{"test":"FAIL"}' fixture-build
  check 'required ship FAIL: the stages disagree on the exact head' \
    "$(jq -r '[.deterministic.checks.results.test.status,.deterministic.shipChecks.results.test.status] | join(" ")' "$S")" 'PASS FAIL'
  expect 'required ship FAIL: a fast pass does not mask the ship failure' \
    '[.deterministic.tier.row,.deterministic.tier.tested,.step] | join(" ")' '1 false qa'
  check 'required ship FAIL: the mandatory check is recorded as failed' "$(coverage)" 'test:failed'
  check 'required ship FAIL: neither QA nor ship is carried' "$(carried)" 'classify review'
  has 'required ship FAIL: QA is sent the failed mandatory check' "$(view .spec)" \
    'test ["fixture-ship-test"] (failed in the ship receipt)'
  stage_runner '{"test":"PASS"}' '{"test":"FAIL"}' fixture-build
  verdict "$HEAD"
  pass_runner
  expect 'required ship FAIL: ship judges the exact head instead of delivery' '[.step,.deliveryReady] | join(" ")' 'ship false'
  has 'required ship FAIL: ship sees the failed receipt' "$(view .spec)" 'test: FAIL (argv ["fixture-ship-test"])'
  write_verdict "$HEAD" FAIL '[{"id":"SHIP-1","severity":"BLOCKER","what":"required test failed in isolation","where":"fixture-ship-test"}]'
  record
  expect 'required ship FAIL: the failure returns to the implementer' .step implement

  # A ship PASS cannot stand over that ship failure, though the same argv passed in the fast stage.
  setup tier-required-ship-fail-pass
  declare_on_main '{"checks":{"test":["fixture-ship-test"]},"shipChecks":{"build":["fixture-build"],"test":["fixture-ship-test"]},"required":{"test":{"argv":["fixture-ship-test"]}}}'
  row1_refresh stage_runner '{"test":"PASS"}' '{"test":"FAIL"}' fixture-build
  stage_runner '{"test":"PASS"}' '{"test":"FAIL"}' fixture-build
  verdict "$HEAD"
  pass_runner
  check 'required ship FAIL, ship PASS: the fast pass and the ship failure share the exact argv' \
    "$(jq -r '[.deterministic.checks.results.test | .status, (.argv | tojson)] + [.deterministic.shipChecks.results.test | .status, (.argv | tojson)] | join(" ")' "$S")" \
    'PASS ["fixture-ship-test"] FAIL ["fixture-ship-test"]'
  verdict "$HEAD"
  check 'required ship FAIL, ship PASS: the PASS is recorded BLOCKED' "$(ship_outcome)" 'escalated ship:blocked'
  has 'required ship FAIL, ship PASS: the block names the failed mandatory command' "$(view .spec)" \
    'the mandatory command failed on this head: test ["fixture-ship-test"] (ship receipt)'

  # QA-10: a required argv that failed in the fast stage on this head is never hidden by a
  # ship-stage pass of the same argv. The fast FAIL takes the full path; the ship PASS is BLOCKED.
  setup required-fast-fail-ship-pass
  declare_on_main '{"checks":{"test":["fixture-ship-test"]},"shipChecks":{"build":["fixture-build"],"test":["fixture-ship-test"]},"required":{"test":{"argv":["fixture-ship-test"]}}}'
  pass_to_ship_lag on_main 'unrelated upstream' unrelated.txt 'unrelated upstream'
  rebase_onto_main
  stage_runner '{"test":"FAIL"}' '{"test":"PASS"}' fixture-build
  implement "$MAIN"
  expect 'required fast FAIL, ship PASS: the fast failure takes the full path' '[.deterministic.tier.row,.step] | join(" ")' '4 classify'
  classify; verdict "$HEAD"; verdict "$HEAD"
  expect 'required fast FAIL, ship PASS: ship judges the exact head' .step ship
  check 'required fast FAIL, ship PASS: the fast failure and the ship pass share the exact argv on this head' \
    "$(jq -r --arg h "$HEAD" '[.deterministic.checks, .deterministic.shipChecks | select(.head == $h) | .results.test | .status, (.argv | tojson)] | join(" ")' "$S")" \
    'FAIL ["fixture-ship-test"] PASS ["fixture-ship-test"]'
  verdict "$HEAD"
  pass_runner
  check 'required fast FAIL, ship PASS: the ship PASS is recorded BLOCKED' "$(ship_outcome)" 'escalated ship:blocked'
  has 'required fast FAIL, ship PASS: the block names the fast failure' "$(view .spec)" \
    'the mandatory command failed on this head: test ["fixture-ship-test"] (fast receipt)'

  # QA-12: a declared but not required ship check failing on the exact head blocks the ship carry.
  setup tier-ship-fail-unrequired
  declare_on_main '{"checks":{"test":["fixture-test"]},"shipChecks":{"build":["fixture-build"],"test":["fixture-ship-test"]},"required":{"test":{"argv":["fixture-ship-test"]}}}'
  row1_refresh stage_runner '{"test":"PASS"}' '{"build":"FAIL","test":"PASS"}'
  expect 'unrequired ship FAIL: a failed ship receipt blocks the carry though every mandatory check passed' \
    '[.deterministic.tier.row,.deterministic.tier.tested,.step] | join(" ")' '1 false qa'
  check 'unrequired ship FAIL: the mandatory check itself is satisfied' "$(coverage)" 'test:satisfied'
  check 'unrequired ship FAIL: neither QA nor ship is carried' "$(carried)" 'classify review'
  has 'unrequired ship FAIL: QA is told which receipt failed' "$(view .spec)" \
    'Failed on this head: build ["fixture-build"] (ship receipt)'
  verdict "$HEAD"
  expect 'unrequired ship FAIL: ship judges the exact head' '[.step,.deliveryReady] | join(" ")' 'ship false'

  setup tier-parallel-untested fm/ parallel
  implement "$BASE"
  OLD=$HEAD
  classify
  judge_member review
  on_main 'upstream appends to a PR path' app.txt "$APP_LINES
ten-upstream"
  judge_member qa
  rebase_onto_main
  no_runner
  implement "$MAIN"
  pass_runner
  classify
  expect 'parallel test-only reentry: QA runs alone, without the review fork' \
    '[.deterministic.tier.row,.step,(.fork == null)] | join(" ")' '2 qa true'
  has 'parallel test-only reentry: QA is told it is a test-only reentry' "$(view .spec)" 'test-only reentry'
  claim_member qa
  write_verdict "$HEAD" PASS
  record_member
  expect 'parallel test-only reentry: the overlap review follows the QA pass, still without a fork' \
    '[.step,(.fork == null)] | join(" ")' 'review true'
  has 'parallel test-only reentry: the reviewer is told QA passed only after it did' "$(view .spec)" \
    'QA ran the tests again on this head and passed'

  setup tier-frozen
  frozen_authority
  pass_to_ship_lag on_main 'upstream gate change' bin/gate.sh 'gate'
  rebase_onto_main
  implement "$MAIN"
  expect 'frozen authority: an upstream protected path is a rule file, so classification reruns' \
    '[.deterministic.tier.row,.step,(.deterministic.tier.paths.rules | join(","))] | join(" ")' '2 classify bin/gate.sh'

  setup tier-frozen-self
  frozen_authority
  pass_to_ship_lag on_main 'upstream authority change' firstmate/frozen-core.json \
    '{"version":1,"entries":[{"path":"firstmate/frozen-core.json","match":"exact"},{"path":"bin/","match":"prefix"}]}'
  rebase_onto_main
  implement "$MAIN"
  expect 'frozen authority: an upstream edit to the authority itself reruns classification' \
    '[.deterministic.tier.row,.step,(.deterministic.tier.paths.rules | join(","))] | join(" ")' '2 classify firstmate/frozen-core.json'

  setup tier-pruned
  pass_to_ship_lag on_main 'unrelated upstream' unrelated.txt 'unrelated upstream'
  rebase_onto_main
  g update-ref -d ORIG_HEAD 2>/dev/null || true
  g reflog expire --expire=now --all
  g gc -q --prune=now
  implement "$MAIN"
  expect 'pruned history: a checker error still reaches the full path' \
    '[.deterministic.tier.row,.deterministic.tier.fallback,.step] | join(" ")' '4 true classify'
  has 'pruned history: the rationale names the checker error' "$(view .deterministic.tier.rationale)" 'checker error'
  has 'pruned history: the classifier reviews the full current change instead' "$(view .spec)" 'historical comparison unavailable'
  classify
  expect 'pruned history: the full path continues to QA' .step qa

  setup tier-review-conflict
  printf '%s\n' '# topic rule' > "$R/REVIEW.md"
  commit_all 'topic rule'
  pass_to_ship_lag on_main 'upstream rule' REVIEW.md '# upstream rule'
  rebase_onto_main REVIEW.md '# upstream rule
# topic rule'
  implement "$MAIN"
  expect 'REVIEW.md conflict: a resolved rule-file conflict takes the full path' \
    '[.deterministic.tier.row,.deterministic.tier.fallback,.step,(.attrs | length)] | join(" ")' '4 false classify 0'
  has 'REVIEW.md conflict: the rationale names the rule file' "$(view .deterministic.tier.rationale)" 'rule-file conflicts resolved in REVIEW.md'

  setup tier-row4
  pass_to_ship_lag on_main 'upstream edits the PR line' app.txt "upstream
two
three
four
five
six
seven
eight
nine"
  rebase_onto_main app.txt "topic upstream
two
three
four
five
six
seven
eight
nine"
  implement "$MAIN"
  expect 'row 4: a resolved code conflict reruns classification, QA and review' \
    '[.deterministic.tier.row,.deterministic.tier.fallback,.step,(.attrs | length)] | join(" ")' '4 false classify 0'
  check 'row 4: nothing is carried' "$(carried)" ''
  has 'row 4: the rationale names the code conflict' "$(view .deterministic.tier.rationale)" app.txt

  setup tier-changed
  pass_to_ship_lag on_main 'unrelated upstream' unrelated.txt 'unrelated upstream'
  rebase_onto_main
  code_follow_up
  implement "$MAIN"
  expect 'row 4: a code range-diff change without conflict takes the full path' \
    '[.deterministic.tier.row,.step,(.deterministic.tier.paths.changed | join(","))] | join(" ")' '4 classify followup.js'

  setup tier-mixed
  printf '%s\n' 'topic notes' > "$R/notes.md"
  commit_all 'topic notes'
  pass_to_ship_lag on_main 'upstream notes and rules' notes.md 'upstream notes' REVIEW.md '# rules'
  rebase_onto_main notes.md 'upstream notes
topic notes'
  implement "$MAIN"
  expect 'mixed: a doc conflict with a clean upstream rule change is row 2' \
    '[.deterministic.tier.row,.step] | join(" ")' '2 classify'
  has 'mixed: the rationale names the rule file' "$(view .deterministic.tier.rationale)" REVIEW.md
  classify
  expect 'mixed: QA reruns the tests after the fresh classification' .step qa
  verdict "$HEAD"
  expect 'mixed: the overlap review follows the QA pass' .step review
  has 'mixed: the overlap review covers the resolved document' "$(view .spec)" notes.md

  setup tier-rewrite
  on_main 'first upstream' unrelated.txt one
  local first=$MAIN
  g rebase -q "$MAIN"
  implement "$MAIN"
  OLD=$HEAD
  classify; verdict "$HEAD"
  g checkout -q main
  g reset -q --hard "$BASE"
  g checkout -q "$TOPIC"
  on_main 'rewritten upstream' other.txt two
  verdict "$HEAD"
  expect 'rewritten upstream still requests a rebase' .step implement
  g rebase -q --onto "$MAIN" "$first"
  implement "$MAIN"
  expect 'indeterminate: rewritten upstream history falls back to the full path' \
    '[.deterministic.tier.row,.deterministic.tier.fallback,.step] | join(" ")' '4 true classify'
  check 'indeterminate: the fallback is logged to retro' "$(tier_event '[.detail.row,.detail.fallback] | join(" ")')" '4 true'

  setup tier-error
  (. "$FIX_SRC/bin/fm-workflow-precheck.sh" &&
    precheck_rebase_tier "$R/.git" "$T" "$BASE" 0000000000000000000000000000000000000000 "$BASE" "$(g rev-parse HEAD)") \
    > "$T/tier-error.json" || bad 'the rebase checker reports errors as data'
  check 'a checker error selects the full path' "$(jq -r '[.row,.gates,.fallback] | join(" ")' "$T/tier-error.json")" '4 full true'
  has 'a checker error is named in the rationale' "$(jq -r .rationale "$T/tier-error.json")" 'checker error'

  setup tier-legacy
  jq '.engine = 5' "$S" > "$S.engine" && mv "$S.engine" "$S"
  pass_to_ship_lag on_main 'unrelated upstream' unrelated.txt 'unrelated upstream'
  rebase_onto_main
  implement "$MAIN"
  expect 'an in-flight engine-5 run keeps the full post-rebase path' '[.step,(.deterministic.tier == null)] | join(" ")' 'classify true'

  setup tier-parallel fm/ parallel
  implement "$BASE"
  OLD=$HEAD
  classify
  judge_member review
  on_main 'upstream appends to a PR path' app.txt "$APP_LINES
ten-upstream"
  judge_member qa
  expect 'parallel: the join returns ship lag to the author' .step implement
  rebase_onto_main
  implement "$MAIN"
  expect 'parallel row 2: the classifier reruns first, without a fork' \
    '[.deterministic.tier.row,.step,(.fork == null)] | join(" ")' '2 classify true'
  classify
  expect 'parallel row 2: QA runs alone, without a fork' '[.step,(.fork == null)] | join(" ")' 'qa true'
  claim_member qa
  write_verdict "$HEAD" PASS
  record_member
  expect 'parallel row 2: only the overlap review follows, without a fork' '[.step,(.fork == null)] | join(" ")' 'review true'
  claim_member review
  write_verdict "$HEAD" PASS
  record_member
  expect 'parallel row 2: the overlap review pass reaches ship' .step ship
  mkdir -p "$T/tier-retro"
  cp -R "$T/data"/tier-* "$T/tier-retro/"
  has 'retro reports rebase tiers, including checker fallbacks and rises' "$("$FIX_SRC/bin/fm-retro" report --root "$T/tier-retro")" \
    'rebase tiers: row 1 14, row 2 9, row 3 3, full path 5 (checker fallback 2); classification rose 3'
}

# --- the merge ask: exact head, live target and hosted CI ---------------------
set_pr() { # <worker prefix>: select one PR of the shared repository
  WHO=$1 S="$T/data/$1/workflow.json" TOPIC="fm/$1-implementer"
  g checkout -q "$TOPIC"
}
deliver_pr() {
  set_pr "$1"
  implement "$BASE"
  classify; verdict "$HEAD"; verdict "$HEAD"; verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  expect "$1: delivery is authorized" .deliveryReady true
  OUT=$(next --outcome done)
}
merge_pr() { # <worker prefix>: the human merge, outside the workflow
  g checkout -q main
  g merge -q --no-ff -m "merge $1" "fm/$1-implementer"
  MAIN=$(g rev-parse HEAD)
}
# --- delivery-stage refresh: same run, attributed carry, clean syncs are free --
# A candidate waiting in delivery keeps its run when main advances. A
# history-preserving clean merge of the target into the judged head is row 1:
# every verdict carries to the new head, attributed to the head it was judged
# on; the isolated mandatory tests rerun on the exact new head and hosted CI
# must pass on it again. Clean syncs never spend the conflict rebase budget;
# a refresh that also changes the content inherits nothing.
carried_here() { # carried steps on $HEAD and the heads they were judged on
  jq -r --arg h "$HEAD" '[.history[] | select(.commit == $h and .carried != null) | "\(.step)@\(.carried.from)"] | join(" ")' "$S"
}
delivery_refresh() {
  local n judged
  pass_runner
  setup delivery-refresh
  declare_on_main '{"checks":{"test":["fixture-test"]},"shipChecks":{"test":["fixture-ship-test"]},"required":{"test":{"argv":["fixture-ship-test"]}}}'
  implement "$BASE"
  judged=$HEAD
  classify; verdict "$HEAD"; verdict "$HEAD"
  expect 'delivery refresh: the judge group passed and ship judges the head' .step ship
  verdict "$HEAD"
  for n in 1 2 3; do
    OUT=$(next --prepare-delivery)
    expect "delivery refresh $n: the candidate waits in delivery, authorized for its exact head" \
      '[.step,.deliveryReady,.deterministic.delivery.head] | map(tostring) | join(" ")' "deliver true $HEAD"
    on_main "unrelated upstream $n" "unrelated-$n.txt" "unrelated upstream $n"
    OUT=$(next --prepare-delivery)
    expect "delivery refresh $n: the target advance returns a clean sync in the same run, outside the rebase budget" \
      '[.status,.step,.deliveryReady,.deterministic.rebases,.deterministic.request.reason] | map(tostring) | join(" ")' 'running implement false 0 lagging'
    has "delivery refresh $n: the author may refresh the published branch by merging the exact target" "$(view .spec)" \
      'merge the exact target into it'
    g merge -q --no-ff -m "sync main $n into the delivered candidate" "$MAIN"
    implement "$MAIN"
    expect "delivery refresh $n: Git's clean merge of the target into the judged head is row 1 with proven tests" \
      '[.deterministic.tier.row,.deterministic.tier.tested,.deterministic.tier.rangeDiff.refresh] | map(tostring) | join(" ")' '1 true true'
    expect "delivery refresh $n: the same run records the new head and moves straight back to delivery" \
      '[.status,.step,.change.head] | join(" ")' "running deliver $HEAD"
    check "delivery refresh $n: every verdict carries to the new head, attributed to the head it was judged on" \
      "$(carried_here)" "classify@$judged qa@$judged review@$judged ship@$judged"
    check "delivery refresh $n: the mandatory test reran in isolation on the exact new head" \
      "$(jq -r '.deterministic.shipChecks | [.head, .results.test.status, (.results.test.argv | tojson)] | join(" ")' "$S")" \
      "$HEAD PASS [\"fixture-ship-test\"]"
  done
  check 'delivery refresh: three clean syncs leave the whole conflict rebase budget' \
    "$(jq -r '[.deterministic.rebases, .deterministic.maxRebases, ([.history[] | select(.step == "implement")] | length)] | join(" ")' "$S")" '0 3 4'
  OUT=$(next --prepare-delivery)
  expect 'delivery refresh: the refreshed head is authorized for delivery' '[.deliveryReady,.deterministic.delivery.head] | map(tostring) | join(" ")' "true $HEAD"
  OUT=$(next --outcome done)
  OUT=$(next --merge-ask --head "$HEAD" --ci pending)
  expect 'delivery refresh: hosted CI must pass again on the new head before a merge ask' .mergeAskReady false
  OUT=$(next --merge-ask --head "$HEAD" --ci passed)
  expect 'delivery refresh: CI passed on the refreshed head, so the ask is ready' .mergeAskReady true
  on_main 'unrelated upstream 4' unrelated-4.txt 'unrelated upstream 4'
  OUT=$(next --merge-ask --head "$HEAD" --ci passed)
  expect 'delivery refresh: a fourth advance still returns a clean sync; three syncs did not exhaust the budget' \
    '[.status,.step,.mergeAskReady,.deterministic.rebases,.deterministic.request.reason] | map(tostring) | join(" ")' 'running implement false 0 lagging'
  OLD=$HEAD
  g merge -q --no-ff -m 'sync main with an extra change' "$MAIN"
  printf '%s\n' 'not part of the judged change' > "$R/extra.txt"
  g add extra.txt
  g commit -q --amend --no-edit
  implement "$MAIN"
  expect 'delivery refresh: a merge that also changes the content takes the full path' \
    '[.deterministic.tier.row,.deterministic.tier.rangeDiff.refresh,.step] | map(tostring) | join(" ")' '4 false classify'
  check 'delivery refresh: changed content inherits no verdict' "$(carried_here)" ''
  no_runner
}

# --- engine-6 sync budget: only checker-confirmed conflicts count ----------
CONTRACT='{"checks":{"test":["fixture-test"]},"shipChecks":{"test":["fixture-ship-test"]},"required":{"test":{"argv":["fixture-ship-test"]}}}'
APP_RESOLVED='topic
two
three
four
five
six
seven
eight
nine'
conflict_on_main() { # <n>: main rewrites the line the change edits
  on_main "conflict $1" app.txt "conflict-$1
two
three
four
five
six
seven
eight
nine"
}
sync_budget() {
  local n
  pass_runner
  setup sync-incomplete
  declare_on_main "$CONTRACT"
  implement "$BASE"
  classify; verdict "$HEAD"; verdict "$HEAD"; verdict "$HEAD"
  on_main 'unrelated upstream' unrelated.txt 'unrelated upstream'
  OUT=$(next --prepare-delivery)
  expect 'incomplete: the delivery guard requests a clean sync' \
    '[.step,.deterministic.rebases,.deterministic.request.reason] | map(tostring) | join(" ")' 'implement 0 lagging'
  for n in 1 2 3; do
    implement "$MAIN"
    expect "incomplete $n: a head without the requested target is sent back outside the conflict budget" \
      '[.status,.step,.deterministic.rebases,.deterministic.incompleteSyncs,.deterministic.request.reason] | map(tostring) | join(" ")' \
      "running implement 0 $n incomplete"
  done
  has 'incomplete: the author is told the head lacked the requested target' "$(view .spec)" \
    'the reported head did not contain the requested target'
  implement "$MAIN"
  expect 'incomplete: a fourth head without the target escalates; no endless retry' \
    '[.status,.deterministic.rebases] | map(tostring) | join(" ")' 'escalated 0'
  has 'incomplete: the escalation names the separate bound' "$(jq -r .escalation.reason "$S")" \
    'Sync not completed: 3 reported heads lacked the requested target'

  setup sync-cap
  declare_on_main "$CONTRACT"
  implement "$BASE"
  for n in 1 2 3; do
    classify; verdict "$HEAD"
    conflict_on_main "$n"
    verdict "$HEAD"
    expect "sync cap: checker-confirmed conflict $n is handed back and counted" \
      '[.step,.deterministic.rebases,.deterministic.request.reason,.deterministic.request.counted] | map(tostring) | join(" ")' \
      "implement $n conflict true"
    rebase_onto_main app.txt "$APP_RESOLVED"
    implement "$MAIN"
  done
  classify; verdict "$HEAD"; verdict "$HEAD"; verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  expect 'sync cap: the head reaches delivery with the budget spent' \
    '[.step,.deliveryReady,.deterministic.rebases] | map(tostring) | join(" ")' 'deliver true 3'
  on_main 'clean upstream in delivery' clean-1.txt 'clean upstream in delivery'
  OUT=$(next --prepare-delivery)
  expect 'sync cap: in delivery at 3/3 a conflict-free sync is still requested, uncounted' \
    '[.status,.step,.deliveryReady,.deterministic.rebases,.deterministic.request.reason,.deterministic.request.counted] | map(tostring) | join(" ")' \
    'running implement false 3 lagging false'
  lacks 'sync cap: no cap disclosure replaces the delivery sync' "$(view .spec)" 'Rebase limit reached'
  g merge -q --no-ff -m 'sync main in delivery at the cap' "$MAIN"
  implement "$MAIN"
  expect 'sync cap: the clean refresh at 3/3 returns to delivery in the same run' \
    '[.deterministic.tier.row,.status,.step] | map(tostring) | join(" ")' '1 running deliver'
  OUT=$(next --prepare-delivery)
  OUT=$(next --outcome done)
  OUT=$(next --merge-ask --head "$HEAD" --ci passed)
  expect 'sync cap: the refreshed head can be asked' .mergeAskReady true
  on_main 'clean upstream at the merge ask' clean-2.txt 'clean upstream at the merge ask'
  OUT=$(next --merge-ask --head "$HEAD" --ci passed)
  expect 'sync cap: at the merge ask at 3/3 a conflict-free sync is still requested, uncounted' \
    '[.status,.step,.mergeAskReady,.deterministic.rebases,.deterministic.request.reason,.deterministic.request.counted] | map(tostring) | join(" ")' \
    'running implement false 3 lagging false'
  g merge -q --no-ff -m 'sync main at the merge ask at the cap' "$MAIN"
  implement "$MAIN"
  expect 'sync cap: the merge-ask refresh at 3/3 returns to delivery in the same run' \
    '[.deterministic.tier.row,.status,.step] | map(tostring) | join(" ")' '1 running deliver'
  OUT=$(next --prepare-delivery)
  OUT=$(next --outcome done)
  OUT=$(next --merge-ask --head "$HEAD" --ci passed)
  expect 'sync cap: hosted CI passed on the new head, so the ask is ready again' .mergeAskReady true
  conflict_on_main 4
  OUT=$(next --merge-ask --head "$HEAD" --ci passed)
  expect 'sync cap: a fourth actual conflict escalates at the merge ask' \
    '[.status,.mergeAskReady,.deterministic.rebases] | map(tostring) | join(" ")' 'escalated false 3'
  no_runner
}

# A required security verdict already recorded on the judged head carries
# with its source-head provenance; without one, the new head gets a fresh
# formal security verdict. Receipts and hosted CI are never copied.
security_refresh() {
  local judged
  pass_runner
  setup security-refresh
  declare_on_main "$CONTRACT"
  implement "$BASE"
  judged=$HEAD
  classify required
  verdict "$HEAD"; verdict "$HEAD"
  expect 'security refresh: the required security judge follows review' .step security
  verdict "$HEAD"; verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  OUT=$(next --outcome done)
  OUT=$(next --merge-ask --head "$HEAD" --ci passed)
  expect 'security refresh: CI passed on the judged head' .mergeAskReady true
  on_main 'unrelated upstream' unrelated.txt 'unrelated upstream'
  OUT=$(next --merge-ask --head "$HEAD" --ci passed)
  expect 'security refresh: the merge ask returns a clean sync' \
    '[.status,.step,.deterministic.rebases,.deterministic.request.reason] | map(tostring) | join(" ")' 'running implement 0 lagging'
  g merge -q --no-ff -m 'sync main' "$MAIN"
  implement "$MAIN"
  expect 'security refresh: unchanged content is row 1 straight back to delivery' \
    '[.deterministic.tier.row,.status,.step] | map(tostring) | join(" ")' '1 running deliver'
  check 'security refresh: the recorded security verdict carries with its source head' \
    "$(carried_here)" "classify@$judged qa@$judged review@$judged security@$judged ship@$judged"
  check 'security refresh: the carried security verdict keeps its judged base and row' \
    "$(jq -r --arg h "$HEAD" '[.history[] | select(.commit == $h and .step == "security")][0].carried | [.row, .record, .fromBase] | map(tostring) | join(" ")' "$S")" \
    "1 rebase/unchanged $BASE"
  check 'security refresh: no merge ask or delivery is copied to the new head' \
    "$(jq -c '[.deterministic.mergeAsk, .deterministic.delivery]' "$S")" '[null,null]'
  check 'security refresh: the ship receipt is a fresh runner receipt on the new head' \
    "$(jq -r '.deterministic.shipChecks.head' "$S")" "$HEAD"
  OUT=$(next --prepare-delivery)
  OUT=$(next --outcome done)
  OUT=$(next --merge-ask --head "$HEAD" --ci pending)
  expect 'security refresh: hosted CI must pass again on the new head' .mergeAskReady false

  setup security-none
  declare_on_main "$CONTRACT"
  implement "$BASE"
  OLD=$HEAD
  classify required
  write_verdict "$HEAD" FAIL '[{"id":"QA-1","severity":"IMPORTANT","what":"fixture finding","where":"app.txt:1"}]'
  record
  expect 'security none: the judged head never passed QA or security' .step implement
  on_main 'unrelated upstream' unrelated.txt 'unrelated upstream'
  g merge -q --no-ff -m 'sync main' "$MAIN"
  implement "$MAIN"
  expect 'security none: without a complete verdict set the refresh takes the full path' \
    '[.deterministic.tier.row,(.deterministic.tier.rationale | test("no complete set of passing verdicts")),.step] | map(tostring) | join(" ")' \
    '4 true classify'
  check 'security none: nothing is carried' "$(carried_here)" ''
  classify required
  verdict "$HEAD"; verdict "$HEAD"
  expect 'security none: a fresh formal security verdict is required on the new head' \
    '[.step,.change.head] | join(" ")' "security $HEAD"
  verdict "$HEAD"
  expect 'security none: only the fresh security pass reaches ship' .step ship

  # QA-19: QA and review pass but the required security judge FAILs on the
  # judged head; a clean merge sync follows. Only the security clause of the
  # carry gate decides: nothing carries, and delivery and the merge ask stay
  # unavailable until a recorded security pass on the new head.
  setup security-fail
  declare_on_main "$CONTRACT"
  implement "$BASE"
  classify required
  verdict "$HEAD"; verdict "$HEAD"
  expect 'security fail: QA and review passed, the required security judge follows' .step security
  write_verdict "$HEAD" FAIL '[{"id":"SEC-1","severity":"IMPORTANT","what":"fixture finding","where":"app.txt:1"}]'
  record
  expect 'security fail: the security finding returns to the author' .step implement
  on_main 'unrelated upstream' unrelated.txt 'unrelated upstream'
  g merge -q --no-ff -m 'sync main' "$MAIN"
  implement "$MAIN"
  expect 'security fail: a failed required security verdict blocks the carry' \
    '[.deterministic.tier.row,(.deterministic.tier.rationale | test("no complete set of passing verdicts")),.step] | map(tostring) | join(" ")' \
    '4 true classify'
  check 'security fail: nothing is carried' "$(carried_here)" ''
  classify required
  verdict "$HEAD"; verdict "$HEAD"
  expect 'security fail: the new head waits for its own security verdict' '[.step,.deliveryReady] | map(tostring) | join(" ")' 'security false'
  expect_refused 'security fail: delivery is not prepared without a recorded security pass' 1 \
    'requires the active delivery step' next --prepare-delivery
  expect_refused 'security fail: no merge ask without a recorded security pass' 1 \
    'merge ask requires a delivered workflow' next --merge-ask --head "$HEAD" --ci passed
  verdict "$HEAD"
  expect 'security fail: the recorded security pass reaches ship' .step ship
  verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  expect 'security fail: delivery is ready only after the recorded security pass' \
    '[.deliveryReady,.deterministic.delivery.head] | map(tostring) | join(" ")' "true $HEAD"
  OUT=$(next --outcome done)
  OUT=$(next --merge-ask --head "$HEAD" --ci passed)
  expect 'security fail: the merge ask is ready only after the recorded security pass' .mergeAskReady true
  no_runner
}

# T7REF-1: a target rolled back behind the judged base is still contained in
# the head, but the PR range against it was never judged: neither the delivery
# guard nor the merge ask restamps readiness against it; both escalate.
target_rewind() {
  local prior at
  for at in delivery merge-ask; do
    setup "rewind-$at"
    prior=$BASE
    on_main 'upstream before the change' upstream-1.txt 'upstream one'
    g rebase -q "$MAIN"
    implement "$MAIN"
    classify; verdict "$HEAD"; verdict "$HEAD"; verdict "$HEAD"
    OUT=$(next --prepare-delivery)
    expect "rewind $at: the head is authorized against its judged base" \
      '[.step,.deliveryReady,.deterministic.delivery.base] | map(tostring) | join(" ")' "deliver true $MAIN"
    if [ "$at" = merge-ask ]; then
      OUT=$(next --outcome done)
      OUT=$(next --merge-ask --head "$HEAD" --ci passed)
      expect 'rewind merge-ask: the ask is ready against the judged base' .mergeAskReady true
      g update-ref refs/heads/main "$prior"
      OUT=$(next --merge-ask --head "$HEAD" --ci passed)
      expect 'rewind merge-ask: a target rolled back behind the judged base withholds the ask and escalates' \
        '[.status,.mergeAskReady,.deterministic.mergeAsk.reason,.deterministic.delivery] | map(tostring) | join(" ")' \
        'escalated false target-rewound null'
    else
      g update-ref refs/heads/main "$prior"
      OUT=$(next --prepare-delivery)
      expect 'rewind delivery: the delivery guard does not restamp against a rolled-back target' \
        '[.status,.deliveryReady,.deterministic.delivery] | map(tostring) | join(" ")' 'escalated false null'
    fi
    has "rewind $at: the escalation names the target and the judged base" "$(jq -r .escalation.reason "$S")" \
      "rewound: $prior is contained in head $HEAD but is not its judged base $MAIN"
  done
}

merge_asks() {
  local who pc_tip
  R="$T/prs-repo"
  mkdir -p "$R"
  g init -q -b main
  printf '%s\n' shared-one shared-two > "$R/shared.txt"
  mkdir -p "$R/.firstmate"
  printf '%s\n' '{"checks":{"test":["fixture-test"]},"shipChecks":{"test":["fixture-ship-test"]}}' > "$R/.firstmate/precheck.json"
  commit_all base
  BASE=$(g rev-parse HEAD)
  for who in pa pb pc; do
    g checkout -q -b "fm/$who-implementer" main
    case $who in
      pa) printf '%s\n' A shared-two > "$R/shared.txt" ;;
      pb) printf '%s\n' b > "$R/b.txt" ;;
      pc) printf '%s\n' C shared-two > "$R/shared.txt" ;;
    esac
    commit_all "$who"
    "$W" next "$WF" "$T/data/$who/workflow.json" --task "pr $who" --repo "$R" --base-ref refs/heads/main >/dev/null
  done
  for who in pa pb pc; do deliver_pr "$who"; done

  set_pr pb
  OUT=$(next --merge-ask --head "$(g rev-parse HEAD)" --ci passed)
  expect 'any ready PR may be proposed first; there is no merge order' .mergeAskReady true
  merge_pr pb
  cp "$T/data/pc/workflow.json" "$T/pc-before.json"
  pc_tip=$(g rev-parse fm/pc-implementer)
  set_pr pa
  OLD=$(g rev-parse HEAD)
  OUT=$(next --merge-ask --head "$OLD" --ci passed)
  expect 'a stale proposal is withheld and returned to its own author' \
    '[.mergeAskReady,.status,.step,.deterministic.request.reason,.assignment.worker,.assignment.next] | join(" ")' \
    'false running implement lagging pa-implementer send'
  check 'the merge preview never moves the proposed branch' "$(g rev-parse fm/pa-implementer)" "$OLD"
  check 'refresh is lazy: an unproposed PR state is untouched' "$(cmp -s "$T/pc-before.json" "$T/data/pc/workflow.json" && echo same)" same
  check 'refresh is lazy: an unproposed PR branch is untouched' "$(g rev-parse fm/pc-implementer)" "$pc_tip"
  check 'the stale merge ask is logged to retro' \
    "$(jq -s -r '[.[] | select(.event == "merge-ask")] | last | [.detail.ready,.detail.reason] | join(" ")' "$T/data/pa/retro.jsonl")" 'false stale'
  g rebase -q "$MAIN"
  implement "$MAIN"
  expect 'a clean refresh without overlap reruns QA on the exact head' \
    '[.deterministic.tier.row,.step] | join(" ")' '1 qa'
  check 'the refresh never carries QA or ship' "$(carried)" 'classify review'
  verdict "$HEAD"; verdict "$HEAD"
  OUT=$(next --prepare-delivery)
  expect 'the refreshed head is authorized for its own branch' .deliveryReady true
  OUT=$(next --outcome done)
  OUT=$(next --merge-ask --head "$HEAD" --ci pending)
  expect 'the refreshed head waits for hosted CI before any ask' .mergeAskReady false
  OUT=$(next --merge-ask --head "$HEAD" --ci passed)
  expect 'the refreshed head with passing CI is proposed' .mergeAskReady true
  merge_pr pa
  set_pr pc
  OUT=$(next --merge-ask --head "$pc_tip" --ci passed)
  expect 'a conflicting stale proposal goes back to the same author' \
    '[.mergeAskReady,.step,.deterministic.request.reason,.assignment.worker] | join(" ")' 'false implement conflict pc-implementer'
  check 'the merge-ask conflict is logged to retro' \
    "$(jq -s -r '[.[] | select(.event == "merge-conflict")] | length' "$T/data/pc/retro.jsonl")" 1
  WHO=''

  setup merge-ask-gates
  implement "$BASE"
  classify; verdict "$HEAD"; verdict "$HEAD"; verdict "$HEAD"
  expect_refused 'a merge ask before delivery is refused' 1 'merge ask requires a delivered workflow' \
    next --merge-ask --head "$HEAD" --ci passed
  OUT=$(next --prepare-delivery)
  OUT=$(next --outcome done)
  expect_refused 'a merge ask for another head is refused' 1 'is not the delivered head' \
    next --merge-ask --head "$BASE" --ci passed
  expect_refused 'a merge ask needs a known CI observation' 2 'Usage:' next --merge-ask --head "$HEAD" --ci maybe
  OUT=$(next --merge-ask --head "$HEAD" --ci failed)
  expect 'a hosted CI failure returns to the implementer' \
    '[.status,.step,.mergeAskReady,.loops["review-fix"].used] | join(" ")' 'running implement false 1'
  has 'the implementer receives the CI finding' "$(view .spec)" 'CI-1'
  no_runner
}

# --- mandatory check identity: exact argv, head and platform, never the name --
# Two checks share the name test: a fast and a full command; only the full one
# is mandatory. Mandatory evidence is only what the engine captured from the
# operator's isolated runner on the exact head: a record a worker wrote, even of
# a command that really ran, never satisfies it. The canned runner and the
# worker's receipt commands only echo.
FAST='["sh","-c","echo fast suite"]' FULL='["sh","-c","echo full suite"]'
ship_runner() { # <ship receipt json>: the canned isolated runner's answer
  local runner="$HOME/.local/libexec/firstmate-precheck-vz"
  mkdir -p "${runner%/*}"
  printf '%s\n' '#!/bin/sh' 'cat >/dev/null' "printf '%s\\n' '$1'" > "$runner"
  chmod +x "$runner"
}
run_receipt() { # <checkout> <check name> <argv...>
  local dir=$1 name=$2
  shift 2
  "$W" receipt "$S" --check "$name" -C "$dir" -- "$@"
}
identity_to_ship() { # <name> <required test entry json> <ship runner json> <QA command>
  setup "$1"
  declare_on_main "{\"checks\":{\"test\":$FAST},\"shipChecks\":{\"test\":$FULL},\"required\":{\"test\":$2}}"
  ship_runner "$3"
  implement "$BASE"
  classify
  "$4"
  verdict "$HEAD"
  verdict "$HEAD"
  expect "$1: QA and review pass on the exact head, ship judges it" .step ship
}
full_on_head() { run_receipt "$R" test sh -c 'echo full suite' >/dev/null || bad 'receipt: the full command ran'; }
fast_on_head() { run_receipt "$R" test sh -c 'echo fast suite' >/dev/null || bad 'receipt: the fast command ran'; }
receipts() { jq -sr --arg h "$HEAD" "$1" "$S.receipts.jsonl"; }
check_identity() {
  identity_to_ship identity-fast-only "{\"argv\":$FULL}" '{}' fast_on_head
  verdict "$HEAD"
  check 'identity, only fast ran: the mandatory full command is BLOCKED at ship' "$(ship_outcome)" 'escalated ship:blocked'
  has 'identity, only fast ran: the block names the exact full argv' "$(view .spec)" \
    "no isolated exact-head receipt of the mandatory command: test $FULL"

  identity_to_ship identity-full-head "{\"argv\":$FULL}" '{"test":"PASS"}' true
  check 'identity, full ran on the exact commit: the isolated receipt binds the full argv to this head' \
    "$(jq -r '.deterministic.shipChecks | [.head, .results.test.status, (.results.test.argv | tojson)] | join(" ")' "$S")" "$HEAD PASS $FULL"
  verdict "$HEAD"
  check 'identity, full ran on the exact commit: ship PASS stands' "$(ship_outcome) $(view .step)" 'running ship:pass deliver'
  OUT=$(next --prepare-delivery)
  expect 'identity, full ran on the exact commit: the exact head is prepared' .deliveryReady true

  identity_to_ship identity-full-other-commit "{\"argv\":$FULL}" '{"test":"PASS"}' true
  local judged=$HEAD
  write_verdict "$HEAD" FAIL '[{"id":"SHIP-1","severity":"BLOCKER","what":"fixture change request","where":"app.txt"}]'
  record
  ship_runner '{}'
  printf '%s\n' 'after the passing full run' > "$R/followup.txt"
  commit_all 'follow-up after the full run'
  implement "$BASE"
  classify; verdict "$HEAD"; verdict "$HEAD"
  check 'identity, full ran on another commit: the full command passed in isolation on the earlier head only' \
    "$(jq -r --arg j "$judged" '[.history[] | select(.step == "ship" and .commit == $j) | .outcome] | join(",")' "$S") $(view .deterministic.shipChecks.results.test.status)" 'fail NOT_RUN'
  verdict "$HEAD"
  check 'identity, full ran on another commit: BLOCKED' "$(ship_outcome)" 'escalated ship:blocked'
  check 'identity, a receipt of the full argv on another head proves nothing for this head' \
    "$( (. "$FIX_SRC/bin/fm-workflow-precheck.sh" && jq -nr --arg h "$HEAD" --arg o "$judged" --argjson full "$FULL" "$PRECHECK_JQ_COVERAGE"'
        mandatory_coverage({checks:{test:{argv:$full}}};
          receipt_runs([{mode:"ship", head:$o, results:{test:{status:"PASS", argv:$full}}}]; $h)) | map(.status) | join(",")') )" \
    pending

  identity_to_ship identity-other-platform "{\"argv\":$FULL,\"platform\":\"fixture-elsewhere\"}" '{"platform":"linux-arm64","test":"PASS"}' true
  verdict "$HEAD"
  check 'identity, platform-bound check ran on another platform: BLOCKED' "$(ship_outcome)" 'escalated ship:blocked'
  has 'identity, platform-bound check ran on another platform: the block names the required platform' "$(view .spec)" \
    "test $FULL on platform fixture-elsewhere"

  # IDREV-3: a declared contract with one malformed entry (e2e is no known check) is not
  # "no contract": the well-formed test entry's full receipt passes, yet ship is BLOCKED.
  setup identity-invalid-contract
  declare_on_main "{\"checks\":{\"test\":$FAST},\"shipChecks\":{\"test\":$FULL},\"required\":{\"test\":{\"argv\":$FULL},\"e2e\":{\"argv\":[\"sh\",\"-c\",\"echo e2e suite\"]}}}"
  ship_runner '{"test":"PASS"}'
  implement "$BASE"
  classify; verdict "$HEAD"; verdict "$HEAD"
  expect 'invalid contract: ship judges the exact head with a passing full receipt' \
    '[.step,.deterministic.shipChecks.results.test.status] | join(" ")' 'ship PASS'
  has 'invalid contract: ship is told the declaration blocks it' "$(view .spec)" \
    'mandatory-check declaration (.firstmate/precheck.json required) is invalid; a ship PASS is recorded BLOCKED'
  verdict "$HEAD"
  check 'invalid contract: a ship PASS is recorded BLOCKED' "$(ship_outcome)" 'escalated ship:blocked'
  check 'invalid contract: nothing is authorized for delivery' "$(jq -r '.deterministic.delivery' "$S")" null
  has 'invalid contract: the block names the declaration error' "$(view .spec)" \
    'ship PASS recorded BLOCKED: the trusted base mandatory-check declaration (.firstmate/precheck.json required) is invalid'

  # QA-15: a trusted-base precheck.json that is not valid JSON (a trailing comma) is not
  # "no contract" either: no isolated check runs, and a ship PASS is BLOCKED.
  setup identity-unreadable-contract
  declare_on_main "{\"shipChecks\":{\"test\":$FULL},\"required\":{\"test\":{\"argv\":$FULL}},}"
  ship_runner '{"test":"PASS"}'
  implement "$BASE"
  classify; verdict "$HEAD"; verdict "$HEAD"
  expect 'unreadable contract: the trusted base declaration cannot be read, so no isolated check runs' \
    '[.step,.deterministic.shipChecks.results.test.status,.deterministic.required.invalid] | map(tostring) | join(" ")' 'ship NOT_RUN true'
  verdict "$HEAD"
  check 'unreadable contract: a ship PASS is recorded BLOCKED' "$(ship_outcome)" 'escalated ship:blocked'
  check 'unreadable contract: nothing is authorized for delivery' "$(jq -r '.deterministic.delivery' "$S")" null
  has 'unreadable contract: the block names the declaration error' "$(view .spec)" \
    'ship PASS recorded BLOCKED: the trusted base mandatory-check declaration (.firstmate/precheck.json required) is invalid'

  # T7REF-2: a present trusted-base precheck.json holding no JSON value (empty or
  # whitespace only) or more than one is a declaration error with a structured
  # reason, never an empty result: the last judge of the parallel group still
  # joins it to ship, and a ship PASS is recorded BLOCKED.
  local label decl count
  for label in empty blank two-values; do
    case $label in
      empty) decl='' count=0 ;;
      blank) decl='   ' count=0 ;;
      two-values) decl='{} {}' count=2 ;;
    esac
    setup "identity-$label-contract" fm/ parallel
    declare_on_main "$decl"
    implement "$BASE"
    classify; verdict "$HEAD"; verdict "$HEAD"
    expect "$label contract: the last group judge still joins the group to ship" \
      '[.status,.step,.deterministic.required.invalid] | map(tostring) | join(" ")' 'running ship true'
    has "$label contract: the declaration error names the value count" "$(jq -r .deterministic.required.reason "$S")" \
      "is invalid: the file holds $count JSON values, not exactly one"
    verdict "$HEAD"
    check "$label contract: a ship PASS is recorded BLOCKED" "$(ship_outcome)" 'escalated ship:blocked'
    check "$label contract: nothing is authorized for delivery" "$(jq -r '.deterministic.delivery' "$S")" null
  done

  # Untrusted evidence: the worker really runs the full argv, and also writes a
  # record in the receipt shape claiming the required platform. Neither is the runner's.
  identity_to_ship identity-worker-evidence "{\"argv\":$FULL,\"platform\":\"fixture-elsewhere\"}" '{}' full_on_head
  jq -nc --arg h "$HEAD" --argjson full "$FULL" \
    '{mode:"qa", base:null, head:$h, platform:"fixture-elsewhere", at:0,
      results:{test:{status:"PASS", argv:$full, exit:0, outputDigest:"sha256:0000000000000000000000000000000000000000000000000000000000000000"}}}' \
    >> "$S.receipts.jsonl"
  OUT=$(next)
  has 'untrusted evidence: ship sees worker records as supporting evidence only' "$(view .spec)" \
    'Worker-recorded QA receipts on this head (fm-workflow receipt; supporting evidence, never mandatory coverage):'
  check 'untrusted evidence: an executed worker record and a forged one both claim the required argv on this head' \
    "$(receipts '[.[] | select(.head == $h) | .results.test | "\(.status) \(.argv | tojson)"] | join(",")')" \
    "PASS $FULL,PASS $FULL"
  verdict "$HEAD"
  check 'untrusted evidence: worker records never satisfy a mandatory check; the ship PASS is BLOCKED' "$(ship_outcome)" 'escalated ship:blocked'

  setup identity-receipt-refusals
  implement "$BASE"
  run_receipt "$R" test sh -c 'echo full suite' >/dev/null || bad 'receipt: the full command ran'
  check 'receipt: the record binds argv, head, exit code and platform' \
    "$(receipts '.[0] | [.mode,(.head == $h),(.results.test.argv | tojson),.results.test.exit,(.platform | length > 0)] | map(tostring) | join(" ")')" \
    "qa true $FULL 0 true"
  check 'receipt: the digest is of the output the command printed' \
    "$(receipts '.[0].results.test.outputDigest')" "sha256:$(printf 'full suite\n' | shasum -a 256 | cut -d' ' -f1)"
  local rc=0
  run_receipt "$R" test sh -c 'echo failing suite; exit 3' >/dev/null || rc=$?
  check 'receipt: a failing command keeps its exit code and is recorded FAIL' \
    "$rc $(receipts '.[1].results.test | "\(.status) \(.exit)"')" '3 FAIL 3'
  printf '%s\n' dirty > "$R/untracked.txt"
  expect_refused 'receipt: a dirty checkout records nothing' 1 'not clean' run_receipt "$R" test sh -c 'echo full suite'
  check 'receipt: the refused run added no record' "$(receipts 'length')" 2
  rm -f "$R/untracked.txt"
  no_runner
}

if [ "${1:-}" = check-identity ]; then check_identity; finish; fi

if [ "${1:-}" = rebase-tiers ]; then rebase_tiers; delivery_refresh; sync_budget; security_refresh; target_rewind; merge_asks; finish; fi
if [ "${1:-}" = delivery-refresh ]; then delivery_refresh; sync_budget; security_refresh; target_rewind; finish; fi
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
  expect "$mode: deterministic state has its own engine marker" .engine 6
  if [ "$mode" = serial ]; then
    jq '.engine=3' "$S" > "${S%/*}/legacy.json"
    if msg=$("$W" next "$WF" "${S%/*}/legacy.json" 2>&1); then
      bad 'legacy engine identity is refused for deterministic state'
    else
      has 'legacy engine identity is refused for deterministic state' "$msg" 'repository-bound state requires engine 5 or 6'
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
expect 'ship base lag requests a clean sync, outside the rebase budget, instead of launching ship' \
  '[.step,.deterministic.rebases,.deterministic.request.reason] | join(" ")' 'implement 0 lagging'
if next --outcome 'done' >/dev/null 2>&1; then bad 'direct delivery cannot bypass rebase'; else ok 'direct delivery cannot bypass rebase'; fi
g rebase -q "$MAIN"
code_follow_up
implement "$MAIN"
expect 'a rebased head whose patch series changed goes back to classify' \
  '[.step,.deterministic.tier.row,.deterministic.tier.fallback] | join(" ")' 'classify 4 false'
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
has 'direct ship is explicit about the exact-identity QA receipt fallback' "$(view .spec)" \
  'accept only an executed QA receipt (recorded by fm-workflow receipt) whose argv, head and required platform match exactly'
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
expect 'final publication guard detects an advance after ship passes' '[.step,.deterministic.rebases,.deliveryReady] | join(" ")' 'implement 0 false'
g rebase -q "$MAIN"
implement "$MAIN"
expect 'untested row 1 after the publication guard reruns QA on the exact head' \
  '[.deterministic.tier.row,.step,.deliveryReady] | join(" ")' '1 qa false'
verdict "$HEAD"
expect 'the carried review is skipped after the fresh QA pass' .step ship
verdict "$HEAD"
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
code_follow_up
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
rebase_tiers
delivery_refresh
sync_budget
security_refresh
target_rewind
merge_asks
check_identity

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

# Engine 6 spends the rebase budget only on checker-confirmed conflicts handed
# back to the author. clean: four clean syncs at ship, none counted. conflict:
# three conflict rebases spend it and a fourth conflict escalates. mixed: after
# three conflict rebases a clean lag is still synced at 3/3. legacy: an
# engine-5 run in flight keeps one shared budget and its cap disclosure.
APP_TOPIC='topic
two
three
four
five
six
seven
eight
nine'
for cap in clean conflict mixed legacy; do
  setup "cap-$cap"
  if [ "$cap" = legacy ]; then jq '.engine = 5' "$S" > "$S.engine" && mv "$S.engine" "$S"; fi
  printf '%s\n' '{"checks":{"lint":["untrusted-lint"]}}' > "$R/.firstmate/precheck.json"
  commit_all 'candidate tries to change check declaration'
  implement "$BASE"
  for n in 1 2 3 4; do
    classify; verdict "$HEAD"
    if [ "$cap" = clean ] || [ "$cap" = legacy ] || { [ "$cap" = mixed ] && [ "$n" -eq 4 ]; }; then
      advance_main "main update $n"
    else
      on_main "conflict $n" app.txt "conflict-$n
two
three
four
five
six
seven
eight
nine"
    fi
    verdict "$HEAD"
    if [ "$cap" = clean ] && [ "$n" -eq 4 ]; then
      expect 'cap-clean: a fourth clean sync is still requested; clean syncs never spend the rebase budget' \
        '[.status,.step,.deterministic.rebases,.deterministic.request.reason] | join(" ")' 'running implement 0 lagging'
    elif [ "$cap" = mixed ] && [ "$n" -eq 4 ]; then
      expect 'cap-mixed: at 3/3 a conflict-free sync is still requested, uncounted' \
        '[.status,.step,.deterministic.rebases,.deterministic.request.reason,.deterministic.request.counted] | map(tostring) | join(" ")' \
        'running implement 3 lagging false'
      lacks 'cap-mixed: no cap disclosure replaces the sync' "$(view .spec)" 'Rebase limit reached'
      g rebase -q "$MAIN"
      implement "$MAIN"
      expect 'cap-mixed: the synced head continues in the same run' '[.status,.step] | join(" ")' 'running classify'
    elif [ "$n" -lt 4 ]; then
      if [ "$cap" = clean ]; then
        expect "cap-$cap: ship sends clean sync $n to the author without spending the budget" \
          '[.step,.deterministic.rebases,.deterministic.request.reason] | join(" ")' 'implement 0 lagging'
        g rebase -q "$MAIN"
      elif [ "$cap" = legacy ]; then
        expect "cap-$cap: an engine-5 clean rebase $n spends the shared budget" \
          '[.step,.deterministic.rebases,.deterministic.request.reason] | join(" ")' "implement $n lagging"
        g rebase -q "$MAIN"
      else
        expect "cap-$cap: ship sends conflict rebase $n to the author, counted" \
          '[.step,.deterministic.rebases,.deterministic.request.reason] | join(" ")' "implement $n conflict"
        rebase_onto_main app.txt "$APP_TOPIC"
      fi
      implement "$MAIN"
      expect "cap-$cap: trusted-base FAIL and NOT_RUN do not stop the workflow" \
        '[.step,.deterministic.checks.results.lint.status,.deterministic.checks.results.typecheck.status,.deterministic.checks.results.test.status] | join(" ")' \
        'classify FAIL PASS NOT_RUN'
      if [ "$cap" = clean ]; then
        expect "cap-$cap: an isolated fast-check FAIL keeps a row-1 rebase on the full path" \
          '[.deterministic.tier.row,(.deterministic.tier.rationale | test("fast check"))] | join(" ")' '4 true'
      elif [ "$cap" != legacy ]; then
        expect "cap-$cap: a resolved code conflict takes the full path" '.deterministic.tier.row' 4
      fi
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
    has 'retro distinguishes counterfactual and prevented rounds' "$retro" 'counterfactual saved rounds: 7; actual prevented rounds: 3'
  elif [ "$cap" = legacy ]; then
    expect 'engine 5: at the shared cap a clean branch reaches ship without a fourth rebase' '[.step,.deterministic.rebases] | join(" ")' 'ship 3'
    has 'ship handoff reports observed failures without requiring a host retry' "$(view .spec)" 'lint: FAIL'
    verdict "$HEAD"
    OUT=$(next --prepare-delivery)
    expect 'clean merge preview at the cap authorizes this exact head' .deliveryReady true
    has 'delivery requires including the cap disclosure in the PR body' "$(view .spec)" 'Rebase limit reached'
  fi
done
finish
