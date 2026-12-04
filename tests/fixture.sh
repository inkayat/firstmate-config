# shellcheck shell=bash
# Shared synthetic fixture for the firstmate-config tests. Sourced, never run.
#
# Everything lives under one mktemp directory removed on exit: a scrubbed HOME,
# TMPDIR and Git config, private bare remotes standing in for official
# FirstMate, a pinned external skill pack and this standalone repository, and
# inert `pi`, `omp` and runtime stubs that only answer the launcher's
# availability probes and record how they were called. No network, real
# harness, real home or real Herdr is reached.
set -u

FIX_SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
T=$(mktemp -d "${TMPDIR:-/tmp}/fmc-test.XXXXXX") || exit 1
T=$(cd "$T" && pwd -P)
trap 'rm -rf -- "$T"' EXIT

export HOME="$T/home" TMPDIR="$T/tmp" XDG_CONFIG_HOME="$T/home/.config"
unset XDG_DATA_HOME FIRSTMATE_ROOT FIRSTMATE_ORIGIN FM_HOME FM_BACKEND FM_CONFIG_ENV FM_CONFIG_ROOT \
  FM_SKILLS_ROOT FM_COMMANDS_ROOT FM_OMP_AGENTS_ROOT FM_SKILL_CACHE FM_BIN_DIR FM_PI_BIN FM_OMP_BIN \
  FM_PI_EXTENSIONS FM_FORK_ORIGIN_CWD FM_FORK_ORIGIN_IS_PROJECT PI_CODING_AGENT_DIR \
  FM_ROOT_OVERRIDE FM_DATA_OVERRIDE FM_STATE_OVERRIDE FM_CONFIG_OVERRIDE \
  GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS
export GIT_ALLOW_PROTOCOL=file GIT_CEILING_DIRECTORIES="$T"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TERMINAL_PROMPT=0
export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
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

# Claim round <step>#<run> of role alias <role> the way the engine assigns it and print "<worker> <session>":
# the bound task for an await or send, or a fresh fixture task (one that never served the run) for a launch.
fixture_claim() { # <engine> <workflow> <state> <round> <role>
  local w=$1 wf=$2 st=$3 round=$4 role=$5 worker slot_round session next n=1
  read -r worker slot_round session < <(jq -r --arg r "$role" \
    '.slots[$r] | "\(.worker // "-") \(.round // "-") \(.session // "-")"' "$st")
  if [ "$worker" = - ]; then next=launch
  elif [ "$slot_round" = "$round" ]; then next=await
  else
    next=$("$w" next "$wf" "$st" | jq -r --arg r "$round" \
      '([.fork.members[]? | select(.round == $r) | .assignment.next] | first) // .assignment.next') || return
  fi
  if [ "$next" = launch ]; then
    worker="fixture-$role"
    while jq -e --arg w "$worker" 'any(.history[]; .worker == $w)' "$st" >/dev/null; do
      n=$((n + 1)); worker="fixture-$role-$n"
    done
    session="fixture-session-${worker#fixture-}"
    "$w" next "$wf" "$st" --worker "$worker" --round "$round" >/dev/null || return
    "$w" next "$wf" "$st" --worker "$worker" --round "$round" --session "$session" >/dev/null || return
  elif [ "$next" = send ] || [ "$session" = - ]; then
    [ "$session" != - ] || session="fixture-session-${worker#fixture-}"
    "$w" next "$wf" "$st" --worker "$worker" --round "$round" --session "$session" >/dev/null || return
  fi
  printf '%s %s\n' "$worker" "$session"
}

# Drive the real claim/record contract for scripted outcomes, without a runtime.
fixture_work_result() { # <engine> <workflow> <state> <result flags...>
  local w=$1 wf=$2 st=$3 role round claimed
  shift 3
  if [ -f "$st" ]; then
    read -r role round < <(jq -r '
      select((.engine == 3 or .engine == 4 or .engine == 5) and .status == "running")
      | .definition.steps[.current].role as $role | select($role != null)
      | "\($role) \(.current)#\(.runs[.current])"
    ' "$st") || role=''
    if [ -n "$role" ]; then
      claimed=$(fixture_claim "$w" "$wf" "$st" "$round" "$role") || return
      set -- --worker "${claimed% *}" --round "$round" --session "${claimed#* }" "$@"
    fi
  fi
  "$w" next "$wf" "$st" "$@"
}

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
# an external skill pack shaped like addyosmani/agent-skills, whose skill
# reads an ancestor-relative reference; and this standalone repository with its
# manifest and lock pointed at those private remotes. The pack is pre-cloned
# at its pin, as an earlier install would leave it, so no network is needed.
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

  (cd "$FIX_SRC" && tar cf - --exclude ./.git --exclude ./tests .) | (cd "$d" && tar xf -)
  awk -F '\t' -v OFS='\t' -v url="$OFFICIAL_REMOTE" -v sha="$official_sha" '
    $1 == "firstmate_repo" { $2 = url } $1 == "firstmate_validated_commit" { $2 = sha } { print }' \
    "$FIX_SRC/firstmate/stack-manifest.tsv" > "$d/firstmate/stack-manifest.tsv"
  printf 'fixture:demo\taddyosmani/agent-skills\t%s\tskills/demo-method\tdemo-method\n' "$pack_sha" \
    > "$d/skills/external.lock"
  mkdir -p "$d/skills/demo-local"
  printf -- '---\nname: demo-local\ndescription: fixture\n---\n' > "$d/skills/demo-local/SKILL.md"
  seed_remote "$CONFIG_REMOTE" "$d"
  git clone -q "$CONFIG_REMOTE" "$CONFIG"
}

install_world() { make_world && "$FMC/install.sh" > "$T/install.out" 2>&1; }
