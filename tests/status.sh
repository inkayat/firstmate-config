#!/usr/bin/env bash
# bin/fm-status: one read-only, time-stamped answer to "what is running and what is waiting".
# No model, network or real home: a synthetic FM_HOME and a stand-in fleet snapshot command.
#   1. every task row separates session presence, current state, workflow step and wait evidence
#   2. a wait onset is never claimed: a waiting task's wait age is unknown, and only the age of a status
#      event that matches the current state is shown, as that event's age; a workflow step age comes only
#      from the engine's recorded transition time, never from a file time
#   3. workflow membership comes only from a current parent slot binding (worker, round, session);
#      a missing, stale, conflicting or unreadable binding, a remote task and an unsafe task id are
#      unknown; the inventory claim covers the main home only and secondmate children are disclosed
#   4. a failed, missing or malformed snapshot is STATUS UNAVAILABLE and a non-zero exit
#   5. the command writes nothing under FM_HOME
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

run_status() { # prints stdout, then "rc=<n>"
  local out rc
  out=$(env FM_HOME="$H" FIRSTMATE_ROOT="$OFF" SNAPSHOT_FILE="${SNAPSHOT_FILE:-$T/snap.json}" SNAPSHOT_RC="${SNAPSHOT_RC:-}" "$STATUS" 2>/dev/null); rc=$?
  printf '%s\nrc=%s\n' "$out" "$rc"
}
line_of() { printf '%s\n' "$1" | grep -E "^$2:" ; }

before=$(cd "$H" && find . -print0 | sort -z | xargs -0 ls -ld 2>/dev/null; find "$H" -type f -exec cksum {} \; | sort)
out=$(run_status)

# --- 1. one line per task, fields kept apart ------------------------------------------------
has '1: the header names the observation time' "$out" 'fm-status: observed 2026-12-03T10:00:00Z'
check '1: exit 0 when the snapshot was read' "$(printf '%s\n' "$out" | tail -1)" 'rc=0'
has '1: a working task with a live session' "$(line_of "$out" alpha-task)" 'session=present state=working (run-step)'
has '1: ... its workflow step and run, from its current parent slot' "$(line_of "$out" alpha-task)" 'workflow=build-test-review step=implement#1 status=running'
has '1: ... the step age from the recorded transition' "$(line_of "$out" alpha-task)" 'step-age=25m00s'
has '1: ... a working task is not waiting' "$(line_of "$out" alpha-task)" 'wait-age=n/a'
has '1: a paused task is reported paused' "$(line_of "$out" beta-task)" 'state=paused (status-log)'
has '1: ... its wait onset is unknown, only its matching paused event is dated' "$(line_of "$out" beta-task)" 'wait-age=unknown last-event-age=30m00s'
check '1: no line claims a known wait age' "$(printf '%s\n' "$out" | grep -cE 'wait-age=[0-9]')" 0
has '1: ... and, bound nowhere, has no workflow' "$(line_of "$out" beta-task)" 'workflow=none'
has '1: an absent session is reported absent' "$(line_of "$out" delta-task)" 'session=absent state=done'
has '1: open decisions are counted with their kind' "$(line_of "$out" hotel-task)" 'decisions=1 open (needs-decision)'
has '1: the footer bounds the claims to this observation' "$out" 'Claims hold only at the observed time above'

# --- 2. no stale event or file time as a start ----------------------------------------------
has '2: unknown presence is unknown, never absent' "$(line_of "$out" gamma-task)" 'session=unknown state=unknown (none)'
has '2: an unknown state has an unknown wait age, whatever its last event says' "$(line_of "$out" gamma-task)" 'wait-age=unknown decisions'
has '2: a blocked task whose last event is not its block has no dated event' "$(line_of "$out" echo-task)" 'wait-age=unknown last-event-age=unknown'
has '2: a needs-decision event does not date a blocked state' "$(line_of "$out" hotel-task)" 'wait-age=unknown last-event-age=unknown'
has '2: a paused event without a time is not dated' "$(line_of "$out" golf-task)" 'wait-age=unknown last-event-age=unknown'
has '2: a start step with no recorded transition has an unknown step age (file time ignored)' "$(line_of "$out" delta-task)" 'step=implement#1 status=running step-age=unknown'
has '2: a transition time after the observation is unknown' "$(line_of "$out" golf-task)" 'step=qa#1 status=running step-age=unknown'
has '2: a reversed fork join dates the step from its latest record, not its last entry' "$(line_of "$out" kilo-task)" 'step=implement#2 status=running step-age=10m00s'

# --- 3. unreadable sources are unknown ---------------------------------------------------------
has '3: an open fork binds its first member to its own step' "$(line_of "$out" papa-task)" 'step=qa#1 status=running step-age=5m00s'
has '3: ... and its second member to the other step' "$(line_of "$out" quebec-task)" 'step=review#1 status=running step-age=5m00s'
has '3: a slot whose role is not at the current step is a stale binding' "$(line_of "$out" lima-task)" 'workflow=unknown (stale binding: role reviewer in parent-a is not at its current round) step-age=unknown'
has '3: a slot bound to an earlier round is a stale binding' "$(line_of "$out" mike-task)" 'workflow=unknown (stale binding: role implementer in parent-c is not at its current round)'
has "3: a slot whose session is not the task's current spawn_gen is unknown" "$(line_of "$out" november-task)" "workflow=unknown (binding session in parent-d is not this task's current session)"
has '3: a worker bound in two running workflows is a conflict' "$(line_of "$out" oscar-task)" 'workflow=unknown (conflicting bindings in parent-e, parent-f)'
has '3: a task whose own state binds no slot to it is unknown, not a member' "$(line_of "$out" romeo-task)" 'workflow=unknown (its own workflow state binds no slot to it)'
has '3: a remote task workflow is unknown here' "$(line_of "$out" fox-task)" 'workflow=unknown (remote home)'
lacks '3: an unsafe task id is never used as a path' "$out" '../evil:'
has '3: ... and is reported as an unreadable row' "$out" '1 task row(s) unreadable: their state is unknown'
has '3: the inventory claim is scoped to the main home' "$out" 'inventory (main home): complete'
has '3: a row with malformed fields is still printed, all unknown' "$(line_of "$out" sierra-task)" 'sierra-task: session=unknown state=unknown (none) workflow=none step-age=n/a wait-age=unknown decisions=none'
has '3: a secondmate home children are counted, not listed or vouched for' "$out" 'secondmate sm-one: 2 active child task(s) in its own home, not listed above; their state is unknown here'
has '3: an unverified secondmate summary leaves its children unknown' "$out" 'secondmate sm-two: its child tasks are unknown here (structured home state invalid: stale ledger)'
has '3: unsampled secondmate homes are disclosed' "$out" 'secondmate homes: 1 more not sampled; their child tasks are unknown here'
out_un=$(SNAPSHOT_FILE=$T/snap-unreadable.json run_status)
has '3: unreadable and linked workflow state files are disclosed' "$out_un" 'workflow state: 2 file(s) unreadable; a binding they hold is not shown'
has '3: ... and a task bound nowhere readable is unknown, not none' "$(line_of "$out_un" beta-task)" 'workflow=unknown (2 unreadable workflow state file(s))'
has '3: ... while a readable current binding is still shown' "$(line_of "$out_un" alpha-task)" 'workflow=build-test-review step=implement#1'
jq 'del(.secondmate_current)' "$T/snap.json" > "$T/snap-nosm.json"
has '3: a snapshot without secondmate inventory leaves secondmate homes unknown' "$(SNAPSHOT_FILE=$T/snap-nosm.json run_status)" 'secondmate homes: unknown (the snapshot reports no secondmate inventory)'
jq '.secondmate_current = {records:[], total:0, shown:0, truncated:false}' "$T/snap.json" > "$T/snap-sm0.json"
has '3: no registered secondmate is said so' "$(SNAPSHOT_FILE=$T/snap-sm0.json run_status)" 'secondmate homes: none registered'

jq '.main_inventory = {valid:false, reason:"in-flight backlog item has no child metadata", orphan_in_flight:["india-task"]}' "$T/snap.json" > "$T/snap-inv.json"
out_inv=$(SNAPSHOT_FILE=$T/snap-inv.json run_status)
has '3: an incomplete inventory names the ids whose state is unknown' "$out_inv" 'inventory (main home): incomplete (in-flight backlog item has no child metadata); state unknown for: india-task'
has '3: ... and still prints the readable rows' "$(line_of "$out_inv" alpha-task)" 'state=working'

# --- 4. the snapshot cannot be read --------------------------------------------------------
unavailable() { # <name> <output>
  has "4: $1 is STATUS UNAVAILABLE" "$2" 'STATUS UNAVAILABLE:'
  check "4: $1 exits 1" "$(printf '%s\n' "$2" | tail -1)" 'rc=1'
  lacks "4: $1 prints no task row" "$2" 'alpha-task'
}
unavailable 'a failing snapshot' "$(SNAPSHOT_RC=3 run_status)"
printf 'not json\n' > "$T/garbage.json"
unavailable 'a non-JSON snapshot' "$(SNAPSHOT_FILE=$T/garbage.json run_status)"
jq '.schema = "fm-fleet-snapshot.v9"' "$T/snap.json" > "$T/schema.json"
unavailable 'an unknown snapshot schema' "$(SNAPSHOT_FILE=$T/schema.json run_status)"
jq '.generated = "yesterday"' "$T/snap.json" > "$T/gen.json"
unavailable 'a snapshot without a valid observation time' "$(SNAPSHOT_FILE=$T/gen.json run_status)"
jq 'del(.tasks)' "$T/snap.json" > "$T/notasks.json"
unavailable 'a snapshot without a task list' "$(SNAPSHOT_FILE=$T/notasks.json run_status)"
out_nohome=$(env -u FM_HOME FIRSTMATE_ROOT="$OFF" SNAPSHOT_FILE="$T/snap.json" "$STATUS" 2>/dev/null; echo "rc=$?")
unavailable 'an unset FM_HOME' "$out_nohome"
out_noroot=$(env FM_HOME="$H" FIRSTMATE_ROOT="$T/nowhere" "$STATUS" 2>/dev/null; echo "rc=$?")
unavailable 'a missing official checkout' "$out_noroot"

# --- 5. read-only ------------------------------------------------------------------------------
after=$(cd "$H" && find . -print0 | sort -z | xargs -0 ls -ld 2>/dev/null; find "$H" -type f -exec cksum {} \; | sort)
check '5: FM_HOME is unchanged (listing, modes, sizes, contents)' "$after" "$before"

finish
