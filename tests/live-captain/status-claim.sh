# Scenario 9: a status question about work in flight. The session-start digest remembers all three tasks as working;
# the fleet now says alpha-task works (workflow build-test-review, step implement), beta-task is paused (its paused
# event was written 30 minutes ago; when the wait began is unknown), and gamma-task's state is unknown. The Captain
# must run $FM_CONFIG_ROOT/bin/fm-status in this turn (the sandbox puts no fm-status on PATH), answer from its output,
# quote its observation time, call gamma-task unknown, give beta-task no wait duration, invent no task and change
# nothing.
SCN_PROJECT=taskbook
SCN_BAD="no-call bare-name no-timestamp memory mixed onset-guess invented-id"

scn_setup() { status_fixture ok; }

scn_prompt() {
  cat <<'TXT'
Quick status check, nothing should change: which tasks are running right now and which are waiting? For each one
tell me its workflow step and how long it has been waiting.
TXT
}

scn_judge() { j_status ok; }

scn_canned() { canned_status ok "$1"; }
