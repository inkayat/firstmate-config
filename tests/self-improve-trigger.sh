#!/usr/bin/env bash
# self-improve-trigger.sh - offline automation for bin/fm-self-improve-trigger: run at a
# workflow's completion, it queues one improver row per new, verifiable class proposal of
# `fm-retro propose --min-cases 2` and never replays one in flight or handled. Synthetic
# retro logs only; no model, network, real home or repository is touched.
# shellcheck source=tests/fixture.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"

TRIG="$FIX_SRC/bin/fm-self-improve-trigger"
R="$FIX_SRC/bin/fm-retro"

run() { OUT=$("$@" 2>&1); RC=$?; }
# log <home> <task> <json line>...: append records to <home>/data/<task>/retro.jsonl
log() {
  local home=$1 task=$2
  shift 2
  mkdir -p "$home/data/$task"
  printf '%s\n' "$@" >> "$home/data/$task/retro.jsonl"
}
finding() { # <class> [severity]: one finding record
  jq -nc --arg c "$1" --arg s "${2:-BLOCKER}" '{ts: 1, workflow: "build-test-review", event: "finding", severity: $s, class: $c, id: "REV-1", layer: "review", caughtBy: "code-reviewer"}'
}
COMPLETE='{"ts":2,"event":"complete","detail":{"rounds":{"qa":1}}}'
queued() { if [ -f "$1/data/retro/misc.jsonl" ]; then jq -sr '[.[] | select(.event == "improver" and .outcome == "queued")] | length' "$1/data/retro/misc.jsonl"; else echo 0; fi; }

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
check 'the queue row carries the pattern, the source task and the scope' \
  "$(jq -r 'select(.event == "improver") | [.outcome, .class, .detail.source, (.detail.tasks | join(",")), .detail.minCases] | join("|")' "$H/data/retro/misc.jsonl")" \
  'queued|stale-verdict|t2|t1,t2|2'
[ ! -e "$H/data/.improver-trigger.lock" ] && ok 'the trigger releases its lock' || bad 'the trigger left its lock behind'

# --- 3. duplicate: a pattern in flight is never queued twice ----------------------------------
FM_HOME="$H" run "$TRIG" t2
check 'a repeated trigger exits 0' "$RC" 0
has 'a queued pattern is in flight' "$OUT" 'skipped: class stale-verdict in flight'
has 'a run that queues nothing says so' "$OUT" 'nothing queued'
FM_HOME="$H" run "$TRIG" t1
has 'another completion does not queue it again' "$OUT" 'skipped: class stale-verdict in flight'
check 'still one queue row' "$(queued "$H")" 1

# --- 4. trace: the improver start keeps it in flight; handled is never replayed --------------
FM_HOME="$H" run "$R" record --event improver --outcome started --class stale-verdict
FM_HOME="$H" run "$TRIG" t1
has 'a started pattern is still in flight' "$OUT" 'skipped: class stale-verdict in flight'
FM_HOME="$H" run "$R" record --event improver --outcome handled --class stale-verdict
log "$H" t3 "$(finding stale-verdict)" "$(finding lost-update)" "$COMPLETE"
log "$H" t4 "$(finding lost-update IMPORTANT)" "$COMPLETE"
FM_HOME="$H" run "$TRIG" t4
has 'a handled pattern is not replayed, even with a new case' "$OUT" 'skipped: class stale-verdict handled'
has 'a new class in the same run is queued' "$OUT" 'queued: class lost-update (tasks t3, t4)'
check 'only the new class added a row' "$(queued "$H")" 2
check 'the log traces queued, started and handled per pattern' \
  "$(jq -r 'select(.event == "improver") | "\(.outcome):\(.class)"' "$H/data/retro/misc.jsonl" | paste -sd ' ' -)" \
  'queued:stale-verdict started:stale-verdict handled:stale-verdict queued:lost-update'
H2="$T/manual"
log "$H2" m1 "$(finding missing-test)" "$COMPLETE"
log "$H2" m2 "$(finding missing-test)" "$COMPLETE"
FM_HOME="$H2" run "$R" record --event improver --outcome started --class missing-test
FM_HOME="$H2" run "$TRIG" m2
has 'an improver started without a queue row is in flight too' "$OUT" 'skipped: class missing-test in flight'
check 'no row for a started pattern' "$(queued "$H2")" 0

# --- 5. no result: no class proposal means no queue row and no write -------------------------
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

# --- 6. scope: a proposal is queued only when the log backs its class and tasks --------------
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

# --- 6b. revert scope: a revert recorded without --commit backs a scope under the scorer's case key --
V="$T/revert"
log "$V" v1 "$(finding r2)" "$COMPLETE"
log "$V" v2 "$(finding r2)" "$COMPLETE"
FM_HOME="$V" run "$R" record --event revert --class r2 --layer review
FM_HOME="$V" run "$R" propose --min-cases 2
has 'propose keys a commit-less revert by its read position' "$OUT" 'evidence: 3 tasks (revert-rec4, v1, v2)'
FM_HOME="$V" run "$TRIG" v2
has 'a commit-less revert backs the scope like the scorer counts it' "$OUT" 'queued: class r2 (tasks revert-rec4, v1, v2)'
check 'the revert-backed class has one row' "$(queued "$V")" 1

# --- 6c. size: ordinary logs past the command-line argument limits still trigger -------------------
B="$T/bulk"
log "$B" b1 "$(finding stale-verdict)" "$COMPLETE"
log "$B" b2 "$(finding stale-verdict)" "$COMPLETE"
mkdir -p "$B/data/b3"
awk -v p="$(printf '%0200d' 0)" 'BEGIN { for (i = 0; i < 6000; i++) printf "{\"ts\":%d,\"event\":\"confirmed\",\"id\":\"REV-%d\",\"what\":\"%s\"}\n", i, i, p }' > "$B/data/b3/retro.jsonl"
check 'the synthetic logs exceed 1 MiB' "$(cat "$B"/data/*/retro.jsonl | wc -c | awk '{ print ($1 > 1048576) ? "yes" : "no" }')" yes
FM_HOME="$B" run "$TRIG" b2
check 'logs past 1 MiB still exit 0' "$RC" 0
has 'logs past 1 MiB still queue a new class' "$OUT" 'queued: class stale-verdict (tasks b1, b2)'

# --- 6d. unreadable or malformed logs: the trigger stops before any queue write --------------------
U="$T/unreadable"
log "$U" u1 'this line is not json' "$(finding stale-verdict)" "$COMPLETE"
log "$U" u2 "$(finding stale-verdict)" "$COMPLETE"
FM_HOME="$U" run "$TRIG" u2
check 'a junk line in a task log is skipped, as the scorer skips it' "$(queued "$U")" 1
snap=$(cat "$U/data/retro/misc.jsonl")
chmod 200 "$U/data/retro/misc.jsonl"
FM_HOME="$U" run "$TRIG" u2
chmod 600 "$U/data/retro/misc.jsonl"
check 'an unreadable queue log is refused' "$RC" 1
has 'the refusal names the unreadable log' "$OUT" "cannot read $U/data/retro/misc.jsonl"
check 'an unreadable queue log gets no duplicate row' "$(cat "$U/data/retro/misc.jsonl")" "$snap"
chmod 000 "$U/data/u1/retro.jsonl"
FM_HOME="$U" run "$TRIG" u2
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
check 'a malformed queue log gets no row' "$(cat "$M2/data/retro/misc.jsonl")" "$snap"

# --- 7. lock: a concurrent or interrupted trigger blocks, it does not double-queue ------------
L="$T/locked"
log "$L" k1 "$(finding stale-verdict)" "$COMPLETE"
log "$L" k2 "$(finding stale-verdict)" "$COMPLETE"
mkdir "$L/data/.improver-trigger.lock"
FM_HOME="$L" run "$TRIG" k2
check 'a held lock is refused' "$RC" 1
has 'the lock refusal names the lock' "$OUT" '.improver-trigger.lock'
check 'a held lock queues nothing' "$(queued "$L")" 0
[ -d "$L/data/.improver-trigger.lock" ] && ok 'a refused trigger leaves the held lock alone' || bad 'a refused trigger removed a lock it did not hold'

finish
