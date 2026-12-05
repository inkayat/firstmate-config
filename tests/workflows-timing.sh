#!/usr/bin/env bash
# workflows-timing.sh - offline elapsed-time fixture for one code-review workflow run. A mechanical
# Captain drives the REAL bin/fm-workflow of a checkout: it claims every round `next` offers (every
# member of an open judge group at once), runs each simulated worker as a background job that sleeps
# its fixed duration and then records its report, and waits for the batch before asking again. No
# model, network or project command runs; nothing is written outside a fresh temporary directory.
#
#   tests/workflows-timing.sh [--engine <checkout>] [--unit <seconds>] [--scenario security|plan]
#
# --engine  the checkout whose bin/fm-workflow, workflows/ and roles/ drive the run (default: this one);
#           point it at an exported older commit to time the same fixture under that engine.
# --unit    seconds per duration unit (default 1). Durations in units: implementer 4, planner 2,
#           classifier 1, qa 3, reviewer 3, security 3, ui 3, shipper 1.
# --scenario
#   security (default): build-test-review on a change that touches auth (high tier, security required)
#             whose first implementation holds one review-visible defect (REV-1) and one
#             security-visible defect (SEC-1). A judge fails while its defect is in the head it judges;
#             the implementer fixes exactly the findings handed to it.
#   plan:      plan-build-test-review whose plan lists two independent tasks; reports how many workers
#             each stage ran at once (are the planner's independent tasks started in parallel?).
# Prints one line per dispatched round (start, end, round, alias, outcome), the stages (batches of rounds
# that ran at once), the step path and the measured wall-clock elapsed. Needs bash 3.2+, jq and perl.
set -u
self_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
engine=$self_root unit=1 scenario=security
while [ "$#" -gt 0 ]; do
  case $1 in
    --engine) engine=$(cd "$2" && pwd -P) || exit 2; shift 2 ;;
    --unit) unit=$2; shift 2 ;;
    --scenario) scenario=$2; shift 2 ;;
    *) sed -n '2,24p' "$0" >&2; exit 2 ;;
  esac
done
case $scenario in security) wf=build-test-review ;; plan) wf=plan-build-test-review ;; *) echo "unknown scenario $scenario" >&2; exit 2 ;; esac
command -v jq >/dev/null && command -v perl >/dev/null || { echo 'jq and perl are required' >&2; exit 2; }
W="$engine/bin/fm-workflow"
[ -x "$W" ] || { echo "no engine at $W" >&2; exit 2; }
tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-timing.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT
export FM_CONFIG_ROOT="$engine" FM_WORKFLOWS_ROOT="$engine/workflows" FM_SKILLS_ROOT="$tmp/skills"
S="$tmp/task/workflow.json"; mkdir -p "$tmp/task" "$tmp/reports" "$tmp/jobs"
now() { perl -MTime::HiRes=time -e 'printf "%.3f\n", time'; }
units() { case $1 in implementer) echo 4 ;; planner) echo 2 ;; classifier|shipper) echo 1 ;; *) echo 3 ;; esac; }
next() { "$W" next "$wf" "$S" "$@"; }
# A writer retries only a state-lock refusal (another member is recording); any other refusal stops the run.
write_next() {
  local out
  until out=$(next "$@" 2>&1); do
    case $out in *'cannot claim workflow state lock'*) sleep 0.05 ;; *) printf '%s\n' "$out" >&2; return 1 ;; esac
  done
  printf '%s\n' "$out"
}
defects=' REV-1 SEC-1 '   # present in the head until the implementer is handed them
head_n=0
head_sha() { printf 'b%06d' "$head_n"; }
block() { printf 'Simulated worker report.\n\n```%s\n' "$1"; jq -c .; printf '```\n'; }

# report <alias> <step> <view-json> <file>: write the simulated worker's report for this round; sets $said
report() {
  local alias=$1 step=$2 view=$3 f=$4 judged items answers ids id bare
  judged=$(jq -r '.fork.head // .change.head // empty' <<<"$view")
  case $alias in
    planner) said=done; printf 'status: done\nT1: export the rows as CSV (Blocked by: none)\nT2: add the download button (Blocked by: none)\n' > "$f" ;;
    implementer)
      ids=$(jq -r '[.inputs[] | select(.name == "feedback") | .items[]?.id] | unique | .[]' <<<"$view")
      answers='[]'
      for id in $ids; do
        bare=${id#*/}; defects=${defects/ $bare / }
        answers=$(jq -c --arg id "$id" '. + [{id: $id, status: "fixed", evidence: "reproduced, fixed, fixture check green"}]' <<<"$answers")
      done
      local base; base=$(head_sha); head_n=$((head_n + 1))
      [ "$head_n" -gt 1 ] || base=aaaaaaa
      said="done $(head_sha)"
      jq -n --arg b "$base" --arg c "$(head_sha)" --argjson a "$answers" \
        '{status: "done", base: $b, commit: $c, evidence: [{command: "fixture check", observed: "PASS"}], answers: $a}' | block result > "$f" ;;
    classifier)
      if [ "$scenario" = security ]; then
        said="high security-required"
        jq -n --arg c "$judged" '{tier: "high", security: "required", commit: $c, sensitive: ["auth"], checklist: [], reasons: ["the diff edits the login path"]}' | block risk > "$f"
      else
        said="low"
        jq -n --arg c "$judged" '{tier: "low", security: "not-required", commit: $c, reasons: ["docs-adjacent export"]}' | block risk > "$f"
      fi ;;
    *)
      items='[]'
      case $alias in
        reviewer) case $defects in *' REV-1 '*) items='[{"id":"REV-1","severity":"IMPORTANT","what":"refunds keep the wrong sign","where":"src/refund.py:12"}]' ;; esac ;;
        security) case $defects in *' SEC-1 '*) items='[{"id":"SEC-1","severity":"BLOCKER","what":"the session token is logged","where":"src/login.py:40"}]' ;; esac ;;
      esac
      said="$(jq -r 'if length > 0 then "FAIL " + (map(.id) | join(",")) else "PASS" end' <<<"$items") at $judged"
      jq -n --arg c "$judged" --argjson f "$items" '{verdict: (if ($f | length) > 0 then "FAIL" else "PASS" end), commit: $c, feedback: $f}' | block verdict > "$f" ;;
  esac
}

# dispatch <step> <round> <alias> <action> <session>: claim the round, then run its worker in the background
jobs_n=0
dispatch() {
  local step=$1 round=$2 alias=$3 action=$4 session=$5 view f job output said=''
  if [ "$action" = launch ]; then write_next --worker "w-$alias" --round "$round" >/dev/null || return 1; session="s-$alias"; fi
  view=$(write_next --worker "w-$alias" --round "$round" --session "${session:-s-$alias}") || return 1
  output=$(jq -r --arg s "$step" '.definition.steps[$s].output' "$S")
  jobs_n=$((jobs_n + 1)); f="$tmp/reports/$jobs_n-$step.md"; job="$tmp/jobs/$jobs_n"
  report "$alias" "$step" "$view" "$f"
  printf '%s %s %s\n' "$round" "$alias" "$said" > "$job.spec"
  (
    t0=$(now); sleep "$(perl -e "print $(units "$alias") * $unit")"
    if [ "$output" = report ]; then set -- --outcome done --report "$f"; else set -- --report "$f"; fi
    write_next --worker "w-$alias" --round "$round" --session "s-$alias" "$@" >/dev/null 2>"$job.err" && rm -f "$job.err"
    printf '%s %s\n' "$t0" "$(now)" > "$job.done"
  ) </dev/null &
}

start=$(now)
next --task "timing fixture ($scenario)" >/dev/null || exit 1
stages=0
while :; do
  view=$(next) || exit 1
  [ "$(jq -r .status <<<"$view")" = running ] || break
  kind=$(jq -r .kind <<<"$view")
  if [ "$kind" = deliver ]; then next --outcome done >/dev/null || exit 1; continue; fi
  [ "$kind" = work ] || { echo "unexpected step kind $kind" >&2; exit 1; }
  stages=$((stages + 1)); batch=''
  rounds=$(jq -r 'if .fork then .fork.members[] | select(.held | not) | "\(.step) \(.round) \(.assignment.role) \(.assignment.next) \(.assignment.session // "")"
                  else "\(.step) \(.assignment.round) \(.assignment.role) \(.assignment.next) \(.assignment.session // "")" end' <<<"$view")
  while read -r step round alias action session; do
    dispatch "$step" "$round" "$alias" "$action" "$session" || { echo "dispatch of $round failed" >&2; exit 1; }
    batch="$batch $round"
  done <<<"$rounds"
  wait
  if ls "$tmp"/jobs/*.err >/dev/null 2>&1; then cat "$tmp"/jobs/*.err >&2; exit 1; fi
  printf 'stage %d:%s\n' "$stages" "$batch" >> "$tmp/stages"
done
end=$(now)
for spec in "$tmp"/jobs/*.spec; do
  read -r round alias said < "$spec"; read -r t0 t1 < "${spec%.spec}.done"
  printf '%8.3f %8.3f  %-14s %-12s %s\n' "$(perl -e "print $t0 - $start")" "$(perl -e "print $t1 - $start")" "$round" "$alias" "$said"
done | sort -n
cat "$tmp/stages"
printf 'engine: %s (marker %s)\nscenario: %s (%s), unit %ss\n' "$engine" "$(jq -r .engine "$S")" "$scenario" "$wf" "$unit"
printf 'status: %s\npath: %s\n' "$(jq -r .status "$S")" "$(jq -r '[.history[] | "\(.step):\(.outcome)"] | join(" ")' "$S")"
printf 'stages: %d, rounds: %d, fix rounds: %s\n' "$stages" "$jobs_n" "$(jq -c '.loops' "$S")"
printf 'elapsed: %.3fs\n' "$(perl -e "print $end - $start")"
