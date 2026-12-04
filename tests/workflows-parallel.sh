# shellcheck shell=bash
# Sourced by workflows.sh. Use the actual workflow CLI with canned worker reports.
parallel_start() {
  mkdir -p "$(dirname "$ps")"
  adv build-test-review "$ps" --task 'parallel QA and review fixture' --parallel
  if [ "$RC" != 0 ]; then bad "parallel: opt-in start failed: $OUT"; return 1; fi
  st_impl build-test-review "$ps" aaaaaaa bbbbbbb
  if [ "$RC" != 0 ]; then bad "parallel: implement result failed: $OUT"; return 1; fi
  st_risk build-test-review "$ps" medium "${1:-not-required}" bbbbbbb
  if [ "$RC" != 0 ]; then bad "parallel: risk result failed: $OUT"; return 1; fi
  check 'parallel: fork is pinned to the implemented head' "$(o .fork.head)" bbbbbbb
}

pclaim() {
  local round=$1 alias=$2 worker="fixture-$2" session="fixture-session-$2"
  if ! jq -e --arg a "$alias" '.slots[$a] != null' "$ps" >/dev/null; then
    adv build-test-review "$ps" --worker "$worker" --round "$round"
    check "parallel: claim launches $round in its own slot" "$(o '.assignment.next + ":" + .assignment.round')" "launch:$round"
    has "parallel: $round checks out the common detached head" "$(o .spec)" "git checkout --detach $(jq -r .change.head "$ps")"
  fi
  adv build-test-review "$ps" --worker "$worker" --round "$round" --session "$session"
}

precord() {
  local round=$1 alias=$2 f=$3
  pclaim "$round" "$alias"
  adv build-test-review "$ps" --worker "fixture-$alias" --session "fixture-session-$alias" --round "$round" --report "$f"
  if [ "$RC" = 0 ]; then ok "parallel: record $round"; else bad "parallel: record $round: $OUT"; fi
}

pv() {
  local round=$1 alias=$2 verdict=$3 head=$4 f
  shift 4
  f=$(nf); vreport "$f" "$verdict" "$head" "$@"
  precord "$round" "$alias" "$f"
}

pverify() {
  local round=$1 verdict=$2 head=$3 kept=$4 dropped=$5 f
  f=$(nf)
  { printf '```verdict\n'
    jq -n --arg v "$verdict" --arg c "$head" --argjson kept "$kept" --argjson dropped "$dropped" \
      '{verdict:$v, commit:$c, feedback:$kept, dropped:$dropped}'
    printf '```\n'; } > "$f"
  precord "$round" verifier "$f"
}

parallel_implement_retry_case() {
  local ps="$S/parallel-implement-retry/workflow.json" f iteration
  parallel_start || return
  pv 'qa#1' qa FAIL bbbbbbb 'QA-1:IMPORTANT:Acceptance check fails'
  pv 'review#1' reviewer FAIL bbbbbbb 'REV-1:BLOCKER:Independent scenario fails'
  pverify 'verify-review#1' FAIL bbbbbbb "$(items_json 'review/REV-1:IMPORTANT:Verifier reproduces review scenario')" '[]'
  check 'parallel retry: first fix receives both original findings' \
    "$(o '[.inputs[].items[]?.id] | join(" ")')" 'qa/QA-1 review/REV-1'
  f=$(nf); printf 'missing result block\n' > "$f"
  for iteration in 3 4; do
    adv build-test-review "$ps" --report "$f"
    check 'parallel retry: report refusal advances only the implementer report round' \
      "$(o '[.step,.iteration,.change.head,.loops["qa-fix"].used,.loops["review-fix"].used] | join(" ")')" "implement $iteration bbbbbbb 1 1"
    pclaim "implement#$iteration" implementer
    check 'parallel retry: bound implementer gets the same sourced items and original IDs' \
      "$(o '[.inputs[].items[]? | [.id,.originalId,.source.step,.source.run,.source.commit]] | @json')" \
      '[["qa/QA-1","QA-1","qa",1,"bbbbbbb"],["review/REV-1","REV-1","review",1,"bbbbbbb"]]'
    has 'parallel retry: report-only spec requires independent assessment' "$(o .spec)" 'Independently reproduce or trace each finding'
    has 'parallel retry: report-only spec still requires a post-QA review check' "$(o .spec)" 'after your QA fixes'
    has 'parallel retry: source edits remain forbidden while correcting the report' "$(o .spec)" 'without changing the work'
  done
  st_impl build-test-review "$ps" aaaaaaa ccccccc \
    '[{"id":"review/REV-1","status":"rejected","reason":"intended by contract","evidence":"review scenario confirms the contract"}]'
  check 'parallel retry: accepted correction advances to classification without spending a fix' \
    "$(o '[.step,.change.head,.loops["qa-fix"].used,.loops["review-fix"].used] | join(" ")')" 'classify ccccccc 1 1'
  check 'parallel retry: omitting the QA disposition still triggers the answers gate' \
    "$(o '[.gates[] | select(.gate == "answers") | .status, .problems[]] | join(": ")')" \
    'would-block: feedback qa/QA-1 is not answered: report it fixed (with evidence), rejected or holds (with a concrete reason and independent evidence)'
}

parallel_cases() {
  local ps="$S/parallel-forward/workflow.json" f dir order head alias i
  local kept dropped answers
  kept=$(items_json 'review/F-1:IMPORTANT:Verifier reproduces review defect')
  dropped='[{"id":"review/REV-2","reason":"not-reproducible","evidence":"second probe passes"}]'
  answers='[{"id":"qa/F-1","status":"fixed","evidence":"QA scenario now passes"},{"id":"review/F-1","status":"fixed","evidence":"the QA fix also passes the independent review scenario"}]'
  parallel_implement_retry_case
  parallel_start || return
  check 'parallel: marker 4 embeds exactly the declared pair' "$(jq -c '[.engine,.definition.parallel.steps]' "$ps")" '[4,["qa","review"]]'
  check 'parallel: both member rounds are ready on the first inspection' "$(o '[.fork.members[].round] | join(" ")')" 'qa#1 review#1'
  pclaim 'qa#1' qa
  refuse_assignment 'parallel: one worker cannot serve both members' 'already serves another slot' build-test-review "$ps" --worker fixture-qa --round 'review#1'
  refuse_assignment 'parallel: cannot claim ship while fork is open' 'expected fork round' build-test-review "$ps" --worker fixture-shipper --round 'ship#1'
  pclaim 'review#1' reviewer
  has 'parallel: review is told not to rely on QA having run' "$(o .spec)" 'Do not assume QA has run'
  for order in forward reverse; do
    ps="$S/parallel-$order/workflow.json"
    if [ "$order" = forward ]; then
      pv 'qa#1' qa FAIL bbbbbbb 'F-1:IMPORTANT:QA catches failing flow'
      check 'parallel: a received QA FAIL waits for review' "$(o '[.step, .fork.members[0].held, .fork.members[1].held] | join(" ")')" 'qa true false'
      refuse_assignment 'parallel: manual outcome cannot skip missing member' 'report refused' build-test-review "$ps" --outcome fail
      f=$(nf); vreport "$f" PASS bbbbbbb
      refuse_assignment 'parallel: a held member cannot overwrite its report' 'report refused' build-test-review "$ps" --worker fixture-qa --round 'qa#1' --session fixture-session-qa --report "$f"
      refuse_assignment 'parallel: a held round cannot be claimed again' 'already has a held result' \
        build-test-review "$ps" --worker fixture-qa --round 'qa#1' --session fixture-session-qa
      refuse_assignment 'parallel: a missing report is not a verdict' 'no such file' build-test-review "$ps" --worker fixture-reviewer --round 'review#1' --session fixture-session-reviewer --report "$T/absent-report"
      pv 'review#1' reviewer FAIL bbbbbbb 'F-1:BLOCKER:Reviewer catches defect' 'REV-2:IMPORTANT:Reviewer suspects another defect'
    else
      parallel_start || return
      pv 'review#1' reviewer FAIL bbbbbbb 'F-1:BLOCKER:Reviewer catches defect' 'REV-2:IMPORTANT:Reviewer suspects another defect'
      pv 'qa#1' qa FAIL bbbbbbb 'F-1:IMPORTANT:QA catches failing flow'
    fi
    check "parallel: QA failure preserves independent review verification ($order)" "$(o .step)" verify-review
    check "parallel: verifier gets only reviewer IDs ($order)" "$(o '[.inputs[].items[]?.id] | join(" ")')" 'review/F-1 review/REV-2'
    pverify 'verify-review#1' FAIL bbbbbbb "$kept" "$dropped"
    check "parallel: one fix round receives both same-head findings ($order)" "$(o '[.step, .iteration, .loops["qa-fix"].used, .loops["review-fix"].used] | join(" ")')" 'implement 2 1 1'
    check "parallel: duplicate raw IDs stay distinct; dropped item is absent ($order)" "$(o '[.inputs[].items[]?.id] | join(" ")')" 'qa/F-1 review/F-1'
    check "parallel: packet keeps source and verifier evidence ($order)" "$(o '[.inputs[].items[]? | [.originalId, .source.step, .source.run, .source.commit, .what, .verification.what]] | @json')" '[["F-1","qa",1,"bbbbbbb","QA catches failing flow",null],["F-1","review",1,"bbbbbbb","Reviewer catches defect","Verifier reproduces review defect"]]'
    has 'parallel: implementer must independently validate and re-check after QA' "$(o .spec)" 'after your QA fixes'
    check "parallel: exactly one join records both qualified sources ($order)" "$(jq -cs '[.[] | select(.event == "join") | [.detail.head, .detail.ids]]' "$(dirname "$ps")/retro.jsonl")" '[["bbbbbbb",{"qa":["qa/F-1"],"review":["review/F-1"]}]]'
  done
  for order in forward reverse; do
    jq -S 'walk(if type == "object" then del(.at,.report,.openedAt,.receivedAt) else . end)' "$S/parallel-$order/workflow.json" > "$T/parallel-$order"
  done
  check 'parallel: result state is independent of arrival order' "$(cmp -s "$T/parallel-forward" "$T/parallel-reverse"; echo "$?")" 0
  ps="$S/parallel-forward/workflow.json"
  refuse_assignment 'parallel: late result cannot change a joined head' 'report refused' build-test-review "$ps" --worker fixture-qa --round 'qa#1' --session fixture-session-qa --report "$f"
  st_impl build-test-review "$ps" aaaaaaa ccccccc "$answers"
  check 'parallel: QA fix can answer both original IDs with evidence' "$(jq -r '[.history[-1].answers[].id] | join(" ")' "$ps")" 'qa/F-1 review/F-1'
  check 'parallel: both evidenced dispositions satisfy the answers gate' "$(jq -r '[.history[-1].gates[]? | select(.gate == "answers")] | length' "$ps")" 0
  check 'parallel: only the sources can close findings' "$(jq -r '[.feedback[] | select(.open) | .step] | join(" ")' "$ps")" 'qa verify-review'
  st_risk build-test-review "$ps" medium required ccccccc '["sensitive"]'
  pv 'review#2' reviewer PASS ccccccc
  pv 'qa#2' qa PASS ccccccc
  check 'parallel: independent pass/pass still requires security when classified' "$(o .step)" security
  st_vd build-test-review "$ps" PASS ccccccc
  st_vd build-test-review "$ps" PASS ccccccc
  adv build-test-review "$ps" --outcome 'done'
  check 'parallel: final engine CLI delivery completes on the fixed head' "$(o '[.status,.change.head] | join(" ")')" 'complete ccccccc'

  ps="$S/parallel-reverse/workflow.json"
  st_impl build-test-review "$ps" aaaaaaa ccccccc '[{"id":"review/F-1","status":"rejected","reason":"different behavior is intended","evidence":"spec and scenario disagree"}]'
  has 'parallel: missing QA disposition is observed independently' "$(o '.gates | tostring')" 'feedback qa/F-1 is not answered'
  st_risk build-test-review "$ps" medium not-required ccccccc
  pclaim 'qa#2' qa
  has 'parallel: QA gets the joint context and disputed reasoning' "$(o .spec)" 'spec and scenario disagree'
  pclaim 'review#2' reviewer
  has 'parallel: the original reviewer receives disputed reasoning' "$(o .spec)" 'spec and scenario disagree'
  has 'parallel: the next review is bound to the delta' "$(o .spec)" 'bbbbbbb..ccccccc'
  lacks 'parallel: the review spec does not take unrelated QA items' "$(o .spec)" 'QA catches failing flow'
  pv 'review#2' reviewer FAIL ccccccc 'review/F-1:IMPORTANT:Reviewer still reproduces defect'
  pv 'qa#2' qa PASS ccccccc
  pclaim 'verify-review#2' verifier
  has 'parallel: verifier receives the rejected evidence' "$(o .spec)" 'spec and scenario disagree'
  pverify 'verify-review#2' PASS ccccccc '[]' '[{"id":"review/F-1","reason":"intended","evidence":"confirmed against the brief"}]'
  check 'parallel: a disproved dispute spends no new fix round' "$(o '[.step, .loops["review-fix"].used] | join(" ")')" 'ship 1'
  check 'parallel: disproved finding closes only on independent judgment' "$(jq -r '[.feedback[] | select(.open)] | length' "$ps")" 0
  check 'parallel: disagreement reasons and the final drop survive in retro' "$(jq -rs '[.[] | select(.id=="review/F-1") | .event] | join(" ")' "$(dirname "$ps")/retro.jsonl")" 'finding confirmed answer finding dropped'
  "$FIX_SRC/bin/fm-retro" report --root "$S" > "$T/parallel-retro" 2>&1
  check 'parallel: the existing retro reader accepts sourced records' "$?" 0

  ps="$S/parallel-no-head/workflow.json"
  adv build-test-review "$ps" --task 'implementation report without a commit' --parallel
  st_impl build-test-review "$ps" - -
  check 'parallel: a commitless implementation goes to classification without a head' \
    "$(o '[.step,.change] | @json')" '["classify",null]'
  st_risk build-test-review "$ps" medium not-required bbbbbbb
  check 'parallel: no accepted implementation head escalates without a fork or assignment' \
    "$(o '[.status,has("fork"),.assignment,.escalation.reason] | @json')" \
    '["escalated",false,null,"parallel QA and review require an accepted implementation head"]'

  ps="$S/parallel-retry/workflow.json"
  parallel_start || return
  pv 'qa#1' qa PASS bbbbbbb
  pv 'review#1' reviewer FAIL ccccccc 'STALE:BLOCKER:Wrong head'
  check 'parallel: a stale finding keeps QA held and returns only review' "$(o '[.fork.members[] | [.round,.held,.assignment.next] | join(":")] | join(" ")')" 'qa#1:true:await review#2:false:send'
  f=$(nf); printf 'not a verdict\n' > "$f"
  precord 'review#2' reviewer "$f"
  check 'parallel: malformed report is a retry, not a finding' "$(o '.fork.members[1].round')" 'review#3'
  pv 'review#3' reviewer PASS -
  check 'parallel: three invalid reports escalate, never route to fix' "$(o .status)" escalated
  check 'parallel: wrong, malformed and headless reports never become findings' "$(jq -rs '[.[] | select(.event=="finding")] | length' "$(dirname "$ps")/retro.jsonl")" 0

  ps="$S/parallel-collision/workflow.json"
  parallel_start || return
  pv 'review#1' reviewer FAIL bbbbbbb 'F-1:IMPORTANT:Raw id' 'review/F-1:IMPORTANT:Qualified id'
  check 'parallel: a qualification collision retries only the reviewer' \
    "$(o '[.fork.members[] | "\(.round):\(.held):\(.assignment.next)"] | join(" ")')" \
    'qa#1:false:launch review#2:false:send'
  check 'parallel: a qualification collision records a redo and its reason' \
    "$(jq -r '.history[-1] | [.step,.outcome,.reason] | join(": ")' "$ps")" \
    'review: redo: feedback ids collide after source qualification'
  check 'parallel: a colliding report records no finding' \
    "$(jq -rs '[.[] | select(.event == "finding")] | length' "$(dirname "$ps")/retro.jsonl")" 0

  for order in qa review verifier; do
    ps="$S/parallel-block-$order/workflow.json"
    parallel_start || return
    case $order in
      qa) pv 'review#1' reviewer PASS bbbbbbb; pv 'qa#1' qa BLOCKED - 'ENV:BLOCKER:Missing test service' ;;
      review) pv 'qa#1' qa FAIL bbbbbbb 'QA-1:IMPORTANT:QA failed'; pv 'review#1' reviewer BLOCKED bbbbbbb 'ENV:BLOCKER:Cannot judge' ;;
      verifier) pv 'review#1' reviewer FAIL bbbbbbb 'REV-1:IMPORTANT:Review found a defect'; pv 'qa#1' qa FAIL bbbbbbb 'QA-1:IMPORTANT:QA failed'; pv 'verify-review#1' verifier BLOCKED - 'ENV:BLOCKER:Cannot confirm' ;;
    esac
    check "parallel: genuine $order blocker escalates without a retry" "$(o .status)" escalated
    check "parallel: the other fork outcome survives $order blocker" "$(jq -r '[.history[] | select(.step=="qa" or .step=="review") | .step] | join(" ")' "$ps")" 'qa review'
  done

  ps="$S/parallel-redirect/workflow.json"
  parallel_start || return
  pv 'qa#1' qa CHANGE-DIRECTION bbbbbbb 'PREMISE:BLOCKER:Brief premise is wrong'
  pv 'review#1' reviewer BLOCKED - 'ENV:BLOCKER:Missing service'
  check 'parallel: QA direction wins over a simultaneous review blocker' "$(o .step)" redirect
  has 'parallel: selected direction survives recording the other member' "$(o .spec)" 'Brief premise is wrong'

  ps="$S/parallel-qa-only/workflow.json"
  parallel_start || return
  pv 'qa#1' qa FAIL bbbbbbb 'QA-1:IMPORTANT:QA still fails'
  pv 'review#1' reviewer FAIL bbbbbbb 'REV-1:IMPORTANT:Review suspects a problem'
  pv 'verify-review#1' verifier PASS ccccccc
  check 'parallel: stale verifier cannot discard the pending QA finding' "$(o '[.step,.iteration] | join(" ")')" 'verify-review 2'
  pverify 'verify-review#2' PASS bbbbbbb "$(items_json 'review/REV-1:OPTIONAL:Only a nit')" '[]'
  check 'parallel: a nonblocking confirmation stays a note and spends no review round' "$(o '[.step, .loops["review-fix"].used, .inputs[].items[]?.id, .notes[].items[].id] | join(" ")')" 'implement 0 qa/QA-1 review/REV-1'

  ps="$S/parallel-single-sources/workflow.json"
  parallel_start || return
  pv 'qa#1' qa FAIL bbbbbbb 'QA-1:IMPORTANT:QA catches the only defect'
  pv 'review#1' reviewer PASS bbbbbbb
  check 'parallel: QA-only packet after a real review pass' "$(o '[.step,.inputs[].items[]?.id] | join(" ")')" 'implement qa/QA-1'
  st_impl build-test-review "$ps" aaaaaaa ccccccc '[{"id":"qa/QA-1","status":"rejected","reason":"working as intended"}]'
  has 'parallel: a rejection without evidence is observed, not enforced' "$(o '.gates | tostring')" 'feedback qa/QA-1 is rejected without independent evidence'
  st_risk build-test-review "$ps" medium not-required ccccccc
  pclaim 'review#2' reviewer
  has 'parallel: review PASS on a QA-failing head is the next delta anchor' "$(o .spec)" 'bbbbbbb..ccccccc'
  pclaim 'qa#2' qa
  has 'parallel: QA receives its own rejection' "$(o .spec)" 'working as intended'
  pv 'review#2' reviewer FAIL ccccccc 'REV-1:IMPORTANT:Review found a defect in the delta'
  pv 'qa#2' qa PASS ccccccc
  pverify 'verify-review#1' FAIL ccccccc "$(items_json 'review/REV-1:IMPORTANT:Review defect confirmed')" '[]'
  check 'parallel: a QA PASS yields a review-only packet after verification' "$(o '[.step,.inputs[].items[]?.id] | join(" ")')" 'implement review/REV-1'
  st_impl build-test-review "$ps" aaaaaaa ddddddd '[{"id":"review/REV-1","status":"rejected","reason":"intended by contract","evidence":"contract probe passes"}]'
  st_risk build-test-review "$ps" medium not-required ddddddd
  pclaim 'review#3' reviewer
  has 'parallel: review gets the disagreement before withdrawing it' "$(o .spec)" 'intended by contract'
  pv 'review#3' reviewer PASS ddddddd
  pv 'qa#3' qa PASS ddddddd
  check 'parallel: source withdrawal closes the prior verified finding without another fix' \
    "$(o '[.step,.loops["review-fix"].used] | join(" ")')/$(jq -r '[.feedback[] | select(.open)] | length' "$ps")" 'ship 1/0'
  check 'parallel: withdrawal keeps the rejection and reason in retro' \
    "$(jq -rs '[.[] | select(.event=="answer" and .id=="review/REV-1") | .detail.reason] | join(" ")' "$(dirname "$ps")/retro.jsonl")" 'intended by contract'

  ps="$S/parallel-cap/workflow.json"
  parallel_start || return
  head=bbbbbbb
  for i in 1 2 3 4; do
    if [ "$i" = 2 ]; then
      pv "qa#$i" qa FAIL "$head" 'review/F-1:IMPORTANT:QA independently reproduces the review item'
    else pv "qa#$i" qa FAIL "$head" 'QA-1:IMPORTANT:QA still fails'; fi
    pv "review#$i" reviewer FAIL "$head" 'review/F-1:IMPORTANT:Review remains contested'
    pverify "verify-review#$i" FAIL "$head" "$kept" '[]'
    if [ "$i" != 4 ]; then
      if [ "$i" = 2 ]; then
        check 'parallel: same lineage keeps both source reports but only one qualified ID' "$(o '[.inputs[].items[]? | "\(.source.step):\(.id)"] | join(" ")')" 'qa:review/F-1 review:review/F-1'
        check 'parallel: both sources retain the earlier disposition' "$(o '[.inputs[].items[]?.previous.reason] | unique | join(" ")')" 'not a defect'
        answers='[{"id":"review/F-1","status":"rejected","reason":"not a defect","evidence":"ran both probes"}]'
      else
        check 'parallel: contested item retains its qualified ID' "$(o '[.inputs[].items[]?.id] | join(" ")')" 'qa/QA-1 review/F-1'
        answers='[{"id":"qa/QA-1","status":"fixed","evidence":"ran QA probe"},{"id":"review/F-1","status":"rejected","reason":"not a defect","evidence":"ran review probe"}]'
      fi
      head="cccccc$i"
      st_impl build-test-review "$ps" aaaaaaa "$head" "$answers"
      check 'parallel: evidenced dispositions satisfy the distinct-ID gate' "$(o '[.gates[] | select(.gate=="answers")] | length')" 0
      st_risk build-test-review "$ps" medium not-required "$head"
    fi
  done
  check 'parallel: both exhausted loops stop one joined packet before another fix' "$(o '[.step,.stepBack.loop,.loops["qa-fix"].used,.loops["review-fix"].used] | join(" ")')" 'step-back qa-fix 3 3'
  has 'parallel: step-back sees the implementer disagreement' "$(o .spec)" 'not a defect'
  check 'parallel: log attributes both exhausted loops' "$(jq -rs '[.[] | select(.event=="round-cap") | .detail.loop] | join(" ")' "$(dirname "$ps")/retro.jsonl")" 'qa-fix review-fix'
  st_impl build-test-review "$ps" aaaaaaa "$head"
  check 'parallel: step-back escalates without a fourth fix' "$(o .status)" escalated

  dir="$T/no-declaration"; mkdir -p "$dir"
  jq 'del(.parallel)' "$FEATURE_DEF" > "$dir/build-test-review.json"
  st_to_qa build-test-review "$S/serial-declared/workflow.json"
  st_to_qa "$dir/build-test-review.json" "$S/serial-undeclared/workflow.json"
  for order in declared undeclared; do
    jq -S 'walk(if type == "object" then del(.at,.report) else . end)' "$S/serial-$order/workflow.json" > "$T/serial-$order"
  done
  check 'parallel: unset is exactly the same run as no declaration' "$(cmp -s "$T/serial-declared" "$T/serial-undeclared"; echo "$?")" 0
  ps="$S/serial-declared/workflow.json"
  adv build-test-review "$ps"
  check 'parallel: serial state stays engine 3 without a fork or declaration' "$(jq -c '[.engine,has("fork"),(.definition|has("parallel"))]' "$ps")/$(o 'has("fork")')" '[3,false,false]/false'
  jq --slurpfile feature "$FEATURE_DEF" '.definition.parallel = $feature[0].parallel' \
    "$ps" > "$T/serial-with-declaration.json"
  refuse_assignment 'parallel: an engine-3 state cannot carry a declaration' 'parallel state requires engine 4' \
    build-test-review "$T/serial-with-declaration.json"
  jq 'del(.definition.parallel)' "$S/parallel-forward/workflow.json" > "$T/parallel-without-declaration.json"
  refuse_assignment 'parallel: an engine-4 state cannot omit its declaration' 'engine 4 requires an embedded parallel declaration' \
    build-test-review "$T/parallel-without-declaration.json"
  refuse_assignment 'parallel: serial review cannot precede QA' 'expected round qa#1' build-test-review "$ps" --worker fixture-reviewer --round 'review#1'
  refuse_assignment 'parallel: not an in-flight switch' 'only applies when the state file is created' build-test-review "$ps" --parallel
  for alias in plan-build-test-review bug-fix refactor ui-build-verify-review research-decide; do
    ps="$S/no-$alias/workflow.json"
    adv "$alias" "$ps" --task 'serial only' --parallel
    check "parallel: $alias refuses opt-in" "$RC" 1
    has "parallel: $alias explains the opt-in refusal" "$OUT" 'requires a build-test-review definition with a parallel declaration'
    check "parallel: $alias leaves no state after refusing opt-in" "$([ -e "$ps" ] && echo yes || echo no)" no
    check "parallel: $alias still has no declaration" "$("$W" show "$alias" | jq .parallel)" null
  done
}

# The current definition has no verifier: a review FAIL joins QA directly into one fix packet, and a
# rejected review item returns to the reviewer, whose next verdict alone closes it.
parallel_direct_cases() {
  local ps="$S/parallel-direct/workflow.json" order
  for order in forward reverse; do
    ps="$S/parallel-direct-$order/workflow.json"
    parallel_start || return
    if [ "$order" = forward ]; then
      pv 'qa#1' qa FAIL bbbbbbb 'F-1:IMPORTANT:QA catches failing flow'
      pv 'review#1' reviewer FAIL bbbbbbb 'F-1:BLOCKER:Reviewer catches defect' 'REV-2:IMPORTANT:Reviewer suspects another defect'
    else
      pv 'review#1' reviewer FAIL bbbbbbb 'F-1:BLOCKER:Reviewer catches defect' 'REV-2:IMPORTANT:Reviewer suspects another defect'
      pv 'qa#1' qa FAIL bbbbbbb 'F-1:IMPORTANT:QA catches failing flow'
    fi
    check "parallel direct: one fix round receives both same-head sources, no verifier step ($order)" \
      "$(o '[.step, .iteration, .loops["qa-fix"].used, .loops["review-fix"].used] | join(" ")')" 'implement 2 1 1'
    check "parallel direct: every blocking review item reaches the fix, sourced to the reviewer ($order)" \
      "$(o '[.inputs[].items[]? | [.id, .originalId, .source.step, .source.commit, .verification]] | @json')" \
      '[["qa/F-1","F-1","qa","bbbbbbb",null],["review/F-1","F-1","review","bbbbbbb",null],["review/REV-2","REV-2","review","bbbbbbb",null]]'
    has "parallel direct: the implementer must reproduce or trace each item first ($order)" "$(o .spec)" 'Independently reproduce or trace each finding before accepting it'
    check "parallel direct: one join records both sources ($order)" \
      "$(jq -cs '[.[] | select(.event == "join") | [.detail.head, .detail.ids, .detail.verifier]]' "$(dirname "$ps")/retro.jsonl")" \
      '[["bbbbbbb",{"qa":["qa/F-1"],"review":["review/F-1","review/REV-2"]},null]]'
  done
  for order in forward reverse; do
    jq -S 'walk(if type == "object" then del(.at,.report,.openedAt,.receivedAt) else . end)' "$S/parallel-direct-$order/workflow.json" > "$T/parallel-direct-$order"
  done
  check 'parallel direct: result state is independent of arrival order' "$(cmp -s "$T/parallel-direct-forward" "$T/parallel-direct-reverse"; echo "$?")" 0
  ps="$S/parallel-direct-forward/workflow.json"
  st_impl build-test-review "$ps" aaaaaaa ccccccc \
    '[{"id":"qa/F-1","status":"fixed","evidence":"QA scenario now passes"},{"id":"review/F-1","status":"fixed","evidence":"the QA fix also passes the review scenario"},{"id":"review/REV-2","status":"rejected","reason":"the suspected path is unreachable","evidence":"rg -n handler src: one registration, guarded at src/app.py:7"}]'
  check 'parallel direct: evidenced answers satisfy the answers gate' "$(jq -r '[.history[-1].gates[]? | select(.gate == "answers")] | length' "$ps")" 0
  check 'parallel direct: only the sources can close findings' "$(jq -r '[.feedback[] | select(.open) | .step] | join(" ")' "$ps")" 'qa review'
  st_risk build-test-review "$ps" medium not-required ccccccc
  pclaim 'review#2' reviewer
  has 'parallel direct: the reviewer receives its disputed item with the evidence' "$(o .spec)" 'Disputed findings: you raised these'
  has 'parallel direct: ... naming the rejected id and reason' "$(o .spec)" '"answer":{"id":"review/REV-2","status":"rejected","reason":"the suspected path is unreachable"'
  local f; f=$(nf)
  { printf '```verdict\n'
    jq -n '{verdict:"PASS", commit:"ccccccc", feedback:[], dropped:[{id:"REV-2", reason:"not-reproducible", evidence:"traced src/app.py:7: the guard holds"}]}'
    printf '```\n'; } > "$f"
  precord 'review#2' reviewer "$f"
  pv 'qa#2' qa PASS ccccccc
  check 'parallel direct: the reviewer withdrawal closes the dispute without another fix' \
    "$(o '[.step, .loops["review-fix"].used] | join(" ")')/$(jq -r '[.feedback[] | select(.open)] | length' "$ps")" 'ship 1/0'
  check 'parallel direct: the coverage gate saw every dispute accounted for' \
    "$(jq -c '[.history[] | select(.step == "review") | .gates[]? | select(.gate == "coverage")] | length' "$ps")" 0
  check 'parallel direct: retro keeps the rejection and the withdrawal' \
    "$(jq -rs '[.[] | select(.id=="review/REV-2") | .event] | join(" ")' "$(dirname "$ps")/retro.jsonl")" 'finding answer dropped'

  ps="$S/parallel-direct-review-only/workflow.json"
  parallel_start || return
  pv 'qa#1' qa PASS bbbbbbb
  pv 'review#1' reviewer FAIL bbbbbbb 'REV-1:IMPORTANT:Review defect'
  check 'parallel direct: a QA PASS and review FAIL yields a review-only packet in one review round' \
    "$(o '[.step, .loops["qa-fix"].used, .loops["review-fix"].used, (.inputs[].items[]?.id)] | join(" ")')" 'implement 0 1 review/REV-1'
}

parallel_direct_definition_cases() {
  expect_invalid 'direct parallel review fail without a loop' '.steps.review.on.fail = "implement"' \
    'second member fail must route straight to its verifier, or both member fail routes must use distinct loops to the same fix step'
  expect_invalid 'direct parallel review fail sharing the QA loop' '.steps.review.on.fail.loop = "qa-fix"' 'distinct loops to the same fix step'
  expect_invalid 'direct parallel review fail to another step' '.steps.review.on.fail.to = "classify"' 'distinct loops to the same fix step'
}

parallel_definition_cases() {
  local army="$T/parallel-mutable-role" out rc
  local other="$T/fx/parallel-on-bug-fix/bug-fix.json"
  mkdir -p "$(dirname "$other")"
  workflow_definition "$WF/bug-fix.json" | jq --slurpfile feature "$FEATURE_DEF" \
    '.parallel = $feature[0].parallel' > "$other"
  out=$("$W" validate "$other" 2>&1); rc=$?
  check 'validate rejects a parallel declaration on another workflow' "$rc" 1
  has 'validate explains which workflow can declare parallel QA' "$out" 'parallel is only supported by build-test-review'
  expect_invalid 'parallel unknown step' '.parallel.steps[1] = "unknown"' 'unknown step'
  expect_invalid 'parallel one step' '.parallel.steps |= .[:1]' 'exactly two'
  expect_invalid 'parallel three steps' '.parallel.steps += ["ship"]' 'exactly two'
  expect_invalid 'parallel duplicate step' '.parallel.steps = ["qa","qa"]' 'duplicate items'
  expect_invalid 'parallel risk step' '.parallel.steps[0] = "classify"' 'work verdict'
  expect_invalid 'parallel committing step' '.parallel.steps[0] = "implement"' 'work verdict'
  expect_invalid 'parallel same alias' '.steps.review.role = "qa"' 'distinct role aliases'
  expect_invalid 'parallel member is verifier' '.parallel.steps[1] = "verify-review"' 'must not verify'
  expect_invalid 'parallel missing change' '.steps.review.input |= map(select(.from != "change"))' 'must take change'
  expect_invalid 'parallel reversed' '.parallel.steps |= reverse' 'pass must route straight'
  expect_invalid 'parallel not adjacent' '.parallel.steps[1] = "ship"' 'pass must route straight'
  expect_invalid 'parallel starts at member' '.start = "qa"' 'must not be the start'
  expect_invalid 'parallel skips verifier' '.steps.review.on.fail = "ship"' 'must route straight to its verifier'
  expect_invalid 'parallel verifier sharing the reviewer slot' '.steps["verify-review"].role = "reviewer"' 'verifier must use an independent slot'
  expect_invalid 'parallel verifier sharing the QA fix loop' '.steps["verify-review"].on.fail.loop = "qa-fix"' 'must use distinct loops'
  expect_invalid 'parallel different fix routes' '.steps.qa.on.fail.to = "classify"' 'same fix step'
  expect_invalid 'parallel blank instruction' '.parallel.fixInstruction = " "' 'fixInstruction must not be blank'
  expect_invalid 'parallel unknown key' '.parallel.extra = true' 'parallel.extra is an unknown key'
  mkdir -p "$army"; cp -R "$FIX_SRC/roles" "$army"
  jq '.roles.qa.mutates = "worktree"' "$FIX_SRC/roles/manifest.json" > "$army/roles/manifest.json"
  out=$(FM_CONFIG_ROOT="$army" "$W" validate "$FEATURE_DEF" 2>&1); rc=$?
  check 'validate rejects a parallel member with a mutating role' "$rc" 1
  has 'validate explains the read-only member requirement' "$out" 'must have a read-only role and slot'
}
