#!/usr/bin/env bash
# install-launch.sh - install.sh and `fm` against a synthetic
# HOME: what a fresh machine gets, what it must not get, idempotent reconcile,
# foreign-link refusal, and a Captain launch from an unrelated directory.
# shellcheck source=tests/fixture.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"

target() { (cd "$(dirname "$1")" && cd -P "$(dirname "$(readlink "$1")")" && printf '%s/%s\n' "$(pwd -P)" "$(basename "$(readlink "$1")")"); }

# --- fresh install ------------------------------------------------------------
make_world || exit 1
env_file="$HOME/.config/firstmate-config/env"
backend_file="$FMHOME/config/backend"
mv "$T/stubs/hc" "$T/hc"
out=$("$FMC/install.sh" 2>&1); status=$?
check 'missing hc refuses a fresh install' "$status" 1
has 'fresh install names the missing hc tool' "$out" "backend 'hc' is missing required tools: hc"
check 'a failed fresh install records neither backend pin' \
  "$([ ! -e "$backend_file" ] && [ ! -e "$env_file" ] && printf absent)" absent
mv "$T/hc" "$T/stubs/hc"
"$FMC/install.sh" > "$T/install.out" 2>&1; status=$?
check 'fresh install succeeds' "$status" 0
has 'fresh install reports no failure' "$(cat "$T/install.out")" 'install: '
check 'official FirstMate cloned from the manifest origin' "$(git -C "$OFFICIAL" remote get-url origin)" "$OFFICIAL_REMOTE"
check 'official checkout is on main' "$(git -C "$OFFICIAL" symbolic-ref --short HEAD)" main
check 'official main tracks origin/main' "$(git -C "$OFFICIAL" rev-parse --abbrev-ref '@{upstream}')" origin/main
has 'env file points the config root at standalone config' "$(cat "$HOME/.config/firstmate-config/env")" "FM_CONFIG_ROOT=\"$FMC\""
check 'fm launcher links into standalone config' "$(target "$HOME/.local/bin/fm")" "$FMC/bin/fm"
check 'routing profile links into standalone config' "$(target "$FMHOME/config/crew-dispatch.json")" "$FMC/firstmate/crew-dispatch.json"
check 'role agent links into standalone config' "$(target "$HOME/.omp/agent/agents/fm-senior-fullstack.md")" "$FMC/roles/senior-fullstack/ROLE.md"
check 'config-owned shared skill links into standalone config' "$(target "$HOME/.agents/skills/demo-local")" "$FMC/skills/demo-local"
check 'pinned external skill is linked' "$(cat "$HOME/.agents/skills/demo-method/SKILL.md" | tail -1)" 'Read ../../references/checklist.md'
check 'external skill ancestor reference resolves from the shared root' \
  "$(cat "$HOME/.agents/skills/demo-method/../../references/checklist.md" 2>&1)" checklist
check 'fresh install records hc in the home' "$(cat "$backend_file")" hc
has 'fresh install records hc in the launcher env' "$(cat "$env_file")" 'FM_BACKEND="hc"'
check 'fresh install creates the park-on-review flag in the home' "$([ -f "$FMHOME/config/park-on-review" ] && printf present)" present
has 'captain file seeded with the policy pointer' "$(cat "$FMHOME/data/captain.md")" '$FM_CONFIG_ROOT/firstmate/primary-policy.md'
check 'install never drives herdr (no root Herdr installer)' "$(cat "$HERDR_LOG" 2>/dev/null)" ''

# --- removed personal additions ----------------------------------------------
for gone in "$HOME/.local/bin/ponytail-update" "$HOME/.agents/commands/bots.md" "$HOME/.agents/skills/bot-builder" "$HOME/.agents/commands/tlw.md" "$HOME/.pi/agent/prompts/tlw.md"; do
  check "not installed: ${gone#"$HOME"/}" "$([ -e "$gone" ] || [ -L "$gone" ] && printf present || printf absent)" absent
done
for sub in board bot doctor version; do
  out=$("$HOME/.local/bin/fm" "$sub" 2>&1); status=$?
  check "fm $sub is not a command" "$status" 1
  has "fm $sub is rejected as unknown" "$out" "unknown argument '$sub'"
done

# --- idempotent reconcile ------------------------------------------------------
check 'second install changes nothing' "$("$FMC/install.sh" 2>&1 | tail -1)" 'install: 0 change(s), 0 failure(s)'
check 'verify reports no drift' "$("$FMC/install.sh" --verify 2>&1 | tail -1)" 'verify: 0 drift item(s), 0 failure(s)'

# --- captain file is machine-owned ---------------------------------------------
printf 'my own preferences\n' > "$FMHOME/data/captain.md"
"$FMC/install.sh" > /dev/null 2>&1
check 'existing captain file is never overwritten' "$(cat "$FMHOME/data/captain.md")" 'my own preferences'

# --- park-on-review flag: created only when absent, never modified -------------
printf 'set by hand\n' > "$FMHOME/config/park-on-review"
out=$("$FMC/install.sh" 2>&1)
has 'install reports an existing park-on-review flag' "$out" 'ok      config/park-on-review is present'
check 'an existing park-on-review entry is never modified' "$(cat "$FMHOME/config/park-on-review")" 'set by hand'
rm "$FMHOME/config/park-on-review"
out=$("$FMC/install.sh" --verify 2>&1)
has 'verify reports the missing park-on-review flag as drift' "$out" 'DRIFT   create config/park-on-review'
check 'verify does not create the park-on-review flag' "$([ -e "$FMHOME/config/park-on-review" ] && printf present || printf absent)" absent
out=$("$FMC/install.sh" 2>&1)
has 'install recreates a missing park-on-review flag' "$out" 'changed created config/park-on-review'
check 'the recreated park-on-review flag is an empty file' "$([ -f "$FMHOME/config/park-on-review" ] && [ ! -s "$FMHOME/config/park-on-review" ] && printf empty)" empty

# --- launch from an unrelated project directory ---------------------------------
project="$T/some-project"
git init -q "$project/repo" && mkdir -p "$project/repo/sub"
(cd "$project/repo/sub" && CLAUDECODE=1 "$HOME/.local/bin/fm" > "$T/launch.out" 2>&1); status=$?
check 'fm launches from another directory' "$status" 0
log=$(cat "$HARNESS_LOG")
has 'Captain runs in the official checkout' "$log" "cwd=$(cd "$OFFICIAL" && pwd -P)"
has 'Captain defaults to Pi' "$log" 'bin=pi'
has 'Captain gets the config root in standalone config' "$log" "FM_CONFIG_ROOT=$FMC"
has 'launch directory passes through as a hint' "$log" "FM_FORK_ORIGIN_CWD=$project/repo/sub"
has 'launch directory is recognized as a Git project' "$log" 'FM_FORK_ORIGIN_IS_PROJECT=true'
has 'operational home is passed' "$log" "FM_HOME=$FMHOME"
has 'Captain gets the selected hc backend' "$log" 'FM_BACKEND=hc'
has 'launch receipt records hc' "$(cat "$FMHOME/state/.fm-launch")" 'fm_backend=hc'
has 'startup model chain is applied' "$log" 'args=--model openai-codex/gpt-6.2-sol --thinking medium'
has 'parent harness markers are scrubbed' "$log" 'CLAUDECODE=unset'
policy=$(sed -n 's/^FM_CONFIG_ROOT=//p' "$HARNESS_LOG")
check 'captain policy pointer resolves for the launched Captain' "$([ -f "$policy/firstmate/primary-policy.md" ] && printf yes)" yes
check 'captain role pointer resolves for the launched Captain' "$([ -f "$policy/roles/senior-fullstack/ROLE.md" ] && printf yes)" yes

(cd "$T" && "$HOME/.local/bin/fm" --harness omp > /dev/null 2>&1)
log=$(cat "$HARNESS_LOG")
has 'explicit OMP harness is honored' "$log" 'bin=omp'
has 'OMP Captain is marked for FirstMate' "$log" 'FM_OMP_HARNESS=omp'
has 'non-project launch directory is only a hint' "$log" 'FM_FORK_ORIGIN_IS_PROJECT=false'

# --- backend pins and read-only preflight -----------------------------------------
fm="$HOME/.local/bin/fm"
mv "$T/stubs/hc" "$T/hc"
out=$("$fm" --check 2>&1); status=$?
check 'launcher refuses missing hc rather than falling back to classic' "$status" 1
has 'launcher names the missing hc tool' "$out" "backend 'hc' is missing required tools: hc"
out=$("$FMC/install.sh" --verify 2>&1); status=$?
check 'verify refuses a missing tool for the existing hc pin' "$status" 1
mv "$T/hc" "$T/stubs/hc"
mv "$T/stubs/herdr" "$T/herdr"
out=$("$FMC/install.sh" 2>&1); status=$?
check 'hc reconcile does not require the classic tool' "$status" 0
mv "$T/herdr" "$T/stubs/herdr"

printf '\n h e r d r \nhc\n' > "$backend_file"
out=$(FM_CONFIG_ENV="$T/no-env" "$fm" --check 2>&1); status=$?
check 'home-only classic pin starts without an env file' "$status" 0
has 'launcher honors upstream first-nonempty-line home pin' "$out" 'FM_BACKEND=herdr'
has 'upstream preflight does not leak its home into the launcher' "$out" "FM_HOME=$FMHOME"
out=$("$fm" --check 2>&1); status=$?
check 'launcher refuses conflicting recorded pins' "$status" 1
has 'launcher names the conflicting env backend' "$out" "'hc'"
has 'launcher diagnostic identifies the env source' "$out" "$env_file"
has 'launcher names the conflicting home pin' "$out" "$backend_file"
cp "$env_file" "$T/old-env"
cp "$backend_file" "$T/old-backend"
for mode in --verify ''; do
  out=$("$FMC/install.sh" ${mode:+"$mode"} 2>&1); status=$?
  check "installer ${mode:-reconcile} refuses conflicting recorded pins" "$status" 1
  has "installer ${mode:-reconcile} identifies the conflict" "$out" "conflicts with $backend_file"
  check "installer ${mode:-reconcile} leaves both conflicting files unchanged" \
    "$(cmp -s "$env_file" "$T/old-env" && cmp -s "$backend_file" "$T/old-backend" && printf unchanged)" unchanged
done

out=$(FM_CONFIG_ENV="$T/home-only-env" "$FMC/install.sh" 2>&1); status=$?
check 'home-only classic pin reconciles' "$status" 0
check 'reconcile leaves a valid home pin byte-for-byte unchanged' \
  "$(cmp -s "$backend_file" "$T/old-backend" && printf unchanged)" unchanged
has 'home-only reconcile seeds a matching launcher pin' "$(cat "$T/home-only-env")" 'FM_BACKEND="herdr"'

rm "$backend_file"
out=$(FM_BACKEND=herdr "$fm" --print-command 2>&1); status=$?
check 'env-only pin takes precedence over caller override' "$status" 0
has 'env file keeps hc over caller classic' "$out" 'FM_BACKEND=hc'
out=$(FM_CONFIG_ENV="$T/no-env" FM_BACKEND=herdr "$fm" --check 2>&1); status=$?
check 'caller can select a backend when neither file pins one' "$status" 0
has 'launcher retains caller backend when unpinned' "$out" 'FM_BACKEND=herdr'
out=$(FM_CONFIG_ENV="$T/no-env" "$fm" --check 2>&1); status=$?
check 'unpinned launcher preflight succeeds' "$status" 0
has 'unpinned launcher defaults to hc' "$out" 'FM_BACKEND=hc'
check 'launcher check does not persist the default' "$([ ! -e "$backend_file" ] && printf absent)" absent

printf 'export FM_BACKEND='\''herdr'\'' # operator pin\n' > "$env_file"
out=$("$FMC/install.sh" 2>&1); status=$?
check 'env-only literal classic pin reconciles' "$status" 0
check 'reconcile seeds the missing home pin from the env file' "$(cat "$backend_file")" herdr
has 'reconcile keeps the backend selected in the env' "$(cat "$env_file")" 'FM_BACKEND="herdr"'

# The previous installer generated this exact shape with a literal vault path.
{
  printf '# Written by firstmate-config/install.sh. Machine-local: never commit this.\n'
  printf 'FIRSTMATE_ROOT="%s"\nFM_CONFIG_ROOT="%s"\nFM_HOME="%s"\nFM_BACKEND="herdr"\n' "$OFFICIAL" "$FMC" "$FMHOME"
  printf 'FM_SKILL_VAULT_ROOT="%s"\n' "$T/retired vault"
  printf 'export FIRSTMATE_ROOT FM_CONFIG_ROOT FM_HOME FM_BACKEND FM_SKILL_VAULT_ROOT\n'
} > "$env_file"
cp "$env_file" "$T/legacy-env"
cp "$backend_file" "$T/legacy-backend"
out=$("$FMC/install.sh" --verify 2>&1); status=$?
check 'verify accepts a generated legacy env as drift' "$status" 0
has 'verify reports the legacy env rewrite as drift' "$out" 'verify: 1 drift item(s), 0 failure(s)'
check 'verify leaves the legacy env and classic pin unchanged' \
  "$(cmp -s "$env_file" "$T/legacy-env" && cmp -s "$backend_file" "$T/legacy-backend" && printf unchanged)" unchanged
out=$("$FMC/install.sh" 2>&1); status=$?
check 'reconcile accepts a generated legacy env' "$status" 0
lacks 'reconcile drops the retired vault field and export' "$(cat "$env_file")" FM_SKILL_VAULT_ROOT
has 'legacy reconcile retains the classic launcher pin' "$(cat "$env_file")" 'FM_BACKEND="herdr"'
check 'legacy reconcile retains the classic home pin' "$(cat "$backend_file")" herdr
check 'verify is drift-free after legacy reconcile' "$("$FMC/install.sh" --verify 2>&1 | tail -1)" \
  'verify: 0 drift item(s), 0 failure(s)'
cp "$env_file" "$T/reconciled-env"

cp "$T/legacy-env" "$env_file"
printf 'hc\n' > "$backend_file"
out=$("$FMC/install.sh" 2>&1); status=$?
check 'legacy env does not override a conflicting home pin' "$status" 1
has 'legacy conflict names the home pin' "$out" "conflicts with $backend_file"
check 'legacy conflict preserves both inputs' \
  "$(cmp -s "$env_file" "$T/legacy-env" && [ "$(cat "$backend_file")" = hc ] && printf unchanged)" unchanged
cp "$T/legacy-backend" "$backend_file"
cp "$T/reconciled-env" "$env_file"

printf 'hc\n' > "$backend_file"
cp "$backend_file" "$T/pre-malformed-pin"
for malformed in 'command' 'expansion' 'foreign export'; do
  {
    printf 'FM_BACKEND=hc\n'
    case $malformed in
      command) printf 'printf private-marker > "%s"\n' "$T/env-ran" ;;
      expansion) printf 'FM_SKILL_VAULT_ROOT="$(printf private-marker > %s)"\n' "$T/env-ran" ;;
      'foreign export') printf 'export FM_VAULT_ROOT OTHER_PRIVATE_FIELD\n' ;;
    esac
  } > "$T/custom-env"
  cp "$T/custom-env" "$T/pre-malformed-env"
  for mode in --verify ''; do
    out=$(FM_CONFIG_ENV="$T/custom-env" "$FMC/install.sh" ${mode:+"$mode"} 2>&1); status=$?
    check "${mode:-install} refuses malformed env ($malformed)" "$status" 1
    has "refusal locates the malformed line ($malformed)" "$out" "$T/custom-env:2"
    lacks "refusal does not expose the malformed line contents ($malformed)" "$out" private-marker
    check "malformed env and home pin remain unchanged ($malformed)" \
      "$(cmp -s "$T/custom-env" "$T/pre-malformed-env" &&
         cmp -s "$backend_file" "$T/pre-malformed-pin" && printf unchanged)" unchanged
  done
done
check 'installer never executes shell code from the env file' "$([ ! -e "$T/env-ran" ] && printf absent)" absent

printf 'FM_BACKEND=typo\n' > "$T/unknown-env"
out=$(FM_CONFIG_ENV="$T/unknown-env" FM_HOME="$T/unpinned" "$fm" --check 2>&1); status=$?
check 'unknown backend is not replaced by a default' "$status" 1
has 'unknown backend diagnostic names the backend' "$out" "'typo'"
has 'unknown backend diagnostic names the FirstMate checkout' "$out" "$OFFICIAL"
mv "$OFFICIAL/bin/fm-backend.sh" "$T/fm-backend.sh"
out=$(FM_CONFIG_ENV="$T/no-env" "$fm" --check 2>&1); status=$?
check 'launcher refuses a checkout without the upstream backend contract' "$status" 1
has 'missing upstream contract diagnostic names the absent library' "$out" "$OFFICIAL/bin/fm-backend.sh"
mv "$T/fm-backend.sh" "$OFFICIAL/bin/fm-backend.sh"
printf 'herdr\n' > "$backend_file"
check 'installer and launcher never invoke hc' "$(cat "$HC_LOG" 2>/dev/null)" ''

# --- foreign links are refused, never rewritten ----------------------------------
rm "$HOME/.local/bin/fm"
ln -s "$T/old-config/bin/fm" "$HOME/.local/bin/fm"
out=$("$FMC/install.sh" 2>&1); status=$?
check 'install fails on a foreign fm link' "$status" 1
has 'install names the foreign link' "$out" "$HOME/.local/bin/fm points at $T/old-config/bin/fm"
check 'foreign fm link is left untouched' "$(readlink "$HOME/.local/bin/fm")" "$T/old-config/bin/fm"

finish
