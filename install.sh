#!/usr/bin/env bash
# install.sh - reconcile this machine with this standalone firstmate-config
# repository. No dotfiles checkout or dotfiles installer is used.
#
# Rerunning is the normal case, not the exception: every step below states a
# desired end state and makes only the change needed to reach it, so a second
# run prints the same report and touches nothing. Existing runtime backend
# pins and the machine-owned $FM_HOME/data/captain.md are not replaced.
#
#   1. checks the toolchain
#   2. clones the selected FirstMate distribution if missing; existing sources are report-only
#   3. creates the machine-local operational home
#   4. writes ~/.config/firstmate-config/env, the machine-local resolution
#   5. seeds the selected runtime backend only when config/backend has no pin
#   6. links the dispatch profile and seeds the captain file; turns on
#      FirstMate's fleet ledger and schedules bin/fm-retro-scan (launchd on
#      macOS; FM_RETRO_SCAN=off opts out)
#   7. clones the alter worker agent if missing (ALTER_ROOT=none opts out),
#      reconciles it through alter's own install.sh, and
#      removes retired links this repository used to own (role agents, shared
#      skills and pinned packs that alter now installs)
#   8. links the fm launcher onto PATH
#
# What it never does: store a credential, touch a project repository, or modify
# anything tracked in the official FirstMate checkout.
#
# Usage:
#   ./install.sh                   reconcile
#   ./install.sh --verify          report drift without changing anything
#   ./install.sh --reseed-captain  reconcile, and replace data/captain.md with
#                                  the current template (the old file is kept
#                                  as data/captain.md.bak-<UTC timestamp>)
#   ./install.sh --rollback        undo what this layout added to the machine
#                                  (retro scan job, a fleet ledger flag it
#                                  turned on, alter's links, the reseeded
#                                  captain file) before checking out an older
#                                  firstmate-config; touches nothing else
set -u

CONFIG_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
top=$(git -C "$CONFIG_ROOT" rev-parse --show-toplevel 2>/dev/null) || top=''
if [ -z "$top" ] || [ "$(cd "$top" && pwd -P)" != "$CONFIG_ROOT" ]; then
  printf 'install: firstmate-config must be a standalone Git root; nothing was changed\n' >&2
  exit 1
fi
# shellcheck source=firstmate/fm-stack-manifest.sh
. "$CONFIG_ROOT/firstmate/fm-stack-manifest.sh"
if ! stack_manifest_load "$CONFIG_ROOT/firstmate/stack-manifest.tsv"; then
  printf 'install: %s\n' "$SM_LOAD_ERROR" >&2
  exit 1
fi
FIRSTMATE_ROOT="${FIRSTMATE_ROOT:-$HOME/Developer/tools/firstmate}"
FM_HOME="${FM_HOME:-$HOME/.firstmate}"
ENV_FILE="${FM_CONFIG_ENV:-$HOME/.config/firstmate-config/env}"
SKILLS_ROOT="${FM_SKILLS_ROOT:-$HOME/.agents/skills}"
AGENTS_ROOT="${FM_OMP_AGENTS_ROOT:-$HOME/.omp/agent/agents}"
# Where earlier versions of this installer cloned pinned skill packs. Links into
# it are retired here once alter, which owns those packs now, is installed.
OLD_SKILL_CACHE="${FM_SKILL_CACHE:-$HOME/.local/share/firstmate-config/skills-src}"
# ALTER_ROOT: the caller's value, else the one this installer recorded in the
# env file (a literal line it writes itself), else the default. Recording it
# there is what lets fm update and the scheduled scan see a non-default path or
# the ALTER_ROOT=none opt-out.
[ -n "${ALTER_ROOT:-}" ] || ALTER_ROOT=$(sed -n 's/^ALTER_ROOT="\(.*\)"$/\1/p' "$ENV_FILE" 2>/dev/null | tail -1)
ALTER_ROOT="${ALTER_ROOT:-$HOME/Developer/tools/alter}"
ALTER_REPO_URL="${ALTER_REPO_URL:-https://github.com/inkayat/alter.git}"
BIN_DIR="${FM_BIN_DIR:-$HOME/.local/bin}"
# Every git probe below inspects a repository it must not silently write to
# (an existing official checkout it never updates); a clone still needs a
# real write, which this setting does not affect.
export GIT_OPTIONAL_LOCKS=0

VERIFY=0
RESEED_CAPTAIN=0
ROLLBACK=0
case ${1:-} in
  '') ;;
  --verify) VERIFY=1 ;;
  --reseed-captain) RESEED_CAPTAIN=1 ;;
  --rollback) ROLLBACK=1 ;;
  *) printf 'install: unknown argument %s (expected --verify, --reseed-captain or --rollback)\n' "$1" >&2; exit 2 ;;
esac
RETRO_LABEL=com.firstmate-config.retro-scan
RETRO_PLIST="$HOME/Library/LaunchAgents/$RETRO_LABEL.plist"
LAUNCHCTL="${FM_LAUNCHCTL:-launchctl}"
LEDGER_FLAG="$FM_HOME/config/fleet-ledger"
# Present only when this installer turned the ledger on, so a rollback never
# switches off a ledger the user enabled.
LEDGER_MARKER="$FM_HOME/config/.fleet-ledger-by-firstmate-config"

changed=0
failed=0
ok()      { printf '  ok      %s\n' "$1"; }
changedf() { printf '  changed %s\n' "$1"; changed=$((changed + 1)); }
driftf()  { printf '  DRIFT   %s\n' "$1"; changed=$((changed + 1)); }
warn()    { printf '  warn    %s\n' "$1"; }
failf()   { printf '  FAIL    %s\n' "$1" >&2; failed=1; }
step()    { printf '\n%s\n' "$1"; }

# act <description> -- runs the body unless --verify, reporting either way.
would() { # <description>
  if [ "$VERIFY" -eq 1 ]; then driftf "$1"; return 1; fi
  return 0
}

# --- rollback: undo this layout's machine changes, then stop ------------------
if [ "$ROLLBACK" -eq 1 ]; then
  step 'rollback: undo what this layout added to the machine'
  if [ -f "$RETRO_PLIST" ] && grep -q 'Written by firstmate-config/install.sh' "$RETRO_PLIST"; then
    "$LAUNCHCTL" bootout "gui/$(id -u)/$RETRO_LABEL" >/dev/null 2>&1 || true
    if rm -f "$RETRO_PLIST"; then changedf "unloaded and removed the retro scan job $RETRO_LABEL"; else failf "cannot remove $RETRO_PLIST"; fi
  else
    ok 'no retro scan job of ours'
  fi
  if [ -f "$LEDGER_MARKER" ]; then
    if rm -f "$LEDGER_FLAG" "$LEDGER_MARKER"; then changedf 'turned the fleet ledger back off (this installer had turned it on)'; else failf "cannot remove $LEDGER_FLAG"; fi
  elif [ -e "$LEDGER_FLAG" ]; then
    ok 'fleet ledger was on before this layout; left on'
  fi
  if [ "$ALTER_ROOT" != none ] && [ -x "$ALTER_ROOT/install.sh" ]; then
    alter_out=$("$ALTER_ROOT/install.sh" --uninstall 2>&1); alter_status=$?
    printf '%s\n' "$alter_out" | sed 's/^/  alter | /'
    case $alter_status in
      0) ok "alter's links removed (the checkout at $ALTER_ROOT and its observations stay)" ;;
      2) failf "this alter has no --uninstall; update alter (git -C $ALTER_ROOT pull --ff-only) and re-run" ;;
      *) failf "alter's uninstall failed" ;;
    esac
  fi
  # Older installers accept only the env fields they wrote; drop ALTER_ROOT.
  if [ -f "$ENV_FILE" ] && grep -q '^ALTER_ROOT=' "$ENV_FILE"; then
    if sed -e '/^ALTER_ROOT=/d' -e 's/^\(export .*\) ALTER_ROOT\(.*\)$/\1\2/' "$ENV_FILE" > "$ENV_FILE.tmp" && mv "$ENV_FILE.tmp" "$ENV_FILE"; then
      changedf "removed ALTER_ROOT from $ENV_FILE for older installers"
    else
      failf "cannot rewrite $ENV_FILE"
    fi
  fi
  captain="$FM_HOME/data/captain.md"
  latest=$(ls -1 "$FM_HOME"/data/captain.md.bak-* 2>/dev/null | sort | tail -1)
  if [ -n "$latest" ]; then
    kept="$captain.reset-$(date -u +%Y%m%dT%H%M%SZ)"
    if { [ ! -e "$captain" ] || mv "$captain" "$kept"; } && cp "$latest" "$captain"; then
      changedf "restored data/captain.md from $(basename "$latest") (the reset version is kept as $(basename "$kept"))"
    else
      failf "cannot restore $captain from $latest"
    fi
  else
    ok 'no captain backup to restore; data/captain.md left as is'
  fi
  printf '\nrollback: %s change(s), %s failure(s)\n' "$changed" "$failed"
  if [ "$failed" -eq 0 ]; then
    printf 'Next: check out the firstmate-config commit you want (git -C %s log --oneline), run its ./install.sh, then restart fm.\n' "$CONFIG_ROOT"
  fi
  [ "$failed" -eq 0 ]
  exit
fi

# --- 1. toolchain -----------------------------------------------------------
step '1. toolchain'
for tool in git pi omp; do
  if command -v "$tool" >/dev/null 2>&1; then
    ok "$tool present"
  else
    failf "$tool is required and not on PATH"
  fi
done
for tool in gh bun; do
  if command -v "$tool" >/dev/null 2>&1; then
    ok "$tool present"
  else
    warn "$tool is not on PATH; it is needed for full fleet behavior"
  fi
done
[ "$failed" -eq 0 ] || { printf '\ninstall: missing required tools\n' >&2; exit 1; }

# --- 2. FirstMate distribution -----------------------------------------------
step '2. FirstMate distribution checkout'
if [ -f "$FIRSTMATE_ROOT/AGENTS.md" ]; then
  ok "present at $FIRSTMATE_ROOT"
  head_sha=$(git -C "$FIRSTMATE_ROOT" rev-parse --short HEAD 2>/dev/null || printf 'unknown')
  dirty=$(git -C "$FIRSTMATE_ROOT" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
  ok "at $head_sha, $dirty tracked modifications"
  [ "$dirty" = 0 ] || warn 'the FirstMate checkout has local modifications; preserve them before migrating'
  # Report-only: an already-present checkout is never updated, rewound, or
  # re-pinned here, no matter how it relates to the validated baseline.
  relation=$(stack_commit_relation "$FIRSTMATE_ROOT" "$SM_FIRSTMATE_COMMIT")
  case $relation in
    exact) ok "matches the validated baseline commit $SM_FIRSTMATE_COMMIT" ;;
    descendant) warn "ahead of the validated baseline commit $SM_FIRSTMATE_COMMIT (unvalidated; not changed automatically)" ;;
    ancestor) warn "behind the validated baseline commit $SM_FIRSTMATE_COMMIT (not updated automatically; fm update fast-forwards it)" ;;
    diverged) warn "history has diverged from the validated baseline commit $SM_FIRSTMATE_COMMIT" ;;
    *) warn "relationship to the validated baseline commit $SM_FIRSTMATE_COMMIT is unknown (that commit is not in this checkout's local history)" ;;
  esac
  source_url=$(git -C "$FIRSTMATE_ROOT" remote get-url origin 2>/dev/null || true)
  source_branch=$(git -C "$FIRSTMATE_ROOT" symbolic-ref --quiet --short HEAD 2>/dev/null || true)
  source_head=$(git -C "$FIRSTMATE_ROOT" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)
  if [ "$source_url" != "$SM_FIRSTMATE_REPO" ] || [ "$source_branch" != "$SM_FIRSTMATE_BRANCH" ] || [ "$source_head" != "origin/$SM_FIRSTMATE_BRANCH" ]; then
    warn "source migration needed: expected $SM_FIRSTMATE_REPO branch $SM_FIRSTMATE_BRANCH and origin/HEAD=origin/$SM_FIRSTMATE_BRANCH; existing checkout left unchanged (see README.md \"Moving a fork installation to official\")"
  fi
elif would "clone $SM_FIRSTMATE_REPO into $FIRSTMATE_ROOT, pinned to $SM_FIRSTMATE_COMMIT"; then
  mkdir -p "$(dirname "$FIRSTMATE_ROOT")" || failf "cannot create $(dirname "$FIRSTMATE_ROOT")"
  if git clone -q --branch "$SM_FIRSTMATE_BRANCH" "$SM_FIRSTMATE_REPO" "$FIRSTMATE_ROOT" \
     && git -C "$FIRSTMATE_ROOT" merge-base --is-ancestor "$SM_FIRSTMATE_COMMIT" "origin/$SM_FIRSTMATE_BRANCH" \
     && git -C "$FIRSTMATE_ROOT" checkout -q -B "$SM_FIRSTMATE_BRANCH" "$SM_FIRSTMATE_COMMIT" \
     && git -C "$FIRSTMATE_ROOT" branch --set-upstream-to="origin/$SM_FIRSTMATE_BRANCH" "$SM_FIRSTMATE_BRANCH" >/dev/null \
     && git -C "$FIRSTMATE_ROOT" remote set-head origin "$SM_FIRSTMATE_BRANCH"; then
    changedf "cloned FirstMate into $FIRSTMATE_ROOT, pinned to $SM_FIRSTMATE_COMMIT on $SM_FIRSTMATE_BRANCH"
  else
    failf "could not clone $SM_FIRSTMATE_REPO and pin it to $SM_FIRSTMATE_COMMIT"
    # Never leave a half-cloned or unpinned checkout behind for the next run
    # to mistake for a genuine, present install: a partial clone/pin failure
    # must not be reportable as success on a later run.
    rm -rf "$FIRSTMATE_ROOT"
  fi
fi

# The installer owns this file's literal assignment format. Do not source
# shell code here: in particular, --verify must not run machine-local commands.
read_env_backend() {
  local line pin= line_number=0
  # Retired vault fields were generated by older installers and are read only
  # as syntax; reconciliation omits them from the new env file.
  local fields='FIRSTMATE_ROOT|FM_CONFIG_ROOT|FM_HOME|FM_BACKEND|ALTER_ROOT|FM_VAULT_ROOT|FM_SKILL_VAULT_ROOT'
  local comment='^[[:blank:]]*(#.*)?$'
  local export_line="^[[:blank:]]*export([[:blank:]]+($fields))+([[:blank:]]+#.*)?[[:blank:]]*$"
  local assignment="^[[:blank:]]*(export[[:blank:]]+)?($fields)=(\"([^\"]*)\"|'([^']*)'|([[:alnum:]_./-]*))([[:blank:]]+#.*)?[[:blank:]]*$"
  [ -e "$ENV_FILE" ] || [ -L "$ENV_FILE" ] || return 0
  if [ ! -f "$ENV_FILE" ] || [ ! -r "$ENV_FILE" ]; then
    printf 'cannot safely read backend pin from %s; expected a readable file; left unchanged\n' "$ENV_FILE" >&2
    return 1
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    line_number=$((line_number + 1))
    if [[ $line =~ $comment || $line =~ $export_line ]]; then continue; fi
    if [[ ! $line =~ $assignment ]] || [[ ${BASH_REMATCH[4]:-} == *[\\\$\`]* ]]; then
      printf 'cannot safely read backend pin from %s:%s; expected literal firstmate-config env assignments; left unchanged\n' \
        "$ENV_FILE" "$line_number" >&2
      return 1
    fi
    if [ "${BASH_REMATCH[2]}" = FM_BACKEND ]; then
      pin=${BASH_REMATCH[4]:-${BASH_REMATCH[5]:-${BASH_REMATCH[6]:-}}}
    fi
  done < "$ENV_FILE"
  printf '%s' "$pin"
}

step 'Runtime backend toolchain'
backend_selection=
if [ "$failed" -ne 0 ]; then
  exit 1
elif [ ! -f "$FIRSTMATE_ROOT/AGENTS.md" ] && [ "$VERIFY" -eq 1 ]; then
  warn "backend tools were not checked: FirstMate is not installed at $FIRSTMATE_ROOT"
else
  # shellcheck source=firstmate/fm-captain-lib.sh
  . "$CONFIG_ROOT/firstmate/fm-captain-lib.sh"
  if ! env_pin=$(read_env_backend 2>&1); then
    failf "$env_pin"
    exit 1
  fi
  if ! backend_selection=$(captain_backend_preflight "$FIRSTMATE_ROOT" "$FM_HOME/config" "$env_pin" "$ENV_FILE" 2>&1); then
    failf "$backend_selection"
    exit 1
  fi
  IFS=' ' read -r FM_BACKEND home_pin <<< "$backend_selection"
  ok "$FM_BACKEND backend tools present"
fi

# --- 3. operational home ----------------------------------------------------
step '3. machine-local operational home'
if [ -e "$FM_HOME/.fm-secondmate-home" ]; then
  failf "$FM_HOME is a secondmate home and cannot be a captain home"
  exit 1
else
  for dir in state data config projects; do
    if [ -d "$FM_HOME/$dir" ]; then
      ok "$FM_HOME/$dir"
    elif would "create $FM_HOME/$dir"; then
      if mkdir -p "$FM_HOME/$dir"; then changedf "created $FM_HOME/$dir"; else failf "cannot create $FM_HOME/$dir"; fi
    fi
  done
fi

# --- 4. machine-local environment -------------------------------------------
write_env_file() { # -> prints ok|drift|changed|fail
  local env_body
  env_body=$(cat <<EOF
# Written by firstmate-config/install.sh. Machine-local: never commit this.
FIRSTMATE_ROOT="$FIRSTMATE_ROOT"
FM_CONFIG_ROOT="$CONFIG_ROOT"
FM_HOME="$FM_HOME"
FM_BACKEND="$FM_BACKEND"
ALTER_ROOT="$ALTER_ROOT"
export FIRSTMATE_ROOT FM_CONFIG_ROOT FM_HOME FM_BACKEND ALTER_ROOT
EOF
  )
  if [ -f "$ENV_FILE" ] && [ "$(cat "$ENV_FILE")" = "$env_body" ]; then printf ok; return; fi
  if [ "$VERIFY" -eq 1 ]; then printf drift; return; fi
  if mkdir -p "$(dirname "$ENV_FILE")" && printf '%s\n' "$env_body" > "$ENV_FILE"; then
    printf changed
  else
    printf fail
  fi
}

step '4. machine-local environment'
if [ -n "$backend_selection" ]; then
  case $(write_env_file) in
    ok) ok "$ENV_FILE" ;;
    drift) driftf "write $ENV_FILE" ;;
    changed) changedf "wrote $ENV_FILE" ;;
    *) failf "cannot write $ENV_FILE" ;;
  esac
fi

# --- 5. runtime backend -----------------------------------------------------
step '5. runtime backend'
backend_file="$FM_HOME/config/backend"
if [ -n "$backend_selection" ]; then
  if [ -n "$home_pin" ]; then
    ok "config/backend is $home_pin"
  elif would "set config/backend to $FM_BACKEND"; then
    if printf '%s\n' "$FM_BACKEND" > "$backend_file"; then
      changedf "set config/backend to $FM_BACKEND"
    else
      failf "cannot write $backend_file"
    fi
  fi
fi

# --- 6. dispatch profiles and captain file ---------------------------------
step '6. dispatch profiles and captain file'
# Shared links are stored relative to their own directory, so a moved HOME or
# another machine's HOME spelling keeps them valid. A source is linkable only
# when it exists and its physical path (parent directories resolved, its own
# final component never followed) stays inside the tree it was named under:
# this checkout. An existing link is current when
# its link chain reaches that physical path without any hop leaving that tree,
# however it is spelled - absolute, relative, or through an alias inside the
# tree - and is then left untouched. Any other existing link - wrong, broken,
# or through a foreign alias - is a failure that is never rewritten: a name
# alone proves nothing about who owns the link.
physical() { # <path> -> <path> with its parent directories resolved
  local dir
  case $(basename "$1") in
    # A terminal . or .. names a directory, not an entry: resolve it whole.
    .|..) (CDPATH='' cd -P "$1" 2>/dev/null && pwd -P); return ;;
  esac
  dir=$(CDPATH='' cd -P "$(dirname "$1")" 2>/dev/null && pwd -P) || return 1
  printf '%s/%s\n' "${dir%/}" "$(basename "$1")"
}
owned_source() { # <target> ; sets OWNED_ROOT and OWNED, fails when missing or outside its tree
  OWNED_ROOT='' OWNED=''
  case $1 in
    "$CONFIG_ROOT"/*) OWNED_ROOT=$CONFIG_ROOT ;;
    *) return 1 ;;
  esac
  [ -e "$1" ] || return 1
  OWNED_ROOT=$(CDPATH='' cd -P "$OWNED_ROOT" 2>/dev/null && pwd -P) || return 1
  OWNED=$(physical "$1") || return 1
  case $OWNED in "$OWNED_ROOT"/*) return 0 ;; esac
  return 1
}
reaches_owned() { # <link> ; its chain reaches $OWNED and never leaves $OWNED_ROOT
  local p=$1 text hop n=0
  while [ "$n" -lt 40 ]; do
    text=$(readlink "$p") || return 1
    case $text in /*) hop=$text ;; *) hop="$(dirname "$p")/$text" ;; esac
    hop=$(physical "$hop") || return 1
    [ "$hop" != "$OWNED" ] || return 0
    case $hop in "$OWNED_ROOT"/*) ;; *) return 1 ;; esac
    [ -L "$hop" ] || return 1
    p=$hop
    n=$((n + 1))
  done
  return 1
}
relative_to() { # <physical dir> <physical path> -> <path> spelled from <dir>
  local from=${1%/}/ up=''
  while [ "${2#"$from"}" = "$2" ]; do
    from=${from%/*/}/
    up="../$up"
  done
  printf '%s%s\n' "$up" "${2#"$from"}"
}
link_to() { # <target> <link> ; creates a missing link, never rewrites an existing one
  local target=$1 link=$2 dir
  if ! owned_source "$target"; then
    failf "$target is missing or outside its own tree; not linking $link"
    return 0
  fi
  if [ -L "$link" ]; then
    if reaches_owned "$link"; then
      ok "$link"
    else
      failf "$link points at $(readlink "$link"), not $target; leaving it alone (remove it to relink)"
    fi
    return 0
  fi
  if [ -e "$link" ]; then
    warn "$link exists and is not one of ours; leaving it alone"
    return 0
  fi
  would "link $link -> $target" || return 0
  mkdir -p "$(dirname "$link")"
  if dir=$(CDPATH='' cd -P "$(dirname "$link")" 2>/dev/null && pwd -P) \
     && ln -s "$(relative_to "$dir" "$OWNED")" "$link"; then
    changedf "linked $link"
  else
    failf "cannot link $link"
  fi
}
link_to "$CONFIG_ROOT/firstmate/crew-dispatch.json" "$FM_HOME/config/crew-dispatch.json"

captain="$FM_HOME/data/captain.md"
if [ "$RESEED_CAPTAIN" -eq 1 ] && [ -e "$captain" ]; then
  backup="$captain.bak-$(date -u +%Y%m%dT%H%M%SZ)"
  if mv "$captain" "$backup" && cp "$CONFIG_ROOT/firstmate/captain.md" "$captain"; then
    changedf "reseeded data/captain.md from the template (previous copy: $backup)"
  else
    failf "cannot reseed $captain"
  fi
elif [ -e "$captain" ]; then
  ok 'data/captain.md exists; leaving this machine'"'"'s copy alone'
  # The pre-reset template pointed the Captain at a policy layer and workflow
  # engine that no longer exist. Never rewrite it silently: say how to.
  if grep -q 'primary-policy.md\|fm-workflow' "$captain" 2>/dev/null; then
    warn 'data/captain.md still points at the retired policy/workflow layer; run ./install.sh --reseed-captain (keeps a backup), then re-add any personal lines'
  fi
elif would 'seed data/captain.md from the template'; then
  if cp "$CONFIG_ROOT/firstmate/captain.md" "$captain"; then
    changedf 'seeded data/captain.md'
  else
    failf "cannot write $captain"
  fi
fi

# --- 6b. fleet ledger and the retro scan -------------------------------------
step '6b. fleet ledger and retro scan'
# FirstMate's opt-in ledger is the data bin/fm-retro-scan learns from; the scan
# itself runs on a schedule, outside any Captain turn.
if [ -e "$LEDGER_FLAG" ]; then
  ok 'fleet ledger is on (config/fleet-ledger)'
elif would 'turn on the fleet ledger (config/fleet-ledger)'; then
  if : > "$LEDGER_FLAG" && : > "$LEDGER_MARKER"; then changedf 'turned on the fleet ledger (config/fleet-ledger)'; else failf "cannot write $LEDGER_FLAG"; fi
fi
retro_platform="${FM_RETRO_PLATFORM:-$(uname -s)}"
if [ "${FM_RETRO_SCAN:-on}" = off ]; then
  ok 'retro scan schedule disabled on this machine (FM_RETRO_SCAN=off)'
elif [ "$retro_platform" != Darwin ]; then
  warn "no launchd here: schedule $CONFIG_ROOT/bin/fm-retro-scan every few hours (cron or a systemd timer)"
else
  plist=$RETRO_PLIST
  plist_body=$(cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<!-- Written by firstmate-config/install.sh: bin/fm-retro-scan every three hours. -->
<plist version="1.0">
<dict>
  <key>Label</key><string>$RETRO_LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$CONFIG_ROOT/bin/fm-retro-scan</string></array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$BIN_DIR:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin</string>
    <key>FM_CONFIG_ENV</key><string>$ENV_FILE</string>
  </dict>
  <key>StartInterval</key><integer>10800</integer>
  <key>StandardOutPath</key><string>$FM_HOME/state/retro-scan.log</string>
  <key>StandardErrorPath</key><string>$FM_HOME/state/retro-scan.log</string>
</dict>
</plist>
EOF
  )
  if [ -f "$plist" ] && [ "$(cat "$plist")" = "$plist_body" ]; then
    ok "launchd job $RETRO_LABEL"
  elif would "write and load the launchd job $plist"; then
    if mkdir -p "$(dirname "$plist")" && printf '%s\n' "$plist_body" > "$plist"; then
      "$LAUNCHCTL" bootout "gui/$(id -u)/$RETRO_LABEL" >/dev/null 2>&1 || true
      if "$LAUNCHCTL" bootstrap "gui/$(id -u)" "$plist" >/dev/null 2>&1; then
        changedf "loaded launchd job $RETRO_LABEL (every 3 hours)"
      else
        failf "wrote $plist but launchctl could not load it"
      fi
    else
      failf "cannot write $plist"
    fi
  fi
fi

# --- 7. alter worker agent and retired links ---------------------------------
step '7. alter worker agent and retired links'

# normalize <absolute path>: resolve . and .. textually, following nothing, so
# a broken link's target can still be classified.
normalize() {
  local IFS=/ part out=''
  local -a parts
  read -r -a parts <<< "${1#/}"
  for part in ${parts[@]+"${parts[@]}"}; do
    case $part in
      ''|.) ;;
      ..) out=${out%/*} ;;
      *) out="$out/$part" ;;
    esac
  done
  printf '%s\n' "${out:-/}"
}
link_target() { # <link> -> the absolute, normalized path its text names
  local text dir
  text=$(readlink "$1") || return 1
  case $text in
    /*) normalize "$text" ;;
    *) dir=$(CDPATH='' cd -P "$(dirname "$1")" 2>/dev/null && pwd -P) || return 1
       normalize "$dir/$text" ;;
  esac
}

# alter is part of the fleet: a missing checkout is cloned (like FirstMate
# above) and tracks its default branch, so fm update fast-forwards it from then
# on. ALTER_ROOT=none opts this machine out. An existing directory that is not
# an alter checkout is reported and never touched.
alter_present=0
if [ "$ALTER_ROOT" = none ]; then
  ok 'alter disabled on this machine (ALTER_ROOT=none)'
elif [ -x "$ALTER_ROOT/install.sh" ]; then
  alter_present=1
elif [ -e "$ALTER_ROOT" ] || [ -L "$ALTER_ROOT" ]; then
  # Never a quiet success: crewmates would run without alter while verify says
  # nothing is wrong.
  failf "$ALTER_ROOT exists but is not an alter checkout; leaving it alone. Move it, point ALTER_ROOT elsewhere, or set ALTER_ROOT=none"
elif would "clone $ALTER_REPO_URL into $ALTER_ROOT"; then
  mkdir -p "$(dirname "$ALTER_ROOT")" || failf "cannot create $(dirname "$ALTER_ROOT")"
  if git clone -q "$ALTER_REPO_URL" "$ALTER_ROOT" && [ -x "$ALTER_ROOT/install.sh" ]; then
    changedf "cloned alter into $ALTER_ROOT"
    alter_present=1
  else
    failf "could not clone alter from $ALTER_REPO_URL into $ALTER_ROOT"
    # Never leave a half clone for the next run to mistake for an install.
    rm -rf "$ALTER_ROOT"
  fi
fi

# A link is retired, and removed, only when it is provably ours: it points into
# this checkout and no longer resolves (deleted roles, the moved qa-acceptance
# skill), or it points into the old pinned-pack cache and alter is present to
# relink those packs from its own pins. Anything else is left alone.
config_phys=$(CDPATH='' cd -P "$CONFIG_ROOT" && pwd -P)
old_cache=$(normalize "$OLD_SKILL_CACHE")
for link in "$SKILLS_ROOT"/* "$AGENTS_ROOT"/fm-*.md "$(dirname "$SKILLS_ROOT")/references"; do
  [ -L "$link" ] || continue
  dest=$(link_target "$link") || continue
  retire=''
  case $dest in
    "$config_phys"/*|"$CONFIG_ROOT"/*) [ -e "$link" ] || retire="its target in this checkout was removed" ;;
    "$old_cache"/*) [ "$alter_present" -eq 0 ] || retire="alter now owns pinned skill packs" ;;
  esac
  [ -n "$retire" ] || continue
  would "remove retired link $link ($retire)" || continue
  if rm -f "$link"; then changedf "removed retired link $link ($retire)"; else failf "cannot remove $link"; fi
done
# alter reconciles its own skills, packs and launcher; its pins are its own.
if [ "$alter_present" -eq 1 ]; then
  if [ "$VERIFY" -eq 1 ]; then alter_out=$("$ALTER_ROOT/install.sh" --verify 2>&1); alter_status=$?
  else alter_out=$("$ALTER_ROOT/install.sh" 2>&1); alter_status=$?
  fi
  printf '%s\n' "$alter_out" | sed 's/^/  alter | /'
  if [ "$alter_status" -ne 0 ]; then
    if [ "$VERIFY" -eq 1 ]; then driftf "alter at $ALTER_ROOT reports drift or failure"
    else failf "alter install failed at $ALTER_ROOT"
    fi
  else
    ok "alter at $ALTER_ROOT"
  fi
fi

if [ "$alter_present" -eq 1 ] && [ -d "$OLD_SKILL_CACHE" ]; then
  warn "$OLD_SKILL_CACHE is no longer used; delete it when convenient"
fi

# --- 8. command launchers ---------------------------------------------------
step '8. command launchers'
link_to "$CONFIG_ROOT/bin/fm" "$BIN_DIR/fm"
case ":$PATH:" in
  *":$BIN_DIR:"*) ok "$BIN_DIR is on PATH" ;;
  *) warn "$BIN_DIR is not on PATH; add it to your shell profile" ;;
esac

# --- report -----------------------------------------------------------------
if [ "$VERIFY" -eq 1 ]; then
  printf '\nverify: %s drift item(s), %s failure(s)\n' "$changed" "$failed"
else
  printf '\ninstall: %s change(s), %s failure(s)\n' "$changed" "$failed"
fi

[ "$failed" -eq 0 ]
