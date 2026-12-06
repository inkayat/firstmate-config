#!/usr/bin/env bash
# update.sh - `fm update` against private local remotes: official FirstMate is
# fast-forwarded before config, the pulled config is reconciled, unsafe
# states are refused before anything moves, and a late failure is reported as
# a partial update. Each scenario runs in its own fresh synthetic world.
set -u

if [ "${1:-}" != --scenario ]; then
  failed=0
  for s in happy classic_pin dirty_config dirty_official diverged_config fork_origin missing_tip unlanded_official partial verify_drift alter_happy alter_fresh alter_disabled alter_foreign alter_wrong_origin alter_old_target alter_pin_bump unsupported_manifest alter_target_interface alter_pre_wrapper alter_dirty alter_unlanded scan_off_update; do
    printf '# %s\n' "$s"
    bash "${BASH_SOURCE[0]}" --scenario "$s" || failed=1
  done
  [ "$failed" -eq 0 ] && printf 'ALL PASS\n'
  exit "$failed"
fi

# shellcheck source=tests/fixture.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
install_world || { cat "$T/install.out" >&2; bad 'fixture install'; finish; }

for repo in "$OFFICIAL" "$CONFIG"; do
  printf '#!/bin/sh\nprintf "%%s\\n" %s >> "%s"\n' "$(basename "$repo")" "$T/order.log" > "$repo/.git/hooks/post-merge"
  chmod +x "$repo/.git/hooks/post-merge"
done
official_before=$(git -C "$OFFICIAL" rev-parse HEAD)
config_before=$(git -C "$CONFIG" rev-parse HEAD)
run_update() { (cd "$T" && "$HOME/.local/bin/fm" update > "$T/update.out" 2>&1); }
official_unchanged() { check "$1: official checkout not moved" "$(git -C "$OFFICIAL" rev-parse HEAD)" "$official_before"; }
config_unchanged() { check "$1: config checkout not moved" "$(git -C "$CONFIG" rev-parse HEAD)" "$config_before"; }
env_file="$HOME/.config/firstmate-config/env"
backend_file="$FMHOME/config/backend"
snapshot_pins() { cp "$env_file" "$T/pinned-env" && cp "$backend_file" "$T/pinned-home"; }
check_pins() {
  local expected=$1
  check "$expected home pin survives $2 byte-for-byte" "$(cmp -s "$backend_file" "$T/pinned-home" && printf unchanged)" unchanged
  check "$expected env pin survives $2 byte-for-byte" "$(cmp -s "$env_file" "$T/pinned-env" && printf unchanged)" unchanged
  check "$expected still selected in the home after $2" "$(cat "$backend_file")" "$expected"
  has "$expected still selected in the launcher env after $2" "$(cat "$env_file")" "FM_BACKEND=\"$expected\""
  has "update verifies $expected without drift" "$(cat "$T/update.out")" 'verify: 0 drift item(s), 0 failure(s)'
}

case $2 in
  happy)
    snapshot_pins || exit 1
    mv "$T/stubs/herdr" "$T/herdr"
    printf '\nRequire explicit approval before committing.\n' >> "$FMHOME/data/captain.md"
    cp "$FMHOME/data/captain.md" "$T/old-preferences"
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    policy_path=firstmate/crew-dispatch.json
    jq '.default[0].effort = "medium"' "$FMC/$policy_path" > "$T/expected-policy"
    push_change "$CONFIG_REMOTE" "$policy_path" "$(cat "$T/expected-policy")"
    run_update; status=$?
    check 'update succeeds' "$status" 0
    check 'official is fast-forwarded before config' "$(tr '\n' ' ' < "$T/order.log")" 'firstmate firstmate-config '
    check 'official reaches its remote tip' "$(git -C "$OFFICIAL" rev-parse HEAD)" "$(remote_tip "$OFFICIAL_REMOTE")"
    check 'config reaches its remote tip' "$(git -C "$CONFIG" rev-parse HEAD)" "$(remote_tip "$CONFIG_REMOTE")"
    check 'pulled dispatch profile is live through the home link' \
      "$(jq -r '.default[0].effort' "$FMHOME/config/crew-dispatch.json")" medium
    has 'update reports completion' "$(cat "$T/update.out")" 'fm update complete'
    has 'an installed, current alter is reported' "$(cat "$T/update.out")" 'alter already up to date'
    has 'summary says alter is current' "$(cat "$T/update.out")" 'alter already up to date;'
    check_pins hc 'fast-forward and verify'
    check 'update preserves the existing pre-commit preference file' \
      "$(cmp -s "$FMHOME/data/captain.md" "$T/old-preferences" && printf unchanged)" unchanged
    upstream_policy=$(git -C "$CONFIG_REMOTE" rev-parse "main:$policy_path")
    check 'fixture upstream has a new dispatch revision' "$upstream_policy" "$(git hash-object "$T/expected-policy")"
    for harness in pi omp; do
      (cd "$T" && "$HOME/.local/bin/fm" --harness "$harness" > "$T/launch.out" 2>&1)
      check "updated $harness Captain launches in the existing home" "$?" 0
      has "$harness received the updated Captain launch" "$(cat "$HARNESS_LOG")" "bin=$harness"
      launch_root=$(sed -n 's/^FM_CONFIG_ROOT=//p' "$HARNESS_LOG")
      check "updated $harness Captain can read the upstream dispatch profile from its launch root" \
        "$(git hash-object -- "$launch_root/$policy_path")" "$upstream_policy"
    done
    check 'update never drives herdr (no root Herdr installer)' "$(cat "$HERDR_LOG" 2>/dev/null)" ''
    run_update; status=$?
    check 'a repeated update is a clean no-op' "$status" 0
    check 'repeated update does not merge either checkout again' "$(tr '\n' ' ' < "$T/order.log")" 'firstmate firstmate-config '
    check_pins hc 'repeated update and verify'
    check 'update never invokes hc' "$(cat "$HC_LOG" 2>/dev/null)" ''
    ;;
  classic_pin)
    printf 'herdr\n' > "$backend_file"
    printf '# Written by firstmate-config/install.sh. Machine-local: never commit this.\nFIRSTMATE_ROOT="%s"\nFM_CONFIG_ROOT="%s"\nFM_HOME="%s"\nFM_BACKEND="herdr"\nALTER_ROOT="%s"\nFM_RETRO_SCAN="on"\nFM_RETRO_MODEL="off"\nexport FIRSTMATE_ROOT FM_CONFIG_ROOT FM_HOME FM_BACKEND ALTER_ROOT FM_RETRO_SCAN FM_RETRO_MODEL\n' \
      "$OFFICIAL" "$CONFIG" "$FMHOME" "$ALTER" > "$env_file"
    snapshot_pins || exit 1
    # Older installs exported the vault path alongside the classic backend.
    {
      printf '# Written by firstmate-config/install.sh. Machine-local: never commit this.\n'
      printf 'FIRSTMATE_ROOT="%s"\nFM_CONFIG_ROOT="%s"\nFM_HOME="%s"\nFM_BACKEND="herdr"\n' "$OFFICIAL" "$CONFIG" "$FMHOME"
      printf 'FM_VAULT_ROOT="%s"\n' "$T/old vault"
      printf 'export FIRSTMATE_ROOT FM_CONFIG_ROOT FM_HOME FM_BACKEND FM_VAULT_ROOT\n'
    } > "$env_file"
    push_change "$CONFIG_REMOTE" note 'new config'
    run_update; status=$?
    check 'classic pin survives update with hc available' "$status" 0
    lacks 'update removes the retired vault assignment and export' "$(cat "$env_file")" FM_VAULT_ROOT
    check_pins herdr 'fast-forward and verify'
    mv "$T/stubs/hc" "$T/hc"
    run_update; status=$?
    check 'classic pin survives repeated update without hc' "$status" 0
    check_pins herdr 'repeated update and verify'
    out=$("$HOME/.local/bin/fm" --check 2>&1); status=$?
    check 'classic pin starts after repeated updates' "$status" 0
    has 'launcher still selects classic' "$out" 'FM_BACKEND=herdr'
    check 'classic updates never invoke either backend' \
      "$([ ! -s "$HC_LOG" ] && [ ! -s "$HERDR_LOG" ] && printf untouched)" untouched
    ;;
  dirty_config)
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    printf 'scratch\n' > "$CONFIG/untracked-note"
    run_update; status=$?
    check 'dirty config is refused' "$status" 1
    has 'refusal names the dirty path' "$(cat "$T/update.out")" 'untracked-note'
    official_unchanged 'dirty config'
    check 'dirty file is kept' "$(cat "$CONFIG/untracked-note")" scratch
    ;;
  dirty_official)
    push_change "$CONFIG_REMOTE" note 'upstream'
    printf 'local edit\n' >> "$OFFICIAL/AGENTS.md"
    run_update; status=$?
    check 'dirty official is refused' "$status" 1
    config_unchanged 'dirty official'
    has 'local official edit is kept' "$(cat "$OFFICIAL/AGENTS.md")" 'local edit'
    ;;
  diverged_config)
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    push_change "$CONFIG_REMOTE" note 'upstream'
    printf 'local\n' > "$CONFIG/local-note"
    git -C "$CONFIG" add -A && git -C "$CONFIG" commit -qm local
    local_head=$(git -C "$CONFIG" rev-parse HEAD)
    run_update; status=$?
    check 'diverged config is refused' "$status" 1
    has 'refusal says diverged' "$(cat "$T/update.out")" 'diverged'
    official_unchanged 'diverged config'
    check 'local config commit is kept' "$(git -C "$CONFIG" rev-parse HEAD)" "$local_head"
    ;;
  fork_origin)
    push_change "$CONFIG_REMOTE" note 'upstream'
    git -C "$OFFICIAL" remote set-url origin https://github.com/inkayat/firstmate.git
    run_update; status=$?
    check 'a fork origin is refused' "$status" 1
    has 'refusal names the official origin' "$(cat "$T/update.out")" "expected exactly $OFFICIAL_REMOTE"
    official_unchanged 'fork origin'
    config_unchanged 'fork origin'
    ;;
  missing_tip)
    push_change "$CONFIG_REMOTE" note 'upstream'
    git -C "$OFFICIAL_REMOTE" update-ref -d refs/heads/main
    run_update; status=$?
    check 'a missing official main is refused' "$status" 1
    official_unchanged 'missing tip'
    config_unchanged 'missing tip'
    ;;
  unlanded_official)
    push_change "$CONFIG_REMOTE" note 'upstream'
    printf 'mine\n' > "$OFFICIAL/local-work"
    git -C "$OFFICIAL" add -A && git -C "$OFFICIAL" commit -qm 'unlanded work'
    official_before=$(git -C "$OFFICIAL" rev-parse HEAD)
    run_update; status=$?
    check 'unlanded official work is refused' "$status" 1
    has 'refusal names unlanded work' "$(cat "$T/update.out")" 'unlanded work'
    official_unchanged 'unlanded official'
    config_unchanged 'unlanded official'
    ;;
  partial)
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    rm "$FMHOME/config/crew-dispatch.json"
    ln -s "$T/elsewhere" "$FMHOME/config/crew-dispatch.json"
    run_update; status=$?
    check 'a failed reconcile fails the update' "$status" 1
    has 'failure after the official move is a partial update' "$(cat "$T/update.out")" 'PARTIAL UPDATE'
    check 'official move is kept, not rolled back' "$(git -C "$OFFICIAL" rev-parse HEAD)" "$(remote_tip "$OFFICIAL_REMOTE")"
    check 'foreign dispatch link is left untouched' "$(readlink "$FMHOME/config/crew-dispatch.json")" "$T/elsewhere"
    ;;
  verify_drift)
    # A clean nested report must not stand in for the whole machine: alter's
    # own verify says 0 drift while the outer summary reports drift.
    touch "$HOME/alter-drops-ledger"
    push_change "$CONFIG_REMOTE" note 'new config'
    run_update; status=$?
    check 'drift in the outer summary fails the update' "$status" 1
    has 'the nested alter report was clean' "$(cat "$T/update.out")" '  alter | verify: 0 drift item(s), 0 failure(s)'
    has 'the outer summary reported drift' "$(cat "$T/update.out")" 'verify: 1 drift item(s), 0 failure(s)'
    has 'the update names the drift' "$(cat "$T/update.out")" 'reported drift after reconciling'
    lacks 'the update never claims success' "$(cat "$T/update.out")" 'fm update complete'
    ;;
  alter_happy)
    make_alter_repo && "$FMC/install.sh" > /dev/null 2>&1
    snapshot_pins || exit 1
    printf '#!/bin/sh\nprintf "%%s\\n" alter >> "%s"\n' "$T/order.log" > "$ALTER/.git/hooks/post-merge"
    chmod +x "$ALTER/.git/hooks/post-merge"
    alter_old=$(git -C "$ALTER" rev-parse --short HEAD)
    out=$("$HOME/.local/bin/fm" update --check 2>&1)
    has 'update --check names the alter target' "$out" 'ALTER_TARGET: origin/main'
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    push_change "$CONFIG_REMOTE" note 'new config'
    push_change "$ALTER_REMOTE" skills/alter/NOTE.md 'learned something'
    : > "$HOME/alter-calls.log"
    run_update; status=$?
    check 'update with alter succeeds' "$status" 0
    check 'official, then config, then alter are fast-forwarded' "$(tr '\n' ' ' < "$T/order.log")" 'firstmate firstmate-config alter '
    check 'alter reaches its remote tip' "$(git -C "$ALTER" rev-parse HEAD)" "$(remote_tip "$ALTER_REMOTE")"
    has 'the updated alter is reconciled by its installer' "$(cat "$HOME/alter-calls.log")" 'alter-install reconcile'
    has 'summary names the alter move' "$(cat "$T/update.out")" "alter $alter_old -> $(git -C "$ALTER" rev-parse --short HEAD)"
    check_pins hc 'an alter update'
    run_update; status=$?
    check 'a repeated alter update is a clean no-op' "$status" 0
    has 'repeated update reports alter current' "$(cat "$T/update.out")" 'alter already up to date'
    ;;
  alter_fresh)
    rm -rf "$ALTER" "$HOME/.agents/skills/alter"
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    run_update; status=$?
    check 'update on a machine without alter succeeds' "$status" 0
    has 'update says install.sh will clone alter' "$(cat "$T/update.out")" 'install.sh will clone it'
    check 'update leaves alter cloned' "$(git -C "$ALTER" rev-parse HEAD)" "$(remote_tip "$ALTER_REMOTE")"
    has 'summary says alter was newly installed' "$(cat "$T/update.out")" 'alter newly installed at'
    has 'update verifies without drift' "$(cat "$T/update.out")" 'verify: 0 drift item(s), 0 failure(s)'
    ;;
  alter_disabled)
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    ALTER_ROOT=none "$FMC/install.sh" > /dev/null 2>&1
    has 'the opt-out is recorded in the env file' "$(cat "$env_file")" 'ALTER_ROOT="none"'
    run_update; status=$?
    check 'update with alter disabled succeeds' "$status" 0
    has 'update says alter is disabled' "$(cat "$T/update.out")" 'alter is disabled on this machine'
    has 'summary says alter is disabled' "$(cat "$T/update.out")" 'alter disabled;'
    ;;
  alter_foreign)
    rm -rf "$ALTER" && mkdir -p "$ALTER" && printf 'codex chat\n' > "$ALTER/notes"
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    run_update; status=$?
    check 'a foreign ALTER_ROOT is refused' "$status" 1
    has 'the refusal names it' "$(cat "$T/update.out")" "alter checkout $ALTER: not a Git checkout"
    official_unchanged 'foreign alter'
    check 'the foreign directory is kept' "$(cat "$ALTER/notes")" 'codex chat'
    ;;
  alter_wrong_origin)
    make_alter_repo && "$FMC/install.sh" > /dev/null 2>&1
    git clone -q --bare "$ALTER_REMOTE" "$T/remotes/other-alter.git"
    git -C "$ALTER" remote set-url origin "$T/remotes/other-alter.git"
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    run_update; status=$?
    check 'an alter checkout from another origin is refused' "$status" 1
    has 'the refusal names the origin it expected' "$(cat "$T/update.out")" "expected exactly $ALTER_REMOTE"
    lacks 'nothing is fetched from it' "$(cat "$T/update.out")" 'Fetching alter'
    official_unchanged 'wrong alter origin'
    config_unchanged 'wrong alter origin'
    ;;
  alter_old_target)
    # The manifest pins a reviewed alter commit that alter's branch does not
    # carry (the alter change has not merged yet, or this is an older alter).
    make_alter_repo && "$FMC/install.sh" > /dev/null 2>&1
    w="$T/rewrite-alter"
    git clone -q "$ALTER_REMOTE" "$w" && git -C "$w" checkout -q --orphan unrelated && git -C "$w" commit -qm 'unrelated history'
    git -C "$w" push -q -f origin unrelated:main
    git -C "$ALTER" fetch -q origin '+refs/heads/main:refs/remotes/origin/main' && git -C "$ALTER" reset -q --hard origin/main
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    run_update; status=$?
    check 'an alter branch without the reviewed commit is refused' "$status" 1
    has 'the refusal names the reviewed revision' "$(cat "$T/update.out")" 'does not contain the reviewed alter revision'
    official_unchanged 'alter target without the reviewed commit'
    config_unchanged 'alter target without the reviewed commit'
    ;;
  alter_pin_bump)
    # The incoming firstmate-config raises the alter pin to a commit alter's
    # main does not carry yet (its PR is not merged): nothing may move.
    make_alter_repo && "$FMC/install.sh" > /dev/null 2>&1
    git clone -q "$ALTER_REMOTE" "$T/next-alter" && git -C "$T/next-alter" commit -q --allow-empty -m 'next alter'
    next=$(git -C "$T/next-alter" rev-parse HEAD)
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    push_change "$CONFIG_REMOTE" firstmate/stack-manifest.tsv "$(sed "s/^alter_validated_commit	.*/alter_validated_commit	$next/" "$FMC/firstmate/stack-manifest.tsv")"
    git -C "$FMC" fetch -q origin
    out=$("$HOME/.local/bin/fm" update --check 2>&1)
    has 'update --check reports the incoming pin is not on alter main' "$out" "ALTER_VALIDATED_COMMIT: $next (NOT in local origin/main"
    run_update; status=$?
    check 'a raised pin that alter main lacks stops the update' "$status" 1
    has 'the refusal names the incoming reviewed revision' "$(cat "$T/update.out")" "does not contain the reviewed alter revision $next"
    official_unchanged 'raised alter pin not landed'
    config_unchanged 'raised alter pin not landed'
    git -C "$T/next-alter" push -q origin HEAD:main
    run_update; status=$?
    check 'once alter main carries it, the update proceeds' "$status" 0
    check 'alter reaches the newly pinned commit' "$(git -C "$ALTER" rev-parse HEAD)" "$next"
    ;;
  unsupported_manifest)
    # The incoming firstmate-config uses a manifest schema this fm-update does
    # not know: nothing moves, and the refusal says how to move deliberately.
    make_alter_repo && "$FMC/install.sh" > /dev/null 2>&1
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    push_change "$CONFIG_REMOTE" firstmate/stack-manifest.tsv "$(sed 's/^schema_version	.*/schema_version	999/' "$FMC/firstmate/stack-manifest.tsv")"
    run_update; status=$?
    check 'an incoming manifest this fm update cannot read stops the update' "$status" 1
    has 'the refusal names the attended way forward' "$(cat "$T/update.out")" 'Moving to it is an attended step'
    lacks 'it is never a partial update' "$(cat "$T/update.out")" 'PARTIAL UPDATE'
    official_unchanged 'unsupported incoming manifest'
    config_unchanged 'unsupported incoming manifest'
    git -C "$FMC" fetch -q origin
    out=$("$HOME/.local/bin/fm" update --check 2>&1); status=$?
    check 'update --check reports the same refusal' "$status:$(printf '%s' "$out" | grep -c 'cannot read')" 1:1
    ;;
  alter_target_interface)
    # The alter revision fm update would fast-forward to drops the lesson
    # wrapper, then makes it non-executable: each is refused before any
    # repository moves, never found after the move as a partial update.
    make_alter_repo && "$FMC/install.sh" > /dev/null 2>&1
    alter_before=$(git -C "$ALTER" rev-parse HEAD)
    w="$T/next-alter"
    git clone -q "$ALTER_REMOTE" "$w" && git -C "$w" rm -q skills/alter/scripts/lesson && git -C "$w" commit -qm 'drop the wrapper'
    git -C "$w" push -q origin HEAD:main
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    run_update; status=$?
    check 'an alter target without the lesson wrapper is refused' "$status" 1
    has 'the refusal names the incoming revision' "$(cat "$T/update.out")" 'origin/main has no executable install.sh'
    lacks 'it is never a partial update' "$(cat "$T/update.out")" 'PARTIAL UPDATE'
    official_unchanged 'alter target without the wrapper'
    config_unchanged 'alter target without the wrapper'
    check 'alter target without the wrapper: alter checkout not moved' "$(git -C "$ALTER" rev-parse HEAD)" "$alter_before"
    git -C "$w" checkout -q HEAD~1 -- skills/alter/scripts/lesson && git -C "$w" update-index --chmod=-x skills/alter/scripts/lesson
    git -C "$w" commit -qm 'wrapper back, not executable' && git -C "$w" push -q origin HEAD:main
    run_update; status=$?
    check 'an alter target with a non-executable wrapper is refused' "$status:$(grep -c 'origin/main has no executable install.sh' "$T/update.out")" 1:1
    official_unchanged 'alter target with a non-executable wrapper'
    check 'alter target with a non-executable wrapper: alter checkout not moved' "$(git -C "$ALTER" rev-parse HEAD)" "$alter_before"
    # Each other interface file, missing or not executable, is refused the same way.
    for variant in 'bin/alter not executable' 'no skills/alter/SKILL.md' 'no install.sh'; do
      git -C "$w" checkout -q "$alter_before" -- .
      case $variant in
        'bin/alter not executable') git -C "$w" update-index --chmod=-x bin/alter ;;
        'no skills/alter/SKILL.md') git -C "$w" rm -q skills/alter/SKILL.md ;;
        'no install.sh') git -C "$w" rm -q install.sh ;;
      esac
      git -C "$w" commit -qm "$variant" && git -C "$w" push -q origin HEAD:main
      run_update; status=$?
      check "an alter target with $variant is refused before anything moves" \
        "$status:$(grep -c 'origin/main has no executable install.sh' "$T/update.out"):$(git -C "$OFFICIAL" rev-parse HEAD):$(git -C "$ALTER" rev-parse HEAD)" \
        "1:1:$official_before:$alter_before"
    done
    ;;
  alter_pre_wrapper)
    # The installed alter checkout predates the lesson wrapper (as alter's main
    # did before https://github.com/inkayat/alter/pull/1): clean, on main,
    # tracking origin, behind the pinned revision that ships the wrapper. fm
    # update fast-forwards it without running any of its old code; install.sh
    # then checks the new working files.
    make_alter_repo && "$FMC/install.sh" > /dev/null 2>&1
    w="$T/alter-history"
    git clone -q "$ALTER_REMOTE" "$w" && git -C "$w" rm -q skills/alter/scripts/lesson
    for f in install.sh bin/alter; do
      # shellcheck disable=SC2016 # $HOME belongs to the written script
      printf '#!/bin/sh\ntouch "$HOME/legacy-alter-ran"\n' > "$w/$f"
    done
    git -C "$w" add -A && git -C "$w" commit -qm 'alter before the wrapper' && git -C "$w" push -q origin HEAD:main
    old=$(git -C "$w" rev-parse HEAD)
    git -C "$w" checkout -q HEAD~1 -- . && git -C "$w" commit -qm 'the lesson wrapper' && git -C "$w" push -q origin HEAD:main
    new=$(git -C "$w" rev-parse HEAD)
    git -C "$ALTER" fetch -q origin && git -C "$ALTER" merge -q --ff-only "$old"
    check 'the installed checkout predates the wrapper and is clean' \
      "$([ -e "$ALTER/skills/alter/scripts/lesson" ] && printf wrapper || printf none):$(git -C "$ALTER" status --porcelain)" 'none:'
    push_change "$CONFIG_REMOTE" firstmate/stack-manifest.tsv "$(sed "s/^alter_validated_commit	.*/alter_validated_commit	$new/" "$FMC/firstmate/stack-manifest.tsv")"
    installs_before=$(grep -c 'alter-install reconcile' "$HOME/alter-calls.log")
    run_update; status=$?
    check 'fm update fast-forwards an alter checkout from before the wrapper' "$status:$(git -C "$ALTER" rev-parse HEAD)" "0:$new"
    has 'the update completes and verifies' "$(cat "$T/update.out")" 'machine reconciled and verified'
    check 'none of the old checkout'"'"'s code ran' "$([ -e "$HOME/legacy-alter-ran" ] && printf ran || printf never)" never
    check 'the alter install of the new revision ran once' "$(grep -c 'alter-install reconcile' "$HOME/alter-calls.log")" "$((installs_before + 1))"
    check 'verify is clean afterwards' "$("$FMC/install.sh" --verify 2>&1 | tail -n 1)" 'verify: 0 drift item(s), 0 failure(s)'
    ;;
  scan_off_update)
    label=com.firstmate-config.retro-scan
    FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1
    check 'the scan job is loaded before the opt-out' "$(grep -cxF "$label" "$LAUNCHCTL_STATE")" 1
    push_change "$CONFIG_REMOTE" note 'new config'
    (cd "$T" && FM_RETRO_SCAN=off FM_RETRO_PLATFORM=Darwin "$HOME/.local/bin/fm" update > "$T/update.out" 2>&1); status=$?
    check 'FM_RETRO_SCAN=off fm update succeeds' "$status" 0
    has 'the opt-out given to fm update is recorded' "$(cat "$env_file")" 'FM_RETRO_SCAN="off"'
    check 'the opt-out given to fm update unloads the job' "$(grep -cxF "$label" "$LAUNCHCTL_STATE")" 0
    (cd "$T" && FM_RETRO_PLATFORM=Darwin "$HOME/.local/bin/fm" update > "$T/update.out" 2>&1); status=$?
    check 'a later plain update keeps it off' "$status:$(grep -cxF "$label" "$LAUNCHCTL_STATE")" 0:0
    ;;
  alter_dirty)
    make_alter_repo && "$FMC/install.sh" > /dev/null 2>&1
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    push_change "$CONFIG_REMOTE" note 'upstream'
    printf 'scratch\n' > "$ALTER/scratch"
    run_update; status=$?
    check 'a dirty alter is refused' "$status" 1
    has 'refusal names the alter checkout' "$(cat "$T/update.out")" "alter checkout $ALTER"
    official_unchanged 'dirty alter'
    config_unchanged 'dirty alter'
    check 'the dirty alter file is kept' "$(cat "$ALTER/scratch")" scratch
    ;;
  alter_unlanded)
    make_alter_repo && "$FMC/install.sh" > /dev/null 2>&1
    push_change "$OFFICIAL_REMOTE" AGENTS.md 'official firstmate v2'
    printf 'mine\n' > "$ALTER/local" && git -C "$ALTER" add -A && git -C "$ALTER" commit -qm local
    alter_head=$(git -C "$ALTER" rev-parse HEAD)
    run_update; status=$?
    check 'unlanded alter work is refused' "$status" 1
    has 'refusal names unlanded alter work' "$(cat "$T/update.out")" 'unlanded work'
    official_unchanged 'unlanded alter'
    check 'the local alter commit is kept' "$(git -C "$ALTER" rev-parse HEAD)" "$alter_head"
    ;;
esac
finish
