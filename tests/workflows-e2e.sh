#!/usr/bin/env bash
# workflows-e2e.sh - drive the engine through the real FirstMate brief,
# spawn and inbox send path on a private tmux server and project. A fake omp
# records first input and stays alive; scripted reports drive the outcomes.
# worker reports (result blocks for the implementer, risk blocks for the classifier,
# verdict blocks for QA, review and ship; --outcome done for the
# planner and deliver) are fed back to the engine, so BOTH workflows are driven end to
# end: implement -> classify -> {qa FAIL || review PASS} -> implement -> classify -> {qa PASS || review FAIL} ->
# implement -> classify -> {qa PASS || review PASS} -> ship -> deliver,
# and plan -> implement -> classify -> {qa || review} -> ship -> deliver. Each {...} is the engine's
# same-head judge group: every member is claimed under its own round (dispatched one after another, in group order).
# The ship setup fixture also runs a first fix at its carried tester commit.
#
# Per launched worker this asserts: the role handoff is bin/fm-role-handoff's, verbatim,
# for the role the step binds; the role's autoloadSkills paths and no other skill path;
# the COMPLETE `next ... --spec` output arrives unchanged, its first line being the
# `Workflow step: <workflow> v<version>, step <step>, run #<n>` header built from the
# state file. The feedback block is EXACTLY the list the definition hands
# that step (the joined packet of the judge group straight to the implementer: QA's failure,
# then the reviewer's blocking list, each item with its qualified id and source, which the
# implementer must reproduce before accepting it; a judge's own open findings back to it),
# or absent when the step has none.
# The brief also carries the change/risk/plan inputs.
#
# What this proves: the briefs a real spawn delivers carry the right role handoff and
# exactly the feedback of the engine's routing, in the order the definition says, and
# the engine's whole spec survives the official brief and spawn path. It uses a FAKE
# omp, so it cannot prove that a model reads or applies any of it
# (tests/workflows-live.sh), that a real Captain pastes the spec whole
# (tests/captain-live.sh), or that the Captain chose the right workflow.
#
# ISOLATED LAB (tests/e2e-lib/lab.sh has the full list): safe on a machine with a live
# fleet, also when started from inside a fleet tmux pane or treehouse worktree. A private
# tmux server, a throwaway HOME / FM_HOME / TMPDIR / project (its treehouse pool lives in
# the project), `env -i` for every official script (no inherited TMUX or FM_*), recording
# shims for tmux and treehouse and deny-and-record shims for the fleet tools. The run ends
# with lab_guard's assertions over that record (every call was on the lab) and proves the
# lab is gone. Tear-down is idempotent and also called explicitly, so it holds under a
# harness that does not fire EXIT traps.
#
# SKIPs (never PASS) without tmux, treehouse, jq, or an official FirstMate checkout at
# $FIRSTMATE_ROOT (default ~/Developer/tools/firstmate). The negative controls
# in tests/e2e-lib/broken-firstmate.sh corrupt a launch or a continuation, or
# leave the lab. Each broken mode must FAIL; leak-review-wording injects review
# wording the engine did not hand on into the implementer's repeat inbox handoff.
set -u

CONFIG_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HANDOFF="$CONFIG_ROOT/bin/fm-role-handoff"
W="$CONFIG_ROOT/bin/fm-workflow"
FM_ROOT="${FIRSTMATE_ROOT:-$HOME/Developer/tools/firstmate}"
# shellcheck source=tests/e2e-lib/lab.sh
. "$CONFIG_ROOT/tests/e2e-lib/lab.sh"

lab_prereq workflows WORKFLOWS
[ -x "$FM_ROOT/bin/fm-send.sh" ] || { echo 'SKIP - workflow inbox fixture needs official fm-send.sh'; exit 0; }
lab_up wf

OPUS=anthropic/claude-opus-5-5
N=0
SENDS=0

# report <file> <PASS|FAIL> <commit> [id:SEVERITY:what]... - a worker report ending in the verdict block
report() {
  local f=$1 v=$2 c=$3 items='[]' it
  shift 3
  for it in "$@"; do
    items=$(printf '%s' "$items" | jq -c --arg id "${it%%:*}" --arg sev "$(echo "$it" | cut -d: -f2)" --arg what "$(echo "$it" | cut -d: -f3-)" \
      '. + [{id: $id, severity: $sev, what: $what, where: "src/app.py:12"}]')
  done
  { printf 'I checked the change.\n\n```verdict\n'; jq -n --arg v "$v" --arg c "$c" --argjson i "$items" '{verdict: $v, commit: $c, feedback: $i}'; printf '```\n'; } > "$f"
}
# result_report <file> <base> <commit> [answered-id]... - an implementer report ending in the result block
result_report() {
  local f=$1 b=$2 c=$3 answers='[]' id
  shift 3
  for id in "$@"; do answers=$(printf '%s' "$answers" | jq -c --arg id "$id" '. + [{id: $id, status: "fixed", evidence: "re-ran the failing command, it now passes"}]'); done
  { printf 'Implemented and committed.\n\n```result\n'
    jq -n --arg b "$b" --arg c "$c" --argjson a "$answers" '{status: "done", base: $b, commit: $c, evidence: [{command: "make test", observed: "ok"}], answers: $a, unverified: []}'
    printf '```\n'; } > "$f"
}
# risk_report <file> <commit> - a classifier report ending in the risk block (tier medium, no security review)
risk_report() {
  { printf 'Classified.\n\n```risk\n'
    jq -n --arg c "$2" '{tier: "medium", security: "not-required", commit: $c, sensitive: [], checklist: [], reasons: ["small change, no sensitive surface"]}'
    printf '```\n'; } > "$1"
}
# the feedback block of a first input: the fenced json after the "- feedback:" line
feedback_block() { awk '/^- feedback:/ {f = 1; next} f && /^```json$/ {b = 1; next} f && b && /^```$/ {exit} f && b {print}' <<<"$1"; }

# Exercise the delivered Setup and Round checkout together on a clean copy.
# The real launch's worktree has the fake worker's argv files in it.
check_ship_setup() {
  local label=$1 first=$2 replacement=$3 wt=$4 copy=$5 carried=$6 branch setup code start
  branch=$(printf '%s\n' "$first" | sed -n 's/^Ship branch: //p')
  setup=$(printf '%s\n' "$first" | awk '/^# Setup$/ {in_setup=1; next} /^# / {in_setup=0} in_setup && /^1\. First action:/')
  check "$label: delivered Setup delegates branch creation only to Round checkout" "$setup" "$replacement"
  code=$(printf '%s\n' "$first" | sed -n 's/^Round checkout: `\(.*\)`$/\1/p')
  if [ -z "$branch" ] || [ -z "$code" ]; then fail "$label: missing branch declaration or round checkout"; return 1; fi
  start=$(git -C "$wt" rev-parse HEAD) || return 1
  git clone -q --shared --no-checkout "$wt" "$copy" && git -C "$copy" checkout -q --detach "$start" \
    || { fail "$label: cannot prepare the isolated Git fixture"; return 1; }
  if [ -n "$carried" ]; then
    check "$label: the spawn checkout cannot fast-forward to the carried commit" \
      "$(git -C "$copy" merge-base --is-ancestor "$start" "$carried"; echo "$?")" 1
  fi
  printf 'untracked carryover\n' > "$copy/round-note"
  (cd "$copy" && /bin/bash -c "$code" _ "$branch") >/dev/null 2>&1
  check "$label: dirty first-round setup refuses before creating the branch" "$?" 1
  check "$label: refusal leaves the checkout and untracked file intact" \
    "$(git -C "$copy" rev-parse HEAD) $(cat "$copy/round-note")" "$start untracked carryover"
  check "$label: no task branch was created on refusal" \
    "$(git -C "$copy" show-ref --verify --quiet "refs/heads/$branch"; echo "$?")" 1
  mv "$copy/round-note" "$copy.git-fixture-note"
  (cd "$copy" && /bin/bash -c "$code" _ "$branch") >/dev/null 2>&1
  check "$label: combined Setup and Round checkout succeeds" "$?" 0
  check "$label: the task branch is created at the exact starting commit" \
    "$(git -C "$copy" symbolic-ref --short HEAD) $(git -C "$copy" rev-parse HEAD)" "$branch ${carried:-$start}"
}

# dispatch <label> <workflow> <state> <role> <feedback|none> <input-name:value>...
# An open judge group (fork) is dispatched member by member: the first member not yet held, in group order.
dispatch() {
  local label=$1 wf=$2 state=$3 role=$4 want_fb=$5 first spec id brief body meta wt waited got head scaffold out
  local view action commits round generation record bell_count ship_setup member
  local brief_flags=(--mode local-only) spawn_flags=(--mode local-only --yolo off)
  shift 5
  view=$("$W" next "$wf" "$state") || { fail "$label: cannot inspect assignment"; return 1; }
  member=$(jq -c '[.fork.members[]? | select(.held | not)][0] // {step, round: .assignment.round, assignment}' <<< "$view")
  round=$(jq -r .round <<< "$member")
  action=$(jq -r .assignment.next <<< "$member")
  commits=$(jq -r .assignment.commits <<< "$member")
  head=$(jq -r --argjson m "$member" '"Workflow step: \(.workflow) v\(.version), step \($m.step), run #\($m.round | sub("^.*#"; ""))"' <<< "$view")
  case $action in
    launch)
      N=$((N + 1))
      id="fm-wf-e2e-$RUN-$N"
      if [ "$commits" = false ]; then brief_flags=(--scout); spawn_flags=(--scout); fi
      view=$("$W" next "$wf" "$state" --worker "$id" --round "$round") || return 1
      check "$label: claim authorizes a single launch" "$(jq -r .assignment.next <<< "$view")" launch
      spec=$(jq -r .spec <<< "$view")
      if ! scaffold=$(lab_run "$FM_ROOT/bin/fm-brief.sh" "$id" projects/e2e-proj \
          "${brief_flags[@]}" 2>&1); then
        fail "$label: real fm-brief.sh scaffold failed: $scaffold"; return 1
      fi
      brief="$home/data/$id/brief.md"
      body=$(cat "$brief")
      if [ "$commits" = true ]; then
        ship_setup=$(jq -er .shipSetup <<< "$view") || { fail "$label: engine supplied no ship Setup line"; return 1; }
        body=$(awk -v setup="$ship_setup" '
          /^# Setup$/ {in_setup=1; print; next}
          /^# / {in_setup=0}
          in_setup && /^1\. First action: create your branch:/ {$0=setup; replaced++}
          {print}
          END {if (replaced != 1) exit 1}
        ' <<< "$body") || { fail "$label: expected one ship branch creation line in the official Setup"; return 1; }
      else
        body=$(awk '
          /^The worktree is your laboratory - / {
            print "Keep the worktree clean; put round scratch in a new directory under your task data folder."
            lab++; next
          }
          /^2\. Stay inside this worktree; outside it, write only the report and status file below, except / {
            sub(/report and status file below,/, "report and status file below and the round-specific scratch directory under your task data folder,")
            rule++
          }
          {print}
          END {if (lab != 1 || rule != 1) exit 1}
        ' <<< "$body") || { fail "$label: expected the official scout scratch rules in the brief"; return 1; }
      fi
      body=${body/'{TASK}'/"E2E fixture: $label."}
      body=${body/'{FIRSTMATE_SPEC}'/$spec}
      printf '%s\n' "$body" > "$brief"
      if ! out=$(lab_run ${LAB_TMO[@]+"${LAB_TMO[@]}"} "$FM_ROOT/bin/fm-spawn.sh" "$id" projects/e2e-proj \
          "${spawn_flags[@]}" --harness omp --model "$OPUS" --effort high 2>&1); then
        fail "$label: real fm-spawn failed: $out"; return 1
      fi
      meta=$(cat "$home/state/$id.meta")
      wt=$(field "$meta" worktree)
      generation=$(field "$meta" spawn_gen)
      "$W" next "$wf" "$state" --worker "$id" --round "$round" --session "$generation" >/dev/null || return 1
      waited=0
      while [ ! -f "$wt/worker-argv.txt" ] && [ "$waited" -lt 150 ]; do sleep 0.1; waited=$((waited + 1)); done
      first=$(cat "$wt/worker-argv.txt" 2>/dev/null)
      check "$label: the delivered spec starts with the header" "$(printf '%s\n' "$first" | awk '/^## Firstmate spec$/ {getline; print; exit}')" "$head"
      if [ "$commits" = true ]; then
        check_ship_setup "$label" "$first" "$ship_setup" "$wt" "$TMP/git-$id" "$(jq -r '.change.head // ""' <<< "$view")"
      else
        has "$label: scout may keep round scratch under its task data folder" "$first" 'round-specific scratch directory under your task data folder'
        lacks "$label: scout brief no longer permits scratch in the worktree" "$first" 'The worktree is your laboratory'
      fi
      ;;
    send)
      id=$(jq -r .assignment.worker <<< "$member")
      generation=$(jq -r .assignment.session <<< "$member")
      view=$("$W" next "$wf" "$state" --worker "$id" --round "$round" --session "$generation") || return 1
      check "$label: claim authorizes sending to the original task" "$(jq -r .assignment.next <<< "$view")" send
      spec=$(jq -r .spec <<< "$view")
      if [ "$SENDS" -eq 0 ]; then
        out=$(lab_run env FM_SEND_EXPECTED_SPAWN_GEN=changed "$FM_ROOT/bin/fm-send.sh" "$id" "$spec" 2>&1)
        check "$label: official send refuses a mismatched generation" "$?" 1
        has "$label: the refusal explains that the endpoint changed" "$out" 'changed endpoint'
        check "$label: the mismatched send left no round message" "$(find "$home/state" -path "$home/state/$id.inbox/*.msg" | wc -l | tr -d ' ')" 0
      fi
      wt=$(field "$(cat "$home/state/$id.meta")" worktree)
      bell_count=$(grep -c 'Firstmate instruction waiting' "$wt/worker-doorbell.txt")
      if ! out=$(lab_run env FM_SEND_EXPECTED_SPAWN_GEN="$generation" "$FM_ROOT/bin/fm-send.sh" "$id" "$spec" 2>&1); then
        fail "$label: real fm-send failed: $out"; return 1
      fi
      lacks "$label: send does not report a dead endpoint" "$out" 'has exited'
      if [ "$(grep -c 'Firstmate instruction waiting' "$wt/worker-doorbell.txt")" -gt "$bell_count" ]; then
        pass "$label: the original pane reader received a new doorbell"
      else
        fail "$label: no new doorbell reached the original pane reader: $out"
      fi
      record=$(printf '%s\n' "$home/state/$id.inbox/"*.msg | sort | tail -1)
      first=$(lab_run /bin/bash -c '. "$1"; fm_task_inbox_body "$2"' _ "$FM_ROOT/bin/fm-task-inbox-lib.sh" "$record")
      check "$label: complete continuation arrives in the same task inbox" "$first" "$spec"
      check "$label: the next process sees await, not another send" "$("$W" next "$wf" "$state" | jq -r --arg r "$round" '[.fork.members[]? | select(.round == $r) | .assignment.next][0] // .assignment.next')" await
      SENDS=$((SENDS + 1))
      ;;
    *) fail "$label: unexpected assignment action $action"; return 1 ;;
  esac
  [ -n "$first" ] || { fail "$label: no worker input"; return 1; }
  LAST_FIRST=$first LAST_ID=$id LAST_ROUND=$round LAST_GEN=$generation
  has "$label: first input carries the role handoff of $role, verbatim" "$first" "$("$HANDOFF" "$role")"
  got=$(printf '%s\n' "$first" | grep -o "$FM_SKILLS_ROOT/[A-Za-z0-9_-]*/SKILL.md" | sed "s#^$FM_SKILLS_ROOT/\(.*\)/SKILL.md#\1#")
  check "$label: its skill paths are exactly $role's autoloadSkills" "$got" "$("$HANDOFF" --skills "$role")"
  check "$label: exactly one Assigned role field, the step's" "$(printf '%s\n' "$first" | grep -c '^Assigned role:')" 1
  has "$label: the Assigned role is $role" "$first" "Assigned role: $role"
  check "$label: the engine's spec starts with the header built from the state file" "$(printf '%s\n' "$spec" | sed -n 1p)" "$head"
  has "$label: the COMPLETE next --spec output travels unchanged, first line to last" "$first" "$spec"
  has "$label: the task text travels" "$first" "$TASK_TEXT"
  if [ "$want_fb" = none ]; then
    lacks "$label: no feedback input (none is open)" "$first" '- feedback:'
  else
    check "$label: the feedback block is exactly the previous step's list" \
      "$(feedback_block "$first" | jq -c . | tr -d '\n')" "$(printf '%s' "$want_fb" | jq -c .)"
    if jq -e '.[0].source != null' <<< "$want_fb" >/dev/null; then
      has "$label: the feedback is labelled as the judge group's joined packet" "$first" 'joined findings of the same-head judge group, in group order (QA first), each sourced to its judge. Address every qualified id'
    else
      has "$label: the feedback is labelled verbatim" "$first" 'verbatim. Address or re-check every item by id'
    fi
  fi
  local pair
  for pair in "$@"; do has "$label: input ${pair%%:*} is ${pair#*:}" "$first" "- ${pair%%:*}: ${pair#*:}"; done
  return 0
}
record_work() {
  local wf=$1 state=$2
  shift 2
  "$W" next "$wf" "$state" --worker "$LAST_ID" --round "$LAST_ROUND" --session "$LAST_GEN" "$@" >/dev/null \
    || fail "$LAST_ROUND: engine refused the assigned worker's report"
}
# the blocking items (BLOCKER, IMPORTANT) of a verdict file: what the engine hands on after a fail
fbj() { "$W" verdict "$1" | jq -c '.feedback | map(select(.severity == "BLOCKER" or .severity == "IMPORTANT"))'; }
# fbq <step> <verdict-file>: those items as the engine records them for a judge-group member: the id qualified by its step, the original kept
fbq() { fbj "$2" | jq -c --arg s "$1" 'map(.originalId = .id | .id = "\($s)/\(.id)")'; }
# pkt <step> <run> <head> <verdict-file>: those items as the joined packet hands them to the implementer (sourced, no previous answer)
pkt() { fbq "$1" "$4" | jq -c --arg s "$1" --argjson r "$2" --arg c "$3" 'map(. + {source: {step: $s, run: $r, commit: $c}, previous: null})'; }

# --- A. build-test-review ------------------------------------------------------------------------
WFA=build-test-review
SA="$home/data/fm-wf-e2e-$RUN-wfA/workflow.json"
TASK_TEXT='Add a --json flag to the cli list command (e2e task A)'
B0=1111111; H1=a111111; H2=a222222; H3=a333333
result_report "$TMP/impl1.md" $B0 $H1
risk_report "$TMP/risk1.md" $H1
report "$TMP/qa1.md" FAIL $H1 'QA-1:BLOCKER:--json prints tabs, not JSON' 'QA-2:IMPORTANT:exit code is 0 on a bad flag'
report "$TMP/rev0.md" PASS $H1
result_report "$TMP/impl2.md" $H1 $H2 qa/QA-1 qa/QA-2
risk_report "$TMP/risk2.md" $H2
report "$TMP/qa2.md" PASS $H2
report "$TMP/rev1.md" FAIL $H2 'REV-1:IMPORTANT:the retry swallows the error' 'REV-2:OPTIONAL:rename x'
result_report "$TMP/impl3.md" $H2 $H3 review/REV-1
risk_report "$TMP/risk3.md" $H3
report "$TMP/qa3.md" PASS $H3
report "$TMP/rev2.md" PASS $H3
report "$TMP/ship.md" PASS $H3
"$W" next "$WFA" "$SA" --task "$TASK_TEXT" >/dev/null
dispatch 'A1 implement' "$WFA" "$SA" senior-fullstack none 'task:'"$TASK_TEXT"
record_work "$WFA" "$SA" --report "$TMP/impl1.md"
dispatch 'A2 classify' "$WFA" "$SA" risk-classifier none "change:$B0..$H1"
record_work "$WFA" "$SA" --report "$TMP/risk1.md"
check 'A: the classifier outcome recorded is the tier word' "$(jq -r '.history[-1] | "\(.step):\(.outcome)"' "$SA")" classify:medium
check 'A: classification opens the same-head judge group (qa, review) on the implementation head' "$("$W" next "$WFA" "$SA" | jq -r '"\(.fork.head) \([.fork.members[].round] | join(","))"')" "$H1 qa#1,review#1"
dispatch 'A3 qa (judge group member)' "$WFA" "$SA" qa none "change:$B0..$H1" 'risk:tier medium, security review not-required'
record_work "$WFA" "$SA" --report "$TMP/qa1.md"
check 'A: a held member writes nothing to history before the group joins' "$(jq -r '.history[-1].step' "$SA")" classify
dispatch 'A4 review (judge group member, same head)' "$WFA" "$SA" code-reviewer none "change:$B0..$H1" 'risk:tier medium, security review not-required'
record_work "$WFA" "$SA" --report "$TMP/rev0.md"
want=$(pkt qa 1 $H1 "$TMP/qa1.md")
dispatch 'A5 implement (the joined packet: the QA failure, straight from the group)' "$WFA" "$SA" senior-fullstack "$want" "change:$B0..$H1"
record_work "$WFA" "$SA" --report "$TMP/impl2.md"
dispatch 'A6 classify (every fix is classified again)' "$WFA" "$SA" risk-classifier none "change:$B0..$H2"
record_work "$WFA" "$SA" --report "$TMP/risk2.md"
dispatch 'A7 qa (re-evaluates against its feedback, on the delta)' "$WFA" "$SA" qa "$(fbq qa "$TMP/qa1.md")" "change:$B0..$H2" "delta:$H1..$H2"
record_work "$WFA" "$SA" --report "$TMP/qa2.md"
dispatch 'A8 review (same head as A7, on the delta)' "$WFA" "$SA" code-reviewer none "change:$B0..$H2" "delta:$H1..$H2" 'risk:tier medium, security review not-required'
record_work "$WFA" "$SA" --report "$TMP/rev1.md"
wantr=$(pkt review 2 $H2 "$TMP/rev1.md")
dispatch 'A9 implement (the joined packet: the reviewer blocking list, straight from the group)' "$WFA" "$SA" senior-fullstack "$wantr" "change:$B0..$H2"
has 'A9: the implementer must reproduce or trace each finding before accepting it' "$LAST_FIRST" 'before you accept any finding, reproduce it'
record_work "$WFA" "$SA" --report "$TMP/impl3.md"
dispatch 'A10 classify (again after the review fix)' "$WFA" "$SA" risk-classifier none "change:$B0..$H3"
record_work "$WFA" "$SA" --report "$TMP/risk3.md"
wantq=$(fbq review "$TMP/rev1.md")
dispatch 'A11 qa (after review feedback; the review findings are still open)' "$WFA" "$SA" qa "$wantq" "change:$B0..$H3" "delta:$H2..$H3"
record_work "$WFA" "$SA" --report "$TMP/qa3.md"
dispatch 'A12 review (the delta, with its own findings)' "$WFA" "$SA" code-reviewer "$wantq" "change:$B0..$H3" "delta:$H2..$H3"
record_work "$WFA" "$SA" --report "$TMP/rev2.md"
dispatch 'A13 ship (carries the non-blocking notes)' "$WFA" "$SA" release-engineer none "change:$B0..$H3" 'risk:tier medium, security review not-required' 'notes:non-blocking notes'
record_work "$WFA" "$SA" --report "$TMP/ship.md"
check 'A: ship passed, so the next step is delivery by Firstmate (no worker, no role)' "$("$W" next "$WFA" "$SA" | jq -r '"\(.step) \(.kind) \(.role)"')" 'deliver deliver null'
"$W" next "$WFA" "$SA" --outcome done >/dev/null
check 'A: the workflow is complete' "$("$W" next "$WFA" "$SA" | jq -r .status)" complete
check 'A: five tasks were launched for thirteen work rounds' "$N" 5
check 'A: eight repeat rounds used the real inbox send path' "$SENDS" 8
check 'A: each work alias has exactly one task and session in history' "$(jq -r '
  . as $st | [.history[] | select(.worker != null)
  | [$st.definition.steps[.step].role,.worker,.session]]
  | group_by(.[0]) | map(unique | length) | join(",")
' "$SA")" '1,1,1,1,1'
check 'A: the engine path is the scripted one' "$(jq -r '[.history[] | "\(.step):\(.outcome)"] | join(" ")' "$SA")" \
  'implement:done classify:medium qa:fail review:pass implement:done classify:medium qa:pass review:fail implement:done classify:medium qa:pass review:pass ship:pass deliver:done'
check 'A: the state file sits in the task data folder and nowhere in the repository' "$(git -C "$CONFIG_ROOT" status --porcelain | grep -c workflow.json)" 0

# --- B. plan-build-test-review: the plan reaches every later step ---------------------------
WFB=plan-build-test-review
SB="$home/data/fm-wf-e2e-$RUN-wfB/workflow.json"
TASK_TEXT='Make the report page export CSV (e2e task B)'
printf '# Plan\nAssumptions: comma separated.\n' > "$home/data/plan-b.md"
PLANB="$home/data/plan-b.md"
result_report "$TMP/bimpl.md" b000001 b000002
risk_report "$TMP/brisk.md" b000002
report "$TMP/bqa.md" PASS b000002
report "$TMP/brev.md" PASS b000002
report "$TMP/bship.md" PASS b000002
N0=$N
"$W" next "$WFB" "$SB" --task "$TASK_TEXT" >/dev/null
dispatch 'B1 plan' "$WFB" "$SB" planner none 'task:'"$TASK_TEXT"
record_work "$WFB" "$SB" --outcome done --report "$PLANB"
PLAN_IN="plan:the report of step plan, at $(jq -r '.history[0].report' "$SB")"
dispatch 'B2 implement (receives the plan)' "$WFB" "$SB" senior-fullstack none "$PLAN_IN"
record_work "$WFB" "$SB" --report "$TMP/bimpl.md"
dispatch 'B3 classify (receives the plan)' "$WFB" "$SB" risk-classifier none "$PLAN_IN" 'change:b000001..b000002'
record_work "$WFB" "$SB" --report "$TMP/brisk.md"
dispatch 'B4 qa (receives the plan)' "$WFB" "$SB" qa none "$PLAN_IN" 'change:b000001..b000002'
record_work "$WFB" "$SB" --report "$TMP/bqa.md"
dispatch 'B5 review (receives the plan)' "$WFB" "$SB" code-reviewer none "$PLAN_IN" 'change:b000001..b000002'
record_work "$WFB" "$SB" --report "$TMP/brev.md"
dispatch 'B6 ship (receives the plan)' "$WFB" "$SB" release-engineer none "$PLAN_IN" 'change:b000001..b000002'
record_work "$WFB" "$SB" --report "$TMP/bship.md"
"$W" next "$WFB" "$SB" --outcome done >/dev/null
check 'B: the plan workflow completes' "$("$W" next "$WFB" "$SB" | jq -r .status)" complete
check 'B: six workers were launched' "$((N - N0))" 6

# --- C. A fresh fixing slot carries the tester's commit, not the new default tip -------
WFC=bug-fix
SC="$home/data/fm-wf-e2e-$RUN-wfC/workflow.json"
TASK_TEXT='Keep the regression-test commit on the fixing branch (e2e task C)'
fixture_base=$(git -C "$proj" rev-parse HEAD)
fixture_tester=$(git -C "$proj" -c user.name=Fixture -c user.email=fixture@example.invalid \
  commit-tree "$fixture_base^{tree}" -p "$fixture_base" -m 'fixture tester') || exit 1
git -C "$proj" branch e2e-tester "$fixture_tester" \
  && git -C "$proj" -c user.name=Fixture -c user.email=fixture@example.invalid commit -q --allow-empty -m 'upstream advances independently' || exit 1
result_report "$TMP/tester.md" "$fixture_base" "$fixture_tester"
"$W" next "$WFC" "$SC" --task "$TASK_TEXT" >/dev/null
dispatch 'C1 diagnose' "$WFC" "$SC" debugger none 'task:'"$TASK_TEXT"
record_work "$WFC" "$SC" --outcome done
dispatch 'C2 tester (no carried commit)' "$WFC" "$SC" test-engineer none 'task:'"$TASK_TEXT"
record_work "$WFC" "$SC" --report "$TMP/tester.md"
dispatch 'C3 fix (carried tester commit)' "$WFC" "$SC" senior-fullstack none "change:$fixture_base..$fixture_tester"

lab_finish WORKFLOWS
