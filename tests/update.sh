#!/usr/bin/env bash
# update.sh - `fm update` against private local remotes: official FirstMate is
# fast-forwarded before config, the pulled config is reconciled, unsafe
# states are refused before anything moves, and a late failure is reported as
# a partial update. Each scenario runs in its own fresh synthetic world.
set -u

if [ "${1:-}" != --scenario ]; then
  failed=0
  for s in happy classic_pin dirty_config dirty_official diverged_config fork_origin missing_tip unlanded_official partial; do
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
    push_change "$CONFIG_REMOTE" roles/new-role/ROLE.md $'---\nname: fm-new-role\ndescription: fixture\n---'
    policy_path=firstmate/primary-policy.md
    { cat "$FMC/$policy_path"; printf '\nFixture policy revision.\n'; } > "$T/expected-policy"
    push_change "$CONFIG_REMOTE" "$policy_path" "$(cat "$T/expected-policy")"
    run_update; status=$?
    check 'update succeeds' "$status" 0
    check 'official is fast-forwarded before config' "$(tr '\n' ' ' < "$T/order.log")" 'firstmate firstmate-config '
    check 'official reaches its remote tip' "$(git -C "$OFFICIAL" rev-parse HEAD)" "$(remote_tip "$OFFICIAL_REMOTE")"
    check 'config reaches its remote tip' "$(git -C "$CONFIG" rev-parse HEAD)" "$(remote_tip "$CONFIG_REMOTE")"
    check 'pulled config is reconciled in the same run' \
      "$(cd "$HOME/.omp/agent/agents" && cd -P "$(dirname "$(readlink fm-new-role.md)")" && pwd -P)" "$FMC/roles/new-role"
    has 'update reports completion' "$(cat "$T/update.out")" 'fm update complete'
    check_pins hc 'fast-forward and verify'
    check 'update preserves the existing pre-commit preference file' \
      "$(cmp -s "$FMHOME/data/captain.md" "$T/old-preferences" && printf unchanged)" unchanged
    upstream_policy=$(git -C "$CONFIG_REMOTE" rev-parse "main:$policy_path")
    check 'fixture upstream has a new policy revision' "$upstream_policy" "$(git hash-object "$T/expected-policy")"
    for harness in pi omp; do
      (cd "$T" && "$HOME/.local/bin/fm" --harness "$harness" > "$T/launch.out" 2>&1)
      check "updated $harness Captain launches in the existing home" "$?" 0
      has "$harness received the updated Captain launch" "$(cat "$HARNESS_LOG")" "bin=$harness"
      launch_root=$(sed -n 's/^FM_CONFIG_ROOT=//p' "$HARNESS_LOG")
      check "updated $harness Captain can read the upstream policy from its launch root" \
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
    printf '# Written by firstmate-config/install.sh. Machine-local: never commit this.\nFIRSTMATE_ROOT="%s"\nFM_CONFIG_ROOT="%s"\nFM_HOME="%s"\nFM_BACKEND="herdr"\nexport FIRSTMATE_ROOT FM_CONFIG_ROOT FM_HOME FM_BACKEND\n' \
      "$OFFICIAL" "$CONFIG" "$FMHOME" > "$env_file"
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
    rm "$HOME/.agents/skills/demo-local"
    ln -s "$T/elsewhere" "$HOME/.agents/skills/demo-local"
    run_update; status=$?
    check 'a failed reconcile fails the update' "$status" 1
    has 'failure after the official move is a partial update' "$(cat "$T/update.out")" 'PARTIAL UPDATE'
    check 'official move is kept, not rolled back' "$(git -C "$OFFICIAL" rev-parse HEAD)" "$(remote_tip "$OFFICIAL_REMOTE")"
    check 'foreign skill link is left untouched' "$(readlink "$HOME/.agents/skills/demo-local")" "$T/elsewhere"
    ;;
esac
finish
