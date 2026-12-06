#!/usr/bin/env bash
# retro-scan.sh - bin/fm-retro-scan against a synthetic fleet ledger: which
# finished tasks become candidates, how a classification is recorded (worker ->
# alter, captain -> local rule at threshold, fact -> learnings), pending learn
# lines in data/captain.md, idempotence, and the no-model fallback.
# shellcheck source=tests/fixture.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
SCAN="$FIX_SRC/bin/fm-retro-scan"
export FM_HOME="$T/home/.firstmate"
mkdir -p "$FM_HOME/state" "$FM_HOME/data"
L="$FM_HOME/state/fleet-ledger.jsonl"
printf '# Captain preferences\n\nmine\n' > "$FM_HOME/data/captain.md"

ev() { printf '%s\n' "$1" >> "$L"; }
now=1790000000
# clean: merged quickly, nothing wrong
ev "{\"v\":1,\"ts\":$now,\"event\":\"task.dispatched\",\"task\":\"clean\",\"kind\":\"ship\",\"project\":\"p\",\"harness\":\"omp\",\"model\":\"m\"}"
ev "{\"v\":1,\"ts\":$((now+60)),\"event\":\"task.status\",\"task\":\"clean\",\"state\":\"done\",\"key\":null,\"text\":\" ok\"}"
ev "{\"v\":1,\"ts\":$((now+120)),\"event\":\"task.merged\",\"task\":\"clean\",\"via\":\"pr\",\"pr\":\"u\"}"
# worker: failed then merged; the worker reported a lesson
ev "{\"v\":1,\"ts\":$now,\"event\":\"task.dispatched\",\"task\":\"wtask\",\"kind\":\"ship\",\"project\":\"p\",\"harness\":\"omp\",\"model\":\"m\"}"
ev "{\"v\":1,\"ts\":$((now+60)),\"event\":\"task.status\",\"task\":\"wtask\",\"state\":\"failed\",\"key\":null,\"text\":\" tests red after rebase; lesson: stale-fixture\"}"
ev "{\"v\":1,\"ts\":$((now+90)),\"event\":\"task.merged\",\"task\":\"wtask\",\"via\":\"pr\",\"pr\":\"u\"}"
# captain: ship task cleaned up without a merge
ev "{\"v\":1,\"ts\":$now,\"event\":\"task.dispatched\",\"task\":\"ctask\",\"kind\":\"ship\",\"project\":\"p\",\"harness\":\"omp\",\"model\":\"m\"}"
ev "{\"v\":1,\"ts\":$((now+60)),\"event\":\"task.status\",\"task\":\"ctask\",\"state\":\"blocked\",\"key\":null,\"text\":\" brief named the wrong repo\"}"
ev "{\"v\":1,\"ts\":$((now+90)),\"event\":\"task.cleaned_up\",\"task\":\"ctask\"}"
# fact: slow
ev "{\"v\":1,\"ts\":$now,\"event\":\"task.dispatched\",\"task\":\"ftask\",\"kind\":\"ship\",\"project\":\"p\",\"harness\":\"omp\",\"model\":\"m\"}"
ev "{\"v\":1,\"ts\":$((now+40000)),\"event\":\"task.merged\",\"task\":\"ftask\",\"via\":\"pr\",\"pr\":\"u\"}"
# scout cleaned up without merge: normal, no signal
ev "{\"v\":1,\"ts\":$now,\"event\":\"task.dispatched\",\"task\":\"scout1\",\"kind\":\"scout\",\"project\":\"p\",\"harness\":\"omp\",\"model\":\"m\"}"
ev "{\"v\":1,\"ts\":$((now+60)),\"event\":\"task.cleaned_up\",\"task\":\"scout1\"}"
# still running: not finished, not a candidate yet
ev "{\"v\":1,\"ts\":$now,\"event\":\"task.dispatched\",\"task\":\"running\",\"kind\":\"ship\",\"project\":\"p\",\"harness\":\"omp\",\"model\":\"m\"}"
ev "{\"v\":1,\"ts\":$((now+60)),\"event\":\"task.status\",\"task\":\"running\",\"state\":\"failed\",\"key\":null,\"text\":\" x\"}"
ev 'not json at all'

# --- dry run ---------------------------------------------------------------------
out=$("$SCAN" --dry-run 2>&1); status=$?
check 'dry run succeeds' "$status" 0
has 'failed task with a worker lesson is a candidate' "$out" 'candidate wtask: failed,lesson:stale-fixture'
has 'blocked, unmerged ship task is a candidate' "$out" 'candidate ctask: abandoned,blocked'
has 'slow task is a candidate' "$out" 'candidate ftask: slow'
lacks 'clean task is not a candidate' "$out" 'candidate clean'
lacks 'an unmerged scout is not abandoned' "$out" 'scout1'
lacks 'a running task waits until it finishes' "$out" 'running'
check 'dry run writes nothing' "$([ -e "$FM_HOME/state/retro-scan.seen" ] && echo yes || echo no)" no

# --- no model: candidates go to the Captain ------------------------------------------
PATH_NOMODEL="$PATH"
out=$(FM_RETRO_MODEL_CMD='' ALTER_ROOT=none PATH="$PATH_NOMODEL" "$SCAN" 2>&1); status=$?
check 'scan without a model succeeds' "$status" 0
cap=$(cat "$FM_HOME/data/captain.md")
has 'without a model, candidates are listed for the Captain' "$cap" 'review task `wtask`'
has 'the pending section is created' "$cap" '## Pending learn tasks'
has 'personal lines are kept' "$cap" 'mine'
seen=$(sort "$FM_HOME/state/retro-scan.seen" | tr '\n' ' ')
check 'every finished task is marked seen, the running one is not' "$seen" 'clean ctask ftask scout1 wtask '
check 'a second scan finds nothing new' "$("$SCAN" 2>&1 | tail -1 | sed 's/^[^ ]* //')" 'fm-retro-scan: no newly finished tasks'

# --- with a model and alter ----------------------------------------------------------
printf '# Captain preferences\n\nmine\n' > "$FM_HOME/data/captain.md"
: > "$FM_HOME/state/retro-scan.seen"
cat > "$T/stubs/model" <<'SH'
#!/usr/bin/env bash
p=$(cat)
case $p in
  *'"task":"wtask"'*) echo 'Sure: {"target":"worker","slug":"stale-fixture","trigger":"tests use fixtures older than the schema","evidence":"red after rebase","irreversible":false}' ;;
  *'"task":"ctask"'*) echo '{"target":"captain","slug":"wrong-repo-brief","trigger":"brief names a repo by guess","evidence":"blocked, task abandoned","rule":"Resolve the project path before writing a brief; never guess it.","irreversible":false}' ;;
  *'"task":"ftask"'*) echo '{"target":"fact","slug":"x","trigger":"x","evidence":"x","fact":"project p CI takes 10h on macOS runners"}' ;;
  *) echo 'no idea' ;;
esac
SH
export ALTER_ROOT="$T/alter-checkout"
mkdir -p "$ALTER_ROOT/bin"
# Another tool that happens to be called alter, on PATH: it must never run.
printf '#!/bin/sh\necho "$*" >> "$HOME/codex-alter.log"\n' > "$T/stubs/alter" && chmod +x "$T/stubs/alter"
cat > "$ALTER_ROOT/bin/alter" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$HOME/alter.log"
case "$*" in
  'lesson list'*) exit 0 ;;
  *'--class stale-fixture'*|*'--class wrong-repo-brief'*) echo 'threshold: reached - ask' ;;
  *) echo 'threshold: not yet (1/2)' ;;
esac
SH
chmod +x "$T/stubs/model" "$ALTER_ROOT/bin/alter"
out=$(FM_RETRO_MODEL_CMD="$T/stubs/model" "$SCAN" 2>&1); status=$?
check 'scan with a model succeeds' "$status" 0
alog=$(cat "$HOME/alter.log")
has 'worker lesson goes to the alter store, called by path' "$alog" 'lesson note tests use fixtures older than the schema --class stale-fixture --task wtask'
lacks 'the worker lesson is never shared' "$alog" '--shared'
has 'captain lesson goes to the local captain namespace' "$alog" 'lesson note brief names a repo by guess --repo local/captain --class wrong-repo-brief --task ctask'
check 'an alter on PATH (another tool) is never run' "$(cat "$HOME/codex-alter.log" 2>/dev/null)" ''
cap=$(cat "$FM_HOME/data/captain.md")
has 'a worker lesson at threshold queues an alter learn task' "$cap" '- learn: `stale-fixture` (alter)'
has 'a captain lesson at threshold becomes a proposed rule' "$cap" 'Resolve the project path before writing a brief; never guess it. (`wrong-repo-brief`,'
has 'proposed rules live under their own heading' "$cap" '## Proposed rules (not active until I approve)'
lacks 'nothing is learned without approval' "$cap" '## Learned on this machine'
has 'facts go to learnings.md' "$(cat "$FM_HOME/data/learnings.md")" 'project p CI takes 10h on macOS runners (task ftask)'
: > "$FM_HOME/state/retro-scan.seen"
FM_RETRO_MODEL_CMD="$T/stubs/model" "$SCAN" >/dev/null 2>&1
check 'a rescan never duplicates a learned rule' "$(grep -c 'wrong-repo-brief' "$FM_HOME/data/captain.md")" 1
check 'a rescan never duplicates a fact' "$(grep -c '10h' "$FM_HOME/data/learnings.md")" 1
check 'a rescan never duplicates a pending line' "$(grep -c 'learn: `stale-fixture`' "$FM_HOME/data/captain.md")" 1
check 'unknown argument is refused' "$("$SCAN" --bogus >/dev/null 2>&1; echo $?)" 2
finish
