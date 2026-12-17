# shellcheck shell=bash
# Shared synthetic fixture for the firstmate-config tests. Sourced, never run.
#
# Everything lives under one mktemp directory removed on exit: a scrubbed HOME,
# TMPDIR and Git config, private bare remotes standing in for official
# FirstMate, alter, a pinned external skill pack and this standalone
# repository, and inert `pi`, `omp`, `launchctl` and runtime stubs that only
# answer the launcher's probes and record how they were called (launchctl keeps
# a loaded/unloaded state file and loads nothing). No network, real harness,
# real scheduler, real home or real Herdr is reached.
set -u

FIX_SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
T=$(mktemp -d "${TMPDIR:-/tmp}/fmc-test.XXXXXX") || exit 1
T=$(cd "$T" && pwd -P)
trap 'rm -rf -- "$T"' EXIT

export HOME="$T/home" TMPDIR="$T/tmp" XDG_CONFIG_HOME="$T/home/.config"
unset XDG_DATA_HOME FM_RETRO_SCAN FM_RETRO_PLATFORM FM_RETRO_MODEL FM_RETRO_MODEL_CMD FM_RETRO_MODEL_TIMEOUT ALTER_ROOT ALTER_REPO_URL \
  ALTER_LESSON_SHARED ALTER_LESSON_LOCAL ALTER_SKILLS_ROOT ALTER_BIN_DIR FIRSTMATE_ROOT FIRSTMATE_ORIGIN FM_HOME FM_BACKEND FM_CONFIG_ENV FM_CONFIG_ROOT \
  FM_SKILLS_ROOT FM_COMMANDS_ROOT FM_OMP_AGENTS_ROOT FM_SKILL_CACHE FM_BIN_DIR FM_PI_BIN FM_OMP_BIN \
  FM_PI_EXTENSIONS FM_FORK_ORIGIN_CWD FM_FORK_ORIGIN_IS_PROJECT PI_CODING_AGENT_DIR \
  FM_ROOT_OVERRIDE FM_DATA_OVERRIDE FM_STATE_OVERRIDE FM_CONFIG_OVERRIDE \
  GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS
export GIT_ALLOW_PROTOCOL=file GIT_CEILING_DIRECTORIES="$T"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TERMINAL_PROMPT=0
export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
export FM_LAUNCHCTL="$T/stubs/launchctl" LAUNCHCTL_LOG="$T/launchctl.log" LAUNCHCTL_STATE="$T/launchctl.state"
export LAUNCHCTL_FAIL="$T/launchctl.fail" LAUNCHCTL_STUCK="$T/launchctl.stuck" LAUNCHCTL_QUERY_FAIL="$T/launchctl.query-fail"
export LAUNCHCTL_LISTING="$T/launchctl.listing"
export HARNESS_LOG="$T/harness.log" HERDR_LOG="$T/herdr.log" HC_LOG="$T/hc.log"
mkdir -p "$HOME" "$TMPDIR" "$T/stubs" "$T/remotes"

# Availability probes answer as an authenticated catalog would; any other call
# is a Captain launch and is recorded instead of started.
cat > "$T/stubs/pi" <<'SH'
#!/usr/bin/env bash
case ${1:-} in
  --list-models) printf 'openai-codex gpt-6.2-sol 400K 128K yes yes\n'; exit 0 ;;
  auth) printf '{"status":"ready"}\n'; exit 0 ;;
  list) exit 0 ;;
esac
{
  printf 'bin=pi\ncwd=%s\nargs=%s\n' "$(pwd -P)" "$*"
  for v in FM_HOME FM_BACKEND FM_CONFIG_ROOT FM_FORK_ORIGIN_CWD FM_FORK_ORIGIN_IS_PROJECT CLAUDECODE FM_OMP_HARNESS; do
    printf '%s=%s\n' "$v" "${!v-unset}"
  done
} > "$HARNESS_LOG"
SH
cat > "$T/stubs/omp" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = models ]; then
  printf '{"models":[{"provider":"openai-codex","id":"gpt-6.2-sol","thinking":["low","medium","high"]}]}\n'
  exit 0
fi
{
  printf 'bin=omp\ncwd=%s\nargs=%s\n' "$(pwd -P)" "$*"
  for v in FM_HOME FM_BACKEND FM_CONFIG_ROOT FM_FORK_ORIGIN_CWD FM_FORK_ORIGIN_IS_PROJECT CLAUDECODE FM_OMP_HARNESS; do
    printf '%s=%s\n' "$v" "${!v-unset}"
  done
} > "$HARNESS_LOG"
SH
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "$HERDR_LOG"\n' > "$T/stubs/herdr"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "$HC_LOG"\n' > "$T/stubs/hc"
printf '#!/bin/sh\nexit 1\n' > "$T/stubs/treehouse"
printf '#!/bin/sh\nexit 1\n' > "$T/stubs/claude"
# launchctl: print answers from the state file, showing the definition the job
# was loaded from - as plist XML, or, while $LAUNCHCTL_LISTING exists, in
# launchd's own `key = value` listing, with inherited and default environment
# blocks this installer never writes (one entry each ends like a block
# opener) - and fails outright while
# $LAUNCHCTL_QUERY_FAIL exists; bootstrap loads the plist's label unless
# $LAUNCHCTL_FAIL exists; bootout unloads it unless $LAUNCHCTL_STUCK exists (an
# unload that silently fails).
cat > "$T/stubs/launchctl" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$LAUNCHCTL_LOG"
touch "$LAUNCHCTL_STATE"
case ${1:-} in
  print)
    [ ! -e "$LAUNCHCTL_QUERY_FAIL" ] || exit 1
    grep -qxF "${2##*/}" "$LAUNCHCTL_STATE" || exit 113
    if [ ! -e "$LAUNCHCTL_LISTING" ]; then cat "$LAUNCHCTL_STATE.${2##*/}" 2>/dev/null; exit 0; fi
    tr '<' '\n' < "$LAUNCHCTL_STATE.${2##*/}" | awk -v name="$2" '
      function dec(s) { gsub(/&lt;/, "<", s); gsub(/&gt;/, ">", s); gsub(/&quot;/, "\"", s); gsub(/&apos;/, "\047", s); gsub(/&amp;/, "\\&", s); return s }
      /^key>/ { k = dec(substr($0, 5)); if (k == "ProgramArguments") a = 1; else if (k == "EnvironmentVariables") e = 1; else if (e) ek = k; else last = k; next }
      /^\/array>/ { a = 0; next }
      /^\/dict>/ { e = 0; next }
      /^string>/ { v = dec(substr($0, 8)); if (a) args[++na] = v; else if (e) { env[++ne] = ek " => " v } else if (last == "StandardOutPath") so = v; else if (last == "StandardErrorPath") se = v; else if (last == "Program") prog = v; next }
      /^integer>/ { if (last == "StartInterval") iv = substr($0, 9); next }
      END { print name " = {"; print "\tactive count = 0"; print "\ttype = LaunchAgent"
            print "\tprogram = " (prog != "" ? prog : args[1]); print "\targuments = {"; for (i = 1; i <= na; i++) print "\t\t" args[i]; print "\t}"
            print "\tstdout path = " so; print "\tstderr path = " se
            print "\tinherited environment = {"; print "\t\tFM_CONFIG_ENV => /inherited/env"; print "\t\tBASH_ENV => /inherited/bashrc"; print "\t\tNOTES => Project notes = {"; print "\t}"
            print "\tdefault environment = {"; print "\t\tPATH => /usr/bin:/bin:/usr/sbin:/sbin"; print "\t\tMOTD => a = {"; print "\t}"
            print "\tenvironment = {"; for (i = 1; i <= ne; i++) print "\t\t" env[i]; print "\t\tOSLogRateLimit => 64"; print "\t\tXPC_SERVICE_NAME => label"; print "\t}"
            print "\trun interval = " iv " seconds"; print "}" }' ;;
  bootstrap)
    [ ! -e "$LAUNCHCTL_FAIL" ] || exit 5
    label=$(sed -n 's:.*<key>Label</key><string>\(.*\)</string>.*:\1:p' "$3")
    ! grep -qxF "$label" "$LAUNCHCTL_STATE" || exit 37
    printf '%s\n' "$label" >> "$LAUNCHCTL_STATE"
    cp "$3" "$LAUNCHCTL_STATE.$label" ;;
  bootout)
    grep -qxF "${2##*/}" "$LAUNCHCTL_STATE" || exit 3
    [ ! -e "$LAUNCHCTL_STUCK" ] || exit 0
    grep -vxF "${2##*/}" "$LAUNCHCTL_STATE" > "$LAUNCHCTL_STATE.t"; mv "$LAUNCHCTL_STATE.t" "$LAUNCHCTL_STATE"
    rm -f "$LAUNCHCTL_STATE.${2##*/}" ;;
esac
SH
chmod +x "$T/stubs/"*
for binary in git jq python3; do
  executable=$(command -v "$binary") || continue
  ln -s "$executable" "$T/stubs/$binary"
done
export PATH="$T/stubs:/usr/bin:/bin:/usr/sbin:/sbin"

FAILED=0
ok() { printf 'ok   - %s\n' "$1"; }
bad() { printf 'FAIL - %s\n' "$1" >&2; FAILED=1; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (expected '$3', got '$2')"; fi; }
has() { case $2 in *"$3"*) ok "$1" ;; *) bad "$1 (missing '$3' in: $2)" ;; esac; }
lacks() { case $2 in *"$3"*) bad "$1 (unexpected '$3' in: $2)" ;; *) ok "$1" ;; esac; }
finish() { [ "$FAILED" -eq 0 ] && printf 'PASS\n'; exit "$FAILED"; }

OFFICIAL_REMOTE="$T/remotes/official.git"
PACK_REMOTE="$T/remotes/agent-skills.git"
CONFIG_REMOTE="$T/remotes/firstmate-config.git"
CONFIG="$T/firstmate-config"
FMC="$CONFIG"
OFFICIAL="$HOME/Developer/tools/firstmate"
FMHOME="$HOME/.firstmate"
SKILL_CACHE="$HOME/.local/share/firstmate-config/skills-src"

seed_remote() { # <bare> <seed dir with files>
  git init -q -b main "$2"
  git -C "$2" add -A
  git -C "$2" commit -qm seed
  git init -q --bare -b main "$1"
  # A seed of more than 100 objects arrives as a pack, and the push then starts a DETACHED auto-maintenance that
  # rewrites packs while the fixture clones the remote ("hardlink different from source ... tmp_pack"): none, ever.
  git -C "$1" config receive.autogc false
  git -C "$1" config gc.auto 0
  git -C "$1" config maintenance.auto false
  git -C "$2" push -q "$1" main
}

push_change() { # <bare> <file> <content>: land a new upstream commit
  local w="$T/push.$RANDOM"
  git clone -q "$1" "$w"
  mkdir -p "$(dirname "$w/$2")"
  printf '%s\n' "$3" > "$w/$2"
  git -C "$w" add -A
  git -C "$w" commit -qm "change $2"
  git -C "$w" push -q origin main
  rm -rf -- "$w"
}

remote_tip() { git -C "$1" rev-parse refs/heads/main; }

# Official FirstMate with the four primary extensions the launcher requires;
# an external skill pack pre-cloned into the cache older installers used (so
# retired links into it can be exercised); the stand-in alter; and this
# standalone repository with its manifest pointed at those private remotes and
# their commits. No network is needed.
make_world() {
  local s="$T/seed-official" p="$T/seed-pack" d="$T/seed-firstmate-config" official_sha pack_sha
  mkdir -p "$s/bin" "$s/.pi/extensions" "$s/.omp/extensions" "$p/skills/demo-method" "$p/references" "$d"
  printf 'official firstmate\n' > "$s/AGENTS.md"
  for f in .pi/extensions/fm-primary-pi-watch.ts .pi/extensions/fm-primary-turnend-guard.ts \
    .omp/extensions/fm-primary-omp-watch.ts .omp/extensions/fm-primary-turnend-guard.ts; do
    printf '// fixture\n' > "$s/$f"
  done
  # Stand-in for upstream's read-only explicit selection and toolchain seams.
  cat > "$s/bin/fm-backend.sh" <<'SH'
FM_BACKEND_CONFIG_DIR="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"
FM_HOME=/must-not-escape-upstream-preflight
fm_backend_explicit_name() {
  if [ -n "${FM_BACKEND:-}" ]; then printf '%s\n' "$FM_BACKEND"; return; fi
  [ -f "$FM_BACKEND_CONFIG_DIR/backend" ] || return 1
  awk '{ gsub(/[[:space:]]/, ""); if (length) { print; found=1; exit } }
       END { if (!found) exit 1 }' "$FM_BACKEND_CONFIG_DIR/backend"
}
fm_backend_required_tools() {
  case "$1" in
    hc|herdr) printf '%s jq treehouse\n' "$1" ;;
    *) return 1 ;;
  esac
}
fm_backend_required_tool_available() { command -v "$2" >/dev/null 2>&1; }
SH
  seed_remote "$OFFICIAL_REMOTE" "$s"
  official_sha=$(remote_tip "$OFFICIAL_REMOTE")

  printf -- '---\nname: demo-method\ndescription: fixture\n---\nRead ../../references/checklist.md\n' \
    > "$p/skills/demo-method/SKILL.md"
  printf 'checklist\n' > "$p/references/checklist.md"
  seed_remote "$PACK_REMOTE" "$p"
  pack_sha=$(remote_tip "$PACK_REMOTE")
  git clone -q "$PACK_REMOTE" "$SKILL_CACHE/addyosmani-agent-skills"
  git -C "$SKILL_CACHE/addyosmani-agent-skills" checkout -q "$pack_sha"

  make_alter_remote
  (cd "$FIX_SRC" && tar cf - --exclude ./.git --exclude ./tests .) | (cd "$d" && tar xf -)
  awk -F '\t' -v OFS='\t' -v url="$OFFICIAL_REMOTE" -v sha="$official_sha" \
      -v aurl="$ALTER_REMOTE" -v asha="$(remote_tip "$ALTER_REMOTE")" '
    $1 == "firstmate_repo" { $2 = url } $1 == "firstmate_validated_commit" { $2 = sha }
    $1 == "alter_repo" { $2 = aurl } $1 == "alter_validated_commit" { $2 = asha } { print }' \
    "$FIX_SRC/firstmate/stack-manifest.tsv" > "$d/firstmate/stack-manifest.tsv"
  seed_remote "$CONFIG_REMOTE" "$d"
  git clone -q "$CONFIG_REMOTE" "$CONFIG"
}

ALTER="$HOME/Developer/tools/alter"
# A stand-in for alter's own installer: links its skill and the one pinned pack
# skill its lock names, honors ALTER_SKILLS_ROOT, and records each call.
# $HOME/alter-install-fails makes the install fail before it links anything (as
# an offline pack clone would), $HOME/alter-install-fails-late after it has
# linked; $HOME/alter-drops-ledger makes it remove the fleet ledger flag, a
# change only the outer verify can see.
make_alter() {
  mkdir -p "$ALTER/skills/alter/scripts" "$ALTER/bin" "$ALTER/packs/demo-method"
  printf -- '---\nname: alter\ndescription: fixture\n---\n' > "$ALTER/skills/alter/SKILL.md"
  printf -- '---\nname: demo-method\ndescription: fixture\n---\n' > "$ALTER/packs/demo-method/SKILL.md"
  printf 'fixture:demo\taddyosmani/agent-skills\t%s\tskills/demo-method\tdemo-method\n' \
    0123456789abcdef0123456789abcdef01234567 > "$ALTER/skills/external.lock"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "$HOME/alter-bin.log"\n' > "$ALTER/bin/alter"
  printf '#!/bin/sh\nALTER_LESSON_LOCAL=1 exec "$(dirname "$0")/../../../bin/alter" lesson "$@"\n' > "$ALTER/skills/alter/scripts/lesson"
  chmod +x "$ALTER/skills/alter/scripts/lesson"
  cat > "$ALTER/install.sh" <<'SH'
#!/usr/bin/env bash
root=$(cd "$(dirname "$0")" && pwd -P)
skills="${ALTER_SKILLS_ROOT:-$HOME/.agents/skills}"
printf 'alter-install %s skills=%s\n' "${1:-reconcile}" "$skills" >> "$HOME/alter-calls.log"
target_for() { case $1 in alter) printf '%s/skills/alter' "$root" ;; *) printf '%s/packs/%s' "$root" "$1" ;; esac; }
case ${1:-} in
  --verify)
    d=0
    for l in alter demo-method; do
      [ "$(readlink "$skills/$l" 2>/dev/null)" = "$(target_for "$l")" ] || { printf '  DRIFT   link %s\n' "$skills/$l"; d=$((d + 1)); }
    done
    printf 'verify: %s drift item(s), 0 failure(s)\n' "$d"; [ "$d" -eq 0 ]; exit ;;
esac
[ ! -e "$HOME/alter-install-fails" ] || { printf '  FAIL    cannot clone a pack\ninstall: 0 change(s), 1 failure(s)\n'; exit 1; }
[ ! -e "$HOME/alter-drops-ledger" ] || rm -f "$HOME/.firstmate/config/fleet-ledger"
mkdir -p "$skills"
for l in alter demo-method; do
  t=$(target_for "$l")
  if [ -L "$skills/$l" ]; then [ "$(readlink "$skills/$l")" = "$t" ] || { printf '  FAIL    %s is not ours\n' "$skills/$l"; exit 1; }
  elif [ -e "$skills/$l" ]; then exit 1
  else ln -s "$t" "$skills/$l"
  fi
done
[ ! -e "$HOME/alter-install-fails-late" ] || { printf '  FAIL    a later step failed\ninstall: 2 change(s), 1 failure(s)\n'; exit 1; }
printf 'install: done\n'
SH
  chmod +x "$ALTER/install.sh" "$ALTER/bin/alter"
}

# The stand-in alter's private remote, which install.sh clones on a fresh
# machine; the manifest pins its seed commit as the reviewed one.
ALTER_REMOTE="$T/remotes/alter.git"
make_alter_remote() {
  local real=$ALTER
  ALTER="$T/seed-alter" make_alter
  ALTER="$T/seed-alter"; seed_remote "$ALTER_REMOTE" "$ALTER"; ALTER=$real
}
# make_alter_repo: an installed alter checkout tracking that remote (install.sh
# normally clones it; this keeps the cases that need one explicit).
make_alter_repo() {
  [ -d "$ALTER/.git" ] || git clone -q "$ALTER_REMOTE" "$ALTER"
}

install_world() { make_world && "$FMC/install.sh" > "$T/install.out" 2>&1; }
