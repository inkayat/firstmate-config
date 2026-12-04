# shellcheck shell=bash
# Sourced by workflows.sh: bin/fm-reconcile against two fixture projects in a relocated FM_HOME,
# with a fake Treehouse pool, a fake forge (gh) and fake official fm-teardown.sh and fm-park.sh. The
# fakes keep the official contracts this script relies on: teardown refuses work that is on no
# remote-tracking ref (unless the forge reports its PR merged at that head) and a scout without its
# report; park land --if-eligible tears down only a parked lane; a forced Treehouse return resets
# and cleans but keeps nested repositories.

reconcile_world() {
  RH="$T/relocated/fm-home" FAKE="$T/fake-official" TH="$T/fake-treehouse"
  export TH
  mkdir -p "$RH/state" "$RH/data" "$RH/projects" "$RH/config" "$FAKE/bin" "$TH/bin" "$T/pool" || return 1
  printf '[]\n' > "$TH/slots.json"
  cat > "$TH/bin/treehouse" <<'SH'
#!/bin/bash
# Fake pool: $TH/slots.json holds {name, path, project, lease_id, lease_holder, processes}.
set -u
db="$TH/slots.json"; printf '%s\n' "$*" >> "$TH/calls.log"
proj=$(git rev-parse --show-toplevel 2>/dev/null) || { echo 'not a repository' >&2; exit 1; }
put() { jq "$1" "$db" > "$db.new" && mv "$db.new" "$db"; }
dirty() { [ -n "$(git -C "$1" status --porcelain --untracked-files=all 2>/dev/null)" ]; }
case $1 in
  status)
    jq -c --arg p "$proj" '.[] | select(.project == $p)' "$db" | while IFS= read -r s; do
      path=$(jq -r .path <<<"$s")
      if [ -n "$(jq -r .lease_id <<<"$s")" ]; then st=leased; elif dirty "$path"; then st=dirty; else st=available; fi
      jq -c --arg st "$st" '. + {status: $st} | del(.project)' <<<"$s"
    done | jq -s . ;;
  lease)
    [ ! -x "$TH/before-lease" ] || "$TH/before-lease" "$2"
    holder=$(jq -r --arg p "$proj" --arg n "$2" '.[] | select(.project == $p and .name == $n) | .lease_holder' "$db")
    [ -z "$holder" ] || { echo "worktree $2 is already leased (holder: \"$holder\")" >&2; exit 1; }
    id="lease-$2-$RANDOM"
    put "map(if .project == \"$proj\" and .name == \"$2\" then .lease_id = \"$id\" | .lease_holder = \"fm-reconcile\" else . end)"
    [ ! -x "$TH/after-lease" ] || "$TH/after-lease" "$2"
    echo "🌳 Leased worktree $2. Run 'treehouse return' to release it." >&2
    jq -nc --arg id "$id" '{lease_id: $id}' ;;
  return)
    path=$2 force=0 want=''; shift 2
    while [ "$#" -gt 0 ]; do case $1 in --force) force=1; shift ;; --if-lease-id) want=$2; shift 2 ;; *) shift ;; esac; done
    have=$(jq -r --arg w "$path" '.[] | select(.path == $w) | .lease_id' "$db")
    [ -z "$want" ] || [ "$want" = "$have" ] || { echo 'lease precondition failed' >&2; exit 1; }
    if dirty "$path"; then
      [ "$force" = 1 ] || { echo 'worktree has uncommitted changes' >&2; exit 1; }
      git -C "$path" reset -q --hard && git -C "$path" clean -fdxq
    fi
    put "map(if .path == \"$path\" then .lease_id = \"\" | .lease_holder = \"\" else . end)"
    echo '🌳 Worktree returned to pool.' >&2 ;;
  *) echo "fake treehouse: unsupported $1" >&2; exit 1 ;;
esac
SH
  # Fake forge: `gh pr view <url> ...` answers "<STATE> <head>" from $TH/forge/<PR number>; a
  # <number>.next file replaces it once served (the forge changed between two reads).
  mkdir -p "$TH/forge"
  cat > "$TH/bin/gh" <<'SH'
#!/bin/bash
set -u
printf 'gh %s\n' "$*" >> "$TH/calls.log"
[ "$1 $2" = 'pr view' ] || { echo "fake gh: unsupported $*" >&2; exit 1; }
f="$TH/forge/${3##*/}"
[ -f "$f" ] || { echo 'GraphQL: Could not resolve to a PullRequest with the number.' >&2; exit 1; }
cat "$f"
[ ! -f "$f.next" ] || mv "$f.next" "$f"
SH
  # Fake official teardown: its contract, plus the backlog close it performs (logged as tasks-axi done).
  cat > "$FAKE/bin/fm-teardown.sh" <<'SH'
#!/bin/bash
set -u
printf '%s\n' "$*" >> "$TH/teardown.log"
case " $* " in *' --force '*) echo 'fake teardown: --force is never expected' >&2; exit 9 ;; esac
meta="$FM_HOME/state/$1.meta"
get() { sed -n "s/^$1=//p" "$meta" | head -n 1; }
wt=$(get worktree) pr=$(get pr)
if [ "$(get kind)" = scout ]; then
  [ -f "$FM_HOME/data/$1/report.md" ] || { echo "refusing: scout $1 has no report at data/$1/report.md" >&2; exit 1; }
  git -C "$wt" clean -ffdq
elif [ -n "$(git -C "$wt" status --porcelain --untracked-files=all)" ]; then
  echo "refusing: $1 has uncommitted work" >&2; exit 1
elif [ -n "$(git -C "$wt" rev-list -n 1 HEAD --not --remotes)" ] \
  && [ "$(cat "$TH/forge/${pr##*/}" 2>/dev/null)" != "MERGED $(git -C "$wt" rev-parse HEAD)" ]; then
  echo "refusing: $1 has work that has not landed" >&2; exit 1
fi
(cd "$(get project)" && treehouse return "$wt" --force) || exit 1
rm -f "$meta" "$FM_HOME/state/$1.review-park"
printf 'tasks-axi done %s\n' "$1" >> "$TH/backlog.log"
SH
  # Fake official park: only merge-time cleanup, which tears down a parked lane (land --if-eligible).
  cat > "$FAKE/bin/fm-park.sh" <<'SH'
#!/bin/bash
set -u
printf '%s\n' "$*" >> "$TH/park.log"
[ "$1 ${3:-}" = 'land --if-eligible' ] || { echo "fake park: unsupported $*" >&2; exit 2; }
[ -e "$FM_HOME/state/$2.review-park" ] && [ -f "$FM_HOME/state/$2.meta" ] || exit 0
pr=$(sed -n 's/^pr=//p' "$FM_HOME/state/$2.meta")
if out=$("$(dirname "$0")/fm-teardown.sh" "$2" 2>&1); then
  printf 'cleaned up %s: PR %s merged; lane torn down and its working copy returned\n' "$2" "$pr"
else printf 'cleanup-refused %s: PR %s merged; automatic cleanup refused: %s\n' "$2" "$pr" "$out"; exit 1; fi
SH
  chmod +x "$TH/bin/treehouse" "$TH/bin/gh" "$FAKE/bin/fm-teardown.sh" "$FAKE/bin/fm-park.sh"
  local p
  for p in alpha beta-svc; do
    git init -q --bare -b main "$T/origins/$p.git" && git clone -q "$T/origins/$p.git" "$RH/projects/$p" 2>/dev/null \
      && printf 'base\n' > "$RH/projects/$p/app.txt" && printf 'ignored/\n' > "$RH/projects/$p/.gitignore" \
      && git -C "$RH/projects/$p" add -A && git -C "$RH/projects/$p" commit -qm base \
      && git -C "$RH/projects/$p" push -q origin main || return 1
  done
}

# <project> <slot>: a pool copy (a linked worktree at origin/main) registered unleased in the fake pool
slot_add() {
  local root="$RH/projects/$1" path="$T/pool/$1/$2/$1"
  git -C "$root" worktree add -q --detach "$path" origin/main || return 1
  path=$(cd "$path" && pwd -P)
  jq --arg n "$2" --arg p "$path" --arg r "$(cd "$root" && pwd -P)" \
    '. + [{name: $n, path: $p, project: $r, lease_id: "", lease_holder: "", processes: []}]' "$TH/slots.json" > "$TH/slots.new" \
    && mv "$TH/slots.new" "$TH/slots.json" && printf '%s\n' "$path"
}
slot_status() { (cd "$RH/projects/$1" && PATH="$TH/bin:$PATH" treehouse status --json) | jq -r --arg n "$2" '.[] | select(.name == $n) | .status'; }
# <task> <project> <worktree> <kind> <spawn_gen> [pr]: a live task record as official spawn writes it
task_meta() {
  printf 'worktree=%s\nproject=%s\nkind=%s\nspawn_gen=%s\n%s' "$3" "$(cd "$RH/projects/$2" && pwd -P)" "$4" "$5" \
    "${6:+pr=$6
}" > "$RH/state/$1.meta"
}
# <task> <days ago>: the official park record (fm-park.sh park) of a lane parked that long ago
parked() { printf 'pr=%s\nhead=x\nparked_at=%s\n' "$(sed -n 's/^pr=//p' "$RH/state/$1.meta")" "$(( $(date +%s) - $2 * 86400 - 60 ))" > "$RH/state/$1.review-park"; }
# <run dir> <days ago>: the run's delivery (its retro.jsonl `complete` event) that long ago
delivered_ago() {
  local f="$RH/data/$1/retro.jsonl"
  jq -c --argjson t "$(( $(date +%s) - $2 * 86400 - 60 ))" 'if .event == "complete" then .ts = $t else . end' "$f" > "$f.new" && mv "$f.new" "$f"
}
forge() { printf '%s %s\n' "$2" "$3" > "$TH/forge/$1"; }  # <PR number> <OPEN|CLOSED|MERGED> <head>
PR=https://github.com/org/alpha/pull
reconcile() { RECON=$(PATH="$TH/bin:$PATH" FM_HOME="$RH" FIRSTMATE_ROOT="$FAKE" "$FIX_SRC/bin/fm-reconcile" "$@" 2>&1); RRC=$?; }
logged() { cat "$TH/$1.log" 2>/dev/null; }
# <definition> <state> <task> <session> <base> <head>: start a run and record its ship's committed result
ship_run() {
  "$W" next "$1" "$2" --task "run of $3" >/dev/null \
    && "$W" next "$1" "$2" --worker "$3" --round 'implement#1' >/dev/null \
    && "$W" next "$1" "$2" --worker "$3" --round 'implement#1' --session "$4" >/dev/null \
    && rres "$T/$3.md" done "$5" "$6" \
    && "$W" next "$1" "$2" --worker "$3" --round 'implement#1' --session "$4" --report "$T/$3.md" >/dev/null
}
# <worktree> <content>: commit a change that is on no remote; prints the commit
local_commit() { printf '%s\n' "$2" >> "$1/app.txt" && git -C "$1" commit -qam "$2" && git -C "$1" rev-parse HEAD; }
present() { [ -e "$1" ] && echo present || echo gone; }

reconcile_cases() {
  local wfd="$T/fx/reconcile" bd btr b sa sb sc sd se a_sha c_sha impl_wt cls_wt qa_wt c_wt e_wt
  local nested_wt kept_wt kept_sha race_wt bad_wt busy_wt owned_wt old_wt xcls_wt late_wt changed_wt arch base_a base_b
  reconcile_world || { bad 'reconcile: cannot build the fixture world'; return; }
  mkdir -p "$wfd" && cp "$BUILD_DELIVER" "$wfd/build-deliver.json" && cp "$FEATURE_DEF" "$wfd/build-test-review.json" \
    || { bad 'reconcile: cannot copy definitions'; return; }
  bd="$wfd/build-deliver.json" btr="$wfd/build-test-review.json"
  base_a=$(git -C "$RH/projects/alpha" rev-parse origin/main) base_b=$(git -C "$RH/projects/beta-svc" rev-parse origin/main)

  # Run A (alpha) delivered, its merge pending: the ship holds an unpublished commit.
  impl_wt=$(slot_add alpha 1) && a_sha=$(local_commit "$impl_wt" 'a feature') || { bad 'reconcile: run A copy'; return; }
  task_meta a-ship alpha "$impl_wt" ship a-s "$PR/1"; forge 1 OPEN "$a_sha"
  sa="$RH/data/run-a/workflow.json"
  ship_run "$bd" "$sa" a-ship a-s "$base_a" "$a_sha" && "$W" next "$bd" "$sa" --outcome done >/dev/null
  check 'reconcile: fixture run A is complete' "$(jq -r .status "$sa")" complete

  # Run B (beta-svc) running: the ship, a recorded judge, a judge awaiting its report.
  sb="$RH/data/run-b/workflow.json"
  b=$(slot_add beta-svc 1) && cls_wt=$(slot_add beta-svc 2) && qa_wt=$(slot_add beta-svc 3) || { bad 'reconcile: beta slots'; return; }
  task_meta b-ship beta-svc "$b" ship b-ship-s; task_meta b-cls beta-svc "$cls_wt" scout b-cls-s; task_meta b-qa beta-svc "$qa_wt" scout b-qa-s
  mkdir -p "$RH/data/b-cls" && printf 'classified\n' > "$RH/data/b-cls/report.md" && printf 'judge scratch\n' > "$cls_wt/scratch.txt"
  ship_run "$btr" "$sb" b-ship b-ship-s aaaaaaa bbbbbbb
  "$W" next "$btr" "$sb" --worker b-cls --round 'classify#1' >/dev/null
  "$W" next "$btr" "$sb" --worker b-cls --round 'classify#1' --session b-cls-s >/dev/null
  krisk "$T/rk.md" low not-required bbbbbbb
  "$W" next "$btr" "$sb" --worker b-cls --round 'classify#1' --session b-cls-s --report "$T/rk.md" >/dev/null
  "$W" next "$btr" "$sb" --worker b-qa --round 'qa#1' >/dev/null
  "$W" next "$btr" "$sb" --worker b-qa --round 'qa#1' --session b-qa-s >/dev/null

  # Run C (alpha) stopped: its ship carries an unpublished commit and, first, a nested repository.
  c_wt=$(slot_add alpha 6) && c_sha=$(local_commit "$c_wt" 'c feature') || { bad 'reconcile: run C copy'; return; }
  task_meta c-ship alpha "$c_wt" ship c-s
  sc="$RH/data/run-c/workflow.json"
  ship_run "$bd" "$sc" c-ship c-s "$base_a" "$c_sha" && "$W" next "$bd" "$sc" --stop --reason 'superseded' >/dev/null
  mkdir -p "$c_wt/ignored/vendor" && git -C "$c_wt/ignored/vendor" init -q

  # Run D (beta-svc) stopped long ago; two live tasks now reuse its task ids under new sessions.
  old_wt=$(slot_add beta-svc 7) && xcls_wt=$(slot_add beta-svc 8) || { bad 'reconcile: reused-id copies'; return; }
  sd="$RH/data/run-d/workflow.json"
  ship_run "$btr" "$sd" old-ship g-old-ship aaaaaaa bbbbbbb
  "$W" next "$btr" "$sd" --worker x-cls --round 'classify#1' >/dev/null
  "$W" next "$btr" "$sd" --worker x-cls --round 'classify#1' --session g-old-cls >/dev/null
  "$W" next "$btr" "$sd" --worker x-cls --round 'classify#1' --session g-old-cls --report "$T/rk.md" >/dev/null
  "$W" next "$btr" "$sd" --stop --reason 'abandoned' >/dev/null
  task_meta old-ship beta-svc "$old_wt" ship gen-NEW-ship; task_meta x-cls beta-svc "$xcls_wt" scout gen-NEW-cls
  mkdir -p "$RH/data/x-cls" && printf 'new report\n' > "$RH/data/x-cls/report.md" && printf 'wip\n' > "$xcls_wt/wip.txt"

  # Runs P (beta-svc): an old stopped run released judge j-qa (session g-jqa); a new running run
  # reuses that task and session for its open classify round.
  local jqa_wt spo spn
  jqa_wt=$(slot_add beta-svc 9) || { bad 'reconcile: run P copy'; return; }
  spo="$RH/data/run-p-old/workflow.json" spn="$RH/data/run-p-new/workflow.json"
  ship_run "$btr" "$spo" p-old-ship g-p-old aaaaaaa bbbbbbb
  "$W" next "$btr" "$spo" --worker j-qa --round 'classify#1' >/dev/null
  "$W" next "$btr" "$spo" --worker j-qa --round 'classify#1' --session g-jqa >/dev/null
  "$W" next "$btr" "$spo" --worker j-qa --round 'classify#1' --session g-jqa --report "$T/rk.md" >/dev/null
  "$W" next "$btr" "$spo" --stop --reason 'superseded by run-p-new' >/dev/null
  ship_run "$btr" "$spn" p-new-ship g-p-new aaaaaaa bbbbbbb
  "$W" next "$btr" "$spn" --worker j-qa --round 'classify#1' >/dev/null
  "$W" next "$btr" "$spn" --worker j-qa --round 'classify#1' --session g-jqa >/dev/null
  task_meta j-qa beta-svc "$jqa_wt" scout g-jqa
  mkdir -p "$RH/data/j-qa" && printf 'old report\n' > "$RH/data/j-qa/report.md" && printf 'wip\n' > "$jqa_wt/wip.txt"

  # A run this engine cannot read (an older engine's marker) with a live task, and one with none.
  mkdir -p "$RH/data/run-legacy" "$RH/data/run-legacy-quiet"
  jq -n '{workflow: "build-deliver", status: "complete", current: "deliver", history: [{step: "implement", worker: "legacy-1", session: "l-s"}], slots: {}, definition: {}}' \
    > "$RH/data/run-legacy/workflow.json"
  jq -n '{workflow: "build-deliver", status: "complete", current: "deliver", history: [], definition: {}}' > "$RH/data/run-legacy-quiet/workflow.json"
  task_meta legacy-1 alpha "$T/nowhere" ship l-s
  # A readable stopped run released the same task and session: the unreadable run still holds it.
  ship_run "$bd" "$RH/data/run-q/workflow.json" legacy-1 l-s "$base_a" "$base_a" \
    && "$W" next "$bd" "$RH/data/run-q/workflow.json" --stop --reason 'replaced' >/dev/null

  # Unowned copies: archivable with a nested repository; unpublished history; a lease race;
  # an unreadable nested repository; a running process; and a dirty copy a live task owns.
  nested_wt=$(slot_add alpha 2) && kept_wt=$(slot_add alpha 3) && race_wt=$(slot_add beta-svc 4) \
    && bad_wt=$(slot_add beta-svc 5) && busy_wt=$(slot_add alpha 4) && owned_wt=$(slot_add beta-svc 6) \
    || { bad 'reconcile: unowned slots'; return; }
  git -C "$RH/projects/alpha" branch live-lane "$a_sha" || { bad 'reconcile: live lane branch'; return; }
  printf 'edited\n' >> "$nested_wt/app.txt" && printf 'note\n' > "$nested_wt/untracked.txt" \
    && mkdir -p "$nested_wt/scratch/fixture" "$nested_wt/ignored" && printf 'cache\n' > "$nested_wt/ignored/cache.bin" \
    && git -C "$nested_wt/scratch/fixture" init -q && printf 'nested\n' > "$nested_wt/scratch/fixture/n.txt" \
    && git -C "$nested_wt/scratch/fixture" add -A && git -C "$nested_wt/scratch/fixture" commit -qm nested \
    && git -C "$nested_wt/scratch/fixture" branch side && printf 'nested dirt\n' > "$nested_wt/scratch/fixture/dirt.txt" \
    || { bad 'reconcile: nested fixture'; return; }
  # Nested history only its own refs reach: a side branch, a remote-tracking-only commit, two stashes.
  local nf="$nested_wt/scratch/fixture" nested_sha side_sha gone_sha st0 st1
  nested_sha=$(git -C "$nf" rev-parse HEAD)
  side_sha=$(git -C "$nf" commit-tree 'HEAD^{tree}' -p HEAD -m side) && git -C "$nf" update-ref refs/heads/side "$side_sha" \
    && gone_sha=$(git -C "$nf" commit-tree 'HEAD^{tree}' -p HEAD -m gone) && git -C "$nf" update-ref refs/remotes/fx/gone "$gone_sha" \
    && printf 'one\n' >> "$nf/n.txt" && git -C "$nf" stash -q && printf 'two\n' >> "$nf/n.txt" && git -C "$nf" stash -q \
    && st0=$(git -C "$nf" rev-parse 'stash@{0}') && st1=$(git -C "$nf" rev-parse 'stash@{1}') || { bad 'reconcile: nested refs fixture'; return; }
  kept_sha=$(local_commit "$kept_wt" 'unpublished') && printf 'x\n' > "$kept_wt/x.txt"
  printf 'race\n' > "$race_wt/race.txt"
  mkdir -p "$bad_wt/broken" && git -C "$bad_wt/broken" init -q && printf 'not a ref\n' > "$bad_wt/broken/.git/HEAD" \
    && printf 'dirt\n' > "$bad_wt/dirt.txt"
  printf 'busy\n' > "$busy_wt/busy.txt"
  jq --arg p "$busy_wt" 'map(if .path == $p then .processes = [{"pid": 42}] else . end)' "$TH/slots.json" > "$TH/s.new" && mv "$TH/s.new" "$TH/slots.json"
  printf 'owned\n' > "$owned_wt/owned.txt"; task_meta live-owner beta-svc "$owned_wt" ship live-s

  # Round 1: beta-svc's archive remote is configured to its own origin and must be refused.
  printf 'beta-svc %s\n' "$T/origins/beta-svc.git" > "$RH/config/archive-remotes"
  reconcile run
  check 'reconcile: refusals make the run exit 1' "$RRC" 1
  check 'reconcile: reconcile never parks or lands a lane whose PR is open' "$(logged park)" ''
  has 'reconcile: open merge-pending PRs holding copies are counted on their own line, aged from delivery' "$RECON" \
    "waiting 1 merge-pending PR(s) holding a copy: $PR/1 (0 days)"
  lacks 'reconcile: a wait under 7 days is not notified' "$RECON" 'notify a-ship'
  has 'reconcile: a task an open round of another run holds is kept' "$RECON" "kept j-qa: run $spn still holds it"
  check 'reconcile: the held task is never torn down or closed and keeps its work' \
    "$(logged teardown | grep -c '^j-qa$') $(logged backlog | grep -c j-qa) $(present "$RH/state/j-qa.meta") $(cat "$jqa_wt/wip.txt")" '0 0 present wip'
  check 'reconcile: the merge-pending ship is never torn down, so its work stays open' "$(logged teardown | grep -c '^a-ship$')/$(logged backlog | grep -c a-ship)" '0/0'
  check 'reconcile: the merge-pending ship keeps its record, copy and commit' "$(present "$RH/state/a-ship.meta") $(git -C "$impl_wt" rev-parse HEAD)" "present $a_sha"
  has 'reconcile: the recorded judge of a running run is torn down' "$RECON" 'teardown b-cls: done'
  check 'reconcile: the judge copy returns to the pool' "$(slot_status beta-svc 2)" available
  check 'reconcile: the running ship and the judge awaiting its report keep their tasks' \
    "$(present "$RH/state/b-ship.meta") $(present "$RH/state/b-qa.meta")" 'present present'
  has 'reconcile: a nested repository in a stopped ship copy is refused' "$RECON" 'refused c-ship: nested Git repository ignored/vendor'
  check 'reconcile: the refused ship keeps its task' "$(present "$RH/state/c-ship.meta")" present
  has 'reconcile: a reused task id with another session is left alone (ship)' "$RECON" 'kept old-ship: its live record (spawn_gen gen-NEW-ship)'
  has 'reconcile: a reused task id with another session is left alone (judge)' "$RECON" 'kept x-cls: its live record (spawn_gen gen-NEW-cls)'
  check 'reconcile: reused ids are never torn down and keep their work' \
    "$(logged teardown | grep -cE '^(old-ship|x-cls)$') $(cat "$xcls_wt/wip.txt")" '0 wip'
  has 'reconcile: a run this engine cannot read is reported, not refused' "$RECON" 'kept legacy-1: its run'
  has 'reconcile: a task an unreadable run holds is kept' "$RECON" "kept legacy-1: run $RH/data/run-legacy/workflow.json still holds it"
  check 'reconcile: a task an unreadable run holds is never torn down' "$(logged teardown | grep -c '^legacy-1$')" 0
  lacks 'reconcile: an unreadable run is never a refusal' "$RECON" "refused $RH/data/run-legacy"
  lacks 'reconcile: fm-teardown.sh never receives --force' "$(logged teardown)" '--force'
  has 'reconcile: a dirty unowned copy with a nested repository is reclaimed' "$RECON" "reclaimed $nested_wt"
  check 'reconcile: the reclaimed copy is clean and available' "$(slot_status alpha 2)" available
  check 'reconcile: the nested repository left the copy' "$(present "$nested_wt/scratch")" gone
  arch="$RH/archive/alpha.git"
  local copy_ref nested_ref
  copy_ref=$(git --git-dir="$arch" for-each-ref --format='%(refname)' 'refs/heads/fm-archive/unowned/alpha/2-*/copy')
  nested_ref=$(git --git-dir="$arch" for-each-ref --format='%(refname)' 'refs/heads/fm-archive/unowned/alpha/2-*/nested/*')
  check 'reconcile: the archived copy keeps the tracked edit' "$(git --git-dir="$arch" show "$copy_ref:app.txt" | tail -n 1)" edited
  check 'reconcile: the archived copy keeps the untracked file' "$(git --git-dir="$arch" show "$copy_ref:untracked.txt")" note
  check 'reconcile: ignored files are not archived' "$(git --git-dir="$arch" cat-file -e "$copy_ref:ignored/cache.bin" 2>/dev/null && echo archived || echo skipped)" skipped
  check 'reconcile: the archive takes no other lane commit from the shared refs' \
    "$(git --git-dir="$arch" cat-file -e "$a_sha" 2>/dev/null && echo archived || echo absent)" absent
  check 'reconcile: the archived nested snapshot keeps its uncommitted file' "$(git --git-dir="$arch" show "$nested_ref:dirt.txt")" 'nested dirt'
  check 'reconcile: the nested commit is reachable from the archive' \
    "$(git --git-dir="$arch" merge-base --is-ancestor "$nested_sha" "$nested_ref" && echo reachable)" reachable
  local tip
  for tip in side_sha gone_sha st0 st1; do
    check "reconcile: nested history only its own refs reach is archived ($tip)" \
      "$(git --git-dir="$arch" merge-base --is-ancestor "${!tip}" "$nested_ref" && echo reachable)" reachable
  done
  has 'reconcile: the forced return is conditioned on the reconcile lease' "$(cat "$TH/calls.log")" "return $nested_wt --force --if-lease-id lease-2-"
  has 'reconcile: a copy with unpublished commits is reported' "$RECON" "kept $kept_wt: HEAD carries commits"
  check 'reconcile: the unpublished copy is untouched' "$(git -C "$kept_wt" rev-parse HEAD) $(cat "$kept_wt/x.txt") $(slot_status alpha 3)" "$kept_sha x dirty"
  has 'reconcile: a copy with a running process is kept' "$RECON" "kept $busy_wt: processes are running"
  check 'reconcile: the busy copy is untouched' "$(cat "$busy_wt/busy.txt")" busy
  has 'reconcile: origin as archive remote is refused with the reason' "$RECON" 'is origin; origin is never an archive'
  check 'reconcile: the refused copy is untouched' "$(cat "$race_wt/race.txt") $(slot_status beta-svc 4)" 'race dirty'
  lacks 'reconcile: a copy a live task owns is never reclaimed' "$RECON" "$owned_wt"
  check 'reconcile: the owned copy is untouched' "$(cat "$owned_wt/owned.txt")" owned

  # Round 2: a shared archive remote; a lease taken during the run, an unreadable nested repository,
  # a judge without its report, a ship whose fm-archive remote names another repository, uncommitted ship work.
  git init -q --bare "$T/shared-archive.git"
  cat > "$TH/before-lease" <<SH
#!/bin/bash
jq --arg p "$race_wt" 'map(if .path == \$p then .lease_holder = "another-captain" | .lease_id = "theirs" else . end)' "\$TH/slots.json" > "\$TH/s.new" && mv "\$TH/s.new" "\$TH/slots.json"
SH
  chmod +x "$TH/before-lease"
  printf '* %s\n' "$T/shared-archive.git" > "$RH/config/archive-remotes"
  vreport "$T/rq.md" PASS bbbbbbb
  "$W" next "$btr" "$sb" --worker b-qa --round 'qa#1' --session b-qa-s --report "$T/rq.md" >/dev/null
  "$W" next "$btr" "$sb" --stop --reason 'superseded by run-c' >/dev/null
  local_commit "$b" 'beta feature' >/dev/null
  git -C "$RH/projects/beta-svc" remote add fm-archive "$T/elsewhere.git"
  rm -rf "$c_wt/ignored/vendor" && printf 'uncommitted\n' > "$c_wt/wip.txt"
  delivered_ago run-a 9; parked a-ship 2
  reconcile run
  has 'reconcile: the wait is measured from the run delivery, not a later park' "$RECON" "waiting 1 merge-pending PR(s) holding a copy: $PR/1 (9 days)"
  has 'reconcile: a wait over 7 days is notified' "$RECON" "notify a-ship: PR $PR/1 has waited 9 days for merge"
  has 'reconcile: a lease taken after the scan is refused' "$RECON" "refused $race_wt: lease changed before cleanup"
  check 'reconcile: the raced copy keeps its file and the other lease' \
    "$(cat "$race_wt/race.txt") $(jq -r --arg p "$race_wt" '.[] | select(.path == $p) | .lease_holder' "$TH/slots.json")" 'race another-captain'
  has 'reconcile: an unreadable nested repository is refused' "$RECON" "refused $bad_wt: nested repository broken is unreadable"
  check 'reconcile: the unreadable nested repository is preserved' "$(cat "$bad_wt/broken/.git/HEAD")" 'not a ref'
  has 'reconcile: a judge without its report is refused by teardown, with the reason' "$RECON" 'refused b-qa: fm-teardown.sh refused: refusing: scout b-qa has no report'
  has 'reconcile: a mismatched archive destination is refused' "$RECON" "refused b-ship: mismatched destination: remote fm-archive is $T/elsewhere.git"
  check 'reconcile: the mismatched ship keeps its task and pushes nothing' \
    "$(present "$RH/state/b-ship.meta") $(git --git-dir="$T/shared-archive.git" for-each-ref 'refs/heads/fm-archive/b-ship' | wc -l | tr -d ' ')" 'present 0'
  has 'reconcile: uncommitted work in a stopped ship copy is refused' "$RECON" 'refused c-ship: uncommitted work in'
  check 'reconcile: the uncommitted ship work is preserved' "$(cat "$c_wt/wip.txt")" uncommitted
  rm -f "$TH/before-lease"

  # Round 3: an archive that loses an object on receive fails verification; nothing is torn down.
  rm -f "$c_wt/wip.txt"
  git init -q --bare "$T/lossy-archive.git"
  cat > "$T/lossy-archive.git/hooks/post-receive" <<'SH'
#!/bin/sh
while read -r old new ref; do
  blob=$(git rev-parse --verify -q "$new:app.txt") || continue
  rm -f "objects/$(printf '%s' "$blob" | cut -c1-2)/$(printf '%s' "$blob" | cut -c3-)"
done
SH
  chmod +x "$T/lossy-archive.git/hooks/post-receive"
  printf 'alpha %s\n* %s\n' "$T/lossy-archive.git" "$T/shared-archive.git" > "$RH/config/archive-remotes"
  reconcile run
  has 'reconcile: an archive missing an object is refused before release' "$RECON" "refused c-ship: archive ref refs/heads/fm-archive/c-ship at $T/lossy-archive.git does not hold $c_sha"
  lacks 'reconcile: a notified wait is not notified again' "$RECON" 'notify a-ship'
  check 'reconcile: the unverified ship is not torn down' "$(logged teardown | grep -c '^c-ship$') $(present "$RH/state/c-ship.meta")" '0 present'

  # Round 4: a verified archive releases the stopped ship; a failed fetch-back keeps another; an owner
  # that appears under the reconcile lease keeps an unowned copy uncleaned.
  e_wt=$(slot_add alpha 9) && local e_sha && e_sha=$(local_commit "$e_wt" 'e feature') || { bad 'reconcile: run E copy'; return; }
  task_meta e-ship alpha "$e_wt" ship e-s
  se="$RH/data/run-e/workflow.json"
  ship_run "$bd" "$se" e-ship e-s "$base_a" "$e_sha" && "$W" next "$bd" "$se" --stop --reason 'closed by the captain' >/dev/null
  git -C "$RH/projects/alpha" update-ref refs/remotes/fm-archive/fm-archive/e-ship/blocker "$base_a"
  late_wt=$(slot_add alpha 5) && printf 'late\n' > "$late_wt/late.txt"
  cat > "$TH/after-lease" <<SH
#!/bin/bash
printf 'worktree=%s\nkind=ship\nspawn_gen=late-s\n' "$late_wt" > "$RH/state/late-owner.meta"
SH
  chmod +x "$TH/after-lease"
  printf '* %s\n' "$T/shared-archive.git" > "$RH/config/archive-remotes"
  reconcile run
  has 'reconcile: the stopped ship head is archived under its task' "$RECON" "archived c-ship: $T/shared-archive.git refs/heads/fm-archive/c-ship=$c_sha"
  check 'reconcile: the archive ref holds the exact ship head' "$(git --git-dir="$T/shared-archive.git" rev-parse refs/heads/fm-archive/c-ship)" "$c_sha"
  has 'reconcile: the verified stopped ship is torn down' "$RECON" 'teardown c-ship: done'
  check 'reconcile: the stopped run leaves no copy in the pool' "$(slot_status alpha 6)" available
  check 'reconcile: the carried head is available from the archive remote' \
    "$(git -C "$RH/projects/alpha" rev-parse refs/remotes/fm-archive/fm-archive/c-ship)" "$c_sha"
  has 'reconcile: a failed fetch-back is refused' "$RECON" 'refused e-ship: cannot fetch refs/heads/fm-archive/e-ship back'
  check 'reconcile: the ship whose fetch-back failed is not torn down' "$(logged teardown | grep -c '^e-ship$') $(present "$RH/state/e-ship.meta")" '0 present'
  has 'reconcile: ownership is confirmed again under the lease' "$RECON" "refused $late_wt: task late-owner claimed it before cleanup"
  check 'reconcile: the late-owned copy is not cleaned' "$(cat "$late_wt/late.txt")" late
  rm -f "$TH/after-lease" "$RH/state/late-owner.meta"

  # Round 5: a copy whose content changes after its archive, under the reconcile lease, is not cleaned:
  # outer files, a nested repository's files or commits, or a nested repository that appears.
  local nw1 nw2 nw3
  changed_wt=$(slot_add alpha 7) && printf 'first\n' > "$changed_wt/first.txt"
  nw1=$(slot_add alpha 15) && nw2=$(slot_add alpha 16) && nw3=$(slot_add alpha 17) || { bad 'reconcile: nested change copies'; return; }
  for p in "$nw1" "$nw2"; do
    git init -q "$p/sub" && printf 'n\n' > "$p/sub/n.txt" && git -C "$p/sub" add -A && git -C "$p/sub" commit -qm n \
      || { bad 'reconcile: nested change fixture'; return; }
  done
  printf 'x\n' > "$nw3/x.txt"
  cat > "$TH/after-lease" <<SH
#!/bin/bash
case \$1 in
  7) [ -e "$changed_wt/first.txt" ] && printf 'arrived late\n' > "$changed_wt/late-write.txt" ;;
  15) printf 'late\n' > "$nw1/sub/late.txt" ;;
  16) git -C "$nw2/sub" commit -q --allow-empty -m late ;;
  17) git init -q "$nw3/late" && printf 'late\n' > "$nw3/late/l.txt" ;;
esac
SH
  chmod +x "$TH/after-lease"
  reconcile run
  has 'reconcile: content written after the archive is refused' "$RECON" "refused $changed_wt: it changed after the archive"
  check 'reconcile: the changed copy keeps both files' "$(cat "$changed_wt/first.txt") $(cat "$changed_wt/late-write.txt")" 'first arrived late'
  has 'reconcile: a nested file written after the archive is refused' "$RECON" "refused $nw1: nested repository sub changed after the archive"
  has 'reconcile: a nested commit made after the archive is refused' "$RECON" "refused $nw2: nested repository sub changed after the archive"
  has 'reconcile: a nested repository that appears after the archive is refused' "$RECON" "refused $nw3: its nested repositories changed after the archive"
  check 'reconcile: late nested work is preserved' \
    "$(cat "$nw1/sub/late.txt") $(git -C "$nw2/sub" log -1 --format=%s) $(cat "$nw3/late/l.txt")" 'late late late'
  check 'reconcile: copies with late nested work stay leased, never returned' \
    "$(slot_status alpha 15) $(slot_status alpha 16) $(slot_status alpha 17)" 'leased leased leased'
  rm -f "$TH/after-lease"
  # Run R (alpha) delivered; reconcile sees its record under the run's own session and binds the lane.
  local r_wt r1 r2
  r_wt=$(slot_add alpha 12) && r1=$(local_commit "$r_wt" 'r delivered') || { bad 'reconcile: run R copy'; return; }
  task_meta r-ship alpha "$r_wt" ship r-s "$PR/4"; forge 4 OPEN "$r1"
  ship_run "$bd" "$RH/data/run-r/workflow.json" r-ship r-s "$base_a" "$r1" && "$W" next "$bd" "$RH/data/run-r/workflow.json" --outcome done >/dev/null
  rm -f "$RH/data/run-r/retro.jsonl"
  reconcile run
  has 'reconcile: a lane seen under its own session is counted' "$RECON" "$PR/4 (age unknown: no delivery or park record)"

  # Round 6: the parked lane's PR merges; a closed PR replaced by another lane's PR; an unreadable PR;
  # a lane officially resumed under a new session and rebased; reused ids not bound to the run.
  local f_wt f1 f2 h_wt h1 sf sh su n_wt m_wt s_wt s1 s2
  forge 1 MERGED "$a_sha"
  f_wt=$(slot_add alpha 10) && f1=$(local_commit "$f_wt" 'f pr head') && f2=$(local_commit "$f_wt" 'f unpublished') \
    && h_wt=$(slot_add alpha 11) && h1=$(local_commit "$h_wt" 'h replacement') || { bad 'reconcile: run F/H copies'; return; }
  sf="$RH/data/run-f/workflow.json" sh="$RH/data/run-h/workflow.json" su="$RH/data/run-u/workflow.json"
  task_meta f-ship alpha "$f_wt" ship f-s "$PR/2"; forge 2 CLOSED "$f1"
  ship_run "$bd" "$sf" f-ship f-s "$base_a" "$f2" && "$W" next "$bd" "$sf" --outcome done >/dev/null
  task_meta h-ship alpha "$h_wt" ship h-s "$PR/3"; forge 3 OPEN "$h1"; parked h-ship 3
  ship_run "$bd" "$sh" h-ship h-s "$base_a" "$h1" && "$W" next "$bd" "$sh" --outcome done >/dev/null
  rm -f "$RH/data/run-h/retro.jsonl"
  task_meta u-ship alpha "$T/nowhere" ship u-s "$PR/9"
  ship_run "$bd" "$su" u-ship u-s "$base_a" "$f1" && "$W" next "$bd" "$su" --outcome done >/dev/null
  # Run R is officially resumed (relaunch: new spawn_gen, same copy and PR) and its branch rebased.
  task_meta r-ship alpha "$r_wt" ship g-r-relaunched "$PR/4"
  printf 'rebased\n' >> "$r_wt/app.txt" && git -C "$r_wt" commit -q -a --amend -m 'r rebased' && r2=$(git -C "$r_wt" rev-parse HEAD)
  forge 4 OPEN "$r2"
  # Run S: a reused id under a new session whose copy carries the old run's head, with its own PR.
  s_wt=$(slot_add alpha 18) && s1=$(local_commit "$s_wt" 's delivered') && s2=$(local_commit "$s_wt" 's other lane') \
    || { bad 'reconcile: run S copy'; return; }
  ship_run "$bd" "$RH/data/run-s/workflow.json" s-ship s-old "$base_a" "$s1" && "$W" next "$bd" "$RH/data/run-s/workflow.json" --outcome done >/dev/null
  delivered_ago run-s 9
  task_meta s-ship alpha "$s_wt" ship s-new "$PR/7"; forge 7 OPEN "$s2"
  # Runs N and M: reused ids under new sessions; N's copy lacks its head, M's head is on the default branch.
  n_wt=$(slot_add alpha 13) && m_wt=$(slot_add alpha 14) || { bad 'reconcile: run N/M copies'; return; }
  ship_run "$bd" "$RH/data/run-n/workflow.json" n-ship n-s "$base_a" "$h1" && "$W" next "$bd" "$RH/data/run-n/workflow.json" --outcome done >/dev/null
  ship_run "$bd" "$RH/data/run-m/workflow.json" m-ship m-s "$base_a" "$base_a" && "$W" next "$bd" "$RH/data/run-m/workflow.json" --outcome done >/dev/null
  task_meta n-ship alpha "$n_wt" ship gen-NEW-n "$PR/5"; forge 5 CLOSED "$base_a"
  task_meta m-ship alpha "$m_wt" ship gen-NEW-m "$PR/6"; forge 6 CLOSED "$base_a"
  printf '#!/bin/sh\necho "archive unavailable" >&2\nexit 1\n' > "$T/shared-archive.git/hooks/pre-receive"
  chmod +x "$T/shared-archive.git/hooks/pre-receive"
  reconcile run
  has 'reconcile: a resumed and rebased lane is still counted; an unbound reused id is counted unverified, never aged' "$RECON" \
    "waiting 3 merge-pending PR(s) holding a copy: $PR/3 (3 days), $PR/4 (age unknown: no delivery or park record), $PR/7 (identity unverified: age unknown)"
  lacks 'reconcile: an unbound reused id is never notified from the old run delivery' "$RECON" 'notify s-ship'
  has 'reconcile: a reused id whose copy lacks the run head is kept' "$RECON" 'kept n-ship: its live record (spawn_gen gen-NEW-n)'
  has 'reconcile: a reused id whose run head is on the default branch is kept' "$RECON" 'kept m-ship: its live record (spawn_gen gen-NEW-m)'
  check 'reconcile: reused merge-pending ids are never archived or torn down' \
    "$(logged teardown | grep -cE '^(n-ship|m-ship)$') $(present "$RH/state/n-ship.meta") $(present "$RH/state/m-ship.meta")" '0 present present'
  has 'reconcile: a merged parked lane goes through official merge-time cleanup' "$RECON" "cleaned up a-ship: PR $PR/1 merged"
  check 'reconcile: the merged parked lane returns its copy to the pool' "$(slot_status alpha 1) $(present "$RH/state/a-ship.meta")" 'available gone'
  has 'reconcile: a closed PR head the archive does not take is refused' "$RECON" 'refused f-ship: remote: archive unavailable'
  has 'reconcile: the refusal names the closed PR head archive ref' "$RECON" "push of refs/heads/fm-archive/f-ship-pr2 to $T/shared-archive.git failed"
  check 'reconcile: a closed PR whose head is not archived is never torn down' "$(logged teardown | grep -c '^f-ship$') $(present "$RH/state/f-ship.meta")" '0 present'
  has 'reconcile: an unreadable forge state releases nothing' "$RECON" "kept u-ship: PR $PR/9 state is unknown"
  check 'reconcile: the unknown PR is never torn down' "$(logged teardown | grep -c '^u-ship$') $(present "$RH/state/u-ship.meta")" '0 present'
  # The closed PR reopens between its archive and its release: a stale state releases nothing.
  rm -f "$T/shared-archive.git/hooks/pre-receive"
  printf 'OPEN %s\n' "$f1" > "$TH/forge/2.next"; forge 7 CLOSED "$s2"
  reconcile run
  has 'reconcile: a PR whose state changed after the archive is refused' "$RECON" "refused f-ship: PR $PR/2 is no longer closed at $f1"
  check 'reconcile: the reopened PR is not torn down' "$(logged teardown | grep -c '^f-ship$') $(present "$RH/state/f-ship.meta")" '0 present'
  has 'reconcile: an unbound reused id whose PR closed is kept' "$RECON" 'kept s-ship: its live record (spawn_gen s-new) is not bound to this run'
  check 'reconcile: the unbound reused id is never archived or torn down' \
    "$(logged teardown | grep -c '^s-ship$') $(git --git-dir="$T/shared-archive.git" for-each-ref 'refs/heads/fm-archive/s-ship*' | wc -l | tr -d ' ')" '0 0'
  # The reused id's own run records its session: the old run leaves it to that run.
  ship_run "$bd" "$RH/data/run-t/workflow.json" s-ship s-new "$base_a" "$s2" && "$W" next "$bd" "$RH/data/run-t/workflow.json" --outcome done >/dev/null
  forge 2 CLOSED "$f1"
  reconcile run
  has 'reconcile: the closed PR head is archived' "$RECON" "archived f-ship: $T/shared-archive.git refs/heads/fm-archive/f-ship-pr2=$f1"
  check 'reconcile: the archive holds the exact closed PR head' "$(git --git-dir="$T/shared-archive.git" rev-parse refs/heads/fm-archive/f-ship-pr2)" "$f1"
  check 'reconcile: the unpublished local ship head is archived too' "$(git --git-dir="$T/shared-archive.git" rev-parse refs/heads/fm-archive/f-ship)" "$f2"
  has 'reconcile: the closed PR lane is then torn down normally' "$RECON" 'teardown f-ship: done'
  check 'reconcile: the closed PR lane returns its copy' "$(slot_status alpha 10)" available
  check 'reconcile: the replacement keeps its record, copy and commit' "$(present "$RH/state/h-ship.meta") $(git -C "$h_wt" rev-parse HEAD)" "present $h1"
  has 'reconcile: the replacement PR is counted as waiting' "$RECON" "waiting 2 merge-pending PR(s) holding a copy: $PR/3 (3 days), $PR/4"
  lacks 'reconcile: a wait under 7 days is not notified' "$RECON" 'notify h-ship'
  has 'reconcile: the reused id is settled by its own run' "$RECON" "archived s-ship: $T/shared-archive.git refs/heads/fm-archive/s-ship-pr7=$s2"
  lacks 'reconcile: the old run says nothing about a task another run records' "$RECON" 'kept s-ship'
  # The resumed lane's PR is closed: its exact forge head is archived, then it is torn down.
  forge 4 CLOSED "$r2"
  reconcile run
  has 'reconcile: a resumed lane whose PR closed has its forge head archived' "$RECON" "archived r-ship: $T/shared-archive.git refs/heads/fm-archive/r-ship-pr4=$r2"
  has 'reconcile: the resumed lane is then torn down' "$RECON" 'teardown r-ship: done'
  check 'reconcile: the resumed lane returns its copy' "$(slot_status alpha 12)" available

  # Archive identity: origin under any spelling, alias or push URL is never an archive, checked before a push.
  local guard_wt
  guard_wt=$(slot_add alpha 8) && printf 'guard\n' > "$guard_wt/guard.txt"
  git -C "$RH/projects/alpha" config url."$T/origins/alpha.git".insteadOf qa-arch:
  printf 'alpha qa-arch:\n' > "$RH/config/archive-remotes"
  reconcile run
  has 'reconcile: an alias that resolves to origin is refused' "$RECON" "refused $guard_wt: archive remote qa-arch: is origin"
  check 'reconcile: nothing was pushed onto origin' "$(git --git-dir="$T/origins/alpha.git" for-each-ref refs/heads/fm-archive | wc -l | tr -d ' ')" 0
  git -C "$RH/projects/beta-svc" remote set-url --push origin "$T/push-target.git"
  printf 'beta-svc %s\n' "$T/push-target.git" > "$RH/config/archive-remotes"
  reconcile archive-remote beta-svc
  check 'reconcile: origin push URL as archive exits 1' "$RRC" 1
  has 'reconcile: origin push URL as archive is refused' "$RECON" 'is origin; origin is never an archive'
  git -C "$RH/projects/beta-svc" config --unset remote.origin.pushurl
  git -C "$RH/projects/beta-svc" remote set-url origin https://Example.invalid/org/beta-svc.git
  local spelling
  for spelling in ssh://git@example.invalid/org/beta-svc git@example.invalid:org/beta-svc.git https://example.invalid/org/beta-svc/; do
    printf 'beta-svc %s\n' "$spelling" > "$RH/config/archive-remotes"
    reconcile archive-remote beta-svc
    check "reconcile: origin spelled $spelling is refused" "$RRC" 1
  done
  printf 'beta-svc %s\n' "$T/shared-archive.git" > "$RH/config/archive-remotes"
  reconcile archive-remote beta-svc
  check 'reconcile: archive-remote prints the configured shared remote' "$RECON" "$T/shared-archive.git"

  # The merge-pending run reopens from the carried head with a fresh ship.
  "$W" next "$bd" "$sa" --reopen --reason 'conflict with main' > "$T/reopen.json"
  check 'reconcile: the reopened ship launches fresh' "$(jq -r '.assignment.next + " " + (.assignment.worker // "none")' "$T/reopen.json")" 'launch none'
  has 'reconcile: the reopened ship starts at the carried head' "$(jq -r .spec "$T/reopen.json")" "git checkout -b \"\$1\" $a_sha --"
}
