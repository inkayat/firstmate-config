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
#   3b. clones the alter worker agent at its reviewed commit if missing
#      (ALTER_ROOT=none opts out), then checks the checkout's identity: an
#      absolute path outside FM_HOME, exactly alter's origin and branch, clean,
#      containing the reviewed commit (firstmate/stack-manifest.tsv). A checkout
#      that fails is never recorded, linked, scheduled for or run.
#   4. writes ~/.config/firstmate-config/env, the machine-local resolution,
#      including ALTER_ROOT (only once it passed), FM_RETRO_SCAN and
#      FM_RETRO_MODEL, so fm update and the scheduled scan follow them
#   5. seeds the selected runtime backend only when config/backend has no pin
#   6. links the dispatch profile and seeds the captain file
#   6b. reconciles the retro scan to FM_RETRO_SCAN: on (the default) turns on
#      FirstMate's fleet ledger and loads a launchd job on macOS; off (or
#      ALTER_ROOT=none) unloads and removes this installer's job and turns the
#      ledger back off if this installer turned it on. Job state is read back
#      from launchd, never inferred from the plist file.
#   7. runs alter's own install.sh, retiring links this repository used to own:
#      broken links into this checkout under exactly the name and path the old
#      layout gave them, and links into the old pinned-pack cache under exactly
#      the name and path alter now installs. Every link change made here or by
#      alter's run is recorded in $FM_HOME/config/.links-by-firstmate-config;
#      when alter's install fails, every handed-over link is put back.
#   8. links the fm launcher onto PATH
#
# What it never does: store a credential, touch a project repository, or modify
# anything tracked in the official FirstMate checkout.
#
# Usage:
#   ./install.sh                   reconcile
#   ./install.sh --verify          report drift without changing anything; the
#                                  last line is the whole-machine summary
#   ./install.sh --reseed-captain  reconcile, and replace data/captain.md with
#                                  the current template (the old file is kept
#                                  as data/captain.md.bak-<UTC timestamp>)
#   ./install.sh --rollback        undo what this layout added to the machine
#                                  (retro scan job, a fleet ledger flag it
#                                  turned on, the link changes it recorded, the
#                                  captain file its first reseed replaced)
#                                  before checking out an older
#                                  firstmate-config; runs no alter code and
#                                  touches nothing else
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
# A relative FM_CONFIG_ENV names a file in the directory install.sh runs from;
# it is used, and written into the scheduled job, as that absolute path, which
# names the same file from wherever the job runs.
case $ENV_FILE in /*) ;; *) ENV_FILE="$PWD/$ENV_FILE" ;; esac
SKILLS_ROOT="${FM_SKILLS_ROOT:-$HOME/.agents/skills}"
AGENTS_ROOT="${FM_OMP_AGENTS_ROOT:-$HOME/.omp/agent/agents}"
# Where earlier versions of this installer cloned pinned skill packs. A link
# into it is retired once alter, which owns those packs now, is installed - and
# only under the exact name and path alter's own lock gives that skill.
OLD_SKILL_CACHE="${FM_SKILL_CACHE:-$HOME/.local/share/firstmate-config/skills-src}"
# recorded <NAME>: the literal value this installer last wrote for NAME in the
# env file. ALTER_ROOT, FM_RETRO_SCAN and FM_RETRO_MODEL are each the caller's
# value, else the recorded one, else the default: recording them is what lets
# fm update, later reconciles and the scheduled scan follow a choice.
recorded() { sed -n "s/^$1=\"\\(.*\\)\"\$/\\1/p" "$ENV_FILE" 2>/dev/null | tail -1; }
[ -n "${ALTER_ROOT:-}" ] || ALTER_ROOT=$(recorded ALTER_ROOT)
ALTER_ROOT="${ALTER_ROOT:-$HOME/Developer/tools/alter}"
[ -n "${FM_RETRO_SCAN:-}" ] || FM_RETRO_SCAN=$(recorded FM_RETRO_SCAN)
FM_RETRO_SCAN="${FM_RETRO_SCAN:-on}"
[ -n "${FM_RETRO_MODEL:-}" ] || FM_RETRO_MODEL=$(recorded FM_RETRO_MODEL)
FM_RETRO_MODEL="${FM_RETRO_MODEL:-off}"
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
# Rollback undoes recorded changes only and needs none of these settings, and
# the stop switches (FM_RETRO_SCAN=off, ALTER_ROOT=none) need no classifier: a
# classifier that no longer exists must never block turning things off. Its
# executable is checked only when the scan is wanted.
# unrecordable <name> <value>: ALTER_ROOT and FM_RETRO_MODEL are recorded in the
# env file in double quotes, and fm, fm update and the scan read that file back
# through the shell, so a value holding $, `, " or \, or a control character,
# would not come back as written: it is refused before anything is written.
unrecordable() {
  case $2 in
    *[\$\`\"\\]*|*[[:cntrl:]]*)
      printf 'install: %s must not contain $, `, ", \\ or a control character (it is recorded in double quotes and read back by the shell); nothing was changed\n' "$1" >&2; exit 2 ;;
  esac
}
# unschedulable <what> <path>: launchd lists a job line by line, so a path with
# a newline or another control character could never be confirmed current.
unschedulable() {
  case $2 in
    *[[:cntrl:]]*)
      printf 'install: the path of %s holds a control character (a newline or a tab), which the scheduled scan cannot carry; nothing was changed (FM_RETRO_SCAN=off needs no schedule)\n' "$1" >&2; exit 2 ;;
  esac
}
# unanchored <setting> <path>: the scheduled job runs from another directory,
# where a relative FM_HOME (the queue and log it uses) or bin directory (first
# in its PATH) names something else, so neither is scheduled relative.
unanchored() {
  case $2 in
    /*) ;;
    *) printf 'install: %s must be an absolute path while the retro scan is scheduled (the job runs from another directory, where %s names something else); nothing was changed (FM_RETRO_SCAN=off needs no schedule)\n' "$1" "$2" >&2; exit 2 ;;
  esac
}
if [ "$ROLLBACK" -eq 0 ]; then
  case $FM_RETRO_SCAN in
    on|off) ;;
    *) printf 'install: FM_RETRO_SCAN must be on or off, not %s; nothing was changed\n' "$FM_RETRO_SCAN" >&2; exit 2 ;;
  esac
  unrecordable ALTER_ROOT "$ALTER_ROOT"
  unrecordable FM_RETRO_MODEL "$FM_RETRO_MODEL"
  case $FM_RETRO_MODEL in
    off|claude) ;;
    /*) if [ "$FM_RETRO_SCAN" = on ] && [ "$ALTER_ROOT" != none ] && { [ ! -x "$FM_RETRO_MODEL" ] || [ ! -f "$FM_RETRO_MODEL" ]; }; then
          printf 'install: FM_RETRO_MODEL %s is not an executable file; nothing was changed (FM_RETRO_MODEL=off or FM_RETRO_SCAN=off needs no classifier)\n' "$FM_RETRO_MODEL" >&2; exit 2
        fi ;;
    *) printf 'install: FM_RETRO_MODEL must be off, claude or an absolute path to an executable, not %s; nothing was changed\n' "$FM_RETRO_MODEL" >&2; exit 2 ;;
  esac
fi
# launchd is used only on macOS; elsewhere this installer never wrote a job.
retro_platform="${FM_RETRO_PLATFORM:-$(uname -s)}"
if [ "$ROLLBACK" -eq 0 ] && [ "$retro_platform" = Darwin ] && [ "$FM_RETRO_SCAN" = on ] && [ "$ALTER_ROOT" != none ]; then
  unschedulable 'this checkout' "$CONFIG_ROOT"
  unschedulable 'the env file' "$ENV_FILE"
  unschedulable 'the bin directory' "$BIN_DIR"
  unschedulable 'the FirstMate home' "$FM_HOME"
  unanchored FM_HOME "$FM_HOME"
  unanchored FM_BIN_DIR "$BIN_DIR"
fi
RETRO_LABEL=com.firstmate-config.retro-scan
RETRO_PLIST="$HOME/Library/LaunchAgents/$RETRO_LABEL.plist"
LAUNCHCTL="${FM_LAUNCHCTL:-launchctl}"
LEDGER_FLAG="$FM_HOME/config/fleet-ledger"
# Present only when this installer turned the ledger on, so a rollback never
# switches off a ledger the user enabled.
LEDGER_MARKER="$FM_HOME/config/.fleet-ledger-by-firstmate-config"
# Every link change this installer makes or causes - its own retirements and
# whatever alter's installer changed during the run it started - is appended
# here as "<action>\t<link>\t<before>\t<after>", "-" meaning absent. Rollback
# undoes exactly these, newest first, each only while the link is still what
# this installer left there. Links that existed before are never claimed.
LINK_LOG="$FM_HOME/config/.links-by-firstmate-config"
# The backup the first reseed under this layout made, so rollback restores
# that file and no other, once.
CAPTAIN_RECORD="$FM_HOME/config/.captain-backup-by-firstmate-config"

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

# link_state <path>: its link text, "-" when absent, "?" for anything else.
link_state() {
  if [ -L "$1" ]; then readlink "$1"
  elif [ -e "$1" ]; then printf '%s' '?'
  else printf '%s' -
  fi
}
log_link() { # <action> <link> <before> <after>
  [ "$VERIFY" -eq 0 ] || return 0
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$LINK_LOG" || failf "cannot record a link change in $LINK_LOG"
}
fresh_name() { # <path> -> that path, or <path>-2, -3 ... when it is taken
  local p=$1 n=1
  while [ -e "$p" ] || [ -L "$p" ]; do n=$((n + 1)); p="$1-$n"; done
  printf '%s' "$p"
}

# Retro scan job state comes from launchd itself (a read-only `print`), never
# from the presence of the plist file: a file can be left behind by a failed
# load, an unload can fail, and a query that fails is not an absent job.
job_state() { # -> loaded | absent | unknown
  local rc=0
  "$LAUNCHCTL" print "gui/$(id -u)/$RETRO_LABEL" >/dev/null 2>&1 || rc=$?
  case $rc in 0) printf loaded ;; 113) printf absent ;; *) printf unknown ;; esac
}
RETRO_INTERVAL=10800
RETRO_PATH_ENV="$BIN_DIR:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
RETRO_LOG="$FM_HOME/state/retro-scan.log"
# xml_escape <text>: the text as plist (XML) character data.
xml_escape() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g' -e "s/'/\&apos;/g"; }
# job_fields: stdin is a job definition as `launchctl print` shows it; stdout is
# one "<field>=<value>" line per top-level field that decides what runs:
# program=, arg= (in order), env:<NAME>=, stdout=, stderr=, interval=. The form
# is chosen by the definition's first line - an XML declaration, doctype or
# <plist> root, or launchd's `<name> = {` listing header - never by text
# inside a value; anything else yields no fields, so the job is not current.
# XML values are decoded; listing values keep their own spaces (only the
# indentation before them is removed). Keys inside other nested dictionaries
# or blocks are not top-level fields.
job_fields() {
  local def head
  def=$(cat)
  head=$(printf '%s\n' "$def" | sed -n '/[^[:space:]]/{s/^[[:space:]]*//;s/[[:space:]]*$//;p;q;}')
  case $head in
    '<?xml'*|'<!DOCTYPE plist'*|'<plist'*)
      printf '%s\n' "$def" | tr '<' '\n' | awk '
        function dec(s) { gsub(/&lt;/, "<", s); gsub(/&gt;/, ">", s); gsub(/&quot;/, "\"", s); gsub(/&apos;/, "\047", s); gsub(/&amp;/, "\\&", s); return s }
        /^dict>/ { depth++; if (pending) { inenv = 1; pending = 0 }; next }
        /^\/dict>/ { if (inenv && depth == 2) inenv = 0; depth--; next }
        /^key>/ { k = dec(substr($0, 5)); last = ""; envkey = ""
                  if (inenv && depth == 2) envkey = k
                  else if (depth == 1) { last = k; pending = (k == "EnvironmentVariables") }
                  next }
        /^array>/ { if (depth == 1 && last == "ProgramArguments") inargs = 1; next }
        /^\/array>/ { inargs = 0; next }
        /^string>/ { v = dec(substr($0, 8))
                     if (inargs) print "arg=" v
                     else if (envkey != "") print "env:" envkey "=" v
                     else if (last == "StandardOutPath") print "stdout=" v
                     else if (last == "StandardErrorPath") print "stderr=" v
                     else if (last == "Program") print "program=" v
                     if (!inargs) { last = ""; envkey = "" }
                     next }
        /^integer>/ { if (last == "StartInterval") print "interval=" substr($0, 9); last = ""; next }' ;;
    *' = {')
      printf '%s\n' "$def" | awk '
        { line = $0; sub(/^[ \t]+/, "", line); t = line; sub(/[ \t]+$/, "", t) }
        # Inside the arguments block every line but the closing brace is a
        # value. So is every `NAME => value` line in a nested block - the
        # environment this job sets, and any it inherits or defaults to - even
        # one that ends like a block opener; only the environment block of the
        # job itself is read.
        depth >= 2 && block != "args" && t != "}" && index(line, " => ") {
          if (depth == 2 && block == "env") { i = index(line, " => "); print "env:" substr(line, 1, i - 1) "=" substr(line, i + 4) }
          next }
        !(depth == 2 && block == "args") && t ~ / = \{$/ { depth++
                       block = ""
                       if (depth == 2 && t == "arguments = {") block = "args"
                       if (depth == 2 && t == "environment = {") block = "env"
                       next }
        t == "}" { if (depth == 2) block = ""; depth--; next }
        depth == 2 && block == "args" { print "arg=" line; next }
        depth == 1 && line ~ /^program = / { print "program=" substr(line, 11); next }
        depth == 1 && line ~ /^stdout path = / { print "stdout=" substr(line, 15); next }
        depth == 1 && line ~ /^stderr path = / { print "stderr=" substr(line, 15); next }
        depth == 1 && t ~ /^run interval = / { v = substr(t, 16); sub(/ seconds$/, "", v); print "interval=" v; next }' ;;
  esac
}
# job_current: the definition launchd has loaded has exactly the values of the
# current plist for each field this installer writes - the argument vector,
# PATH and FM_CONFIG_ENV, both log destinations and the interval - and nothing
# else that changes what runs: no other environment variable (launchd adds
# XPC_SERVICE_NAME and OSLogRateLimit itself) and no program other than the first argument. A
# field launchd does not show, or shows twice, makes the job not current (it
# is reloaded, or the run fails), never current.
job_current() {
  local out fields line k
  out=$("$LAUNCHCTL" print "gui/$(id -u)/$RETRO_LABEL" 2>/dev/null) || return 1
  fields=$(printf '%s\n' "$out" | job_fields)
  [ "$(printf '%s\n' "$fields" | grep '^arg=')" = "$(printf 'arg=/bin/bash\narg=%s' "$CONFIG_ROOT/bin/fm-retro-scan")" ] || return 1
  for line in "env:PATH=$RETRO_PATH_ENV" "env:FM_CONFIG_ENV=$ENV_FILE" "stdout=$RETRO_LOG" "stderr=$RETRO_LOG" "interval=$RETRO_INTERVAL"; do
    printf '%s\n' "$fields" | grep -qxF -- "$line" || return 1
  done
  for k in 'env:PATH' 'env:FM_CONFIG_ENV' stdout stderr interval; do
    [ "$(printf '%s\n' "$fields" | grep -c "^$k=")" -eq 1 ] || return 1
  done
  if printf '%s\n' "$fields" | grep '^env:' | grep -qv -e '^env:PATH=' -e '^env:FM_CONFIG_ENV=' -e '^env:XPC_SERVICE_NAME=' -e '^env:OSLogRateLimit='; then return 1; fi
  case $(printf '%s\n' "$fields" | grep -c '^program=') in
    0) ;;
    1) printf '%s\n' "$fields" | grep -qxF 'program=/bin/bash' || return 1 ;;
    *) return 1 ;;
  esac
}
plist_ours() { [ -f "$RETRO_PLIST" ] && grep -q 'Written by firstmate-config/install.sh' "$RETRO_PLIST"; }
# retire_retro_job: the job is unloaded and this installer's plist is gone;
# returns 1 when that could not be established. A plist this installer did
# not write, or a loaded job with that label and no plist of ours behind it,
# is reported and left alone; a failed unload keeps the plist so the next run
# retries.
retire_retro_job() {
  local before=$changed state
  if [ -e "$RETRO_PLIST" ] && ! plist_ours; then
    failf "$RETRO_PLIST was not written by this installer; left alone"
    return 1
  fi
  state=$(job_state)
  case $state in
    unknown) failf "cannot read launchd's state for $RETRO_LABEL; nothing was changed"; return 1 ;;
    loaded)
      if ! plist_ours; then
        failf "a job labelled $RETRO_LABEL is loaded, but no plist written by this installer backs it; left alone (if it is this installer's, launchctl bootout gui/$(id -u)/$RETRO_LABEL removes it)"
        return 1
      fi
      would "unload the retro scan job $RETRO_LABEL" || return 0
      "$LAUNCHCTL" bootout "gui/$(id -u)/$RETRO_LABEL" >/dev/null 2>&1
      state=$(job_state)
      if [ "$state" != absent ]; then
        failf "launchd did not unload $RETRO_LABEL (it is still $state); its plist stays so the next run retries"
        return 1
      fi
      changedf "unloaded the retro scan job $RETRO_LABEL" ;;
  esac
  if plist_ours && would "remove $RETRO_PLIST"; then
    if rm -f "$RETRO_PLIST"; then changedf "removed $RETRO_PLIST"; else failf "cannot remove $RETRO_PLIST"; return 1; fi
  fi
  [ "$changed" -ne "$before" ] || ok 'no retro scan job of ours is loaded or installed'
}

# undo_links: replay LINK_LOG newest first. A link this layout set is removed
# only while it still has the text this layout gave it; a link it removed or
# replaced is put back only where nothing else is now.
undo_links() {
  local action link before after now
  if [ ! -f "$LINK_LOG" ]; then ok 'no link changes recorded by this layout'; return 0; fi
  while IFS="$(printf '\t')" read -r action link before after; do
    [ -n "${link:-}" ] && [ -n "${after:-}" ] || continue
    now=$(link_state "$link")
    if [ "$after" != - ]; then
      # Gone already counts as undone; anything else there is not ours to touch.
      if [ "$now" != "$after" ] && [ "$now" != - ]; then ok "$link changed after this layout set it; left alone"; continue; fi
      if [ "$now" = "$after" ]; then
        rm -f "$link" || { failf "cannot remove $link"; continue; }
        now=-
        [ "$before" != - ] || changedf "removed $link ($action)"
      fi
    fi
    if [ "$before" != - ]; then
      if [ "$now" != - ]; then ok "$link is taken again; not put back to $before"; continue; fi
      if ln -s "$before" "$link"; then changedf "put back $link -> $before"; else failf "cannot put back $link -> $before"; fi
    fi
  done < <(awk '{ line[NR] = $0 } END { for (i = NR; i > 0; i--) print line[i] }' "$LINK_LOG")
  [ "$failed" -ne 0 ] || mv "$LINK_LOG" "$(fresh_name "$LINK_LOG.undone-$(date -u +%Y%m%dT%H%M%SZ)")" \
    || failf "cannot retire $LINK_LOG"
}

# --- rollback: undo this layout's machine changes, then stop ------------------
if [ "$ROLLBACK" -eq 1 ]; then
  step 'rollback: undo what this layout added to the machine'
  # The scan job goes first, and nothing else is undone until launchd confirms
  # it is gone, so a job that is still loaded never outlives the recorded
  # settings it runs under (an opt-out included). Off macOS this installer
  # never loaded one.
  if [ "$retro_platform" = Darwin ] && ! retire_retro_job; then
    printf '\nrollback: stopped before undoing anything else, because the retro scan job is not confirmed gone; fix the failure above and run --rollback again\n'
    exit 1
  fi
  if [ -f "$LEDGER_MARKER" ]; then
    if rm -f "$LEDGER_FLAG" "$LEDGER_MARKER"; then changedf 'turned the fleet ledger back off (this installer had turned it on)'; else failf "cannot remove $LEDGER_FLAG"; fi
  elif [ -e "$LEDGER_FLAG" ]; then
    ok 'fleet ledger was on before this layout; left on'
  fi
  # No alter code runs here: only the link changes this layout recorded are
  # undone, so links that existed before it (alter's included) stay.
  undo_links
  # Older installers accept only the env fields they wrote.
  if [ -f "$ENV_FILE" ] && grep -Eq '^(ALTER_ROOT|FM_RETRO_SCAN|FM_RETRO_MODEL)=' "$ENV_FILE"; then
    if sed -E -e '/^(ALTER_ROOT|FM_RETRO_SCAN|FM_RETRO_MODEL)=/d' \
         -e '/^export /{s/ ALTER_ROOT//;s/ FM_RETRO_SCAN//;s/ FM_RETRO_MODEL//;}' "$ENV_FILE" > "$ENV_FILE.tmp" \
       && mv "$ENV_FILE.tmp" "$ENV_FILE"; then
      changedf "removed ALTER_ROOT, FM_RETRO_SCAN and FM_RETRO_MODEL from $ENV_FILE for older installers"
    else
      failf "cannot rewrite $ENV_FILE"
    fi
  fi
  # The captain file returns to exactly the backup the first reseed recorded,
  # once; a later rollback finds no record and leaves the file alone.
  captain="$FM_HOME/data/captain.md"
  if [ -f "$CAPTAIN_RECORD" ]; then
    backup=$(cat "$CAPTAIN_RECORD")
    kept=$(fresh_name "$captain.reset-$(date -u +%Y%m%dT%H%M%SZ)")
    if [ ! -f "$backup" ]; then
      failf "the captain backup this layout recorded is missing ($backup); data/captain.md left as is"
    elif { [ ! -e "$captain" ] || mv "$captain" "$kept"; } && cp "$backup" "$captain"; then
      rm -f "$CAPTAIN_RECORD"
      changedf "restored data/captain.md from $(basename "$backup"), the copy the first reseed kept (this layout's version is kept as $(basename "$kept"))"
    else
      failf "cannot restore $captain from $backup"
    fi
  else
    ok 'no captain backup recorded by this layout; data/captain.md left as is'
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
  local fields='FIRSTMATE_ROOT|FM_CONFIG_ROOT|FM_HOME|FM_BACKEND|ALTER_ROOT|FM_RETRO_SCAN|FM_RETRO_MODEL|FM_VAULT_ROOT|FM_SKILL_VAULT_ROOT'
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

# --- 3b. alter worker agent checkout ------------------------------------------
step '3b. alter worker agent checkout'
# alter is part of the fleet: a missing checkout is cloned at the reviewed
# commit (like FirstMate above) and tracks its branch, so fm update
# fast-forwards it from then on. ALTER_ROOT=none opts this machine out. Any
# existing checkout must pass the one identity check before it is recorded,
# linked, scheduled for or run; an older tool or project that happens to sit
# at ALTER_ROOT is reported and never touched.
alter_state=none   # none | ok | missing (--verify, not cloned yet) | bad
problem=''
if [ "$ALTER_ROOT" = none ]; then
  ok 'alter disabled on this machine (ALTER_ROOT=none)'
elif ! problem=$(stack_alter_path_check "$ALTER_ROOT" "$FM_HOME"); then
  alter_state=bad
  failf "$problem; nothing of it is recorded, linked, scheduled or run"
elif [ -e "$ALTER_ROOT" ] || [ -L "$ALTER_ROOT" ]; then
  if problem=$(stack_alter_check "$ALTER_ROOT" "$FM_HOME"); then
    alter_state=ok
    ok "alter at $ALTER_ROOT: $SM_ALTER_REPO $SM_ALTER_BRANCH at $(git -C "$ALTER_ROOT" rev-parse --short HEAD), containing the reviewed $SM_ALTER_COMMIT"
  else
    alter_state=bad
    failf "alter checkout $ALTER_ROOT: $problem. Nothing of it is recorded, linked, scheduled or run: fix it, point ALTER_ROOT at a clean checkout of $SM_ALTER_REPO, or set ALTER_ROOT=none"
  fi
elif would "clone $SM_ALTER_REPO into $ALTER_ROOT at the reviewed commit $SM_ALTER_COMMIT"; then
  problem=''
  if mkdir -p "$(dirname "$ALTER_ROOT")" \
     && git clone -q --branch "$SM_ALTER_BRANCH" "$SM_ALTER_REPO" "$ALTER_ROOT" \
     && git -C "$ALTER_ROOT" merge-base --is-ancestor "$SM_ALTER_COMMIT" "origin/$SM_ALTER_BRANCH" \
     && git -C "$ALTER_ROOT" checkout -q -B "$SM_ALTER_BRANCH" "$SM_ALTER_COMMIT" \
     && git -C "$ALTER_ROOT" branch --set-upstream-to="origin/$SM_ALTER_BRANCH" "$SM_ALTER_BRANCH" >/dev/null \
     && problem=$(stack_alter_check "$ALTER_ROOT" "$FM_HOME"); then
    changedf "cloned alter into $ALTER_ROOT at $SM_ALTER_COMMIT on $SM_ALTER_BRANCH"
    alter_state=ok
  else
    alter_state=bad
    failf "could not clone $SM_ALTER_REPO into $ALTER_ROOT at the reviewed commit $SM_ALTER_COMMIT${problem:+ ($problem)}"
    # Never leave a half clone for the next run to mistake for an install.
    rm -rf "$ALTER_ROOT"
  fi
else
  alter_state=missing
fi

# --- 4. machine-local environment -------------------------------------------
write_env_file() { # -> prints ok|drift|changed|fail
  local env_body alter_record names='FIRSTMATE_ROOT FM_CONFIG_ROOT FM_HOME FM_BACKEND'
  # A path that failed the alter check is never recorded; the previously
  # recorded choice, if any, stays.
  case $alter_state in
    bad) alter_record=$(recorded ALTER_ROOT) ;;
    *) alter_record=$ALTER_ROOT ;;
  esac
  env_body="# Written by firstmate-config/install.sh. Machine-local: never commit this.
FIRSTMATE_ROOT=\"$FIRSTMATE_ROOT\"
FM_CONFIG_ROOT=\"$CONFIG_ROOT\"
FM_HOME=\"$FM_HOME\"
FM_BACKEND=\"$FM_BACKEND\""
  if [ -n "$alter_record" ]; then
    env_body="$env_body
ALTER_ROOT=\"$alter_record\""
    names="$names ALTER_ROOT"
  fi
  env_body="$env_body
FM_RETRO_SCAN=\"$FM_RETRO_SCAN\"
FM_RETRO_MODEL=\"$FM_RETRO_MODEL\"
export $names FM_RETRO_SCAN FM_RETRO_MODEL"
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
    # Left as it is, but never reported as installed.
    failf "$link exists and is not one of ours; leaving it alone, so $target is not linked there"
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
  backup=$(fresh_name "$captain.bak-$(date -u +%Y%m%dT%H%M%SZ)")
  if mv "$captain" "$backup" && cp "$CONFIG_ROOT/firstmate/captain.md" "$captain"; then
    changedf "reseeded data/captain.md from the template (previous copy: $backup)"
    # Only the first reseed under this layout replaces the pre-reset file; that
    # is the copy a rollback returns to, whatever it contains.
    if [ ! -f "$CAPTAIN_RECORD" ]; then
      printf '%s\n' "$backup" > "$CAPTAIN_RECORD" || failf "cannot record the captain backup in $CAPTAIN_RECORD"
    fi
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
# itself runs on a schedule, outside any Captain turn. The ledger is wanted
# exactly while the scan is.
if [ "$FM_RETRO_SCAN" = off ]; then retro_want=off; retro_why='FM_RETRO_SCAN=off'
elif [ "$alter_state" = none ]; then retro_want=off; retro_why='alter is disabled here (ALTER_ROOT=none)'
elif [ "$alter_state" = bad ]; then retro_want=hold
else retro_want=on
fi
case $retro_want in
  hold)
    warn 'retro scan and fleet ledger left as they are until the alter checkout passes its check' ;;
  off)
    ok "retro scan off on this machine ($retro_why)"
    if [ -f "$LEDGER_MARKER" ]; then
      if would 'turn the fleet ledger back off (this installer turned it on)'; then
        if rm -f "$LEDGER_FLAG" "$LEDGER_MARKER"; then changedf 'turned the fleet ledger back off (this installer had turned it on)'; else failf "cannot remove $LEDGER_FLAG"; fi
      fi
    elif [ -e "$LEDGER_FLAG" ]; then
      ok 'fleet ledger is on and was not turned on by this installer; left on'
    fi
    if [ "$retro_platform" = Darwin ]; then retire_retro_job; fi
    ;;
  on)
    if [ -e "$LEDGER_FLAG" ]; then
      ok 'fleet ledger is on (config/fleet-ledger)'
    elif would 'turn on the fleet ledger (config/fleet-ledger)'; then
      if : > "$LEDGER_FLAG" && : > "$LEDGER_MARKER"; then changedf 'turned on the fleet ledger (config/fleet-ledger)'; else failf "cannot write $LEDGER_FLAG"; fi
    fi
    case $FM_RETRO_MODEL in
      off) ok 'retro scan classifier off: flagged tasks are queued on this machine for the Captain (FM_RETRO_MODEL)' ;;
      claude) warn 'FM_RETRO_MODEL=claude: each flagged task'"'"'s signals and up to 8 status excerpts (URLs, paths and e-mail addresses masked; no project or task name), with the slugs of observations recorded here, are sent to Claude, off this machine, with no tools; FM_RETRO_MODEL=off ./install.sh stops it' ;;
      *) warn "FM_RETRO_MODEL=$FM_RETRO_MODEL: each flagged task's signals and up to 8 masked status excerpts, with the slugs of observations recorded here, are given to that program, which may send them off this machine; FM_RETRO_MODEL=off ./install.sh stops it" ;;
    esac
    if [ "$retro_platform" != Darwin ]; then
      warn "no launchd here: schedule $CONFIG_ROOT/bin/fm-retro-scan every few hours (cron or a systemd timer)"
    else
      # Every value is written as XML character data: a path may hold & or <.
      plist_body=$(cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<!-- Written by firstmate-config/install.sh: bin/fm-retro-scan every three hours. -->
<plist version="1.0">
<dict>
  <key>Label</key><string>$(xml_escape "$RETRO_LABEL")</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$(xml_escape "$CONFIG_ROOT/bin/fm-retro-scan")</string></array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$(xml_escape "$RETRO_PATH_ENV")</string>
    <key>FM_CONFIG_ENV</key><string>$(xml_escape "$ENV_FILE")</string>
  </dict>
  <key>StartInterval</key><integer>$RETRO_INTERVAL</integer>
  <key>StandardOutPath</key><string>$(xml_escape "$RETRO_LOG")</string>
  <key>StandardErrorPath</key><string>$(xml_escape "$RETRO_LOG")</string>
</dict>
</plist>
EOF
      )
      if [ -e "$RETRO_PLIST" ] && ! plist_ours; then
        failf "$RETRO_PLIST was not written by this installer; leaving it alone"
      else
        state=$(job_state)
        plist_current=no
        [ ! -f "$RETRO_PLIST" ] || [ "$(cat "$RETRO_PLIST")" != "$plist_body" ] || plist_current=yes
        if [ "$state" = unknown ]; then
          failf "cannot read launchd's state for $RETRO_LABEL; nothing was changed"
        elif [ "$state" = loaded ] && ! plist_ours; then
          failf "a job labelled $RETRO_LABEL is loaded, but no plist written by this installer backs it; left alone"
        elif [ "$plist_current" = yes ] && [ "$state" = loaded ] && job_current; then
          ok "launchd job $RETRO_LABEL is loaded"
        else
          if [ "$state" = loaded ]; then why='launchd still runs an earlier version of it'
          elif [ "$plist_current" = yes ]; then why='its plist is current but launchd has not loaded it'
          elif [ -f "$RETRO_PLIST" ]; then why='its plist is outdated'
          else why='it is not installed'
          fi
          if would "write and load the launchd job $RETRO_LABEL ($why)"; then
            # The running registration goes first: a new plist is written only
            # once launchd confirms the old one is gone.
            if [ "$state" = loaded ]; then
              "$LAUNCHCTL" bootout "gui/$(id -u)/$RETRO_LABEL" >/dev/null 2>&1
              state=$(job_state)
            fi
            if [ "$state" != absent ]; then
              failf "launchd did not unload the running $RETRO_LABEL (it is $state); its plist was left as it was, so the next run retries"
            elif ! { [ "$plist_current" = yes ] || { mkdir -p "$(dirname "$RETRO_PLIST")" && printf '%s\n' "$plist_body" > "$RETRO_PLIST"; }; }; then
              failf "cannot write $RETRO_PLIST"
            else
              boot_status=0
              "$LAUNCHCTL" bootstrap "gui/$(id -u)" "$RETRO_PLIST" >/dev/null 2>&1 || boot_status=$?
              if [ "$boot_status" -eq 0 ] && [ "$(job_state)" = loaded ] && job_current; then
                changedf "loaded launchd job $RETRO_LABEL (every 3 hours)"
              else
                failf "$RETRO_PLIST is written but launchd did not load it (bootstrap exit $boot_status); the next run retries"
              fi
            fi
          fi
        fi
      fi
    fi
    ;;
esac

# --- 7. alter's links and retired links ---------------------------------------
step "7. alter's links and retired links"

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
same_path() { # <a> <b>: the same path, textually or with parent directories resolved
  local a b
  [ "$(normalize "$1")" != "$(normalize "$2")" ] || return 0
  a=$(physical "$(normalize "$1")") && b=$(physical "$(normalize "$2")") && [ "$a" = "$b" ]
}

# A link the old layout made into this checkout whose target is gone is
# removed, but only under a name that layout really installed (its history up
# to b93d12b) and exactly the path it gave that name: <skills>/<n> ->
# skills/<n>, <agents>/fm-<r>.md -> roles/<r>/ROLE.md, and the retired
# ponytail-update launcher. Anything else pointing into the checkout - a
# personal alias, or a name the old layout never had - stays. Each removal is
# recorded for rollback.
OLD_LAYOUT_SKILLS='architecture-review bot-builder browser-verification django-backend firstmate-cleanup qa-acceptance tenth-man verification-provenance'
OLD_LAYOUT_ROLES='architecture backend-contract chore code-reviewer debugger django-pro finding-verifier frontend-master improver lead perf-engineer planner product-owner qa refactorist release-engineer researcher risk-classifier scout security-engineer senior-fullstack team-lead technical-writer tenth-man test-engineer ui-qa'
config_phys=$(CDPATH='' cd -P "$CONFIG_ROOT" && pwd -P)
in_list() { # <name> <list>: the name equals one whole entry of the list
  local entry
  for entry in $2; do [ "$entry" != "$1" ] || return 0; done
  return 1
}
old_layout_target() { # <link> -> the path in this checkout the old layout linked that name to
  local n
  case $1 in
    "$AGENTS_ROOT"/fm-*.md)
      n=${1##*/fm-}; n=${n%.md}
      in_list "$n" "$OLD_LAYOUT_ROLES" || return 1
      printf '%s/roles/%s/ROLE.md\n' "$config_phys" "$n" ;;
    "$SKILLS_ROOT"/*)
      n=${1##*/}
      in_list "$n" "$OLD_LAYOUT_SKILLS" || return 1
      printf '%s/skills/%s\n' "$config_phys" "$n" ;;
    "$BIN_DIR/ponytail-update") printf '%s/bin/ponytail-update\n' "$config_phys" ;;
    *) return 1 ;;
  esac
}
for link in "$SKILLS_ROOT"/* "$AGENTS_ROOT"/fm-*.md "$BIN_DIR/ponytail-update"; do
  [ -L "$link" ] && [ ! -e "$link" ] || continue
  dest=$(link_target "$link") && expected=$(old_layout_target "$link") && same_path "$dest" "$expected" || continue
  would "remove retired link $link (its target in this checkout was removed)" || continue
  text=$(readlink "$link")
  if rm -f "$link"; then
    changedf "removed retired link $link (its target in this checkout was removed)"
    log_link retired "$link" "$text" -
  else
    failf "cannot remove $link"
  fi
done
if [ -L "$BIN_DIR/ponytail-update" ] && [ ! -e "$BIN_DIR/ponytail-update" ]; then
  warn "$BIN_DIR/ponytail-update is a broken link this installer cannot prove it made; remove it yourself if you no longer use it"
fi

# Hand-over of the old pinned-pack links: a link is alter's to replace only
# when its name is one alter's lock installs and it points at exactly the old
# cache's copy of that same skill. Personal aliases, other names (a pack skill
# alter does not carry, such as retro) and anything re-pointed stay. Each
# removed link is remembered and put back if alter's install then fails.
old_cache=$(normalize "$OLD_SKILL_CACHE")
handover_pairs() { # "<link>\t<old cache path>" for every name alter's lock installs
  local id repo path name
  while IFS="$(printf '\t')" read -r id repo _ path name; do
    case ${id:-} in ''|\#*) continue ;; esac
    [ -n "${name:-}" ] || continue
    printf '%s\t%s\n' "$SKILLS_ROOT/$name" "$old_cache/$(printf '%s' "$repo" | tr '/' '-')/$path"
  done < "$ALTER_ROOT/skills/external.lock"
  printf '%s\t%s\n' "$(dirname "$SKILLS_ROOT")/references" "$old_cache/addyosmani-agent-skills/references"
}
# alter_links: "<path>\t<link text or ?>" for every entry alter's installer can
# change, sorted for join. Comparing this before and after its run is how the
# run's changes are recorded, whatever root they are under.
alter_links() {
  local p
  for p in "$SKILLS_ROOT"/* "$(dirname "$SKILLS_ROOT")/references" "$BIN_DIR/alter"; do
    [ -e "$p" ] || [ -L "$p" ] || continue
    printf '%s\t%s\n' "$p" "$(link_state "$p")"
  done | LC_ALL=C sort -u
}
links_before=''
if [ "$alter_state" = ok ] && [ "$VERIFY" -eq 0 ]; then
  links_before=$(mktemp "${TMPDIR:-/tmp}/fmc-links.XXXXXX") || failf 'cannot create a temporary file'
  [ -z "$links_before" ] || alter_links > "$links_before"
fi
handover_links=()
handover_texts=()
if [ "$alter_state" = ok ] && [ -f "$ALTER_ROOT/skills/external.lock" ]; then
  while IFS="$(printf '\t')" read -r link expected; do
    [ -L "$link" ] || continue
    dest=$(link_target "$link") && same_path "$dest" "$expected" || continue
    would "remove $link (alter relinks it from its own pins)" || continue
    text=$(readlink "$link")
    if rm -f "$link"; then
      changedf "removed $link (alter relinks it from its own pins)"
      handover_links+=("$link")
      handover_texts+=("$text")
    else
      failf "cannot remove $link"
    fi
  done < <(handover_pairs)
fi

# alter reconciles its own skills, packs and launcher; its pins are its own.
if [ "$alter_state" = ok ]; then
  if [ "$VERIFY" -eq 1 ]; then
    alter_out=$(ALTER_SKILLS_ROOT="$SKILLS_ROOT" ALTER_BIN_DIR="$BIN_DIR" "$ALTER_ROOT/install.sh" --verify 2>&1); alter_status=$?
  else
    alter_out=$(ALTER_SKILLS_ROOT="$SKILLS_ROOT" ALTER_BIN_DIR="$BIN_DIR" "$ALTER_ROOT/install.sh" 2>&1); alter_status=$?
  fi
  printf '%s\n' "$alter_out" | sed 's/^/  alter | /'
  if [ "$alter_status" -eq 0 ]; then
    ok "alter at $ALTER_ROOT"
  elif [ "$VERIFY" -eq 1 ]; then
    driftf "alter at $ALTER_ROOT reports drift or failure"
  else
    failf "alter install failed at $ALTER_ROOT"
    # Every handed-over name goes back to its old link, including one alter
    # had already relinked before failing (it was absent until alter ran).
    i=0
    while [ "$i" -lt "${#handover_links[@]}" ]; do
      link=${handover_links[$i]}
      now=$(link_state "$link")
      if [ "$now" != "${handover_texts[$i]}" ]; then
        if [ "$now" = '?' ]; then
          failf "cannot put back $link: something other than a link is there now"
        elif { [ "$now" = - ] || rm -f "$link"; } && ln -s "${handover_texts[$i]}" "$link"; then
          changedf "put back $link: alter's install failed"
        else
          failf "cannot put back $link (it pointed at ${handover_texts[$i]})"
        fi
      fi
      i=$((i + 1))
    done
  fi
  if [ -n "$links_before" ]; then
    tab=$(printf '\t')
    links_after=$(mktemp "${TMPDIR:-/tmp}/fmc-links.XXXXXX") && alter_links > "$links_after" || failf 'cannot read back the links alter changed'
    while IFS="$tab" read -r path was now; do
      [ "$was" != "$now" ] && [ "$was" != '?' ] && [ "$now" != '?' ] || continue
      log_link alter "$path" "$was" "$now"
    done < <(LC_ALL=C join -t "$tab" -a 1 -a 2 -e - -o 0,1.2,2.2 "$links_before" "${links_after:-/dev/null}")
    rm -f "$links_before" "${links_after:-}"
  fi
elif [ "$alter_state" = missing ]; then
  warn "alter's links were not checked: alter is not cloned yet"
fi

# The old cache is spare only when nothing links into it any more.
if [ "$alter_state" = ok ] && [ -d "$OLD_SKILL_CACHE" ]; then
  still=''
  for link in "$SKILLS_ROOT"/* "$(dirname "$SKILLS_ROOT")/references"; do
    [ -L "$link" ] || continue
    dest=$(link_target "$link") || continue
    case $dest in "$old_cache"/*) still="$still $(basename "$link")" ;; esac
  done
  if [ -n "$still" ]; then
    warn "$OLD_SKILL_CACHE is still linked from:$still (alter does not carry these; keep the cache while you use them)"
  else
    warn "$OLD_SKILL_CACHE is no longer used; delete it when convenient"
  fi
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
