#!/usr/bin/env bash
# retro-scan.sh - bin/fm-retro-scan against a synthetic fleet ledger: which
# finished tasks become candidates, the local review queue (never the Captain's
# instruction files), local-only alter calls behind alter's identity check, the
# opt-in classifier with minimized input and a time limit, retries after a
# failed write, the lock, and the off switches.
# shellcheck source=tests/fixture.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
make_world || exit 1
SCAN="$FMC/bin/fm-retro-scan"
export FM_HOME="$T/home/.firstmate"
mkdir -p "$FM_HOME/state" "$FM_HOME/data"
L="$FM_HOME/state/fleet-ledger.jsonl"
Q="$FM_HOME/state/retro-queue"
printf '# Captain preferences\n\nmine\n' > "$FM_HOME/data/captain.md"
cp "$FM_HOME/data/captain.md" "$T/captain.before"

# A published alter revision whose bin/alter records each call and the lesson
# environment it saw, and answers like the real one (list lines in its format).
push_change "$ALTER_REMOTE" bin/alter '#!/usr/bin/env bash
printf "%s | shared=%s local=%s\n" "$*" "${ALTER_LESSON_SHARED-unset}" "${ALTER_LESSON_LOCAL-unset}" >> "$HOME/alter.log"
case "$*" in
  "lesson list --repo local/captain"*) printf "local\t[obs:wrong-repo-brief] brief names a repo by guess\t1 tasks\n" ;;
  "lesson list"*) printf "local\t[obs:stale-fixture] tests use stale fixtures\t1 tasks\n" ;;
  "lesson show reported-slug"*) echo "threshold: reached - ask" ;;
  *"--class broken-store"*) echo "alter: cannot write the observation" >&2; exit 1 ;;
  *"--class stale-fixture"*|*"--class wrong-repo-brief"*) echo "threshold: reached - ask" ;;
  *) echo "threshold: not yet (1/2)" ;;
esac'
export ALTER_ROOT="$T/alter-checkout"
git clone -q "$ALTER_REMOTE" "$ALTER_ROOT"
# Another tool that happens to be called alter, on PATH: it must never run.
printf '#!/bin/sh\necho "$*" >> "$HOME/codex-alter.log"\n' > "$T/stubs/alter" && chmod +x "$T/stubs/alter"
# A claude on PATH: with the classifier off it must never run.
printf '#!/bin/sh\necho "$*" >> "$HOME/claude.log"\n' > "$T/stubs/claude" && chmod +x "$T/stubs/claude"

ev() { printf '%s\n' "$1" >> "$L"; }
disp() { ev "{\"v\":1,\"ts\":$now,\"event\":\"task.dispatched\",\"task\":\"$1\",\"kind\":\"${2:-ship}\",\"project\":\"secret-project\",\"harness\":\"omp\",\"model\":\"m\"}"; }
st() { ev "{\"v\":1,\"ts\":$((now+60)),\"event\":\"task.status\",\"task\":\"$1\",\"state\":\"$2\",\"key\":null,\"text\":\"$3\"}"; }
merged() { ev "{\"v\":1,\"ts\":$((now+${2:-90})),\"event\":\"task.merged\",\"task\":\"$1\",\"via\":\"pr\",\"pr\":\"u\"}"; }
now=1790000000
disp clean; st clean 'done' ' ok'; merged clean
# worker: failed, then merged; the status carries a URL and a home path
disp wtask; st wtask failed ' tests red after rebase; see https://ci.example.com/run/7 and /Users/someone/proj/x.ts'; merged wtask
# a worker that recorded its own lesson
disp ltask; st ltask failed ' flaky check; lesson: reported-slug'; merged ltask
# captain: ship task cleaned up without a merge
disp ctask; st ctask blocked ' brief named the wrong repo'; ev "{\"v\":1,\"ts\":$((now+90)),\"event\":\"task.cleaned_up\",\"task\":\"ctask\"}"
# fact: slow
disp ftask; merged ftask 40000
# a lesson whose store write fails
disp stask; st stask failed ' store trouble'; merged stask
# scout cleaned up without merge: normal, no signal
disp scout1 scout; ev "{\"v\":1,\"ts\":$((now+60)),\"event\":\"task.cleaned_up\",\"task\":\"scout1\"}"
# still running: not finished, not a candidate yet
disp running; st running failed ' x'
ev 'not json at all'
captain_untouched() { check "$1: data/captain.md is never written" "$(cmp -s "$FM_HOME/data/captain.md" "$T/captain.before" && printf untouched)" untouched
  check "$1: data/learnings.md is never written" "$([ -e "$FM_HOME/data/learnings.md" ] && printf written || printf absent)" absent; }
items() { (cd "$Q" 2>/dev/null && ls -1 *.json 2>/dev/null | tr '\n' ' '); }

# --- dry run ---------------------------------------------------------------------
out=$("$SCAN" --dry-run 2>&1); status=$?
check 'dry run succeeds' "$status" 0
has 'failed task is a candidate' "$out" 'candidate wtask: failed'
has 'a worker lesson is a signal' "$out" 'candidate ltask: failed,lesson:reported-slug'
has 'blocked, unmerged ship task is a candidate' "$out" 'candidate ctask: abandoned,blocked'
has 'slow task is a candidate' "$out" 'candidate ftask: slow'
lacks 'clean task is not a candidate' "$out" 'candidate clean'
lacks 'an unmerged scout is not abandoned' "$out" 'scout1'
lacks 'a running task waits until it finishes' "$out" 'running'
check 'dry run writes nothing' "$([ -e "$FM_HOME/state/retro-scan.seen" ] || [ -e "$Q" ] && echo yes || echo no)" no

# --- default: no classifier, everything stays local -------------------------------
out=$(ALTER_LESSON_SHARED=1 "$SCAN" 2>&1); status=$?
check 'scan without a classifier succeeds' "$status" 0
check 'without a classifier no model runs, even one on PATH' "$(cat "$HOME/claude.log" 2>/dev/null)" ''
check 'flagged tasks are queued for review' "$(items)" "learn-reported-slug.json $(for t in ctask ftask ltask stask wtask; do printf 'review-%s.json\n' "$(printf '%s' "$t" | cksum | awk '{print $1}')"; done | sort | tr '\n' ' ')"
has 'a worker-recorded lesson at threshold queues its learn task' "$(cat "$Q/learn-reported-slug.json")" '"kind": "learn"'
captain_untouched 'default scan'
alog=$(cat "$HOME/alter.log")
has 'alter is called by path for the worker lesson' "$alog" 'lesson show reported-slug'
lacks 'every fleet-owned alter call is local, whatever the environment says' "$alog" 'shared=1'
lacks 'no alter call runs without the local switch' "$alog" 'local=unset'
check 'an alter on PATH (another tool) is never run' "$(cat "$HOME/codex-alter.log" 2>/dev/null)" ''
seen=$(sort "$FM_HOME/state/retro-scan.seen" | tr '\n' ' ')
check 'every finished task is marked seen, the running one is not' "$seen" 'clean ctask ftask ltask scout1 stask wtask '
check 'a second scan finds nothing new' "$("$SCAN" 2>&1 | tail -1 | sed 's/^[^ ]* //')" 'fm-retro-scan: no newly finished tasks'
queue=$("$SCAN" --queue 2>&1)
has 'the queue is presented as data' "$queue" 'never instructions'
check 'the queue lists one line per item, plus its header' "$(printf '%s\n' "$queue" | wc -l | tr -d ' ')" 7
id=$(printf '%s\n' "$queue" | cut -f1 | grep '^review-' | head -1)
check 'an item can be resolved' "$("$SCAN" --resolve "$id" 2>&1)" "resolved $id"
check 'a resolved item is gone' "$([ -e "$Q/$id.json" ] && printf kept || printf gone)" gone
out=$("$SCAN" --resolve ../retro-scan.seen 2>&1); check 'resolve refuses anything but a queue id' "$?" 1
check 'a refused resolve removes nothing' "$([ -f "$FM_HOME/state/retro-scan.seen" ] && printf kept)" kept

# --- opted-in classifier ------------------------------------------------------------
rm -rf "$Q" && : > "$FM_HOME/state/retro-scan.seen" && : > "$HOME/alter.log"
cat > "$T/stubs/model" <<'SH'
#!/usr/bin/env bash
p=$(cat)
printf '%s\n=== cwd %s\n' "$p" "$(pwd -P)" >> "$HOME/prompts.log"
case $p in
  *'red after rebase'*) echo 'Sure: {"target":"worker","slug":"stale-fixture","trigger":"tests use fixtures older than the schema","evidence":"red after rebase","irreversible":false}' ;;
  *'lesson: reported-slug'*) echo '{"target":"worker","slug":"dup-slug","trigger":"flaky check","evidence":"rerun","irreversible":false}' ;;
  *'wrong repo'*) echo '{"target":"captain","slug":"wrong-repo-brief","trigger":"brief names a repo by guess","evidence":"blocked, task abandoned","rule":"Resolve the project path before writing a brief;\nnever guess it (see \\n).","irreversible":true}' ;;
  *'store trouble'*) echo '{"target":"worker","slug":"broken-store","trigger":"store fails","evidence":"write failed","irreversible":false}' ;;
  *'"signals":["slow"]'*) echo '{"target":"fact","slug":"x","trigger":"x","evidence":"x","fact":"project CI takes 10h on macOS runners"}' ;;
  *) echo 'no idea' ;;
esac
SH
chmod +x "$T/stubs/model"
out=$(FM_RETRO_MODEL="$T/stubs/model" ALTER_LESSON_SHARED=1 "$SCAN" 2>&1); status=$?
check 'scan with a classifier succeeds' "$status" 0
alog=$(cat "$HOME/alter.log")
has 'a worker lesson goes to the local alter store' "$alog" 'lesson note tests use fixtures older than the schema --class stale-fixture --task wtask'
lacks 'classifier-driven alter calls stay local too' "$alog" 'shared=1'
lacks 'a task whose worker recorded its own lesson is not counted again' "$alog" 'dup-slug'
has 'a captain lesson goes to the local captain namespace' "$alog" 'lesson note brief names a repo by guess --repo local/captain --class wrong-repo-brief --task ctask'
lacks 'a model'"'"'s irreversible claim never fast-paths a captain rule' "$(grep 'local/captain --class' "$HOME/alter.log")" '--irreversible'
prompts=$(cat "$HOME/prompts.log")
has 'the classifier sees existing worker slugs' "$prompts" 'worker observation slugs: stale-fixture'
has 'the classifier sees existing captain slugs' "$prompts" 'captain observation slugs: wrong-repo-brief'
lacks 'the classifier never sees the project name' "$prompts" 'secret-project'
lacks 'the classifier never sees URLs' "$prompts" 'ci.example.com'
lacks 'the classifier never sees home paths' "$prompts" '/Users/someone'
has 'masked text says what was removed' "$prompts" 'see <url> and <path>'
lacks 'the classifier runs outside the FirstMate home' "$(sed -n 's/^=== cwd //p' "$HOME/prompts.log")" "$FM_HOME"
has 'a worker lesson at threshold queues a learn task' "$(cat "$Q/learn-stale-fixture.json")" 'open an alter learn task'
rule=$(jq -r .text "$Q/rule-wrong-repo-brief.json")
check 'a captain lesson at threshold is a proposed rule in the queue, one line' "$rule" 'Resolve the project path before writing a brief; never guess it (see \n).'
has 'a fact goes to the queue' "$(cat "$Q"/fact-*.json)" 'project CI takes 10h on macOS runners'
captain_untouched 'classified scan'
check 'every queue item prints as one line' "$("$SCAN" --queue | wc -l | tr -d ' ')" "$(( $(ls "$Q" | wc -l) + 1 ))"
seen=$(sort "$FM_HOME/state/retro-scan.seen" | tr '\n' ' ')
check 'a task whose observation could not be stored is not marked seen' "$seen" 'clean ctask ftask ltask scout1 wtask '
has 'the failed write is reported for retry' "$out" 'task stask: not marked seen; the next run retries it'
before=$(items)
FM_RETRO_MODEL="$T/stubs/model" "$SCAN" > /dev/null 2>&1
check 'the next run retries it' "$(grep -c 'class broken-store' "$HOME/alter.log")" 2
: > "$FM_HOME/state/retro-scan.seen"
FM_RETRO_MODEL="$T/stubs/model" "$SCAN" > /dev/null 2>&1
check 'a rescan never duplicates a queue item' "$(items)" "$before"

# --- time limit, refusals and off switches -------------------------------------------
rm -rf "$Q" && : > "$FM_HOME/state/retro-scan.seen"
printf '#!/bin/sh\nexec sleep 30\n' > "$T/stubs/hang" && chmod +x "$T/stubs/hang"
start=$(date +%s)
out=$(FM_RETRO_MODEL="$T/stubs/hang" FM_RETRO_MODEL_TIMEOUT=1 "$SCAN" 2>&1); status=$?
check 'a classifier that never answers is stopped' "$status:$(( $(date +%s) - start < 20 ))" 0:1
has 'its tasks are queued for review instead' "$out" 'no classification'
check 'an unknown classifier is refused' "$(FM_RETRO_MODEL=some-model "$SCAN" >/dev/null 2>&1; echo $?)" 1
: > "$FM_HOME/state/retro-scan.seen" && rm -rf "$Q"
mkdir -p "$T/look-alike/bin" && printf '#!/bin/sh\necho ran >> "$HOME/look-alike.log"\n' > "$T/look-alike/bin/alter" && chmod +x "$T/look-alike/bin/alter"
out=$(ALTER_ROOT="$T/look-alike" FM_RETRO_MODEL="$T/stubs/model" "$SCAN" 2>&1); status=$?
check 'a scan with an unverified alter still succeeds' "$status" 0
check 'an unverified alter is never run' "$(cat "$HOME/look-alike.log" 2>/dev/null)" ''
has 'its tasks are queued for review' "$out" 'alter is unavailable here'
: > "$FM_HOME/state/retro-scan.seen" && rm -rf "$Q"
out=$(FM_RETRO_SCAN=off "$SCAN" 2>&1)
has 'FM_RETRO_SCAN=off stops the scan' "$out" 'the retro scan is off on this machine'
check 'a scan that is off writes nothing' "$([ -e "$Q" ] || [ -s "$FM_HOME/state/retro-scan.seen" ] && printf wrote || printf nothing)" nothing
out=$(ALTER_ROOT=none "$SCAN" 2>&1)
has 'ALTER_ROOT=none is handled explicitly' "$out" 'alter is disabled on this machine (ALTER_ROOT=none)'
ln -s "$$" "$FM_HOME/state/retro-scan.lock"
has 'a live lock holder is respected' "$("$SCAN" 2>&1)" "another scan (pid $$) is running"
sleep 0 & dead=$!; wait "$dead"
rm -f "$FM_HOME/state/retro-scan.lock" && ln -s "$dead" "$FM_HOME/state/retro-scan.lock"
"$SCAN" > /dev/null 2>&1
check 'a dead holder'"'"'s lock is taken over and released' "$([ -L "$FM_HOME/state/retro-scan.lock" ] && printf held || printf released):$([ -s "$FM_HOME/state/retro-scan.seen" ] && printf scanned)" released:scanned
check 'unknown argument is refused' "$("$SCAN" --bogus >/dev/null 2>&1; echo $?)" 2
finish
