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
  "lesson show reported-slug"*) printf "this task: counted\ndistinct tasks: 2\nthreshold: reached - ask\n" ;;
  "lesson show unreadable-slug"*) echo "alter: cannot read the observation" >&2; exit 1 ;;
  "lesson show mention-slug"*) printf "evidence: threshold: reached was quoted here\nthis task: counted\nthreshold: not yet (1/2)\n" ;;
  "lesson show claimed-slug"*) printf "this task: not counted\ndistinct tasks: 1\nthreshold: not yet (1/2)\n" ;;
  "lesson show resolved-slug"*) printf "this task: counted\ndistinct tasks: %s\nthreshold: reached - ask\n" "$(cat "$HOME/resolved-count" 2>/dev/null || echo 2)" ;;
  "lesson show odd-slug"*) printf "this task: counted\ndistinct tasks: 2\nthreshold: maybe later\n" ;;
  *"--class odd-class"*|*"--class odd-captain"*) echo "threshold: unclear" ;;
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
key() { printf '%s' "$1" | cksum | awk '{print $1}'; }

# --- whether briefs may point at alter -------------------------------------------------
printf 'ALTER_ROOT="none"\nFM_RETRO_SCAN="off"\nexport ALTER_ROOT FM_RETRO_SCAN\n' > "$T/scan-env"
check 'a verified alter is named by its checkout paths' "$(FM_CONFIG_ENV="$T/scan-env" "$SCAN" --alter)" \
  "alter: on
skill: $ALTER_ROOT/skills/alter/SKILL.md
lesson: $ALTER_ROOT/skills/alter/scripts/lesson"
# A published alter revision whose lesson wrapper is a directory (committed, so
# the checkout is clean): the interface check, not the status check, refuses it.
w="$T/alter-edit"
git clone -q "$ALTER_REMOTE" "$w" && git -C "$w" rm -q skills/alter/scripts/lesson \
  && mkdir -p "$w/skills/alter/scripts/lesson" && printf '#!/bin/sh\n' > "$w/skills/alter/scripts/lesson/run" \
  && chmod +x "$w/skills/alter/scripts/lesson/run" && git -C "$w" add -A && git -C "$w" commit -qm 'wrapper becomes a directory' \
  && git -C "$w" push -q origin HEAD:main && git -C "$ALTER_ROOT" pull -q --ff-only
check 'the checkout with the committed change is clean' "$(git -C "$ALTER_ROOT" status --porcelain)" ''
has 'an alter whose lesson wrapper is not a file is unavailable' "$("$SCAN" --alter)" 'has no executable install.sh, bin/alter and skills/alter/scripts/lesson'
git -C "$w" revert --no-edit HEAD > /dev/null && git -C "$w" push -q origin HEAD:main && git -C "$ALTER_ROOT" pull -q --ff-only
check 'with the wrapper back it is available again' "$("$SCAN" --alter | head -n 1)" 'alter: on'
git -C "$ALTER_ROOT" config status.showUntrackedFiles no && printf 'x\n' > "$ALTER_ROOT/extra-file"
has 'an untracked file makes alter unavailable even with status.showUntrackedFiles=no' "$("$SCAN" --alter)" 'has uncommitted or untracked changes'
rm -f "$ALTER_ROOT/extra-file" && git -C "$ALTER_ROOT" config --unset status.showUntrackedFiles
has 'the recorded opt-out is honored when the caller sets nothing' "$(env -u ALTER_ROOT FM_CONFIG_ENV="$T/scan-env" "$SCAN" --alter)" 'alter: off'
has 'an alter that fails its identity check is unavailable' "$(ALTER_ROOT="$T/nowhere" "$SCAN" --alter)" 'alter: unavailable ('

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
line=$(printf '%s\n' "$queue" | grep '^review-' | head -1)
id=$(printf '%s' "$line" | cut -f1) rev=$(printf '%s' "$line" | cut -f2)
out=$("$SCAN" --resolve "$id" 2>&1); status=$?
check 'resolve without the shown revision is refused' "$status:$([ -f "$Q/$id.json" ] && printf kept)" 1:kept
ln -s "$$" "$FM_HOME/state/retro-scan.lock"
out=$("$SCAN" --resolve "$id" "$rev" 2>&1); status=$?
check 'resolve waits while a scan holds the queue' "$status:$([ -f "$Q/$id.json" ] && printf kept)" 1:kept
has 'it says the queue is being written' "$out" 'the queue is being written'
rm -f "$FM_HOME/state/retro-scan.lock"
jq '.text = "a later version"' "$Q/$id.json" > "$T/item" && mv "$T/item" "$Q/$id.json"
out=$("$SCAN" --resolve "$id" "$rev" 2>&1); status=$?
check 'an item that changed since it was shown is not resolved' "$status:$(jq -r .text "$Q/$id.json")" '1:a later version'
has 'the refusal says to list the queue again' "$out" 'list the queue again'
rev=$("$SCAN" --queue | awk -F '\t' -v id="$id" '$1 == id {print $2}')
check 'the revision shown now resolves it' "$("$SCAN" --resolve "$id" "$rev" 2>&1)" "resolved $id"
check 'a resolved item is gone' "$([ -e "$Q/$id.json" ] && printf kept || printf gone)" gone
out=$("$SCAN" --resolve ../retro-scan.seen 1 2>&1); check 'resolve refuses anything but a queue id' "$?" 1
check 'a refused resolve removes nothing' "$([ -f "$FM_HOME/state/retro-scan.seen" ] && printf kept)" kept
# Damaged items (outside damage or a hand edit): every form is listed under its
# file name as unreadable, with the revision of the bytes read, and resolves
# with that revision once looked at.
damaged() { # <what> <content, printf %b>
  printf '%b' "$2" > "$Q/review-damaged.json"
  line=$("$SCAN" --queue | grep '^review-damaged	')
  rev=$(printf '%s' "$line" | cut -f2)
  check "$1: listed under its file name as unreadable, with a revision" \
    "$(printf '%s' "$line" | cut -f1,3 | tr '\t' ' '):$(printf '%s\n' "$rev" | grep -cx '[0-9][0-9]*')" 'review-damaged unreadable:1'
  check "$1: the revision shown resolves it" \
    "$("$SCAN" --resolve review-damaged "$rev" 2>&1):$([ -e "$Q/review-damaged.json" ] && printf kept || printf gone)" 'resolved review-damaged:gone'
}
damaged 'a truncated item' '{"id": "review-damaged", "kind": "rev'
damaged 'an empty file' ''
damaged 'a blank file' '  \n\t\n'
damaged 'JSON null' 'null'
damaged 'an object without an id' '{}'
damaged 'an item carrying another id' '{"id": "review-other", "kind": "review", "text": "x"}'
damaged 'two items in one file' '{"id": "review-damaged", "kind": "review"}\n{"id": "review-damaged", "kind": "review"}'
: > "$Q/review-damaged.json"
rev=$("$SCAN" --queue | awk -F '\t' '$1 == "review-damaged" {print $2}')
printf 'later bytes' > "$Q/review-damaged.json"
out=$("$SCAN" --resolve review-damaged "$rev" 2>&1); status=$?
check 'a damaged item that changed since it was shown is not resolved' "$status:$([ -e "$Q/review-damaged.json" ] && printf kept)" 1:kept
rm -f "$Q/review-damaged.json"
printf '{"id": "learn-other", "kind": "learn", "count": 7}' > "$Q/learn-damaged.json"
rev=$("$SCAN" --queue | awk -F '\t' '$1 == "learn-damaged" {print $2}')
check 'a learn file carrying another item resolves without a handled count' \
  "$("$SCAN" --resolve learn-damaged "$rev" 2>&1):$([ -e "$FM_HOME/state/retro-resolved/learn-damaged" ] && printf recorded || printf none)" 'resolved learn-damaged:none'
# A file that cannot be read is never shown as an empty queue or given a
# revision, and cannot be resolved until it can be read.
printf '{"id": "review-locked", "kind": "review"}' > "$Q/review-locked.json" && chmod 000 "$Q/review-locked.json"
out=$("$SCAN" --queue 2> "$T/queue.err"); status=$?
check 'an unreadable item is listed without a revision, and the listing fails' "$status:$(printf '%s\n' "$out" | awk -F '\t' '$1 == "review-locked" {print $2}')" '1:-'
has 'the listing says why on stderr' "$(cat "$T/queue.err")" 'cannot be read'
out=$("$SCAN" --resolve review-locked 1 2>&1); status=$?
check 'it cannot be resolved while unreadable' "$status:$([ -e "$Q/review-locked.json" ] && printf kept)" 1:kept
has 'the refusal says it cannot be read' "$out" 'cannot be read'
chmod 644 "$Q/review-locked.json" && rm -f "$Q/review-locked.json"
printf '{}' > "$Q/Not an id.json"
out=$("$SCAN" --queue); status=$?
check 'a file that is not named like a queue item is listed without a revision' "$status:$(printf '%s\n' "$out" | awk -F '\t' '$1 == "Not an id" {print $2}')" '0:-'
rm -f "$Q/Not an id.json"
printf '{}' > "$Q/bad"$'\n'"name"$'\t'"x.json"
out=$("$SCAN" --queue); status=$?
check 'a file name with control characters is shown as one line of data' \
  "$status:$(printf '%s\n' "$out" | grep -c 'not a queue item name'):$(printf '%s\n' "$out" | awk -F '\t' '$3 ~ /^not a queue item name/ {print $1 "|" $2}')" '0:1:bad name x|-'
rm -f "$Q/bad"$'\n'"name"$'\t'"x.json"
# The id is the whole file-name stem: a valid id followed by a newline is not
# that id, so it gets no revision.
printf '{"id": "review-trail", "kind": "review"}' > "$Q/review-trail"$'\n'".json"
out=$("$SCAN" --queue)
check 'a name that is a valid id plus a newline is not taken for that id' \
  "$(printf '%s\n' "$out" | awk -F '\t' '$1 ~ /^review-trail/ {print $1 "|" $2}')" 'review-trail |-'
rm -f "$Q/review-trail"$'\n'".json"
# Only a queue that is certainly absent is empty; one that cannot be reached
# is an I/O failure, named for what is in the way, in --queue and --resolve.
printf '{"id": "review-two", "kind": "review"}' > "$Q/review-two.json"
rev=$("$SCAN" --queue | awk -F '\t' '$1 == "review-two" {print $2}')
chmod 600 "$FM_HOME/state"
out=$("$SCAN" --queue 2> "$T/queue.err"); status=$?
resolve_out=$("$SCAN" --resolve review-two "$rev" 2>&1); resolve_status=$?
chmod 755 "$FM_HOME/state"
check 'a queue below a directory that cannot be searched fails instead of looking empty' "$status:$(printf '%s\n' "$out" | grep -c 'retro queue: empty')" 1:0
has 'it says which directory cannot be searched' "$(cat "$T/queue.err")" "cannot reach the queue directory $Q: $FM_HOME/state cannot be searched"
check 'resolve there refuses, naming the cause, not a busy queue' "$resolve_status:$(printf '%s' "$resolve_out" | grep -c 'cannot be searched; nothing was resolved'):$(printf '%s' "$resolve_out" | grep -c 'being written')" 1:1:0
check 'once reachable, the item is still listed' "$("$SCAN" --queue | awk -F '\t' '$1 == "review-two" {print $3}')" review
chmod 555 "$FM_HOME/state"
resolve_out=$("$SCAN" --resolve review-two "$rev" 2>&1); resolve_status=$?
chmod 755 "$FM_HOME/state"
check 'resolve where the lock cannot be created refuses, naming the cause' \
  "$resolve_status:$(printf '%s' "$resolve_out" | grep -c 'cannot create the scan lock'):$(printf '%s' "$resolve_out" | grep -c 'being written'):$([ -e "$Q/review-two.json" ] && printf kept)" 1:1:0:kept
mv "$FM_HOME/state" "$FM_HOME/state.away" && ln -s "$T/nowhere" "$FM_HOME/state"
out=$("$SCAN" --queue 2>&1); status=$?
check 'a state that is a link to nothing fails, said as such' "$status:$(printf '%s' "$out" | grep -c 'is a link to nothing')" 1:1
rm -f "$FM_HOME/state" && printf 'x\n' > "$FM_HOME/state"
out=$("$SCAN" --queue 2>&1); status=$?
check 'a state that is a file fails, said as such' "$status:$(printf '%s' "$out" | grep -c 'is not a directory')" 1:1
rm -f "$FM_HOME/state" && mv "$FM_HOME/state.away" "$FM_HOME/state"
rm -f "$Q/review-two.json"
mv "$Q" "$Q.away"
out=$("$SCAN" --queue); status=$?
check 'a queue that is certainly absent is empty' "$status:$out" '0:retro queue: empty'
mv "$Q.away" "$Q"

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
printf '#!/bin/sh\ntrap "" TERM\nexec sleep 30\n' > "$T/stubs/hang" && chmod +x "$T/stubs/hang"
start=$(date +%s)
out=$(FM_RETRO_MODEL="$T/stubs/hang" FM_RETRO_MODEL_TIMEOUT=1 "$SCAN" 2>&1); status=$?
# Five tasks are classified, each stopped at 1s + 5s grace; without the KILL each would run 30s.
check 'a classifier that ignores TERM is killed at the deadline' "$status:$(( $(date +%s) - start < 60 ))" 0:1
has 'its tasks are queued for review instead' "$out" 'no classification'
rm -rf "$Q" && : > "$FM_HOME/state/retro-scan.seen" && : > "$HOME/alter.log"
cat > "$T/stubs/crash" <<'SH'
#!/bin/sh
cat > /dev/null
echo '{"target":"worker","slug":"from-a-crash","trigger":"t","evidence":"e"}'
exit 3
SH
chmod +x "$T/stubs/crash"
out=$(FM_RETRO_MODEL="$T/stubs/crash" "$SCAN" 2>&1)
lacks 'an answer from a classifier that failed is never used' "$(cat "$HOME/alter.log")" 'from-a-crash'
has 'the failed run is a review item' "$(cat "$Q/review-$(key wtask).json")" 'failed, timed out or gave no answer'
rm -rf "$Q" && : > "$FM_HOME/state/retro-scan.seen"
cat > "$T/stubs/model2" <<'SH'
#!/usr/bin/env bash
p=$(cat)
case $p in
  *'wrong repo'*) echo '{"target":"captain","slug":"wrong-repo-brief","trigger":"brief names a repo by guess","evidence":"blocked"}' ;;
  *'"signals":["slow"]'*) echo '{"target":"fact","slug":"x","trigger":"x","evidence":"x","fact":""}' ;;
  *) echo '{"target":"none"}' ;;
esac
SH
chmod +x "$T/stubs/model2"
FM_RETRO_MODEL="$T/stubs/model2" "$SCAN" > /dev/null 2>&1
has 'a captain threshold without a proposed rule is a review item' "$(cat "$Q/review-$(key ctask).json")" 'proposed no rule'
has 'an empty fact is a review item' "$(cat "$Q/review-$(key ftask).json")" 'named a fact but gave none'
check 'neither becomes a rule or fact item' "$([ -e "$Q/rule-wrong-repo-brief.json" ] || [ -e "$Q/fact-$(key ftask).json" ] && printf queued || printf none)" none
check 'an unknown classifier is refused' "$(FM_RETRO_MODEL=some-model "$SCAN" >/dev/null 2>&1; echo $?)" 1
: > "$FM_HOME/state/retro-scan.seen" && rm -rf "$Q"
mkdir -p "$T/look-alike/bin" && printf '#!/bin/sh\necho ran >> "$HOME/look-alike.log"\n' > "$T/look-alike/bin/alter" && chmod +x "$T/look-alike/bin/alter"
out=$(ALTER_ROOT="$T/look-alike" FM_RETRO_MODEL="$T/stubs/model" "$SCAN" 2>&1); status=$?
check 'a scan with an unverified alter still succeeds' "$status" 0
check 'an unverified alter is never run' "$(cat "$HOME/look-alike.log" 2>/dev/null)" ''
has 'its tasks are queued for review' "$out" 'alter is unavailable here'
has 'a worker lesson with alter unavailable is a review item, not silently handled' "$(cat "$Q/review-$(key ltask)-reported-slug.json" 2>/dev/null)" 'reported, unverified): alter is unavailable here'

# --- reported lessons: an unreadable one is reviewed; only the last line counts --------
: > "$FM_HOME/state/retro-scan.seen" && rm -rf "$Q"
disp utask; st utask 'done' ' finished; lesson: unreadable-slug'; merged utask
disp mtask; st mtask 'done' ' finished; lesson: mention-slug'; merged mtask
disp otask; st otask 'done' ' finished; lesson: odd-slug'; merged otask
"$SCAN" > /dev/null 2>&1
has 'an observation alter cannot read becomes a review item' "$(cat "$Q/review-$(key utask)-unreadable-slug.json" 2>/dev/null)" 'could not read that observation'
check 'a quoted threshold before the last line is not a threshold' "$([ -e "$Q/learn-mention-slug.json" ] && printf queued || printf not-queued)" not-queued
has 'show is asked about this very task' "$(cat "$HOME/alter.log")" 'lesson show mention-slug --task mtask'
has 'a threshold result alter does not define is a review item' "$(cat "$Q/review-$(key otask)-odd-slug.json" 2>/dev/null)" 'threshold result this scan does not know'
check 'it queues no learn task' "$([ -e "$Q/learn-odd-slug.json" ] && printf queued || printf not-queued)" not-queued
: > "$FM_HOME/state/retro-scan.seen" && rm -rf "$Q"
cat > "$T/stubs/model3" <<'SH'
#!/bin/sh
p=$(cat)
case $p in
  *'odd captain'*) echo '{"target":"captain","slug":"odd-captain","trigger":"odd","evidence":"odd","rule":"a rule"}' ;;
  *) echo '{"target":"worker","slug":"odd-class","trigger":"odd","evidence":"odd","irreversible":false}' ;;
esac
SH
chmod +x "$T/stubs/model3"
disp onote; st onote failed ' odd note'; merged onote
disp cnote; st cnote failed ' odd captain'; merged cnote
FM_RETRO_MODEL="$T/stubs/model3" "$SCAN" > /dev/null 2>&1
has 'an unknown threshold result after a classifier note is a review item' "$(cat "$Q/review-$(key onote)-odd-class.json" 2>/dev/null)" 'threshold result this scan does not know'
check 'that task is marked seen with its review item stored' "$(grep -cx onote "$FM_HOME/state/retro-scan.seen")" 1
has 'an unknown threshold result after a captain note is a review item' "$(cat "$Q/review-$(key cnote).json" 2>/dev/null)" 'captain observation odd-captain was recorded for task cnote, but alter gave a threshold result this scan does not know'
check 'it proposes no rule' "$([ -e "$Q/rule-odd-captain.json" ] && printf queued || printf none)" none

# --- a reported lesson needs this task's own note; handled items need new evidence -----
: > "$FM_HOME/state/retro-scan.seen" && rm -rf "$Q"
disp qtask; st qtask 'done' ' finished; lesson: claimed-slug'; merged qtask
disp r1; st r1 'done' ' finished; lesson: resolved-slug'; merged r1
"$SCAN" > /dev/null 2>&1
has 'a lesson reported without this task'"'"'s note is a review item' "$(cat "$Q/review-$(key qtask)-claimed-slug.json" 2>/dev/null)" 'reported, unverified'
has 'it says to check for a note under another id before recording one' "$(cat "$Q/review-$(key qtask)-claimed-slug.json" 2>/dev/null)" 'do not record it again'
check 'the learn item records its count' "$(jq -r .count "$Q/learn-resolved-slug.json" 2>/dev/null)" 2
rev=$("$SCAN" --queue | awk -F '\t' '$1 == "learn-resolved-slug" {print $2}')
check 'resolving it keeps that count' "$("$SCAN" --resolve learn-resolved-slug "$rev" 2>&1):$(cat "$FM_HOME/state/retro-resolved/learn-resolved-slug" 2>/dev/null)" 'resolved learn-resolved-slug:2'
disp r2; st r2 'done' ' finished; lesson: resolved-slug'; merged r2
"$SCAN" > /dev/null 2>&1
check 'a handled learn item without new evidence is not queued again' "$([ -e "$Q/learn-resolved-slug.json" ] && printf queued || printf not-queued)" not-queued
printf '3\n' > "$HOME/resolved-count"
disp r3; st r3 'done' ' finished; lesson: resolved-slug'; merged r3
"$SCAN" > /dev/null 2>&1
has 'new evidence brings it back as recurred' "$(jq -r .text "$Q/learn-resolved-slug.json" 2>/dev/null)" 'recurred after it was handled (3 distinct tasks now, 2 then)'

: > "$FM_HOME/state/retro-scan.seen" && rm -rf "$Q"
out=$(FM_RETRO_SCAN=off "$SCAN" 2>&1)
has 'FM_RETRO_SCAN=off stops the scan' "$out" 'the retro scan is off on this machine'
check 'a scan that is off writes nothing' "$([ -e "$Q" ] || [ -s "$FM_HOME/state/retro-scan.seen" ] && printf wrote || printf nothing)" nothing
out=$(FM_RETRO_SCAN=paused "$SCAN" 2>&1); status=$?
check 'an unknown scan setting is refused, not read as on' "$status" 1
check 'a refused setting writes nothing' "$([ -e "$Q" ] || [ -s "$FM_HOME/state/retro-scan.seen" ] && printf wrote || printf nothing)" nothing
out=$(ALTER_ROOT=none "$SCAN" 2>&1)
has 'ALTER_ROOT=none is handled explicitly' "$out" 'alter is disabled on this machine (ALTER_ROOT=none)'
ln -s "$$" "$FM_HOME/state/retro-scan.lock"
has 'a live lock holder is respected' "$("$SCAN" 2>&1)" "another scan (pid $$) is running"
sleep 0 & dead=$!; wait "$dead"
rm -f "$FM_HOME/state/retro-scan.lock" && ln -s "$dead" "$FM_HOME/state/retro-scan.lock"
"$SCAN" > /dev/null 2>&1
check 'a dead holder'"'"'s lock is taken over and released' "$([ -L "$FM_HOME/state/retro-scan.lock" ] && printf held || printf released):$([ -s "$FM_HOME/state/retro-scan.seen" ] && printf scanned)" released:scanned
: > "$FM_HOME/state/retro-scan.seen"
ln -s "$dead" "$FM_HOME/state/retro-scan.lock" && mkdir "$FM_HOME/state/retro-scan.lock.reclaim"
has 'a takeover in progress is respected' "$("$SCAN" 2>&1)" 'another scan is taking over the lock'
touch -t 202001010000 "$FM_HOME/state/retro-scan.lock.reclaim"
"$SCAN" > /dev/null 2>&1
check 'an abandoned takeover does not block later scans' "$([ -e "$FM_HOME/state/retro-scan.lock.reclaim" ] && printf blocked || printf clear):$([ -s "$FM_HOME/state/retro-scan.seen" ] && printf scanned)" clear:scanned
check 'unknown argument is refused' "$("$SCAN" --bogus >/dev/null 2>&1; echo $?)" 2
finish
