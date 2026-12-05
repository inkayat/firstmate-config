# shellcheck shell=bash
# Sourced by workflows.sh. Review and security findings go straight to the implementer, who
# reproduces or traces each one; a rejection or a severity challenge (holds) goes back to the judge
# that raised it, and only that judge's next verdict closes the finding. Also: the sequential step
# count of the legacy verifier shape, the serial shape and the default judge group on the same
# defects, and that runs started on the legacy shape keep it.

# Runs started before the verifier steps were removed embed this shape; build it once for every
# code-review workflow (tests/legacy-verifier.jq).
LEGACY_ROOT="$T/wfroot-legacy"
mkdir -p "$LEGACY_ROOT"
for _w in build-test-review plan-build-test-review bug-fix refactor ui-build-verify-review; do
  workflow_definition "$WF/$_w.json" | jq -f "$FIX_SRC/tests/legacy-verifier.jq" > "$LEGACY_ROOT/$_w.json" || exit 1
done
LEGACY_DEF="$LEGACY_ROOT/build-test-review.json"
cp "$WF/research-decide.json" "$LEGACY_ROOT/"
# Runs started before the judge group became the default embed their serial definitions (engine 3);
# the serial routing cases pin what those runs still do.
SERIAL_ROOT="$T/wfroot-serial"
mkdir -p "$SERIAL_ROOT"
for _w in build-test-review plan-build-test-review bug-fix refactor ui-build-verify-review; do
  workflow_definition "$WF/$_w.json" | jq 'del(.parallel)' > "$SERIAL_ROOT/$_w.json" || exit 1
done
cp "$WF/research-decide.json" "$SERIAL_ROOT/"
# Runs that opted into the earlier two-member qa/review group on the legacy verifier shape (engine 4).
LEGACY_PAR_ROOT="$T/wfroot-legacy-parallel"
LEGACY_PAR_DEF="$LEGACY_PAR_ROOT/build-test-review.json"
mkdir -p "$LEGACY_PAR_ROOT"
jq --slurpfile shared "$WF/shared/code-review.json" \
  '.parallel = {steps: ["qa", "review"], fixInstruction: $shared[0].parallel.fixInstruction}' "$LEGACY_DEF" > "$LEGACY_PAR_DEF" || exit 1
# Sequential stages of a run: its recorded steps, with each joined group counted once.
adj_stages() { echo $(( $(jq '.history | length' "$1") - $(jq -s '[.[] | select(.event == "join") | (.detail.members | length) - 1] | add // 0' "$(dirname "$1")/retro.jsonl") )); }

adj_open() { jq -c '[.feedback[] | select(.open) | .items[].id]' "$1"; }
adj_path() { jq -r '[.history[] | "\(.step):\(.outcome)"] | join(" ")' "$1"; }
adj_retro() { jq -rsc "$2" "$(dirname "$1")/retro.jsonl"; }
# adj_verdict <file> <PASS|FAIL> <commit> <feedback-json> <dropped-json>
adj_verdict() {
  { printf 'Re-evaluated on the head.\n\n```verdict\n'
    jq -n --arg v "$2" --arg c "$3" --argjson f "$4" --argjson d "$5" '{verdict: $v, commit: $c, feedback: $f, dropped: $d}'
    printf '```\n'; } > "$1"
}

adjudication_cases() {
  local st f answers out rc army
  # A-D and F pin the serial adjudication routing in-flight engine-3 runs keep; the default group's
  # adjudication is covered by the group and parallel direct cases.
  local FM_WORKFLOWS_ROOT="$SERIAL_ROOT"; export FM_WORKFLOWS_ROOT
  # A. one real and one false finding: the real one is fixed in one round, the false one is
  #    rejected with evidence and the reviewer withdraws it.
  st=$S/adj-a/workflow.json
  st_to_qa $BTR "$st" medium not-required 'ADJ-A'
  st_vd $BTR "$st" PASS bbbbbbb
  st_vd $BTR "$st" FAIL bbbbbbb 'REV-1:IMPORTANT:refunds are added with the wrong sign:wrong-sign' \
    'REV-2:IMPORTANT:a null caller crashes the parser:null-input' 'REV-3:OPTIONAL:rename x'
  check 'adjudication: a review FAIL goes straight to the implementer (no verifier step), one bounded round' \
    "$(o '"\(.step) \(.roleName) \(.loops["review-fix"].used)"')" 'implement senior-fullstack 1'
  check 'adjudication: the implementer receives every blocking review finding verbatim' \
    "$(o '.inputs[] | select(.name == "feedback") | .items | map(.id)' | fb .)" '["REV-1","REV-2"]'
  has 'adjudication: ... and must reproduce or trace each one before accepting it' "$(o .spec)" 'before you accept any finding, reproduce it'
  has 'adjudication: ... and is told a rejection does not close the finding' "$(o .spec)" 'does not close the finding'
  answers='[{"id":"REV-1","status":"fixed","evidence":"bash tests/refund.sh: red before (-5 != 5), green after"},
            {"id":"REV-2","status":"rejected","reason":"the caller validates: parse() is only reached through load()","evidence":"rg -n \"parse(\" src: one call at src/load.py:8, after the None check at src/load.py:6; python -c \"load(None)\" raises ValueError before parse"}]'
  st_impl $BTR "$st" bbbbbbb ccccccc "$answers"
  check 'adjudication: evidenced fixed and rejected answers satisfy the answers gate' \
    "$(jq -c '[.history[-1].gates[]? | select(.gate == "answers")] | length' "$st")" 0
  check 'adjudication: the implementer cannot close a finding: both review findings stay open' "$(adj_open "$st")" '["REV-1","REV-2"]'
  st_risk $BTR "$st" medium not-required ccccccc
  st_vd $BTR "$st" PASS ccccccc
  check 'adjudication: the rejection returns to the reviewer that raised it' "$(o '"\(.step) \(.roleName)"')" 'review code-reviewer'
  has 'adjudication: ... as a disputed finding' "$(o .spec)" 'Disputed findings: you raised these'
  has 'adjudication: ... carrying the implementer reason and evidence' "$(o .spec)" '"answer":{"id":"REV-2","status":"rejected","reason":"the caller validates: parse() is only reached through load()","evidence":"rg -n'
  lacks 'adjudication: ... and a fixed finding is not disputed' "$(o .spec)" '"answer":{"id":"REV-1"'
  has 'adjudication: the reviewer is told only its verdict closes the finding' "$(o .spec)" 'The implementer never closes a finding'
  f=$(nf); adj_verdict "$f" PASS ccccccc '[]' '[{"id":"REV-2","reason":"not-reproducible","evidence":"ran python -c \"load(None)\": ValueError at src/load.py:6 before parse; the scenario cannot occur"}]'
  adv $BTR "$st" --report "$f"
  check 'adjudication: the reviewer withdraws the false finding: no second fix round' "$(o '"\(.step) \(.loops["review-fix"].used)"')" 'ship 1'
  check 'adjudication: ... and its verdict closed every finding' "$(adj_open "$st")" '[]'
  check 'adjudication: an accounted dispute logs no coverage problem' "$(jq -c '[.history[-1].gates[]?] | length' "$st")" 0
  st_vd $BTR "$st" PASS ccccccc
  adv $BTR "$st" --outcome done
  check 'adjudication: the real finding was fixed in one round and the run completed' "$(o '"\(.status) \(.loops["review-fix"].used)"')" 'complete 1'
  check 'adjudication: the exact path has no verifier step' "$(adj_path "$st")" \
    'implement:done classify:medium qa:pass review:fail implement:done classify:medium qa:pass review:pass ship:pass deliver:done'
  check 'adjudication: retro keeps the rejection with its reason' \
    "$(adj_retro "$st" '[.[] | select(.event == "answer") | [.id, .disposition]]')" '[["REV-1","fixed"],["REV-2","rejected"]]'
  check 'adjudication: retro records the withdrawal by the judge that raised it' \
    "$(adj_retro "$st" '[.[] | select(.event == "dropped") | [.id, .step, .role, .detail.reason]]')" '[["REV-2","review","code-reviewer","not-reproducible"]]'

  # B. the judge declines a rejection: the finding stays open and costs a second bounded round.
  st=$S/adj-b/workflow.json
  st_to_qa $BTR "$st" medium not-required 'ADJ-B'
  st_vd $BTR "$st" PASS bbbbbbb
  st_vd $BTR "$st" FAIL bbbbbbb 'REV-1:BLOCKER:the token is logged:secret-in-log'
  st_impl $BTR "$st" bbbbbbb ccccccc '[{"id":"REV-1","status":"rejected","reason":"the log line is debug only","evidence":"grep -n token src/log.py: line 9 is under if DEBUG"}]'
  st_risk $BTR "$st" medium not-required ccccccc
  st_vd $BTR "$st" PASS ccccccc
  st_vd $BTR "$st" FAIL ccccccc 'REV-1:BLOCKER:the token is logged because DEBUG defaults to true in config/prod.toml line 3:secret-in-log'
  check 'adjudication: a declined rejection goes back to the implementer for a second round' \
    "$(o '"\(.step) \(.loops["review-fix"].used)"')" 'implement 2'
  check 'adjudication: ... with the judge kept finding, still open' "$(o '.inputs[] | select(.name == "feedback") | .items | map(.id)' | fb .)" '["REV-1"]'
  # a judge that ignores the dispute is observed, never silently accepted
  st=$S/adj-b2/workflow.json
  st_to_qa $BTR "$st" medium not-required 'ADJ-B2'
  st_vd $BTR "$st" PASS bbbbbbb
  st_vd $BTR "$st" FAIL bbbbbbb 'REV-1:BLOCKER:the token is logged:secret-in-log'
  st_impl $BTR "$st" bbbbbbb ccccccc '[{"id":"REV-1","status":"rejected","reason":"the log line is debug only"}]'
  check 'adjudication: a rejection without independent evidence is observed by the answers gate' \
    "$(jq -r '.history[-1].gates[] | select(.gate == "answers") | "\(.status): \(.problems[0])"' "$st")" \
    'would-block: feedback REV-1 is rejected without independent evidence'
  st_risk $BTR "$st" medium not-required ccccccc
  st_vd $BTR "$st" PASS ccccccc
  st_vd $BTR "$st" PASS ccccccc
  check 'adjudication: a judge verdict that leaves a dispute unaccounted for is observed by the coverage gate' \
    "$(jq -r '.history[-1].gates[] | "\(.gate) \(.status): \(.problems[0])"' "$st")" \
    'coverage would-block: disputed finding REV-1 (rejected by the implementer) is in neither feedback nor dropped: keep it under the same id with evidence or withdraw it with evidence'

  # C. a severity challenge (holds) takes the same route: accepted, it lands at the proposed severity;
  #    declined, the finding stays open at its original severity.
  for outcome in accept decline; do
    st=$S/adj-c-$outcome/workflow.json
    st_to_qa $BTR "$st" medium not-required "ADJ-C-$outcome"
    st_vd $BTR "$st" PASS bbbbbbb
    st_vd $BTR "$st" FAIL bbbbbbb 'REV-1:BLOCKER:the cache key ignores the locale:cache-key'
    st_impl $BTR "$st" bbbbbbb ccccccc '[{"id":"REV-1","status":"holds","severity":"OPTIONAL","reason":"only the admin preview path builds that key and it has one locale","evidence":"rg -n cache_key src: one caller at src/admin/preview.py:14; config/admin.toml:2 pins locale = \"en\""}]'
    check "adjudication ($outcome): an evidenced severity challenge satisfies the answers gate" \
      "$(jq -c '[.history[-1].gates[]? | select(.gate == "answers")] | length' "$st")" 0
    check "adjudication ($outcome): the challenged finding stays open at its original severity" \
      "$(jq -c '[.feedback[] | select(.open) | .items[] | [.id, .severity]]' "$st")" '[["REV-1","BLOCKER"]]'
    st_risk $BTR "$st" medium not-required ccccccc
    st_vd $BTR "$st" PASS ccccccc
    has "adjudication ($outcome): the reviewer receives the challenge and the proposed severity" "$(o .spec)" '"answer":{"id":"REV-1","status":"holds","severity":"OPTIONAL","reason":"only the admin preview path'
    if [ "$outcome" = accept ]; then
      st_vd $BTR "$st" PASS ccccccc 'REV-1:OPTIONAL:the cache key ignores the locale (admin preview only)'
      check 'adjudication (accept): the finding lands at the proposed severity as a note, no second round' \
        "$(o '"\(.step) \(.loops["review-fix"].used)"')/$(jq -c '[.notes[].items[] | [.id, .severity]]' "$st")" 'ship 1/[["REV-1","OPTIONAL"]]'
    else
      st_vd $BTR "$st" FAIL ccccccc 'REV-1:BLOCKER:the cache key ignores the locale and src/api/report.py line 40 also builds it per user'
      check 'adjudication (decline): the finding stays open at its original severity, a second bounded round' \
        "$(o '"\(.step) \(.loops["review-fix"].used)"')/$(o '.inputs[] | select(.name == "feedback") | .items | map([.id, .severity])' | fb .)" 'implement 2/[["REV-1","BLOCKER"]]'
    fi
  done
  check 'adjudication: retro records the severity challenge and the proposed severity' \
    "$(adj_retro "$S/adj-c-accept/workflow.json" '[.[] | select(.event == "answer") | [.id, .disposition, .detail.severity]]')" '[["REV-1","holds","OPTIONAL"]]'
  st=$S/adj-c-same/workflow.json
  st_to_qa $BTR "$st" medium not-required 'ADJ-C-SAME'
  st_vd $BTR "$st" PASS bbbbbbb
  st_vd $BTR "$st" FAIL bbbbbbb 'REV-1:IMPORTANT:the cache key ignores the locale'
  st_impl $BTR "$st" bbbbbbb ccccccc '[{"id":"REV-1","status":"holds","severity":"IMPORTANT","reason":"x","evidence":"y"}]'
  has 'adjudication: a challenge that proposes the severity the finding already has is observed' \
    "$(jq -r '.history[-1].gates[] | select(.gate == "answers") | .problems[0]' "$st")" 'holds at IMPORTANT, the severity it already has'
  f=$(nf); rres "$f" done bbbbbbb ccccccc '[{"id":"REV-1","status":"holds","reason":"no severity named","evidence":"y"}]'
  check 'adjudication: a holds answer must name the proposed severity' "$("$W" result "$f" | jq -r '.problems[0]')" \
    'answers[0] holds: severity must be the proposed BLOCKER, IMPORTANT, OPTIONAL or PRE-EXISTING'
  f=$(nf); rres "$f" done bbbbbbb ccccccc '[{"id":"REV-1","status":"fixed","severity":"OPTIONAL","evidence":"y"}]'
  check 'adjudication: only a holds answer carries a severity' "$("$W" result "$f" | jq -r '.problems[0]')" \
    'answers[0]: severity is only for holds (a severity challenge)'

  # D. security findings take the same direct route, and security re-evaluates its own disputes.
  st=$S/adj-d/workflow.json
  st_to_qa $BTR "$st" high required 'ADJ-D'
  st_vd $BTR "$st" PASS bbbbbbb
  st_vd $BTR "$st" PASS bbbbbbb
  st_vd $BTR "$st" FAIL bbbbbbb 'SEC-1:BLOCKER:the upload path is joined unsanitized:path-traversal'
  check 'adjudication: a security FAIL goes straight to the implementer (no verify-security step)' \
    "$(o '"\(.step) \(.loops["review-fix"].used)"')" 'implement 1'
  st_impl $BTR "$st" bbbbbbb ccccccc '[{"id":"SEC-1","status":"rejected","reason":"the name is a server-generated uuid","evidence":"src/upload.py:20 sets name = uuid4().hex before the join at :31; no request field reaches it"}]'
  st_risk $BTR "$st" high required ccccccc
  st_vd $BTR "$st" PASS ccccccc
  st_vd $BTR "$st" PASS ccccccc
  check 'adjudication: the dispute returns to security' "$(o .step)" security
  has 'adjudication: ... with the implementer evidence' "$(o .spec)" 'server-generated uuid'
  f=$(nf); adj_verdict "$f" PASS ccccccc '[]' '[{"id":"SEC-1","reason":"not-reproducible","evidence":"traced src/upload.py:20-31: only uuid4().hex reaches the join"}]'
  adv $BTR "$st" --report "$f"
  check 'adjudication: security withdraws its finding -> ship, no open finding' "$(o .step)/$(adj_open "$st")" 'ship/[]'

  # E. sequential steps on the same defects: the legacy verifier shape, the serial shape (the default
  #    before the judge group) and the default judge group.
  adj_drive() { # <state> <security>: one real review finding fixed in one round; with security, one more
    local st=$1 sec=$2 head=ccccccc
    st_to_qa $BTR "$st" medium "$sec" "STEPS-$sec"
    st_vd $BTR "$st" PASS bbbbbbb
    st_vd $BTR "$st" FAIL bbbbbbb 'REV-1:IMPORTANT:real defect'
    if [ "$(o .step)" = verify-review ]; then st_vd $BTR "$st" FAIL bbbbbbb 'REV-1:IMPORTANT:real defect'; fi
    st_impl $BTR "$st" bbbbbbb ccccccc '[{"id":"REV-1","status":"fixed","evidence":"reproduced, fixed, test green"}]'
    st_risk $BTR "$st" medium "$sec" ccccccc
    st_vd $BTR "$st" PASS ccccccc
    st_vd $BTR "$st" PASS ccccccc
    if [ "$sec" = required ]; then
      st_vd $BTR "$st" FAIL ccccccc 'SEC-1:BLOCKER:real security defect'
      if [ "$(o .step)" = verify-security ]; then st_vd $BTR "$st" FAIL ccccccc 'SEC-1:BLOCKER:real security defect'; fi
      st_impl $BTR "$st" ccccccc ddddddd '[{"id":"SEC-1","status":"fixed","evidence":"reproduced, fixed, probe green"}]'
      st_risk $BTR "$st" medium "$sec" ddddddd
      st_vd $BTR "$st" PASS ddddddd
      st_vd $BTR "$st" PASS ddddddd
      st_vd $BTR "$st" PASS ddddddd
      head=ddddddd
    fi
    st_vd $BTR "$st" PASS "$head"
    adv $BTR "$st" --outcome done
  }
  # The default group: QA, review and (when required) security judge the first head together, so the
  # security defect that serial security only reached after the review fix is found in the same round.
  adj_group_drive() { # <state> <security>
    local st=$1 sec=$2 answers='[{"id":"review/REV-1","status":"fixed","evidence":"reproduced, fixed, test green"}'
    FM_WORKFLOWS_ROOT="$WF" st_to_qa $BTR "$st" medium "$sec" "GROUP-$sec"
    st_vd $BTR "$st" PASS bbbbbbb
    st_vd $BTR "$st" FAIL bbbbbbb 'REV-1:IMPORTANT:real defect'
    if [ "$sec" = required ]; then
      st_vd $BTR "$st" FAIL bbbbbbb 'SEC-1:BLOCKER:real security defect'
      answers="$answers"',{"id":"security/SEC-1","status":"fixed","evidence":"reproduced, fixed, probe green"}'
    fi
    st_impl $BTR "$st" bbbbbbb ccccccc "$answers]"
    st_risk $BTR "$st" medium "$sec" ccccccc
    st_vd $BTR "$st" PASS ccccccc
    st_vd $BTR "$st" PASS ccccccc
    if [ "$sec" = required ]; then st_vd $BTR "$st" PASS ccccccc; fi
    st_vd $BTR "$st" PASS ccccccc
    adv $BTR "$st" --outcome done
  }
  FM_WORKFLOWS_ROOT="$LEGACY_ROOT" adj_drive "$S/steps-legacy/workflow.json" not-required
  FM_WORKFLOWS_ROOT="$LEGACY_ROOT" adj_drive "$S/steps-legacy-sec/workflow.json" required
  adj_drive "$S/steps-now/workflow.json" not-required
  adj_drive "$S/steps-now-sec/workflow.json" required
  adj_group_drive "$S/steps-group/workflow.json" not-required
  adj_group_drive "$S/steps-group-sec/workflow.json" required
  check 'steps: legacy verifier shape, one real review finding: 11 serial steps' \
    "$(jq '.history | length' "$S/steps-legacy/workflow.json"): $(adj_path "$S/steps-legacy/workflow.json")" \
    '11: implement:done classify:medium qa:pass review:fail verify-review:fail implement:done classify:medium qa:pass review:pass ship:pass deliver:done'
  check 'steps: serial shape, the same outcomes: 10 serial steps' \
    "$(jq '.history | length' "$S/steps-now/workflow.json"): $(adj_path "$S/steps-now/workflow.json")" \
    '10: implement:done classify:medium qa:pass review:fail implement:done classify:medium qa:pass review:pass ship:pass deliver:done'
  check 'steps: legacy verifier shape, one real review and one real security finding: 18 serial steps' \
    "$(jq '.history | length' "$S/steps-legacy-sec/workflow.json"): $(adj_path "$S/steps-legacy-sec/workflow.json")" \
    '18: implement:done classify:medium qa:pass review:fail verify-review:fail implement:done classify:medium qa:pass review:pass security:fail verify-security:fail implement:done classify:medium qa:pass review:pass security:pass ship:pass deliver:done'
  check 'steps: serial shape, the same outcomes: 16 serial steps' \
    "$(jq '.history | length' "$S/steps-now-sec/workflow.json"): $(adj_path "$S/steps-now-sec/workflow.json")" \
    '16: implement:done classify:medium qa:pass review:fail implement:done classify:medium qa:pass review:pass security:fail implement:done classify:medium qa:pass review:pass security:pass ship:pass deliver:done'
  check 'steps: the verifier only added steps: legacy and serial spend the same fix rounds' \
    "$(jq -cS '.loops' "$S/steps-legacy-sec/workflow.json") $(jq -cS '.loops' "$S/steps-now-sec/workflow.json")" \
    '{"direction":0,"qa-fix":0,"review-fix":2} {"direction":0,"qa-fix":0,"review-fix":2}'
  check 'steps: default group, one real review finding: 10 recorded steps in 8 sequential stages' \
    "$(jq '.history | length' "$S/steps-group/workflow.json")/$(adj_stages "$S/steps-group/workflow.json"): $(adj_path "$S/steps-group/workflow.json")" \
    '10/8: implement:done classify:medium qa:pass review:fail implement:done classify:medium qa:pass review:pass ship:pass deliver:done'
  check 'steps: default group with security: 12 recorded steps in the same 8 sequential stages (serial: 16)' \
    "$(jq '.history | length' "$S/steps-group-sec/workflow.json")/$(adj_stages "$S/steps-group-sec/workflow.json"): $(adj_path "$S/steps-group-sec/workflow.json")" \
    '12/8: implement:done classify:medium qa:pass review:fail security:fail implement:done classify:medium qa:pass review:pass security:pass ship:pass deliver:done'
  check 'steps: the group finds the review and the security defect in one fix round (serial: two)' \
    "$(jq -cS '.loops' "$S/steps-group-sec/workflow.json")" '{"direction":0,"qa-fix":0,"review-fix":1}'

  # F. a run started on the legacy shape keeps its verifier routing, role and closure rules.
  st=$S/adj-legacy/workflow.json
  FM_WORKFLOWS_ROOT="$LEGACY_ROOT" adv $BTR "$st" --task 'in flight before the change'
  check 'legacy: an in-flight run keeps the version it started with' "$(o .version)" "$(jq -r .version "$LEGACY_DEF")"
  st_impl $BTR "$st" aaaaaaa bbbbbbb
  st_risk $BTR "$st" medium not-required bbbbbbb
  st_vd $BTR "$st" PASS bbbbbbb
  st_vd $BTR "$st" FAIL bbbbbbb 'REV-1:IMPORTANT:real one' 'REV-2:IMPORTANT:style opinion'
  check 'legacy: its review FAIL still goes to the finding verifier' "$(o '"\(.step) \(.roleName)"')" 'verify-review finding-verifier'
  check 'legacy: ... with the finding-verifier handoff' "$(o .handoff)" "$("$FIX_SRC/bin/fm-role-handoff" finding-verifier)"
  f=$(nf); adj_verdict "$f" FAIL bbbbbbb "$(items_json 'REV-1:IMPORTANT:real one')" '[{"id":"REV-2","reason":"style-only","evidence":"no behaviour differs"}]'
  adv $BTR "$st" --report "$f"
  check 'legacy: only confirmed findings reach the implementer' "$(o '"\(.step) \(.inputs[] | select(.name == "feedback") | .items | map(.id) | join(","))"')" 'implement REV-1'
  check 'legacy: the verifier verdict closed the raw review findings' "$(adj_open "$st")" '["REV-1"]'
  check 'legacy: retro still records the confirmation' "$(adj_retro "$st" '[.[] | select(.event == "confirmed") | .id]')" '["REV-1"]'
  army="$T/army-no-verifier"; rm -rf "$army"; mkdir -p "$army"; cp -R "$FIX_SRC/roles" "$army/"
  rm -r "$army/roles/finding-verifier"
  jq 'del(.roles["finding-verifier"])' "$FIX_SRC/roles/manifest.json" > "$army/roles/manifest.json"
  out=$(FM_CONFIG_ROOT="$army" "$W" next $BTR "$st" 2>&1); rc=$?
  check 'legacy: without the finding-verifier role an in-flight legacy run cannot even be inspected' "$rc" 1
  has 'legacy: ... because its embedded definition binds that role' "$out" 'role alias "verifier" -> "finding-verifier": no such role'
}
