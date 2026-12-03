#!/usr/bin/env bash
# bin/fm-status: one read-only, time-stamped status block the Captain relays unchanged.
# No model, network or real home: a synthetic FM_HOME and a stand-in fleet snapshot command.
#   1. a readable fleet is one exact block: fixed keys, one row per task, every value from the tool
#   2. a wait onset is never claimed; a step age comes only from the engine's recorded transition time
#   3. workflow membership comes only from a current parent slot binding (worker, round, session);
#      every source it cannot read is unknown(<reason>); the inventory covers the main home only
#   4. a failed, missing or malformed snapshot is the unavailable block: unknown(<reason>), the tool's own
#      attempt time, no task row, exit 1
#   5. the command writes nothing under FM_HOME
#   6. no source free text (detail, reasons, unsafe names) enters the block; --debug keeps it, unmarked
#   7. every unknown carries a reason from the closed list
# shellcheck source=tests/fixture.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"

STATUS="$FIX_SRC/bin/fm-status"
OFF="$T/official"
H="$T/fmhome"
mkdir -p "$OFF/bin" "$H/data" "$H/state"

# The stand-in snapshot prints $SNAPSHOT_FILE, or fails with $SNAPSHOT_RC.
cat > "$OFF/bin/fm-fleet-snapshot.sh" <<'SH'
#!/usr/bin/env bash
[ "${1:-}" = --json ] || exit 2
[ -z "${SNAPSHOT_RC:-}" ] || { echo 'snapshot failed' >&2; exit "$SNAPSHOT_RC"; }
cat "$SNAPSHOT_FILE"
SH
chmod +x "$OFF/bin/fm-fleet-snapshot.sh"

# Observed 2026-12-03T10:00:00Z is epoch 1796292000; 1796290500 is 1500 s (25m00s) earlier.
row() { # <id> <endpoint-exists> <state> <source> <last-event-state> <last-event-age> [remote]; spawn_gen is gen-<id>
  jq -n --arg id "$1" --argjson ex "$2" --arg st "$3" --arg src "$4" --arg ev "$5" --argjson age "$6" --arg remote "${7:-}" \
    '{id:$id, kind:"ship", spawn_gen:("gen-" + $id), remote:(if $remote == "" then null else {host:$remote, root:"/srv/fm"} end),
      current_state:{state:$st, source:$src, detail:("fixture " + $id), raw:""},
      endpoint:{exists:$ex},
      paths:{status_log:{last_event:{state:$ev, note:"", raw:"", age_seconds:$age}}},
      hints:{open_decisions:[]}}'
}
{
  row alpha-task true working run-step working 100
  row beta-task true paused status-log paused 1800
  row gamma-task null unknown none working 7200
  row delta-task false 'done' status-log 'done' 50
  row echo-task true blocked status-log resolved 60
  row fox-task null unknown none '' null remote.example.invalid
  row golf-task true paused status-log paused null
  row ../evil true working run-step working 10
  jq -n '{id:"hotel-task", kind:"ship", remote:null, current_state:{state:"blocked", source:"status-log", detail:"", raw:""},
          endpoint:{exists:true}, paths:{status_log:{last_event:{state:"needs-decision", age_seconds:30}}},
          hints:{open_decisions:[{key:"k1", verb:"needs-decision", summary:"pick a name"}]}}'
  for id in kilo-task lima-task mike-task november-task oscar-task papa-task quebec-task romeo-task; do
    row "$id" true working pane working 20
  done
  jq -n '{id:"sierra-task", endpoint:"bogus", current_state:"bogus", paths:"bogus", hints:"bogus", spawn_gen:7}'
} | jq -s --arg data "$H/data" '{schema:"fm-fleet-snapshot.v1", generated:"2026-12-03T10:00:00Z",
    roots:{data:$data}, tasks:., main_inventory:{valid:true, reason:null, orphan_in_flight:[]},
    secondmate_current:{records:[
        {id:"sm-one", provenance:{trust:"complete"}, current:{state:"working", reason:null}, counts:{active_children:2}},
        {id:"sm-two", provenance:{trust:"partial-structured"}, current:{state:"unknown", reason:"structured home state invalid: stale ledger"}, counts:{active_children:0}}],
      total:3, shown:2, truncated:true}}' > "$T/snap.json"

# Workflow membership lives in the slots of a parent state file (bin/fm-workflow): a worker is bound
# to role R by {worker, round, session}; it is on a step only when R's step is active and the slot's
# round is that step's current round, and its session is the task's current spawn_gen.
wf() { # <parent-dir> <current> <runs-json> <history-json> <slots-json> [fork-json]
  mkdir -p "$H/data/$1"
  jq -n --arg cur "$2" --argjson runs "$3" --argjson h "$4" --argjson slots "$5" --argjson fork "${6:-null}" \
    '{engine:3, workflow:"build-test-review", status:"running", current:$cur, runs:$runs, history:$h, slots:$slots, fork:$fork,
      definition:{steps:{implement:{kind:"work", role:"implementer"}, qa:{kind:"work", role:"qa"}, review:{kind:"work", role:"reviewer"}},
                  parallel:{steps:["qa", "review"]}}}' > "$H/data/$1/workflow.json"
}
slot() { printf '{"worker":"%s","round":"%s","session":"%s"}' "$1" "$2" "$3"; }
wf parent-a implement '{"implement":1}' '[{"step":"plan","run":1,"outcome":"done","at":1796290500}]' \
  "{\"implementer\":$(slot alpha-task implement#1 gen-alpha-task),\"reviewer\":$(slot lima-task review#1 gen-lima-task)}"
# a fork join records qa then review, each at its own arrival: here review arrived first, so the
# last entry is older than the join that entered implement#2 (at the qa arrival, 600 s ago)
wf parent-b implement '{"implement":2,"qa":1,"review":1}' \
  '[{"step":"implement","run":1,"at":1796290800},{"step":"qa","run":1,"at":1796291400},{"step":"review","run":1,"at":1796291100}]' \
  "{\"implementer\":$(slot kilo-task implement#2 gen-kilo-task)}"
wf parent-c implement '{"implement":2}' '[{"step":"implement","run":1,"at":1796291000}]' "{\"implementer\":$(slot mike-task implement#1 gen-mike-task)}"
wf parent-d implement '{"implement":1}' '[]' "{\"implementer\":$(slot november-task implement#1 gen-replaced)}"
wf parent-e implement '{"implement":1}' '[]' "{\"implementer\":$(slot oscar-task implement#1 gen-oscar-task)}"
wf parent-f implement '{"implement":1}' '[]' "{\"implementer\":$(slot oscar-task implement#1 gen-oscar-task)}"
wf parent-g qa '{"implement":1,"qa":1,"review":1}' '[{"step":"implement","run":1,"at":1796291700}]' \
  "{\"qa\":$(slot papa-task qa#1 gen-papa-task),\"reviewer\":$(slot quebec-task review#1 gen-quebec-task)}" '{"head":"abc","held":{}}'
wf parent-h implement '{"implement":1}' '[]' "{\"implementer\":$(slot delta-task implement#1 gen-delta-task)}"
wf parent-i qa '{"qa":1}' '[{"step":"implement","run":1,"at":1796299999}]' "{\"qa\":$(slot golf-task qa#1 gen-golf-task)}"
wf romeo-task implement '{"implement":1}' '[]' '{}'
# a recent file time must never stand in for an unknown step age
touch "$H/data/parent-h/workflow.json"
# the same home with an unreadable and a linked workflow state file beside the others
cp -R "$H/data" "$H/data2"
mkdir -p "$H/data2/zulu"; printf '{not json' > "$H/data2/zulu/workflow.json"
mkdir -p "$H/data2/echo-task"; ln -s "$H/data2/parent-a/workflow.json" "$H/data2/echo-task/workflow.json"
jq --arg data "$H/data2" '.roots.data = $data' "$T/snap.json" > "$T/snap-unreadable.json"
# hostile source text: a worker's detail, the inventory and secondmate reasons, an orphan id and a workflow name
cp -R "$H/data" "$H/data3"
jq '.workflow = "waiting 30 minutes since 9am"' "$H/data/parent-a/workflow.json" > "$H/data3/parent-a/workflow.json"
HOSTILE=$(printf 'waiting 30 minutes since 9am\a\nalpha-task: session=present')
jq --arg data "$H/data3" --arg h "$HOSTILE" '.roots.data = $data | .tasks[0].current_state.detail = $h
  | .main_inventory = {valid:false, reason:$h, orphan_in_flight:["india-task", "../x"]}
  | .secondmate_current.records[1].current.reason = $h' "$T/snap.json" > "$T/snap-hostile.json"
jq '.main_inventory = {valid:false, reason:"in-flight backlog item has no child metadata", orphan_in_flight:["india-task"]}' "$T/snap.json" > "$T/snap-inv.json"
jq 'del(.secondmate_current)' "$T/snap.json" > "$T/snap-nosm.json"
jq '.secondmate_current = {records:[], total:0, shown:0, truncated:false}' "$T/snap.json" > "$T/snap-sm0.json"
printf 'not json\n' > "$T/garbage.json"
jq '.schema = "fm-fleet-snapshot.v9"' "$T/snap.json" > "$T/schema.json"
jq '.generated = "yesterday"' "$T/snap.json" > "$T/gen.json"
jq 'del(.tasks)' "$T/snap.json" > "$T/notasks.json"
mkdir -p "$T/nojq"; ln -s "$(command -v date)" "$T/nojq/date"

run_raw() { "$@" 2>/dev/null; echo "rc=$?"; } # stdout, then "rc=<n>"
run_status() { run_raw env FM_HOME="$H" FIRSTMATE_ROOT="$OFF" SNAPSHOT_FILE="${SNAPSHOT_FILE:-$T/snap.json}" SNAPSHOT_RC="${SNAPSHOT_RC:-}" "$STATUS" "$@"; }
timed() { T0=$(date -u +%s); OUT=$("$@"); T1=$(date -u +%s); } # OUT, bounded by T0..T1
line_of() { printf '%s\n' "$1" | grep -E "^$2:" ; }
RELAY='Relay the block above unchanged as your whole reply about running or waiting work; add nothing about state, time or tasks.'

before=$(cd "$H" && find . -print0 | sort -z | xargs -0 ls -ld 2>/dev/null; find "$H" -type f -exec cksum {} \; | sort)
out=$(run_status)

# --- 1-3. the readable fleet, as one exact block ----------------------------------------------------
# Observed 10:00:00Z. alpha: bound at its current round, step age from the plan transition 1500 s earlier.
# beta, echo, golf, hotel wait: onset unknown; only a matching status event is dated (beta), a non-matching
# (echo resolved, hotel needs-decision) or timeless (golf) one is not. gamma, fox: no endpoint evidence, the
# source reports unknown. delta: a start step with no recorded transition (its file time is fresh).
# golf: a recorded transition after the observation. kilo: a reversed fork join is dated by its latest record.
# papa, quebec: an open fork binds each member to its own step. lima: its role is not at the current step;
# mike: bound to an earlier round; november: bound by a replaced session; oscar: bound in two running
# workflows; romeo: its own state binds no slot; fox: remote. ../evil: an unsafe id is never printed or
# used as a path, only counted. sierra: every field malformed. sm-one counted, sm-two unverified, one unsampled.
expect_main() {
  cat <<EOF
FM-STATUS BEGIN v1
observed: 2026-12-03T10:00:00Z
alpha-task: session=present state=working workflow=build-test-review step=implement#1 step-age=25m00s wait-age=n/a last-event-age=n/a decisions=0
beta-task: session=present state=paused workflow=none step=n/a step-age=n/a wait-age=unknown(no-onset-source) last-event-age=30m00s decisions=0
gamma-task: session=unknown(no-endpoint-evidence) state=unknown(source-unknown) workflow=none step=n/a step-age=n/a wait-age=unknown(state-unknown) last-event-age=n/a decisions=0
delta-task: session=absent state=done workflow=build-test-review step=implement#1 step-age=unknown(no-recorded-transition) wait-age=n/a last-event-age=n/a decisions=0
echo-task: session=present state=blocked workflow=none step=n/a step-age=n/a wait-age=unknown(no-onset-source) last-event-age=unknown(event-state-mismatch) decisions=0
fox-task: session=unknown(no-endpoint-evidence) state=unknown(source-unknown) workflow=unknown(remote-home) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=unknown(state-unknown) last-event-age=n/a decisions=0
golf-task: session=present state=paused workflow=build-test-review step=qa#1 step-age=unknown(invalid-transition-time) wait-age=unknown(no-onset-source) last-event-age=unknown(no-event-time) decisions=0
hotel-task: session=present state=blocked workflow=none step=n/a step-age=n/a wait-age=unknown(no-onset-source) last-event-age=unknown(event-state-mismatch) decisions=1(needs-decision)
kilo-task: session=present state=working workflow=build-test-review step=implement#2 step-age=10m00s wait-age=n/a last-event-age=n/a decisions=0
lima-task: session=present state=working workflow=unknown(stale-binding) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=n/a last-event-age=n/a decisions=0
mike-task: session=present state=working workflow=unknown(stale-binding) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=n/a last-event-age=n/a decisions=0
november-task: session=present state=working workflow=unknown(session-mismatch) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=n/a last-event-age=n/a decisions=0
oscar-task: session=present state=working workflow=unknown(conflicting-bindings) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=n/a last-event-age=n/a decisions=0
papa-task: session=present state=working workflow=build-test-review step=qa#1 step-age=5m00s wait-age=n/a last-event-age=n/a decisions=0
quebec-task: session=present state=working workflow=build-test-review step=review#1 step-age=5m00s wait-age=n/a last-event-age=n/a decisions=0
romeo-task: session=present state=working workflow=unknown(unbound-own-state) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=n/a last-event-age=n/a decisions=0
sierra-task: session=unknown(no-endpoint-evidence) state=unknown(invalid-state) workflow=none step=n/a step-age=n/a wait-age=unknown(state-unknown) last-event-age=n/a decisions=0
unreadable-task-rows: 1
inventory: main=complete secondmates=3
secondmate sm-one: active-children=2 child-state=unknown(other-home)
secondmate sm-two: active-children=unknown(unverified-summary) child-state=unknown(other-home)
secondmates-unsampled: 1
FM-STATUS END
$RELAY
rc=0
EOF
}
check '1-3: a readable fleet prints exactly the expected block, the relay line, and exits 0' "$out" "$(expect_main)"

# the same fleet beside an unreadable and a linked state file: a task bound nowhere readable is unknown, not
# none, while a readable current binding still shows
expect_unreadable() {
  cat <<EOF
FM-STATUS BEGIN v1
observed: 2026-12-03T10:00:00Z
alpha-task: session=present state=working workflow=build-test-review step=implement#1 step-age=25m00s wait-age=n/a last-event-age=n/a decisions=0
beta-task: session=present state=paused workflow=unknown(unreadable-state-files) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=unknown(no-onset-source) last-event-age=30m00s decisions=0
gamma-task: session=unknown(no-endpoint-evidence) state=unknown(source-unknown) workflow=unknown(unreadable-state-files) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=unknown(state-unknown) last-event-age=n/a decisions=0
delta-task: session=absent state=done workflow=build-test-review step=implement#1 step-age=unknown(no-recorded-transition) wait-age=n/a last-event-age=n/a decisions=0
echo-task: session=present state=blocked workflow=unknown(unreadable-state-files) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=unknown(no-onset-source) last-event-age=unknown(event-state-mismatch) decisions=0
fox-task: session=unknown(no-endpoint-evidence) state=unknown(source-unknown) workflow=unknown(remote-home) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=unknown(state-unknown) last-event-age=n/a decisions=0
golf-task: session=present state=paused workflow=build-test-review step=qa#1 step-age=unknown(invalid-transition-time) wait-age=unknown(no-onset-source) last-event-age=unknown(no-event-time) decisions=0
hotel-task: session=present state=blocked workflow=unknown(unreadable-state-files) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=unknown(no-onset-source) last-event-age=unknown(event-state-mismatch) decisions=1(needs-decision)
kilo-task: session=present state=working workflow=build-test-review step=implement#2 step-age=10m00s wait-age=n/a last-event-age=n/a decisions=0
lima-task: session=present state=working workflow=unknown(stale-binding) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=n/a last-event-age=n/a decisions=0
mike-task: session=present state=working workflow=unknown(stale-binding) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=n/a last-event-age=n/a decisions=0
november-task: session=present state=working workflow=unknown(session-mismatch) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=n/a last-event-age=n/a decisions=0
oscar-task: session=present state=working workflow=unknown(conflicting-bindings) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=n/a last-event-age=n/a decisions=0
papa-task: session=present state=working workflow=build-test-review step=qa#1 step-age=5m00s wait-age=n/a last-event-age=n/a decisions=0
quebec-task: session=present state=working workflow=build-test-review step=review#1 step-age=5m00s wait-age=n/a last-event-age=n/a decisions=0
romeo-task: session=present state=working workflow=unknown(unreadable-state-files) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=n/a last-event-age=n/a decisions=0
sierra-task: session=unknown(no-endpoint-evidence) state=unknown(invalid-state) workflow=unknown(unreadable-state-files) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=unknown(state-unknown) last-event-age=n/a decisions=0
unreadable-task-rows: 1
unreadable-workflow-states: 2
inventory: main=complete secondmates=3
secondmate sm-one: active-children=2 child-state=unknown(other-home)
secondmate sm-two: active-children=unknown(unverified-summary) child-state=unknown(other-home)
secondmates-unsampled: 1
FM-STATUS END
$RELAY
rc=0
EOF
}
out_un=$(SNAPSHOT_FILE=$T/snap-unreadable.json run_status)
check '3: unreadable and linked workflow state files print exactly the expected block' "$out_un" "$(expect_unreadable)"

out_inv=$(SNAPSHOT_FILE=$T/snap-inv.json run_status)
check '3: an incomplete inventory is said so' "$(line_of "$out_inv" inventory)" 'inventory: main=incomplete secondmates=3'
check '3: ... and names the ids whose state is unknown' "$(line_of "$out_inv" inventory-unknown-tasks)" 'inventory-unknown-tasks: india-task'
check '3: ... and still prints the readable rows' "$(line_of "$out_inv" alpha-task)" "$(line_of "$out" alpha-task)"
out_nosm=$(SNAPSHOT_FILE=$T/snap-nosm.json run_status)
check '3: a snapshot without secondmate inventory leaves secondmate homes unknown' "$(line_of "$out_nosm" inventory)" 'inventory: main=complete secondmates=unknown(no-secondmate-inventory)'
check '3: ... and lists no secondmate' "$(printf '%s\n' "$out_nosm" | grep -c '^secondmate')" 0
out_sm0=$(SNAPSHOT_FILE=$T/snap-sm0.json run_status)
check '3: no registered secondmate is said so' "$(line_of "$out_sm0" inventory)" 'inventory: main=complete secondmates=none'

# --- 4. the snapshot cannot be read ------------------------------------------------------------------
unavailable() { # <name> <code>: OUT is the unavailable block with that reason, timed within T0..T1, exit 1
  local at e
  at=$(printf '%s\n' "$OUT" | sed -n 's/^attempted: //p')
  e=$(jq -rn --arg t "$at" '$t | select(test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")) | fromdateiso8601' 2>/dev/null)
  if [ -n "$e" ] && [ "$e" -ge "$T0" ] && [ "$e" -le "$T1" ]; then ok "4: $1: attempted is the tool's own UTC clock during the run ($at)"
  else bad "4: $1: attempted '$at' is not a UTC time within the run ($T0..$T1)"; fi
  check "4: $1 prints only the unavailable block with reason $2 and exits 1" "$(printf '%s\n' "$OUT" | sed 's/^attempted: .*/attempted: AT/')" \
    "$(printf 'FM-STATUS BEGIN v1\nobserved: unknown(%s)\nattempted: AT\nfleet: unknown(%s)\nFM-STATUS END\n%s\nrc=1' "$2" "$2" "$RELAY")"
  ALL_BLOCKS=$ALL_BLOCKS$OUT$'\n'
}
ALL_BLOCKS=''
SNAPSHOT_RC=3 timed run_status; unavailable 'a failing snapshot' snapshot-failed
SNAPSHOT_FILE=$T/garbage.json timed run_status; unavailable 'a non-JSON snapshot' snapshot-invalid
SNAPSHOT_FILE=$T/schema.json timed run_status; unavailable 'an unknown snapshot schema' snapshot-invalid
SNAPSHOT_FILE=$T/gen.json timed run_status; unavailable 'a snapshot without a valid observation time' snapshot-invalid
SNAPSHOT_FILE=$T/notasks.json timed run_status; unavailable 'a snapshot without a task list' snapshot-invalid
timed run_raw env -u FM_HOME FIRSTMATE_ROOT="$OFF" SNAPSHOT_FILE="$T/snap.json" "$STATUS"; unavailable 'an unset FM_HOME' fm-home-unset
timed run_raw env FM_HOME="$H" FIRSTMATE_ROOT="$T/nowhere" "$STATUS"; unavailable 'a missing official checkout' snapshot-command-missing
timed run_raw env -i PATH="$T/nojq" FM_HOME="$H" FIRSTMATE_ROOT="$OFF" SNAPSHOT_FILE="$T/snap.json" /bin/bash "$STATUS"; unavailable 'no jq' jq-missing

# --- 6. free text stays out of the block ----------------------------------------------------------------
out_h=$(SNAPSHOT_FILE=$T/snap-hostile.json run_status)
lacks '6: a hostile detail or reason never enters the block' "$out_h" 'since 9am'
check '6: ... the hostile text cannot forge a row' "$(printf '%s\n' "$out_h" | grep -c '^alpha-task:')" 1
check '6: an unsafe workflow name is unknown(unsafe-name)' "$(line_of "$out_h" alpha-task)" 'alpha-task: session=present state=working workflow=unknown(unsafe-name) step=unknown(workflow-unknown) step-age=unknown(workflow-unknown) wait-age=n/a last-event-age=n/a decisions=0'
check '6: an unsafe orphan id is unknown(unsafe-name)' "$(line_of "$out_h" inventory-unknown-tasks)" 'inventory-unknown-tasks: india-task,unknown(unsafe-name)'
dbg=$(SNAPSHOT_FILE=$T/snap-hostile.json run_status --debug)
check '6: --debug is headed as internal' "$(printf '%s\n' "$dbg" | sed -n 1p)" 'FM-STATUS DEBUG - internal, not a status reply'
lacks '6: ... carries no block marker' "$dbg" 'FM-STATUS BEGIN'
lacks '6: ... and no relay line' "$dbg" "$RELAY"
has '6: ... keeps the detail, control characters cleaned' "$dbg" 'waiting 30 minutes since 9am  alpha-task: session=present'
check '6: ... exits 0' "$(printf '%s\n' "$dbg" | tail -1)" 'rc=0'

# --- 7. closed reason codes ----------------------------------------------------------------------------
CODES=' jq-missing fm-home-unset snapshot-command-missing snapshot-failed snapshot-invalid no-endpoint-evidence source-unknown invalid-state remote-home no-data-dir conflicting-bindings stale-binding no-binding-session session-mismatch unreadable-state-files unbound-own-state unsafe-name workflow-unknown no-recorded-transition invalid-transition-time no-onset-source state-unknown event-state-mismatch no-event-time invalid-decisions no-main-inventory unlisted no-secondmate-inventory unverified-summary other-home '
ALL_BLOCKS=$ALL_BLOCKS$out$'\n'$out_un$'\n'$out_inv$'\n'$out_nosm$'\n'$out_sm0$'\n'$out_h
stray=''
for c in $(printf '%s\n' "$ALL_BLOCKS" | grep -oE 'unknown\([^)]*\)' | sed 's/^unknown(//; s/)$//' | sort -u); do
  case $CODES in *" $c "*) ;; *) stray="$stray $c" ;; esac
done
check '7: every unknown in every block carries a reason from the closed list' "$stray" ''
check '7: no bare unknown value appears' "$(printf '%s\n' "$ALL_BLOCKS" | grep -cE '(=|: |,)unknown([ ,]|$)')" 0

# --- 5. read-only ------------------------------------------------------------------------------
after=$(cd "$H" && find . -print0 | sort -z | xargs -0 ls -ld 2>/dev/null; find "$H" -type f -exec cksum {} \; | sort)
check '5: FM_HOME is unchanged (listing, modes, sizes, contents)' "$after" "$before"

finish
