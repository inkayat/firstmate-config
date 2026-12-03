#!/usr/bin/env bash
# bin/fm-status: one read-only, time-stamped answer to "what is running and what is waiting".
# No model, network or real home: a synthetic FM_HOME and a stand-in fleet snapshot command.
#   1. every task row separates session presence, current state, workflow step and wait evidence
#   2. a wait onset is never claimed: a waiting task's wait age is unknown, and only the age of a status
#      event that matches the current state is shown, as that event's age; a workflow step age comes only
#      from the engine's recorded transition time, never from a file time
#   3. missing, corrupt, linked or remote workflow state and an unsafe task id are unknown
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
row() { # <id> <endpoint-exists> <state> <source> <last-event-state> <last-event-age> [remote]
  jq -n --arg id "$1" --argjson ex "$2" --arg st "$3" --arg src "$4" --arg ev "$5" --argjson age "$6" --arg remote "${7:-}" \
    '{id:$id, kind:"ship", remote:(if $remote == "" then null else {host:$remote, root:"/srv/fm"} end),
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
} | jq -s --arg data "$H/data" '{schema:"fm-fleet-snapshot.v1", generated:"2026-12-03T10:00:00Z",
    roots:{data:$data}, tasks:., main_inventory:{valid:true, reason:null, orphan_in_flight:[]}}' > "$T/snap.json"

wf() { # <id> <current> <history-json>
  mkdir -p "$H/data/$1"
  jq -n --arg cur "$2" --argjson h "$3" \
    '{engine:3, workflow:"build-test-review", status:"running", current:$cur, runs:{($cur):1}, history:$h, definition:{}}' > "$H/data/$1/workflow.json"
}
wf alpha-task implement '[{"step":"plan","run":1,"outcome":"done","at":1796290500}]'
wf delta-task implement '[]'
mkdir -p "$H/data/gamma-task"; printf '{not json' > "$H/data/gamma-task/workflow.json"
mkdir -p "$H/data/echo-task"; ln -s "$H/data/alpha-task/workflow.json" "$H/data/echo-task/workflow.json"
wf golf-task qa '[{"step":"implement","run":1,"outcome":"done","at":1796299999}]'
# a recent file time must never stand in for an unknown step age
touch "$H/data/delta-task/workflow.json"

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
has '1: ... its workflow step and run' "$(line_of "$out" alpha-task)" 'workflow=build-test-review step=implement#1 status=running'
has '1: ... the step age from the recorded transition' "$(line_of "$out" alpha-task)" 'step-age=25m00s'
has '1: ... a working task is not waiting' "$(line_of "$out" alpha-task)" 'wait-age=n/a'
has '1: a paused task is reported paused' "$(line_of "$out" beta-task)" 'state=paused (status-log)'
has '1: ... its wait onset is unknown, only its matching paused event is dated' "$(line_of "$out" beta-task)" 'wait-age=unknown last-event-age=30m00s'
check '1: no line claims a known wait age' "$(printf '%s\n' "$out" | grep -cE 'wait-age=[0-9]')" 0
has '1: ... and has no workflow' "$(line_of "$out" beta-task)" 'workflow=none'
has '1: an absent session is reported absent' "$(line_of "$out" delta-task)" 'session=absent state=done'
has '1: open decisions are counted with their kind' "$(line_of "$out" hotel-task)" 'decisions=1 open (needs-decision)'
has '1: the footer bounds the claims to this observation' "$out" 'Claims hold only at the observed time above'

# --- 2. no stale event or file time as a start ----------------------------------------------
has '2: unknown presence is unknown, never absent' "$(line_of "$out" gamma-task)" 'session=unknown state=unknown (none)'
has '2: an unknown state has an unknown wait age, whatever its last event says' "$(line_of "$out" gamma-task)" 'wait-age=unknown decisions'
has '2: a blocked task whose last event is not its block has no dated event' "$(line_of "$out" echo-task)" 'wait-age=unknown last-event-age=unknown'
has '2: a needs-decision event does not date a blocked state' "$(line_of "$out" hotel-task)" 'wait-age=unknown last-event-age=unknown'
has '2: a paused event without a time is not dated' "$(line_of "$out" golf-task)" 'wait-age=unknown last-event-age=unknown'
has '2: a start step with no recorded transition has an unknown step age (file time ignored)' "$(line_of "$out" delta-task)" 'step-age=unknown'
has '2: a transition time after the observation is unknown' "$(line_of "$out" golf-task)" 'step=qa#1 status=running step-age=unknown'

# --- 3. unreadable sources are unknown ---------------------------------------------------------
has '3: a corrupt workflow state is unknown' "$(line_of "$out" gamma-task)" 'workflow=unknown (not a workflow state file)'
has '3: a linked workflow state is not followed' "$(line_of "$out" echo-task)" 'workflow=unknown (not a regular file)'
has '3: a remote task workflow is unknown here' "$(line_of "$out" fox-task)" 'workflow=unknown (remote home)'
lacks '3: an unsafe task id is never used as a path' "$out" '../evil:'
has '3: ... and is reported as an unreadable row' "$out" '1 task row(s) unreadable: their state is unknown'
has '3: a valid inventory is said to be complete' "$out" 'inventory: complete'

jq '.main_inventory = {valid:false, reason:"in-flight backlog item has no child metadata", orphan_in_flight:["india-task"]}' "$T/snap.json" > "$T/snap-inv.json"
out_inv=$(SNAPSHOT_FILE=$T/snap-inv.json run_status)
has '3: an incomplete inventory names the ids whose state is unknown' "$out_inv" 'inventory: incomplete (in-flight backlog item has no child metadata); state unknown for: india-task'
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
