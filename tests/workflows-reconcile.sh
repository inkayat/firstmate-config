# shellcheck shell=bash
# Sourced by workflows.sh: bin/fm-reconcile against two fixture projects in a relocated FM_HOME,
# with a fake Treehouse pool and a fake official fm-teardown.sh. The fakes keep the official
# contracts this script relies on: teardown refuses work that is on no remote-tracking ref and a
# scout without its report; a forced Treehouse return resets and cleans but keeps nested repositories.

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
    [ ! -x "$TH/before-lease" ] || "$TH/before-lease"
    holder=$(jq -r --arg p "$proj" --arg n "$2" '.[] | select(.project == $p and .name == $n) | .lease_holder' "$db")
    [ -z "$holder" ] || { echo "worktree $2 is already leased (holder: \"$holder\")" >&2; exit 1; }
    id="lease-$2-$RANDOM"
    put "map(if .project == \"$proj\" and .name == \"$2\" then .lease_id = \"$id\" | .lease_holder = \"fm-reconcile\" else . end)"
    [ ! -x "$TH/after-lease" ] || "$TH/after-lease"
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
  cat > "$FAKE/bin/fm-teardown.sh" <<'SH'
#!/bin/bash
set -u
printf '%s\n' "$*" >> "$TH/teardown.log"
case " $* " in *' --force '*) echo 'fake teardown: --force is never expected' >&2; exit 9 ;; esac
meta="$FM_HOME/state/$1.meta"
get() { sed -n "s/^$1=//p" "$meta" | head -n 1; }
wt=$(get worktree)
if [ "$(get kind)" = scout ]; then
  [ -f "$FM_HOME/data/$1/report.md" ] || { echo "refusing: scout $1 has no report at data/$1/report.md" >&2; exit 1; }
  git -C "$wt" clean -ffdq
elif [ -n "$(git -C "$wt" status --porcelain --untracked-files=all)" ] || [ -n "$(git -C "$wt" rev-list -n 1 HEAD --not --remotes)" ]; then
  echo "refusing: $1 has work that has not landed" >&2; exit 1
fi
(cd "$(get project)" && treehouse return "$wt" --force) || exit 1
rm -f "$meta"
SH
  chmod +x "$TH/bin/treehouse" "$FAKE/bin/fm-teardown.sh"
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
task_meta() { printf 'worktree=%s\nproject=%s\nkind=%s\n' "$3" "$(cd "$RH/projects/$2" && pwd -P)" "$4" > "$RH/state/$1.meta"; }
reconcile() { RECON=$(PATH="$TH/bin:$PATH" FM_HOME="$RH" FIRSTMATE_ROOT="$FAKE" "$FIX_SRC/bin/fm-reconcile" "$@" 2>&1); RRC=$?; }

reconcile_cases() {
  local wfd="$T/fx/reconcile" b sa sb ship_sha impl_wt cls_wt qa_wt nested_wt kept_wt kept_sha race_wt bad_wt busy_wt owned_wt arch
  reconcile_world || { bad 'reconcile: cannot build the fixture world'; return; }
  mkdir -p "$wfd" && cp "$BUILD_DELIVER" "$wfd/build-deliver.json" && cp "$FEATURE_DEF" "$wfd/build-test-review.json" \
    || { bad 'reconcile: cannot copy definitions'; return; }

  # Run A (project alpha) delivered: its ship holds an unpublished commit.
  impl_wt=$(slot_add alpha 1) || { bad 'reconcile: slot alpha/1'; return; }
  printf 'feature\n' >> "$impl_wt/app.txt" && git -C "$impl_wt" commit -qam feature || { bad 'reconcile: ship commit'; return; }
  ship_sha=$(git -C "$impl_wt" rev-parse HEAD)
  task_meta a-ship alpha "$impl_wt" ship
  sa="$RH/data/run-a/workflow.json"
  "$W" next "$wfd/build-deliver.json" "$sa" --task 'run a' >/dev/null
  "$W" next "$wfd/build-deliver.json" "$sa" --worker a-ship --round 'implement#1' >/dev/null
  "$W" next "$wfd/build-deliver.json" "$sa" --worker a-ship --round 'implement#1' --session a-s >/dev/null
  rres "$T/ra.md" done "$(git -C "$RH/projects/alpha" rev-parse origin/main)" "$ship_sha"
  "$W" next "$wfd/build-deliver.json" "$sa" --worker a-ship --round 'implement#1' --session a-s --report "$T/ra.md" >/dev/null
  "$W" next "$wfd/build-deliver.json" "$sa" --outcome done >/dev/null
  check 'reconcile: fixture run A is complete' "$(jq -r .status "$sa")" complete

  # Run B (project beta-svc) is running: a recorded judge, a judge awaiting its report, the ship.
  sb="$RH/data/run-b/workflow.json"
  b=$(slot_add beta-svc 1) && cls_wt=$(slot_add beta-svc 2) && qa_wt=$(slot_add beta-svc 3) || { bad 'reconcile: beta slots'; return; }
  task_meta b-ship beta-svc "$b" ship; task_meta b-cls beta-svc "$cls_wt" scout; task_meta b-qa beta-svc "$qa_wt" scout
  mkdir -p "$RH/data/b-cls" && printf 'classified\n' > "$RH/data/b-cls/report.md"
  printf 'judge scratch\n' > "$cls_wt/scratch.txt"
  "$W" next "$wfd/build-test-review.json" "$sb" --task 'run b' >/dev/null
  "$W" next "$wfd/build-test-review.json" "$sb" --worker b-ship --round 'implement#1' >/dev/null
  "$W" next "$wfd/build-test-review.json" "$sb" --worker b-ship --round 'implement#1' --session b-ship-s >/dev/null
  rres "$T/rb.md" done aaaaaaa bbbbbbb
  "$W" next "$wfd/build-test-review.json" "$sb" --worker b-ship --round 'implement#1' --session b-ship-s --report "$T/rb.md" >/dev/null
  "$W" next "$wfd/build-test-review.json" "$sb" --worker b-cls --round 'classify#1' >/dev/null
  "$W" next "$wfd/build-test-review.json" "$sb" --worker b-cls --round 'classify#1' --session b-cls-s >/dev/null
  krisk "$T/rk.md" low not-required bbbbbbb
  "$W" next "$wfd/build-test-review.json" "$sb" --worker b-cls --round 'classify#1' --session b-cls-s --report "$T/rk.md" >/dev/null
  "$W" next "$wfd/build-test-review.json" "$sb" --worker b-qa --round 'qa#1' >/dev/null

  # Unowned copies: archivable with a nested repository; unpublished history; a lease race;
  # an unreadable nested repository; a running process; and a dirty copy a live task owns.
  nested_wt=$(slot_add alpha 2) && kept_wt=$(slot_add alpha 3) && race_wt=$(slot_add beta-svc 4) \
    && bad_wt=$(slot_add beta-svc 5) && busy_wt=$(slot_add alpha 4) && owned_wt=$(slot_add beta-svc 6) \
    || { bad 'reconcile: unowned slots'; return; }
  printf 'edited\n' >> "$nested_wt/app.txt" && printf 'note\n' > "$nested_wt/untracked.txt" \
    && mkdir -p "$nested_wt/scratch/fixture" "$nested_wt/ignored" && printf 'cache\n' > "$nested_wt/ignored/cache.bin" \
    && git -C "$nested_wt/scratch/fixture" init -q && printf 'nested\n' > "$nested_wt/scratch/fixture/n.txt" \
    && git -C "$nested_wt/scratch/fixture" add -A && git -C "$nested_wt/scratch/fixture" commit -qm nested \
    && printf 'nested dirt\n' > "$nested_wt/scratch/fixture/dirt.txt" || { bad 'reconcile: nested fixture'; return; }
  local nested_sha; nested_sha=$(git -C "$nested_wt/scratch/fixture" rev-parse HEAD)
  printf 'local\n' >> "$kept_wt/app.txt" && git -C "$kept_wt" commit -qam 'unpublished' && printf 'x\n' > "$kept_wt/x.txt"
  kept_sha=$(git -C "$kept_wt" rev-parse HEAD)
  printf 'race\n' > "$race_wt/race.txt"
  mkdir -p "$bad_wt/broken" && git -C "$bad_wt/broken" init -q && printf 'not a ref\n' > "$bad_wt/broken/.git/HEAD" \
    && printf 'dirt\n' > "$bad_wt/dirt.txt"
  printf 'busy\n' > "$busy_wt/busy.txt"
  jq --arg p "$busy_wt" 'map(if .path == $p then .processes = [{"pid": 42}] else . end)' "$TH/slots.json" > "$TH/s.new" && mv "$TH/s.new" "$TH/slots.json"
  printf 'owned\n' > "$owned_wt/owned.txt"; task_meta live-owner beta-svc "$owned_wt" ship

  # Round 1: beta-svc's archive remote is configured to its own origin and must be refused.
  printf 'beta-svc %s\n' "$T/origins/beta-svc.git" > "$RH/config/archive-remotes"
  reconcile run
  check 'reconcile: refusals make the run exit 1' "$RRC" 1
  has 'reconcile: the unpublished ship head is archived under its task' "$RECON" "archived a-ship: $RH/archive/alpha.git refs/heads/fm-archive/a-ship=$ship_sha"
  arch="$RH/archive/alpha.git"
  check 'reconcile: the archive ref holds the exact ship head' "$(git --git-dir="$arch" rev-parse refs/heads/fm-archive/a-ship)" "$ship_sha"
  check 'reconcile: the project sees the archive as a remote-tracking ref' \
    "$(git -C "$RH/projects/alpha" rev-parse refs/remotes/fm-archive/fm-archive/a-ship)" "$ship_sha"
  has 'reconcile: the complete run ship is torn down' "$RECON" 'teardown a-ship: done'
  check 'reconcile: the torn-down ship record is gone' "$([ -e "$RH/state/a-ship.meta" ] && echo kept || echo gone)" gone
  check 'reconcile: the delivered run leaves no copy in the pool' "$(slot_status alpha 1)" available
  has 'reconcile: the recorded judge of a running run is torn down' "$RECON" 'teardown b-cls: done'
  check 'reconcile: the judge copy returns to the pool' "$(slot_status beta-svc 2)" available
  check 'reconcile: the running ship keeps its task' "$([ -e "$RH/state/b-ship.meta" ] && echo kept || echo gone)" kept
  check 'reconcile: the judge awaiting its report keeps its task' "$([ -e "$RH/state/b-qa.meta" ] && echo kept || echo gone)" kept
  lacks 'reconcile: fm-teardown.sh never receives --force' "$(cat "$TH/teardown.log")" '--force'
  has 'reconcile: a dirty unowned copy with a nested repository is reclaimed' "$RECON" "reclaimed $nested_wt"
  check 'reconcile: the reclaimed copy is clean and available' "$(slot_status alpha 2)" available
  check 'reconcile: the nested repository left the copy' "$([ -e "$nested_wt/scratch" ] && echo present || echo removed)" removed
  local copy_ref nested_ref
  copy_ref=$(git --git-dir="$arch" for-each-ref --format='%(refname)' 'refs/heads/fm-archive/unowned/alpha/2-*/copy')
  nested_ref=$(git --git-dir="$arch" for-each-ref --format='%(refname)' 'refs/heads/fm-archive/unowned/alpha/2-*/nested/*')
  check 'reconcile: the archived copy keeps the tracked edit' "$(git --git-dir="$arch" show "$copy_ref:app.txt" | tail -n 1)" edited
  check 'reconcile: the archived copy keeps the untracked file' "$(git --git-dir="$arch" show "$copy_ref:untracked.txt")" note
  check 'reconcile: ignored files are not archived' "$(git --git-dir="$arch" cat-file -e "$copy_ref:ignored/cache.bin" 2>/dev/null && echo archived || echo skipped)" skipped
  check 'reconcile: the archived nested snapshot keeps its uncommitted file' "$(git --git-dir="$arch" show "$nested_ref:dirt.txt")" 'nested dirt'
  check 'reconcile: the nested commit is reachable from the archive' \
    "$(git --git-dir="$arch" merge-base --is-ancestor "$nested_sha" "$nested_ref" && echo reachable)" reachable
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
  # a judge without its report, and a ship whose fm-archive remote names another repository.
  git init -q --bare "$T/shared-archive.git"
  cat > "$TH/before-lease" <<SH
#!/bin/bash
jq --arg p "$race_wt" 'map(if .path == \$p then .lease_holder = "another-captain" | .lease_id = "theirs" else . end)' "\$TH/slots.json" > "\$TH/s.new" && mv "\$TH/s.new" "\$TH/slots.json"
SH
  chmod +x "$TH/before-lease"
  printf '* %s\n' "$T/shared-archive.git" > "$RH/config/archive-remotes"
  "$W" next "$wfd/build-test-review.json" "$sb" --worker b-qa --round 'qa#1' --session b-qa-s >/dev/null
  vreport "$T/rq.md" PASS bbbbbbb
  "$W" next "$wfd/build-test-review.json" "$sb" --worker b-qa --round 'qa#1' --session b-qa-s --report "$T/rq.md" >/dev/null
  "$W" next "$wfd/build-test-review.json" "$sb" --stop --reason 'superseded by run-c' >/dev/null
  printf 'beta\n' >> "$b/app.txt" && git -C "$b" commit -qam beta-feature
  git -C "$RH/projects/beta-svc" remote add fm-archive "$T/elsewhere.git"
  reconcile run
  has 'reconcile: a lease taken after the scan is refused' "$RECON" "refused $race_wt: lease changed before cleanup"
  check 'reconcile: the raced copy keeps its file and the other lease' \
    "$(cat "$race_wt/race.txt") $(jq -r --arg p "$race_wt" '.[] | select(.path == $p) | .lease_holder' "$TH/slots.json")" 'race another-captain'
  has 'reconcile: an unreadable nested repository is refused' "$RECON" "refused $bad_wt: nested repository broken is unreadable"
  check 'reconcile: the unreadable nested repository is preserved' "$(cat "$bad_wt/broken/.git/HEAD")" 'not a ref'
  has 'reconcile: a judge without its report is refused by teardown, with the reason' "$RECON" 'refused b-qa: fm-teardown.sh refused: refusing: scout b-qa has no report'
  has 'reconcile: a mismatched archive destination is refused' "$RECON" "refused b-ship: mismatched destination: remote fm-archive is $T/elsewhere.git"
  check 'reconcile: the refused ship keeps its task and head' \
    "$([ -e "$RH/state/b-ship.meta" ] && echo kept) $(git --git-dir="$T/shared-archive.git" for-each-ref 'refs/heads/fm-archive/b-ship' | wc -l | tr -d ' ')" 'kept 0'

  # Round 3: ownership appears under the reconcile lease; the copy must stay uncleaned.
  rm -f "$TH/before-lease"
  local late_wt; late_wt=$(slot_add alpha 5) && printf 'late\n' > "$late_wt/late.txt"
  cat > "$TH/after-lease" <<SH
#!/bin/bash
printf 'worktree=%s\nkind=ship\n' "$late_wt" > "$RH/state/late-owner.meta"
SH
  chmod +x "$TH/after-lease"
  reconcile run
  has 'reconcile: ownership is confirmed again under the lease' "$RECON" "refused $late_wt: task late-owner claimed it before cleanup"
  check 'reconcile: the late-owned copy is not cleaned' "$(cat "$late_wt/late.txt")" late
  rm -f "$TH/after-lease" "$RH/state/late-owner.meta"

  # The merge-pending run keeps no copy and reopens from the carried head, which the archive holds.
  "$W" next "$wfd/build-deliver.json" "$sa" --reopen --reason 'conflict with main' > "$T/reopen.json"
  check 'reconcile: the reopened ship launches fresh' "$(jq -r '.assignment.next + " " + (.assignment.worker // "none")' "$T/reopen.json")" 'launch none'
  has 'reconcile: the reopened ship starts at the archived head' "$(jq -r .spec "$T/reopen.json")" "git checkout -b \"\$1\" $ship_sha --"
  check 'reconcile: the carried head is available from the archive remote' \
    "$(git -C "$RH/projects/alpha" fetch -q fm-archive && git -C "$RH/projects/alpha" cat-file -t "$ship_sha")" commit
  reconcile archive-remote alpha
  check 'reconcile: archive-remote prints the configured shared remote' "$RECON" "$T/shared-archive.git"
  local pending; pending=$(jq -r '.[] | .path' "$TH/slots.json" | while read -r p; do
    [ "$(cd "$p" && git status --porcelain --untracked-files=all)" ] && echo "$p"; done | sort | tr '\n' ' ')
  check 'reconcile: only preserved work, refused copies and live tasks still hold a dirty copy' "$pending" \
    "$(printf '%s\n' "$kept_wt" "$busy_wt" "$race_wt" "$bad_wt" "$owned_wt" "$late_wt" | sort | tr '\n' ' ')"
}
