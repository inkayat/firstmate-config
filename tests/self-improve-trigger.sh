#!/usr/bin/env bash
# self-improve-trigger.sh - offline automation for bin/fm-self-improve-trigger and
# bin/fm-self-improve-ledger. At a workflow's completion the trigger queues one improver row
# per verifiable class proposal of `fm-retro propose --min-cases 2`; the ledger records
# proposed, rejected and merged only from a done improver report, a tenth-man FAIL verdict,
# the Captain's own rejection or a merge commit on the default ref. The improver writes
# nothing. Synthetic retro logs and a local Git fixture only; no model, network, real home
# or repository is touched.
# shellcheck source=tests/fixture.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
# this suite may itself run inside a task session; the ledger refuses every write there
unset FM_TASK_ID

TRIG="$FIX_SRC/bin/fm-self-improve-trigger"
LED="$FIX_SRC/bin/fm-self-improve-ledger"
R="$FIX_SRC/bin/fm-retro"

run() { OUT=$("$@" 2>&1); RC=$?; }
# log <home> <task> <json line>...: append records to <home>/data/<task>/retro.jsonl
log() {
  local home=$1 task=$2
  shift 2
  mkdir -p "$home/data/$task"
  printf '%s\n' "$@" >> "$home/data/$task/retro.jsonl"
}
finding() { # <class> [severity] [ts]: one finding record, raised by the review step
  jq -nc --arg c "$1" --arg s "${2:-BLOCKER}" --argjson ts "${3:-1}" '{ts: $ts, workflow: "build-test-review", event: "finding", step: "review", role: "code-reviewer", severity: $s, class: $c, id: "REV-1", layer: "review", caughtBy: "code-reviewer"}'
}
COMPLETE='{"ts":2,"event":"complete","detail":{"rounds":{"qa":1}}}'
rows() { # <home> <outcome>: improver rows with that outcome
  if [ -f "$1/data/retro/misc.jsonl" ]; then jq -sr --arg o "$2" '[.[] | select(.event == "improver" and .outcome == $o)] | length' "$1/data/retro/misc.jsonl"; else echo 0; fi
}
queued() { rows "$1" queued; }
misc() { cat "$1/data/retro/misc.jsonl" 2>/dev/null; }
attempt() { # <home> <class> [n]: the improver task the class's n-th (default: latest) queue row named
  jq -sr --arg c "$2" --argjson n "${3:-0}" '[.[] | select(.event == "improver" and .outcome == "queued" and .class == $c)]
    | if $n > 0 then .[$n - 1] else last end | .detail.attempt' "$1/data/retro/misc.jsonl"
}
creatable() { # <id>: a FirstMate task id: [A-Za-z0-9._-], at most 64 characters
  printf '%s' "$1" | grep -Eq '^[A-Za-z0-9._-]{1,64}$'
}
into() { # <home> <task> <file>: the report saved in that improver task's data folder; prints its path
  mkdir -p "$1/data/$2" && cp "$3" "$1/data/$2/" && printf '%s/data/%s/%s' "$1" "$2" "$(basename "$3")"
}
# report <file> <status line> [header]...: an improver report as its role defines it; each
# header is a proposal in the prose and an entry of the final proposals block, which one
# tenth-man helper of three refuted (it survives)
report() {
  local f=$1 st=$2 h
  shift 2
  { printf '%s\n\n1. Log findings: quoted.\n\n2. Proposals\n' "$st"
    for h in "$@"; do printf '%s\n  evidence: cited\n' "$h"; done
    printf '\n3. Rejected proposals: none.\nNothing was applied: proposals only.\n\n```proposals\n'
    for h in "$@"; do
      jq -nc --arg id "$(printf '%s' "$h" | sed 's/^\[\([^]]*\)\].*/\1/')" --arg c "${h#*] class }" \
        '{id: $id, class: $c, kind: "feature", scope: ["README.md"], evidence: ["t1", "t2"], tenthMan: ["survive", "refute", "survive"], change: "x"}'
    done | jq -sc '{proposals: .}'
    printf '```\n'; } > "$f"
}
DROPPED='{"ts":3,"event":"dropped","id":"REV-1"}'
verdict() { # <file> <PASS|FAIL> <header>: a tenth-man report naming the proposal it judges
  printf 'Claim: %s fixes the pattern.\nverdict: stop\n\n```verdict\n{"verdict":"%s","feedback":[{"id":"TM-1","severity":"BLOCKER","class":"unchecked-assumption","what":"the check misses the traced case (proven)","where":"proposal","rootCause":"r","layer":"spec"}]}\n```\n' "$3" "$2" > "$1"
}

# --- 1. trigger: only a completed workflow task runs propose ------------------------------
H="$T/one"
log "$H" t1 "$(finding stale-verdict)" "$COMPLETE"
log "$H" t2 "$(finding stale-verdict IMPORTANT)"
before=$(find "$T" | sort)
FM_HOME="$H" run "$TRIG" t2
check 'a task without a complete record is refused' "$RC" 1
has 'the refusal names the completion rule' "$OUT" 'has no complete record'
FM_HOME="$H" run "$TRIG" nosuch
check 'an unknown task is refused' "$RC" 1
FM_HOME="$H" run "$TRIG" a/b
check 'a task id with a slash is refused' "$RC" 1
FM_HOME="$H" run "$TRIG" .hidden
check 'a task id with a leading dot is refused' "$RC" 1
FM_HOME="$H" run "$TRIG"
check 'a missing task id is a usage error' "$RC" 2
check 'refused triggers wrote nothing' "$(find "$T" | sort)" "$before"

# --- 2. queue: a new class proposal becomes one queue row with its explicit scope -----------
log "$H" t2 "$COMPLETE"
FM_HOME="$H" run "$TRIG" t2
check 'the trigger exits 0' "$RC" 0
has 'the trigger names the command it ran' "$OUT" 'fm-retro propose --min-cases 2'
has 'a new class proposal is queued with its tasks' "$OUT" 'queued: class stale-verdict (tasks t1, t2)'
lacks 'a queued run does not say nothing queued' "$OUT" 'nothing queued'
check 'one queue row was written' "$(queued "$H")" 1
check 'the queue row carries the pattern, the source completion and the scope' \
  "$(jq -r 'select(.event == "improver") | [.outcome, .class, .detail.source, .detail.completion, (.detail.tasks | join(",")), .detail.minCases] | join("|")' "$H/data/retro/misc.jsonl")" \
  'queued|stale-verdict|t2|t2#2|t1,t2|2'
A1=$(attempt "$H" stale-verdict)
creatable "$A1" && ok "the queue row names a creatable improver task id ($A1)" || bad "the queue row's improver task id is not creatable: $A1"
has 'the queued line names the improver task to open' "$OUT" "; improver task $A1"
[ ! -e "$H/data/.improver-trigger.lock" ] && ok 'the trigger releases its lock' || bad 'the trigger left its lock behind'

# --- 3. replay and re-evaluation: the same completion never queues twice; an improver run that
#        recorded nothing leaves the pattern to the next completion ---------------------------
FM_HOME="$H" run "$TRIG" t2
check 'a replayed completion exits 0' "$RC" 0
has 'a replayed completion is skipped' "$OUT" 'skipped: class stale-verdict already queued for completion t2#2'
has 'a run that queues nothing says so' "$OUT" 'nothing queued'
check 'a replay adds no row' "$(queued "$H")" 1
FM_HOME="$H" run "$TRIG" t1
has 'with no proposal recorded, the next completion queues the pattern again' "$OUT" 'queued: class stale-verdict (tasks t1, t2)'
check 'the re-evaluation added one row' "$(queued "$H")" 2

# --- 4. the improver writes nothing: every write from a task session is refused --------------
report "$T/imp-ok.md" 'status: done' '[PROP-1] class stale-verdict'
snap=$(misc "$H")
FM_TASK_ID=imp-1 FM_HOME="$H" run "$LED" proposed stale-verdict --report "$T/imp-ok.md"
check 'a ledger write from a task session is refused' "$RC" 1
has 'the refusal names the task session' "$OUT" 'refused inside task session imp-1'
FM_TASK_ID=imp-1 FM_HOME="$H" run "$LED" rejected stale-verdict --by captain --reason 'from the improver'
check 'a rejection from a task session is refused' "$RC" 1
log "$H" t5 "$COMPLETE"
FM_TASK_ID=imp-1 FM_HOME="$H" run "$TRIG" t5
check 'a trigger from a task session is refused' "$RC" 1
FM_HOME="$H" run "$R" record --event improver --outcome handled --class stale-verdict
check 'fm-retro no longer writes improver records' "$RC" 1
check 'refused improver writes left the ledger unchanged' "$(misc "$H")" "$snap"
# a row an improver appends by hand carries no evidence and changes no state
printf '%s\n' '{"ts":3,"event":"improver","outcome":"handled","class":"stale-verdict"}' \
  '{"ts":3,"event":"improver","outcome":"merged","class":"stale-verdict"}' >> "$H/data/retro/misc.jsonl"
FM_HOME="$H" run "$TRIG" t5
has 'hand-written handled and unevidenced merged rows do not stop the queue' "$OUT" 'queued: class stale-verdict (tasks t1, t2)'

# --- 5. proposed: only a done improver report naming the queued pattern ----------------------
report "$T/imp-blocked.md" 'status: blocked' '[PROP-1] class stale-verdict'
report "$T/imp-cd.md" 'status: change-direction' '[PROP-1] class stale-verdict'
: > "$T/imp-empty.md"
report "$T/imp-none.md" 'status: done'
report "$T/imp-other.md" 'status: done' '[PROP-1] class lost-update'
report "$T/imp-twice.md" 'status: done' '[PROP-1] class stale-verdict' '[PROP-2] class stale-verdict'
snap=$(misc "$H")
for f in imp-blocked imp-cd imp-empty; do
  FM_HOME="$H" run "$LED" proposed stale-verdict --report "$T/$f.md"
  check "an unfinished improver run ($f) records nothing" "$RC" 1
  has "the refusal says the run did not complete ($f)" "$OUT" 'did not complete'
done
FM_HOME="$H" run "$LED" proposed stale-verdict --report "$T/imp-none.md"
check 'a done report without a proposal id for the pattern records nothing' "$RC" 1
has 'the refusal names the missing proposal id' "$OUT" 'no proposal id for class stale-verdict'
FM_HOME="$H" run "$LED" proposed stale-verdict --report "$T/imp-other.md"
check 'a proposal for another pattern records nothing' "$RC" 1
FM_HOME="$H" run "$LED" proposed stale-verdict --report "$T/imp-twice.md"
check 'two proposal ids for one pattern are ambiguous' "$RC" 1
FM_HOME="$H" run "$LED" proposed stale-verdict --report "$T/nosuch.md"
check 'a missing report is refused' "$RC" 1
FM_HOME="$H" run "$LED" proposed lost-update --report "$T/imp-other.md"
check 'a pattern that was never queued has no provenance to propose' "$RC" 1
has 'the refusal names the missing queue row' "$OUT" 'class lost-update is not queued'
# a candidate the improver's own helpers refuted is listed in the block too: no proposal survived
report "$T/imp-refuted.md" 'status: done' '[PROP-1] class stale-verdict'
jq -Rr 'if test("\"tenthMan\"") then sub("\\[\"survive\",\"refute\",\"survive\"\\]"; "[\"refute\",\"refute\",\"survive\"]") else . end' \
  "$T/imp-refuted.md" > "$T/imp-refuted.tmp" && mv "$T/imp-refuted.tmp" "$T/imp-refuted.md"
FM_HOME="$H" run "$LED" proposed stale-verdict --report "$T/imp-refuted.md"
check 'a candidate two of three tenth-man helpers refuted records nothing' "$RC" 1
has 'the refusal names the refutation' "$OUT" '2 of 3 tenth-man helpers refuted [PROP-1] class stale-verdict'
# the proposals block is the machine-readable source: prose alone, or text after the block, is no proposal
printf 'status: done\n\n2. Proposals\n[PROP-1] class stale-verdict\n' > "$T/imp-prose.md"
FM_HOME="$H" run "$LED" proposed stale-verdict --report "$T/imp-prose.md"
check 'a report without its proposals block records nothing' "$RC" 1
has 'the refusal names the block' "$OUT" 'does not end with its proposals block'
{ cat "$T/imp-ok.md"; printf 'one more line\n'; } > "$T/imp-tail.md"
FM_HOME="$H" run "$LED" proposed stale-verdict --report "$T/imp-tail.md"
check 'text after the proposals block records nothing' "$RC" 1
check 'refused proposals wrote nothing' "$(misc "$H")" "$snap"
FM_HOME="$H" run "$LED" proposed stale-verdict --report "$T/imp-ok.md"
check 'a report outside an improver task folder records nothing' "$RC" 1
has 'the refusal names the attempt folders' "$OUT" 'not in the data folder of an improver task opened for the current queue rows'
FM_HOME="$H" run "$LED" proposed stale-verdict --report "$(into "$H" "$A1" "$T/imp-ok.md")"
check 'a done report proposing the queued pattern is recorded' "$RC" 0
has 'the ledger names the proposal' "$OUT" 'proposed: class stale-verdict [PROP-1]'
check 'the proposed row binds the proposal id to the report digest' \
  "$(jq -r 'select(.outcome == "proposed") | [.class, .detail.proposal, (.detail.reportSha256 | length)] | join("|")' "$H/data/retro/misc.jsonl")" \
  'stale-verdict|PROP-1|64'
FM_HOME="$H" run "$LED" proposed stale-verdict --report "$T/imp-ok.md"
check 'a replayed proposal is refused' "$RC" 1
has 'the replay refusal names the state' "$OUT" 'class stale-verdict is in flight ([PROP-1] proposed)'
log "$H" t6 "$COMPLETE"
FM_HOME="$H" run "$TRIG" t6
has 'a proposed pattern is not queued while its proposal is processed' "$OUT" 'skipped: class stale-verdict in flight ([PROP-1] proposed)'
check 'still three queue rows' "$(queued "$H")" 3

# --- 6. rejected: a tenth-man FAIL naming the pending proposal, or the Captain ----------------
verdict "$T/tm-pass.md" PASS '[PROP-1] class stale-verdict'
verdict "$T/tm-stale.md" FAIL '[PROP-4] class stale-verdict'
verdict "$T/tm-ok.md" FAIL '[PROP-1] class stale-verdict'
printf 'stop\n' > "$T/tm-bad.md"
# a second skeptic's FAIL on this attempt, never recorded; it predates the next attempt's proposal
verdict "$T/tm-left.body" FAIL '[PROP-1] class stale-verdict'
{ printf 'Second skeptic.\n'; cat "$T/tm-left.body"; } > "$T/tm-left.md"
touch -t 202001010000 "$T/tm-left.md"
snap=$(misc "$H")
FM_HOME="$H" run "$LED" rejected stale-verdict --by tenth-man --verdict "$T/tm-pass.md"
check 'a tenth-man PASS does not reject' "$RC" 1
FM_HOME="$H" run "$LED" rejected stale-verdict --by tenth-man --verdict "$T/tm-bad.md"
check 'a report without a valid verdict block does not reject' "$RC" 1
has 'the refusal names the missing FAIL verdict' "$OUT" 'not a valid FAIL verdict'
FM_HOME="$H" run "$LED" rejected stale-verdict --by tenth-man --verdict "$T/tm-stale.md"
check 'a verdict about another proposal is stale' "$RC" 1
has 'the stale refusal names the pending proposal' "$OUT" 'does not name the pending proposal [PROP-1] class stale-verdict'
FM_HOME="$H" run "$LED" rejected stale-verdict --by tenth-man --verdict "$T/imp-ok.md"
check 'the improver report is not tenth-man evidence' "$RC" 1
FM_HOME="$H" run "$LED" rejected stale-verdict --by improver --verdict "$T/tm-ok.md"
check 'only tenth-man or captain reject' "$RC" 2
# a code-review FAIL on the ring PR titled with the proposal judges a change head, not the proposal
sed 's/{"verdict":"FAIL",/{"verdict":"FAIL","commit":"0123456789abcdef0123456789abcdef01234567",/' "$T/tm-ok.md" > "$T/review-ring.md"
FM_HOME="$H" run "$LED" rejected stale-verdict --by tenth-man --verdict "$T/review-ring.md"
check 'a FAIL verdict on a change head does not reject the proposal' "$RC" 1
has 'the refusal names the judged commit' "$OUT" 'judges commit 0123456789abcdef0123456789abcdef01234567'
check 'refused rejections wrote nothing' "$(misc "$H")" "$snap"
FM_HOME="$H" run "$LED" rejected stale-verdict --by tenth-man --verdict "$T/tm-ok.md"
check 'a tenth-man FAIL on the pending proposal is recorded' "$RC" 0
has 'the ledger names the rejection' "$OUT" 'rejected: class stale-verdict [PROP-1] by tenth-man'
FM_HOME="$H" run "$LED" rejected stale-verdict --by tenth-man --verdict "$T/tm-ok.md"
check 'a replayed rejection is refused' "$RC" 1
# dropped findings are not cases: the scorer excludes them, so the retry rule does too
DLATER=$(( $(date +%s) + 100 ))
log "$H" d1 "$(finding stale-verdict BLOCKER "$DLATER")" "$DROPPED" "$COMPLETE"
log "$H" d2 "$(finding stale-verdict IMPORTANT "$DLATER")" "$DROPPED" "$COMPLETE"
FM_HOME="$H" run "$TRIG" d2
has 'two dropped findings after a rejection do not requeue' "$OUT" 'skipped: class stale-verdict rejected; 0 of 2 new cases since the rejection'
# retry rule: at least two new cases after the rejection (records stamped after it)
LATER=$(( $(date +%s) + 100 ))
log "$H" t7 "$(finding stale-verdict BLOCKER "$LATER")" "$COMPLETE"
FM_HOME="$H" run "$TRIG" t7
has 'one new case after a rejection does not requeue' "$OUT" 'skipped: class stale-verdict rejected; 1 of 2 new cases since the rejection'
log "$H" t1 "$(finding stale-verdict BLOCKER "$LATER")"
FM_HOME="$H" run "$TRIG" t7
has 'a case already seen before the rejection is not new' "$OUT" '1 of 2 new cases since the rejection'
log "$H" t8 "$(finding stale-verdict IMPORTANT "$LATER")" "$COMPLETE"
FM_HOME="$H" run "$TRIG" t8
has 'two new cases after a rejection requeue it' "$OUT" 'queued: class stale-verdict (tasks t1, t2, t7, t8)'
check 'the requeue names its new cases' "$(jq -sr '[.[] | select(.outcome == "queued")] | last | .detail.newCases | join(",")' "$H/data/retro/misc.jsonl")" 't7,t8'
FM_HOME="$H" run "$LED" proposed stale-verdict --report "$T/imp-ok.md"
check 'an earlier cycle report cannot propose again' "$RC" 1
has 'the replay refusal names the report' "$OUT" 'already recorded'
# a duplicate improver task opened for an earlier cycle's queue row finishes after the requeue
report "$T/imp-dup.md" 'status: done' '[PROP-1] class stale-verdict'
{ head -n 1 "$T/imp-dup.md"; printf '\nDuplicate task.\n'; tail -n +2 "$T/imp-dup.md"; } > "$T/imp-dup.tmp" && mv "$T/imp-dup.tmp" "$T/imp-dup.md"
DUP=$(into "$H" "$(attempt "$H" stale-verdict 2)" "$T/imp-dup.md")
FM_HOME="$H" run "$LED" proposed stale-verdict --report "$DUP"
check "an earlier cycle's improver task does not propose the requeued pattern" "$RC" 1
has 'the earlier-cycle refusal names the current improver task' "$OUT" "($(attempt "$H" stale-verdict))"
# the next attempt reuses the positional id [PROP-1]
report "$T/imp-2.md" 'status: done' '[PROP-1] class stale-verdict'
{ head -n 1 "$T/imp-2.md"; printf '\nSecond attempt.\n'; tail -n +2 "$T/imp-2.md"; } > "$T/imp-2.tmp" && mv "$T/imp-2.tmp" "$T/imp-2.md"
FM_HOME="$H" run "$LED" proposed stale-verdict --report "$(into "$H" "$(attempt "$H" stale-verdict)" "$T/imp-2.md")"
check 'a fresh report proposes the requeued pattern' "$RC" 0
FM_HOME="$H" run "$LED" rejected stale-verdict --by tenth-man --verdict "$T/tm-left.md"
check 'an unrecorded FAIL from an earlier attempt does not reject the new proposal' "$RC" 1
has 'the stale-verdict refusal names the proposal time' "$OUT" 'predates the proposal'
# a pending proposal is rejected without --report; --report is only for a refuted, unrecorded one
FM_HOME="$H" run "$LED" rejected stale-verdict --by captain --reason 'refuted' --report "$T/imp-refuted.md"
check 'a refuted report does not reject a proposal already in flight' "$RC" 1
has 'the in-flight refusal names the pending proposal' "$OUT" 'class stale-verdict is in flight ([PROP-1] proposed)'
FM_HOME="$H" run "$LED" rejected stale-verdict --by captain
check 'a Captain rejection needs a reason' "$RC" 2
FM_HOME="$H" run "$LED" rejected stale-verdict --by captain --reason 'not worth a rule'
check 'the Captain rejects with a reason' "$RC" 0
has 'the Captain rejection is recorded' "$OUT" 'rejected: class stale-verdict [PROP-1] by captain'
check 'the log traces the ledger per pattern' \
  "$(jq -r 'select(.event == "improver" and .detail != null) | "\(.outcome):\(.detail.proposal // "-")"' "$H/data/retro/misc.jsonl" | paste -sd ' ' -)" \
  'queued:- queued:- queued:- proposed:PROP-1 rejected:PROP-1 queued:- proposed:PROP-1 rejected:PROP-1'

# --- 6b. refuted before a proposal: the done report names the id its own helpers refuted; the
#         rejection is recorded only from a tenth-man FAIL on that id or the Captain -----------
Q="$T/refuted"
log "$Q" r1 "$(finding thin-check)" "$COMPLETE"
log "$Q" r2 "$(finding thin-check)" "$COMPLETE"
FM_HOME="$Q" run "$TRIG" r2
has 'the refutation fixture queues the pattern' "$OUT" 'queued: class thin-check (tasks r1, r2)'
refuted() { # <file> <status line>: a report whose one thin-check entry 2 of 3 helpers refuted
  report "$1" "$2" '[PROP-3] class thin-check'
  jq -Rr 'if test("\"tenthMan\"") then sub("\\[\"survive\",\"refute\",\"survive\"\\]"; "[\"refute\",\"survive\",\"refute\"]") else . end' \
    "$1" > "$1.tmp" && mv "$1.tmp" "$1"
}
refuted "$T/ref-1.md" 'status: done'
R1=$(into "$Q" "$(attempt "$Q" thin-check)" "$T/ref-1.md")
refuted "$T/ref-blocked.md" 'status: blocked'
report "$T/ref-survived.md" 'status: done' '[PROP-3] class thin-check'
report "$T/ref-noid.md" 'status: done'
verdict "$T/rtm-ok.md" FAIL '[PROP-3] class thin-check'
verdict "$T/rtm-pass.md" PASS '[PROP-3] class thin-check'
verdict "$T/rtm-other.md" FAIL '[PROP-5] class thin-check'
verdict "$T/rtm-old.md" FAIL '[PROP-3] class thin-check'
touch -t 202001010000 "$T/rtm-old.md"
snap=$(misc "$Q")
FM_HOME="$Q" run "$LED" rejected thin-check --by tenth-man --verdict "$T/rtm-ok.md"
check 'without the report there is no proposal id to reject' "$RC" 1
has 'the refusal points at the refuted report' "$OUT" 'pass --report'
FM_TASK_ID=imp-3 FM_HOME="$Q" run "$LED" rejected thin-check --by tenth-man --verdict "$T/rtm-ok.md" --report "$T/ref-1.md"
check 'the improver cannot record its own refutation' "$RC" 1
FM_HOME="$Q" run "$LED" rejected thin-check --by tenth-man --verdict "$T/rtm-ok.md" --report "$T/ref-blocked.md"
check 'an unfinished improver run records no rejection' "$RC" 1
has 'the unfinished refusal says the run did not complete' "$OUT" 'did not complete'
FM_HOME="$Q" run "$LED" rejected thin-check --by captain --reason 'no id' --report "$T/ref-noid.md"
check 'a report without a proposal id records no rejection' "$RC" 1
has 'the id-less refusal names the missing id' "$OUT" 'no proposal id for class thin-check'
FM_HOME="$Q" run "$LED" rejected thin-check --by captain --reason 'survived' --report "$T/ref-survived.md"
check 'a surviving proposal is proposed first, not rejected from its report' "$RC" 1
has 'the survivor refusal names the refutation count' "$OUT" '1 of 3 tenth-man helpers refuted [PROP-3] class thin-check'
FM_HOME="$Q" run "$LED" rejected thin-check --by tenth-man --verdict "$T/rtm-pass.md" --report "$R1"
check 'a tenth-man PASS does not reject the refuted id' "$RC" 1
FM_HOME="$Q" run "$LED" rejected thin-check --by tenth-man --verdict "$T/rtm-other.md" --report "$R1"
check 'a FAIL on another id does not reject it' "$RC" 1
has 'the other-id refusal names the reported proposal' "$OUT" 'does not name the pending proposal [PROP-3] class thin-check'
FM_HOME="$Q" run "$LED" rejected thin-check --by tenth-man --verdict "$T/rtm-old.md" --report "$R1"
check 'a FAIL older than the queue row is stale' "$RC" 1
has 'the stale refusal names the queue row' "$OUT" 'predates the queue row'
FM_HOME="$Q" run "$LED" rejected thin-check --by tenth-man --verdict "$R1" --report "$R1"
check 'the improver report is not its own tenth-man evidence' "$RC" 1
FM_HOME="$Q" run "$LED" rejected thin-check --by captain --reason 'elsewhere' --report "$T/ref-1.md"
check 'a refuted report outside its improver task folder is not this attempt' "$RC" 1
has 'the outside-folder refusal names the improver task' "$OUT" "($(attempt "$Q" thin-check))"
sed 's/{"verdict":"FAIL",/{"verdict":"FAIL","commit":"0123456789abcdef0123456789abcdef01234567",/' "$T/rtm-ok.md" > "$T/rreview.md"
FM_HOME="$Q" run "$LED" rejected thin-check --by tenth-man --verdict "$T/rreview.md" --report "$R1"
check 'a FAIL on a change head does not reject the refuted id' "$RC" 1
check 'refused refutations wrote nothing' "$(misc "$Q")" "$snap"
FM_HOME="$Q" run "$LED" rejected thin-check --by tenth-man --verdict "$T/rtm-ok.md" --report "$R1"
check 'a tenth-man FAIL on the refuted id is recorded' "$RC" 0
has 'the refuted rejection names the id' "$OUT" 'rejected: class thin-check [PROP-3] by tenth-man'
check 'the rejection binds the id to the report and the verdict' \
  "$(jq -r 'select(.outcome == "rejected") | [.detail.proposal, .detail.by, (.detail.reportSha256 | length), (.detail.verdictSha256 | length)] | join("|")' "$Q/data/retro/misc.jsonl")" \
  'PROP-3|tenth-man|64|64'
log "$Q" r3 "$COMPLETE"
FM_HOME="$Q" run "$TRIG" r3
has 'a refuted pattern waits for new cases instead of requeueing' "$OUT" 'skipped: class thin-check rejected; 0 of 2 new cases since the rejection'
check 'still one queue row' "$(queued "$Q")" 1
RLATER=$(( $(date +%s) + 100 ))
log "$Q" r4 "$(finding thin-check BLOCKER "$RLATER")" "$COMPLETE"
log "$Q" r5 "$(finding thin-check BLOCKER "$RLATER")" "$COMPLETE"
FM_HOME="$Q" run "$TRIG" r5
has 'two new cases after the refutation requeue it' "$OUT" 'queued: class thin-check (tasks r1, r2, r4, r5)'
FM_HOME="$Q" run "$LED" rejected thin-check --by captain --reason 'again' --report "$T/ref-1.md"
check 'an earlier attempt report cannot reject again' "$RC" 1
has 'the replay refusal names the report' "$OUT" 'already recorded'
refuted "$T/ref-2.md" 'status: done'
{ head -n 1 "$T/ref-2.md"; printf '\nSecond attempt.\n'; tail -n +2 "$T/ref-2.md"; } > "$T/ref-2.tmp" && mv "$T/ref-2.tmp" "$T/ref-2.md"
FM_HOME="$Q" run "$LED" rejected thin-check --by captain --reason 'refuted again' --report "$(into "$Q" "$(attempt "$Q" thin-check)" "$T/ref-2.md")"
check 'the Captain records a fresh refuted attempt' "$RC" 0
has 'the Captain refutation is recorded' "$OUT" 'rejected: class thin-check [PROP-3] by captain'

# --- 6c. superseded severity: a blocking finding its raising judge later downgraded (an accepted
#         severity challenge) is no new case for the retry rule --------------------------------
D="$T/downgraded"
log "$D" w1 "$(finding thin-rule)" "$COMPLETE"
log "$D" w2 "$(finding thin-rule)" "$COMPLETE"
FM_HOME="$D" run "$TRIG" w2
report "$T/imp-w.md" 'status: done' '[PROP-1] class thin-rule'
FM_HOME="$D" run "$LED" proposed thin-rule --report "$(into "$D" "$(attempt "$D" thin-rule)" "$T/imp-w.md")"
FM_HOME="$D" run "$LED" rejected thin-rule --by captain --reason 'not now'
check 'the downgrade fixture is rejected' "$RC" 0
WLATER=$(( $(date +%s) + 100 ))
log "$D" w3 "$(finding thin-rule BLOCKER "$WLATER")" "$(finding thin-rule OPTIONAL "$WLATER")" "$COMPLETE"
log "$D" w4 "$(finding thin-rule IMPORTANT "$WLATER")" "$(finding thin-rule OPTIONAL "$WLATER")" "$COMPLETE"
FM_HOME="$D" run "$TRIG" w4
has 'two findings their judge downgraded after a rejection do not requeue' "$OUT" 'skipped: class thin-rule rejected; 0 of 2 new cases since the rejection'
# only the raising step's later verdict supersedes: another step's OPTIONAL under the same id does
# not, even when both steps run the same role
other=$(finding thin-rule OPTIONAL "$WLATER" | jq -c '.step = "qa"')
log "$D" w5 "$(finding thin-rule BLOCKER "$WLATER")" "$other" "$COMPLETE"
FM_HOME="$D" run "$TRIG" w5
has "another step's lower severity does not supersede the raised one" "$OUT" '1 of 2 new cases since the rejection'
# a judge that raises it to blocking again after the downgrade ends blocking: the case counts
log "$D" w6 "$(finding thin-rule BLOCKER "$WLATER")" "$(finding thin-rule OPTIONAL "$WLATER")" "$(finding thin-rule BLOCKER "$WLATER")" "$COMPLETE"
FM_HOME="$D" run "$TRIG" w6
has 'a finding raised to blocking again after a downgrade is a new case' "$OUT" 'queued: class thin-rule'
check 'the requeue names only the final-blocking new cases' \
  "$(jq -sr '[.[] | select(.outcome == "queued")] | last | .detail.newCases | join(",")' "$D/data/retro/misc.jsonl")" 'w5,w6'

# --- 6d. running tasks: a finding counts for the retry rule only once its task completed after it,
#         so its judge's adjudication (dropped or downgraded) is already recorded ---------------
Y="$T/running"
log "$Y" v1 "$(finding thin-run)" "$COMPLETE"
log "$Y" v2 "$(finding thin-run)" "$COMPLETE"
FM_HOME="$Y" run "$TRIG" v2
report "$T/imp-v.md" 'status: done' '[PROP-1] class thin-run'
FM_HOME="$Y" run "$LED" proposed thin-run --report "$(into "$Y" "$(attempt "$Y" thin-run)" "$T/imp-v.md")"
FM_HOME="$Y" run "$LED" rejected thin-run --by captain --reason 'not now'
check 'the running-task fixture is rejected' "$RC" 0
VLATER=$(( $(date +%s) + 100 ))
log "$Y" y2 "$(finding thin-run BLOCKER "$VLATER")"
log "$Y" y3 "$(finding thin-run IMPORTANT "$VLATER")"
log "$Y" z2 "$COMPLETE"
FM_HOME="$Y" run "$TRIG" z2
has 'blocking findings of tasks still running are not new cases yet' "$OUT" 'skipped: class thin-run rejected; 0 of 2 new cases since the rejection'
log "$Y" y2 "$(jq -nc '{ts: 3, event: "dropped", id: "REV-1"}')" "$COMPLETE"
log "$Y" y3 "$(finding thin-run OPTIONAL "$VLATER")" "$COMPLETE"
FM_HOME="$Y" run "$TRIG" y3
has 'a finding dropped or downgraded before its task completed never counted' "$OUT" '0 of 2 new cases since the rejection'
log "$Y" y4 "$(finding thin-run BLOCKER "$VLATER")"
log "$Y" y5 "$(finding thin-run BLOCKER "$VLATER")" "$COMPLETE"
FM_HOME="$Y" run "$TRIG" y5
has 'only the completed task counts while the other still runs' "$OUT" '1 of 2 new cases since the rejection'
log "$Y" y4 "$COMPLETE"
FM_HOME="$Y" run "$TRIG" y4
has 'its completion counts the second case and requeues' "$OUT" 'queued: class thin-run'
check 'the requeue names the two completed cases' \
  "$(jq -sr '[.[] | select(.outcome == "queued")] | last | .detail.newCases | join(",")' "$Y/data/retro/misc.jsonl")" 'y4,y5'
check 'nothing queued while the findings were provisional' "$(queued "$Y")" 2

# --- 7. merged: a commit on the configuration checkout's origin default branch, after the
#        proposal; a recurrence after the merge (its commit time) reopens it -------------------
M="$T/merged"
log "$M" g1 "$(finding lost-update)" "$COMPLETE"
log "$M" g2 "$(finding lost-update)" "$COMPLETE"
FM_HOME="$M" run "$TRIG" g2
report "$T/imp-m.md" 'status: done' '[PROP-2] class lost-update'
FM_HOME="$M" run "$LED" proposed lost-update --report "$(into "$M" "$(attempt "$M" lost-update)" "$T/imp-m.md")"
check 'the merge fixture has a pending proposal' "$RC" 0
# the ledger runs from a configuration checkout cloned from its forge (here a local bare remote)
O="$T/remotes/config.git"
git init -q --bare -b main "$O"
git init -q -b main "$T/seed"
GIT_COMMITTER_DATE='@1000 +0000' git -C "$T/seed" commit -q --allow-empty -m 'before the proposal'
git -C "$T/seed" push -q "$O" main
G="$T/config"
git clone -q "$O" "$G"
old=$(git -C "$G" rev-parse HEAD)
CT=$(date +%s)
git -C "$G" checkout -q -b side
GIT_COMMITTER_DATE="@$CT +0000" git -C "$G" commit -q --allow-empty -m 'unmerged side'
side=$(git -C "$G" rev-parse HEAD)
git -C "$G" push -q origin side
git -C "$G" checkout -q main
# on main after the proposal too, but not the change applying it, or merged through another PR
GIT_COMMITTER_DATE="@$CT +0000" git -C "$G" commit -q --allow-empty -m 'Tidy the README (#9)'
unrelated=$(git -C "$G" rev-parse HEAD)
GIT_COMMITTER_DATE="@$CT +0000" git -C "$G" commit -q --allow-empty -m 'Apply [PROP-2] class lost-update (#8)'
otherpr=$(git -C "$G" rev-parse HEAD)
GIT_COMMITTER_DATE="@$CT +0000" git -C "$G" commit -q --allow-empty -m 'Apply [PROP-2] class lost-update (#9)'
fix=$(git -C "$G" rev-parse HEAD)
git -C "$G" push -q origin main
# a local commit on the checked-out default branch, never pushed: local main is ahead of origin
GIT_COMMITTER_DATE="@$CT +0000" git -C "$G" commit -q --allow-empty -m 'never pushed'
unpushed=$(git -C "$G" rev-parse HEAD)
git init -q -b main "$T/other"
GIT_COMMITTER_DATE="@$CT +0000" git -C "$T/other" commit -q --allow-empty -m 'another repository'
alien=$(git -C "$T/other" rev-parse HEAD)
mkdir -p "$G/bin"
cp "$FIX_SRC/bin/fm-self-improve-ledger" "$FIX_SRC/bin/fm-self-improve-lib.sh" "$G/bin/"
GLED="$G/bin/fm-self-improve-ledger"
PR=https://example.invalid/o/r/pull/9
snap=$(misc "$M")
FM_HOME="$M" run "$GLED" merged lost-update --pr "$PR" --commit "$side"
check 'a commit on another forge branch is not a merge' "$RC" 1
has 'the refusal names the default branch' "$OUT" 'is not on origin/main'
FM_HOME="$M" run "$GLED" merged lost-update --pr "$PR" --commit "$unpushed"
check 'a local commit never pushed is not a merge' "$RC" 1
FM_HOME="$M" run "$GLED" merged lost-update --pr "$PR" --commit "$alien"
check 'a commit of another repository is refused' "$RC" 1
has 'the refusal names the configuration checkout' "$OUT" "unknown commit $alien in $G"
FM_HOME="$M" run "$GLED" merged lost-update --pr "$PR" --ref side --commit "$side"
check 'the caller cannot choose the ref' "$RC" 2
FM_HOME="$M" run "$GLED" merged lost-update --pr "$PR" --repo "$T/other" --commit "$alien"
check 'the caller cannot choose the repository' "$RC" 2
git -C "$G" remote set-head origin -d
FM_HOME="$M" run "$GLED" merged lost-update --pr "$PR" --commit "$fix"
check 'without a known forge default branch nothing is recorded' "$RC" 1
has 'the refusal names the missing default branch' "$OUT" 'cannot resolve the default branch'
git -C "$G" remote set-head origin main
FM_HOME="$M" run "$GLED" merged lost-update --pr "$PR" --commit "$old"
check 'a commit older than the proposal is stale' "$RC" 1
has 'the stale refusal names the proposal' "$OUT" 'predates the proposal'
FM_HOME="$M" run "$GLED" merged lost-update --pr "$PR" --commit 0123456789abcdef0123456789abcdef01234567
check 'an unknown commit is refused' "$RC" 1
FM_HOME="$M" run "$GLED" merged lost-update --pr 'PR 9' --commit "$fix"
check 'a PR that is not a URL is refused' "$RC" 1
FM_HOME="$M" run "$GLED" merged stale-verdict --pr "$PR" --commit "$fix"
check 'a merge for a pattern with no pending proposal is refused' "$RC" 1
FM_HOME="$M" run "$GLED" merged lost-update --pr "$PR" --commit "$unrelated"
check 'an unrelated commit on the default branch is not the merge of the proposal' "$RC" 1
has 'the refusal names the pending proposal' "$OUT" 'does not name the pending proposal [PROP-2] class lost-update'
FM_HOME="$M" run "$GLED" merged lost-update --pr "$PR" --commit "$otherpr"
check 'a commit merged through another PR does not match the PR URL' "$RC" 1
has 'the refusal names the PR number' "$OUT" 'does not reference PR #9'
FM_HOME="$M" run "$GLED" merged lost-update --pr https://example.invalid/o/r --commit "$fix"
check 'a PR URL without its pull number is refused' "$RC" 1
check 'refused merges wrote nothing' "$(misc "$M")" "$snap"
sleep 2 # record the merge strictly later than the merge commit and the recurrence below
FM_HOME="$M" run "$GLED" merged lost-update --pr "$PR" --commit "$fix"
check 'a merge commit on the origin default branch after the proposal is recorded' "$RC" 0
has 'the ledger names the merge' "$OUT" "merged: class lost-update [PROP-2] in $fix"
check 'the merged row carries the commit time as the merge date and the verified branch' \
  "$(jq -r 'select(.outcome == "merged") | [.detail.proposal, .detail.pr, .detail.commit, .detail.ref, .detail.mergedAt] | join("|")' "$M/data/retro/misc.jsonl")" \
  "PROP-2|$PR|$fix|origin/main|$CT"
FM_HOME="$M" run "$GLED" merged lost-update --pr "$PR" --commit "$fix"
check 'a replayed merge is refused' "$RC" 1
log "$M" g3 "$(finding other-class)" "$COMPLETE"
FM_HOME="$M" run "$TRIG" g3
has 'no recurrence after the merge keeps the pattern closed' "$OUT" 'skipped: class lost-update merged; no new case since the merge'
# a dropped finding after the merge is not a recurrence
log "$M" g5 "$(finding lost-update BLOCKER "$((CT + 1))")" "$DROPPED" "$COMPLETE"
FM_HOME="$M" run "$TRIG" g5
has 'a dropped finding after the merge does not reopen it' "$OUT" 'skipped: class lost-update merged; no new case since the merge'
check 'a dropped recurrence writes no ineffective mark' "$(rows "$M" ineffective)" 0
# a blocking finding its raising judge later downgraded is not a recurrence
log "$M" g6 "$(finding lost-update BLOCKER "$((CT + 1))")" "$(finding lost-update OPTIONAL "$((CT + 1))")" "$COMPLETE"
FM_HOME="$M" run "$TRIG" g6
has 'a downgraded finding after the merge does not reopen it' "$OUT" 'skipped: class lost-update merged; no new case since the merge'
check 'a downgraded recurrence writes no ineffective mark' "$(rows "$M" ineffective)" 0
# a recurrence in a task still running is not counted before that task completes
log "$M" g7 "$(finding lost-update BLOCKER "$((CT + 1))")"
log "$M" g8 "$COMPLETE"
FM_HOME="$M" run "$TRIG" g8
has 'a running recurrence does not reopen the merged pattern' "$OUT" 'skipped: class lost-update merged; no new case since the merge'
check 'a running recurrence writes no ineffective mark' "$(rows "$M" ineffective)" 0
log "$M" g7 "$(finding lost-update OPTIONAL "$((CT + 1))")" "$COMPLETE"
FM_HOME="$M" run "$TRIG" g7
has 'downgraded before its task completed, it never reopened it' "$OUT" 'skipped: class lost-update merged; no new case since the merge'
# a step's accepted downgrade is not undone by another step of the same role raising its own REV-1
# (here of another class) later in the task
log "$M" g9 "$(finding lost-update BLOCKER "$((CT + 1))" | jq -c '.step = "qa"')" \
  "$(finding lost-update OPTIONAL "$((CT + 1))" | jq -c '.step = "qa"')" "$(finding unrelated-rule BLOCKER "$((CT + 1))")" "$COMPLETE"
FM_HOME="$M" run "$TRIG" g9
has "another step's later blocking REV-1 does not revive the downgraded one" "$OUT" 'skipped: class lost-update merged; no new case since the merge'
check 'the revived blocker writes no ineffective mark' "$(rows "$M" ineffective)" 0
# a recurrence after the merge commit but before the merge was recorded still counts
log "$M" g4 "$(finding lost-update BLOCKER "$((CT + 1))")" "$COMPLETE"
check 'the fixture records the merge after the recurrence' \
  "$(jq -r --argjson r "$((CT + 1))" 'select(.outcome == "merged") | .ts > $r' "$M/data/retro/misc.jsonl")" true
FM_HOME="$M" run "$TRIG" g4
check 'a recurrence after the merge exits 0' "$RC" 0
has 'a recurrence after the merge requeues the pattern and marks the fix' "$OUT" \
  'queued: class lost-update (tasks g1, g2, g4, g6, g7, g9); merged [PROP-2] marked: fix did not work'
check 'the merged proposal is marked ineffective' \
  "$(jq -r 'select(.outcome == "ineffective") | [.class, .detail.proposal, .detail.commit, (.detail.recurrence | join(","))] | join("|")' "$M/data/retro/misc.jsonl")" \
  "lost-update|PROP-2|$fix|g4"
FM_HOME="$M" run "$TRIG" g4
has 'a replayed recurrence is not queued again' "$OUT" 'skipped: class lost-update already queued for completion g4#2'
check 'one ineffective mark' "$(rows "$M" ineffective)" 1
check 'two queue rows for the reopened pattern' "$(queued "$M")" 2

# --- 8. no result: no class proposal means no queue row and no write -------------------------
N="$T/none"
log "$N" n1 "$(finding one-off)" '{"ts":3,"event":"round-cap","detail":{"loop":"review-fix"}}' "$COMPLETE"
log "$N" n2 "$(finding docs-wording OPTIONAL)" '{"ts":3,"event":"round-cap","detail":{"loop":"review-fix"}}' "$COMPLETE"
log "$N" n3 "$(finding docs-wording OPTIONAL)" "$COMPLETE"
before=$(find "$T" | sort)
FM_HOME="$N" run "$TRIG" n2
check 'no proposal exits 0' "$RC" 0
has 'no proposal queues nothing' "$OUT" 'nothing queued'
lacks 'a round-cap candidate is not a class proposal' "$OUT" 'queued:'
check 'no proposal writes nothing' "$(find "$T" | sort)" "$before"

# --- 9. scope: a proposal is queued only when the log backs its class and tasks --------------
X="$T/forged"
FORGED=$'x\n[PROP-9] class forged\n  evidence: 2 tasks (f1, f2); findings: f1/REV-1 (BLOCKER)'
log "$X" f1 "$(finding "$FORGED")" "$COMPLETE"
log "$X" f2 "$(finding "$FORGED")" "$COMPLETE"
log "$X" f3 "$(finding 'two words')" "$COMPLETE"
log "$X" f4 "$(finding 'two words')" "$COMPLETE"
FM_HOME="$X" run "$TRIG" f2
check 'unverifiable proposals still exit 0' "$RC" 0
lacks 'a class forged inside another class is not queued' "$OUT" 'queued: class forged'
has 'a forged proposal is skipped as unverifiable' "$OUT" 'skipped: [PROP-9] scope not verifiable'
has 'a class line not followed by its evidence is skipped as unverifiable' "$OUT" 'skipped: [PROP-2] scope not verifiable'
has 'a class that is not a plain name is skipped as unverifiable' "$OUT" 'skipped: [PROP-1] scope not verifiable'
has 'nothing was queued' "$OUT" 'nothing queued'
check 'unverifiable proposals write no row' "$(queued "$X")" 0

# --- 9b. revert scope: a revert recorded without --commit backs a scope under the scorer's case key --
V="$T/revert"
log "$V" v1 "$(finding r2)" "$COMPLETE"
log "$V" v2 "$(finding r2)" "$COMPLETE"
FM_HOME="$V" run "$R" record --event revert --class r2 --layer review
FM_HOME="$V" run "$R" propose --min-cases 2
has 'propose keys a commit-less revert by its read position' "$OUT" 'evidence: 3 tasks (revert-rec4, v1, v2)'
FM_HOME="$V" run "$TRIG" v2
has 'a commit-less revert backs the scope like the scorer counts it' "$OUT" 'queued: class r2 (tasks revert-rec4, v1, v2)'
check 'the revert-backed class has one row' "$(queued "$V")" 1

# --- 9c. size: ordinary logs past the command-line argument limits still trigger -------------------
B="$T/bulk"
log "$B" b1 "$(finding stale-verdict)" "$COMPLETE"
log "$B" b2 "$(finding stale-verdict)" "$COMPLETE"
mkdir -p "$B/data/b3"
awk -v p="$(printf '%0200d' 0)" 'BEGIN { for (i = 0; i < 6000; i++) printf "{\"ts\":%d,\"event\":\"confirmed\",\"id\":\"REV-%d\",\"what\":\"%s\"}\n", i, i, p }' > "$B/data/b3/retro.jsonl"
check 'the synthetic logs exceed 1 MiB' "$(cat "$B"/data/*/retro.jsonl | wc -c | awk '{ print ($1 > 1048576) ? "yes" : "no" }')" yes
FM_HOME="$B" run "$TRIG" b2
check 'logs past 1 MiB still exit 0' "$RC" 0
has 'logs past 1 MiB still queue a new class' "$OUT" 'queued: class stale-verdict (tasks b1, b2)'

# --- 9c2. attempt ids: every queued class names an improver task FirstMate can create, the same
#          class keeps its stem, and classes that differ only past the readable part stay apart ----
I="$T/ids"
LONG=c23456789-123456789-123456789-123456789-123456789-12345
n=0
for c in 'scope:drift' "$LONG" "${LONG}x"; do
  n=$((n + 1))
  log "$I" "i$n-a" "$(finding "$c")" "$COMPLETE"
  log "$I" "i$n-b" "$(finding "$c")" "$COMPLETE"
done
FM_HOME="$I" run "$TRIG" i3-b
check 'the id fixture queues three classes' "$(queued "$I")" 3
for c in 'scope:drift' "$LONG" "${LONG}x"; do
  a=$(attempt "$I" "$c")
  creatable "$a" && ok "class $c gets a creatable improver task id ($a)" || bad "class $c gets an uncreatable improver task id: $a"
done
[ "$(attempt "$I" "$LONG")" != "$(attempt "$I" "${LONG}x")" ] && ok 'classes sharing a long prefix get distinct ids' \
  || bad "classes sharing a long prefix collide: $(attempt "$I" "$LONG")"
log "$I" i3 "$COMPLETE"
FM_HOME="$I" run "$TRIG" i3
a1=$(attempt "$I" "$LONG" 1) a2=$(attempt "$I" "$LONG" 2)
[ "${a1%-*}" = "${a2%-*}" ] && [ "$a1" != "$a2" ] && ok 'a class keeps its id stem and numbers each queue row' \
  || bad "the second queue row of a class is not numbered on the same stem: $a1, $a2"
report "$T/imp-long.md" 'status: done' "[PROP-1] class $LONG"
FM_HOME="$I" run "$LED" proposed "$LONG" --report "$(into "$I" "$a2" "$T/imp-long.md")"
check 'a long class is proposed from its improver task folder' "$RC" 0
# a queue row written before this id scheme keeps its attempt: its folder still binds, and the
# next row of the class is numbered after it
I2="$T/ids-existing"
log "$I2" e1 "$(finding stale-verdict)" "$COMPLETE"
log "$I2" e2 "$(finding stale-verdict)" "$COMPLETE"
mkdir -p "$I2/data/retro"
jq -nc --argjson ts "$(date +%s)" '{ts: $ts, event: "improver", outcome: "queued", class: "stale-verdict",
  detail: {source: "e2", completion: "e2#1", tasks: ["e1", "e2"], minCases: 2, attempt: "improve-stale-verdict-1"}}' > "$I2/data/retro/misc.jsonl"
FM_HOME="$I2" run "$TRIG" e1
a=$(attempt "$I2" stale-verdict)
check 'the next queue row is numbered after the existing one' "${a##*-}" 2
FM_HOME="$I2" run "$LED" proposed stale-verdict --report "$(into "$I2" improve-stale-verdict-1 "$T/imp-ok.md")"
check 'an existing queue row still binds its improver task folder' "$RC" 0

# --- 9d. unreadable or malformed logs: the trigger and the ledger stop before any write ------------
U="$T/unreadable"
log "$U" u1 'this line is not json' "$(finding stale-verdict)" "$COMPLETE"
log "$U" u2 "$(finding stale-verdict)" "$COMPLETE"
FM_HOME="$U" run "$TRIG" u2
check 'a junk line in a task log is skipped, as the scorer skips it' "$(queued "$U")" 1
log "$U" u3 "$COMPLETE"
snap=$(cat "$U/data/retro/misc.jsonl")
chmod 200 "$U/data/retro/misc.jsonl"
FM_HOME="$U" run "$TRIG" u3
check 'an unreadable queue log is refused' "$RC" 1
has 'the refusal names the unreadable log' "$OUT" "cannot read $U/data/retro/misc.jsonl"
FM_HOME="$U" run "$LED" rejected stale-verdict --by captain --reason r
check 'the ledger refuses an unreadable queue log too' "$RC" 1
chmod 600 "$U/data/retro/misc.jsonl"
check 'an unreadable queue log gets no row' "$(cat "$U/data/retro/misc.jsonl")" "$snap"
chmod 000 "$U/data/u1/retro.jsonl"
FM_HOME="$U" run "$TRIG" u3
chmod 600 "$U/data/u1/retro.jsonl"
check 'an unreadable task log is refused' "$RC" 1
has 'the refusal names the unreadable task log' "$OUT" "cannot read $U/data/u1/retro.jsonl"
check 'an unreadable task log writes nothing' "$(cat "$U/data/retro/misc.jsonl")" "$snap"
[ ! -e "$U/data/.improver-trigger.lock" ] && ok 'a refused read releases the lock' || bad 'a refused read left the lock behind'
M2="$T/malformed"
log "$M2" m1 "$(finding stale-verdict)" "$COMPLETE"
log "$M2" m2 "$(finding stale-verdict)" "$COMPLETE"
mkdir -p "$M2/data/retro"
printf '%s\n' '{"ts":1,"event":"improver","outcome":"queued","class":"stale-ver' > "$M2/data/retro/misc.jsonl"
snap=$(cat "$M2/data/retro/misc.jsonl")
FM_HOME="$M2" run "$TRIG" m2
check 'a malformed line in the queue log is refused' "$RC" 1
has 'the refusal names the malformed queue log' "$OUT" "malformed line in $M2/data/retro/misc.jsonl"
FM_HOME="$M2" run "$LED" proposed stale-verdict --report "$T/imp-ok.md"
check 'the ledger refuses a malformed queue log too' "$RC" 1
check 'a malformed queue log gets no row' "$(cat "$M2/data/retro/misc.jsonl")" "$snap"

# --- 10. lock: a concurrent or interrupted run blocks, it does not double-write ---------------
L="$T/locked"
log "$L" k1 "$(finding stale-verdict)" "$COMPLETE"
log "$L" k2 "$(finding stale-verdict)" "$COMPLETE"
mkdir "$L/data/.improver-trigger.lock"
FM_HOME="$L" run "$TRIG" k2
check 'a held lock is refused' "$RC" 1
has 'the lock refusal names the lock' "$OUT" '.improver-trigger.lock'
check 'a held lock queues nothing' "$(queued "$L")" 0
FM_HOME="$L" run "$LED" rejected stale-verdict --by captain --reason r
check 'a ledger write under a held lock is refused' "$RC" 1
has 'the ledger lock refusal names the lock' "$OUT" '.improver-trigger.lock'
[ -d "$L/data/.improver-trigger.lock" ] && ok 'a refused run leaves the held lock alone' || bad 'a refused run removed a lock it did not hold'

finish
