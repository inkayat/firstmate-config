#!/usr/bin/env bash
# install-launch.sh - install.sh and `fm` against a synthetic
# HOME: what a fresh machine gets, what it must not get, idempotent reconcile,
# alter's identity check, retro scan job state, the old-link hand-over,
# rollback ownership, foreign-link refusal, and a Captain launch from an
# unrelated directory.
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
check 'fresh install clones alter from its remote' "$(git -C "$ALTER" remote get-url origin)" "$ALTER_REMOTE"
check 'cloned alter tracks its default branch' "$(git -C "$ALTER" rev-parse --abbrev-ref '@{upstream}')" origin/main
check 'alter is cloned at the reviewed commit' "$(git -C "$ALTER" rev-parse HEAD)" "$(remote_tip "$ALTER_REMOTE")"
has 'fresh install runs the cloned alter installer' "$(cat "$HOME/alter-calls.log")" 'alter-install reconcile'
has 'alter installs into the configured skills root' "$(cat "$HOME/alter-calls.log")" "skills=$HOME/.agents/skills"
check 'no role agents are installed any more' "$([ -e "$HOME/.omp/agent/agents" ] && printf present || printf absent)" absent
check 'the shared skills are the ones alter installs' "$(ls "$HOME/.agents/skills" | tr '\n' ' ')" 'alter demo-method '
has 'the links alter created are recorded for rollback' "$(cat "$FMHOME/config/.links-by-firstmate-config")" "alter	$HOME/.agents/skills/alter	-	"
check 'fresh install records hc in the home' "$(cat "$backend_file")" hc
has 'fresh install records hc in the launcher env' "$(cat "$env_file")" 'FM_BACKEND="hc"'
has 'captain file seeded with the alter status check for briefs' "$(cat "$FMHOME/data/captain.md")" 'bin/fm-retro-scan" --alter'
lacks 'captain file no longer names the retired policy layer' "$(cat "$FMHOME/data/captain.md")" 'primary-policy.md'
check 'install never drives herdr (no root Herdr installer)' "$(cat "$HERDR_LOG" 2>/dev/null)" ''

check 'fresh install turns on the fleet ledger' "$([ -e "$FMHOME/config/fleet-ledger" ] && printf on)" on
has 'the scan setting is recorded' "$(cat "$env_file")" 'FM_RETRO_SCAN="on"'
has 'the classifier is off unless chosen' "$(cat "$env_file")" 'FM_RETRO_MODEL="off"'

# --- retro scan schedule (stateful, inert launchctl) ------------------------------
label=com.firstmate-config.retro-scan
loaded() { grep -qxF "$label" "$LAUNCHCTL_STATE" 2>/dev/null && printf loaded || printf unloaded; }
FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > "$T/darwin.out" 2>&1; status=$?
check 'darwin install succeeds' "$status" 0
plist="$HOME/Library/LaunchAgents/com.firstmate-config.retro-scan.plist"
has 'the launchd job runs the scan from this checkout' "$(cat "$plist")" "<string>$FMC/bin/fm-retro-scan</string>"
has 'launchd loads the job' "$(cat "$LAUNCHCTL_LOG")" "bootstrap gui/$(id -u) $plist"
check 'launchd reports the job loaded' "$(loaded)" loaded
: > "$LAUNCHCTL_LOG"
check 'a second darwin install changes nothing' "$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1 | tail -1)" 'install: 0 change(s), 0 failure(s)'
lacks 'a loaded, unchanged job is not reloaded' "$(cat "$LAUNCHCTL_LOG")" 'bootstrap'
check 'darwin verify is clean' "$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1 | tail -1)" 'verify: 0 drift item(s), 0 failure(s)'
has 'elsewhere the scan schedule is left to the user' "$(FM_RETRO_PLATFORM=Linux "$FMC/install.sh" 2>&1)" 'no launchd here'

# A plist on disk is not a loaded job: a failed load is drift, and the next run retries.
"$FM_LAUNCHCTL" bootout "gui/$(id -u)/$label"
touch "$LAUNCHCTL_FAIL"
out=$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1)
has 'verify sees an installed but unloaded job as drift' "$out" 'its plist is current but launchd has not loaded it'
out=$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'a failed load fails the install' "$status" 1
has 'the failed load is named' "$out" 'launchd did not load'
rm -f "$LAUNCHCTL_FAIL"
FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1; status=$?
check 'the next run recovers the failed load' "$status:$(loaded)" 0:loaded

# Opting out is a recorded state that reaches launchd, and it persists.
out=$(FM_RETRO_SCAN=off FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'FM_RETRO_SCAN=off succeeds' "$status" 0
check 'FM_RETRO_SCAN=off unloads the job' "$(loaded)" unloaded
check 'FM_RETRO_SCAN=off removes this installer'"'"'s plist' "$([ -e "$plist" ] && printf kept || printf removed)" removed
check 'FM_RETRO_SCAN=off turns off the ledger this installer turned on' "$([ -e "$FMHOME/config/fleet-ledger" ] && printf on || printf off)" off
has 'FM_RETRO_SCAN=off is recorded' "$(cat "$env_file")" 'FM_RETRO_SCAN="off"'
FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1
check 'an ordinary reconcile keeps the scan off' "$(loaded):$([ -e "$plist" ] && printf plist || printf none)" unloaded:none
check 'verify agrees the scan is off' "$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1 | tail -1)" 'verify: 0 drift item(s), 0 failure(s)'
FM_RETRO_SCAN=on FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1
check 'FM_RETRO_SCAN=on loads it again' "$(loaded):$([ -e "$FMHOME/config/fleet-ledger" ] && printf ledger)" loaded:ledger
touch "$LAUNCHCTL_STUCK"
out=$(FM_RETRO_SCAN=off FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'an unload launchd did not carry out fails' "$status" 1
has 'it is named as still loaded' "$out" 'it is still loaded'
rm -f "$LAUNCHCTL_STUCK"
FM_RETRO_SCAN=on FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1
"$T/stubs/launchctl" bootout "gui/$(id -u)/$label"
mv "$plist" "$T/our.plist" && printf '<plist>someone else</plist>\n' > "$plist"
out=$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'a plist this installer did not write fails the install' "$status" 1
check 'that plist is left untouched' "$(cat "$plist")" '<plist>someone else</plist>'
out=$(FM_RETRO_SCAN=off FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1)
check 'opting out never removes a plist this installer did not write' "$(cat "$plist")" '<plist>someone else</plist>'
rm -f "$plist"
FM_RETRO_SCAN=on FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1 || bad 'restoring the scan job failed'

# launchd's answer decides, and an unanswered query is not an absent job.
cp "$plist" "$T/plist-before"
touch "$LAUNCHCTL_QUERY_FAIL"
out=$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'a launchd query that fails fails the install' "$status" 1
has 'it says launchd could not be read' "$out" "cannot read launchd's state"
out=$(FM_RETRO_SCAN=off FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'opting out while launchd cannot be read fails and keeps the plist' "$status:$(cmp -s "$plist" "$T/plist-before" && printf kept)" 1:kept
rm -f "$LAUNCHCTL_QUERY_FAIL"
FM_RETRO_SCAN=on FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1 || bad 'restoring after the query failure failed'
printf '<string>/old/checkout/bin/fm-retro-scan</string>\n' > "$LAUNCHCTL_STATE.$label"
out=$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1)
has 'a current plist with a stale loaded registration is drift' "$out" 'launchd still runs an earlier version of it'
out=$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'the stale registration is replaced' "$status:$(grep -c "$FMC/bin/fm-retro-scan" "$LAUNCHCTL_STATE.$label")" 0:1
sed 's/10800/60/' "$LAUNCHCTL_STATE.$label" > "$T/x" && mv "$T/x" "$LAUNCHCTL_STATE.$label"
out=$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1)
has 'a loaded job running this scan on another schedule is drift' "$out" 'launchd still runs an earlier version of it'
FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1; status=$?
check 'it is reloaded with the current schedule' "$status:$(grep -c '<integer>10800</integer>' "$LAUNCHCTL_STATE.$label")" 0:1
# Each field that decides what runs is compared as a whole value: a loaded
# value that merely contains the current one, or one field of several that
# differs, is drift and is reloaded.
field_drift() { # <what differs> <sed expression applied to the loaded definition>
  sed "$2" "$LAUNCHCTL_STATE.$label" > "$T/x" && mv "$T/x" "$LAUNCHCTL_STATE.$label"
  out=$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1)
  has "a loaded job with $1 is drift" "$out" 'launchd still runs an earlier version of it'
  FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1
  out=$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1); status=$?
  check "the job with $1 is reloaded until it is current" "$status:$(printf '%s\n' "$out" | tail -n 1)" '0:verify: 0 drift item(s), 0 failure(s)'
}
field_drift 'an interval that contains the current one' 's|<integer>10800</integer>|<integer>108000</integer>|'
field_drift 'an env file whose path extends the current one' 's|\(<key>FM_CONFIG_ENV</key><string>[^<]*\)</string>|\1.old</string>|'
field_drift 'only its stdout log elsewhere' 's|\(<key>StandardOutPath</key><string>[^<]*\)</string>|\1.old</string>|'
field_drift 'only its stderr log elsewhere' 's|\(<key>StandardErrorPath</key><string>[^<]*\)</string>|\1.old</string>|'
field_drift 'another PATH' 's|\(<key>PATH</key><string>[^<]*\)</string>|\1:/opt/old/bin</string>|'
field_drift 'an extra argument' 's|fm-retro-scan</string></array>|fm-retro-scan</string><string>--dry-run</string></array>|'
field_drift 'a second stdout path' 's|\(<key>StandardErrorPath</key>\)|<key>StandardOutPath</key><string>/elsewhere.log</string>\1|'
field_drift 'an extra environment variable' 's|\(<key>FM_CONFIG_ENV</key>\)|<key>BASH_ENV</key><string>/tmp/rc</string>\1|'
field_drift 'a separate program' 's|\(<key>ProgramArguments</key>\)|<key>Program</key><string>/bin/sh</string>\1|'
sed 's|\(<key>StartInterval</key>\)|<key>KeepAlive</key><dict><key>StandardOutPath</key><string>/nested.log</string></dict>\1|' \
  "$LAUNCHCTL_STATE.$label" > "$T/x" && mv "$T/x" "$LAUNCHCTL_STATE.$label"
out=$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1); status=$?
check 'a key with a field name inside another dictionary is not that field' "$status:$(printf '%s\n' "$out" | tail -n 1)" '0:verify: 0 drift item(s), 0 failure(s)'
touch "$LAUNCHCTL_LISTING"
out=$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1); status=$?
check "a current job shown in launchd's own listing is current, whatever it inherits" "$status:$(printf '%s\n' "$out" | tail -n 1)" '0:verify: 0 drift item(s), 0 failure(s)'
field_drift "an interval that contains the current one, in launchd's listing" 's|<integer>10800</integer>|<integer>108000</integer>|'
field_drift "only its stderr log elsewhere, in launchd's listing" 's|\(<key>StandardErrorPath</key><string>[^<]*\)</string>|\1.old</string>|'
field_drift "an env file whose path extends the current one, in launchd's listing" 's|\(<key>FM_CONFIG_ENV</key><string>[^<]*\)</string>|\1.old</string>|'
field_drift "an extra environment variable, in launchd's listing" 's|\(<key>FM_CONFIG_ENV</key>\)|<key>BASH_ENV</key><string>/tmp/rc</string>\1|'
field_drift "a separate program, in launchd's listing" 's|\(<key>ProgramArguments</key>\)|<key>Program</key><string>/bin/sh</string>\1|'
rm -f "$LAUNCHCTL_LISTING"
# Settings paths holding characters XML must escape, a value that looks like
# a plist root, one that ends like a listing block opener, and trailing
# spaces: the plist is written as valid XML (a real plist parser reads the
# exact path back from the bytes on disk), and the loaded job is current by
# its exact decoded values in both listings, so a second install changes
# nothing.
for special in "$T/R&D <lab> - O'Brien/env" "$T/Settings <plist archive>/env" "$T/env = {" "$T/cfg dir /env "; do
  mkdir -p "$(dirname "$special")" && cp "$env_file" "$special"
  out=$(FM_CONFIG_ENV="$special" FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
  check "[$special] install succeeds" "$status" 0
  check "[$special] the written plist parses and holds the exact settings path" \
    "$(python3 -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb"))["EnvironmentVariables"]["FM_CONFIG_ENV"], end="")' "$plist" 2>&1)" "$special"
  if [ -x /usr/bin/plutil ]; then check "[$special] plutil accepts the written plist" "$(/usr/bin/plutil -lint "$plist" 2>&1 | sed 's/.*: //')" OK; fi
  out=$(FM_CONFIG_ENV="$special" FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1)
  check "[$special] the job is current by its decoded values" "$(printf '%s\n' "$out" | tail -n 1)" 'verify: 0 drift item(s), 0 failure(s)'
  touch "$LAUNCHCTL_LISTING"
  out=$(FM_CONFIG_ENV="$special" FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1)
  check "[$special] the job is current in launchd's own listing" "$(printf '%s\n' "$out" | tail -n 1)" 'verify: 0 drift item(s), 0 failure(s)'
  out=$(FM_CONFIG_ENV="$special" FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1 | tail -n 1)
  check "[$special] a second install in launchd's listing changes nothing" "$out" 'install: 0 change(s), 0 failure(s)'
  rm -f "$LAUNCHCTL_LISTING"
done
FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1
check 'back on the default settings path, verify is clean' "$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1 | tail -n 1)" 'verify: 0 drift item(s), 0 failure(s)'
# A relative FM_CONFIG_ENV names a file in the directory install.sh runs from,
# and the job carries that file's absolute path, so it names the same file
# wherever the job runs; from another directory the same relative name is
# another file, and the job is not current for it.
mkdir -p "$T/opdir/settings" "$T/otherdir" && cp "$env_file" "$T/opdir/settings/retro.env"
out=$(cd "$T/opdir" && FM_CONFIG_ENV=settings/retro.env FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'install with a relative settings path succeeds' "$status" 0
check 'the job carries the absolute path of that file' \
  "$(python3 -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb"))["EnvironmentVariables"]["FM_CONFIG_ENV"], end="")' "$plist" 2>&1)" "$T/opdir/settings/retro.env"
check 'from the same directory, verify is clean' \
  "$(cd "$T/opdir" && FM_CONFIG_ENV=settings/retro.env FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1 | tail -n 1)" 'verify: 0 drift item(s), 0 failure(s)'
has 'from another directory the same relative name is another file, so the job is not current for it' \
  "$(cd "$T/otherdir" && FM_CONFIG_ENV=settings/retro.env FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1)" 'launchd still runs an earlier version of it'
FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1
check 'back on the default settings path again, verify is clean' "$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1 | tail -n 1)" 'verify: 0 drift item(s), 0 failure(s)'
# Values that could not come back as written are refused before any write: a
# path the line-based launchd listing cannot show (a tab), and an ALTER_ROOT or
# FM_RETRO_MODEL the env file would not return literally ($ or `).
cp "$plist" "$T/plist-before-refusals" && cp "$env_file" "$T/env-before-refusals"
unchanged() { cmp -s "$plist" "$T/plist-before-refusals" && cmp -s "$env_file" "$T/env-before-refusals" && printf unchanged; }
out=$(FM_CONFIG_ENV="$T/tab"$'\t'"dir/env" FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'a settings path with a tab is refused before anything is written' "$status:$(unchanged):$([ -e "$T/tab"$'\t'"dir" ] && printf created || printf none)" 2:unchanged:none
has 'the refusal names the reason' "$out" 'holds a control character'
out=$(ALTER_ROOT="$T/alter\$HOME" FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'an ALTER_ROOT the env file would not return literally is refused before anything is written' "$status:$(unchanged)" 2:unchanged
has 'the refusal names the setting' "$out" 'ALTER_ROOT must not contain'
out=$(FM_RETRO_MODEL="$T/model\`x\`" FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'an FM_RETRO_MODEL the env file would not return literally is refused before anything is written' "$status:$(unchanged)" 2:unchanged
# The same refusal for classifiers that exist and are executable, so it is
# this guard, not the executable check, that refuses them.
for model in "$T/price\$5/classify" "$T/mod\`x\`/classify"; do
  mkdir -p "$(dirname "$model")" && printf '#!/bin/sh\nexit 0\n' > "$model" && chmod +x "$model"
  out=$(FM_RETRO_MODEL="$model" FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
  check "an existing classifier at [$model] is refused before anything is written" "$status:$(unchanged)" 2:unchanged
  has "that refusal names the setting [$model]" "$out" 'FM_RETRO_MODEL must not contain'
done
# The control-character refusal applies only where a job would be written.
out=$(FM_RETRO_SCAN=off FM_CONFIG_ENV="$T/tab"$'\t'"dir/env" FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1); status=$?
check 'with the scan off, a tab in the settings path is not refused' \
  "$([ "$status" -ne 2 ] && printf allowed || printf refused):$(printf '%s' "$out" | grep -c 'holds a control character')" allowed:0
out=$(FM_CONFIG_ENV="$T/tab"$'\t'"dir/env" FM_RETRO_PLATFORM=Linux "$FMC/install.sh" --verify 2>&1); status=$?
check 'off macOS, a tab in the settings path is not refused' \
  "$([ "$status" -ne 2 ] && printf allowed || printf refused):$(printf '%s' "$out" | grep -c 'holds a control character')" allowed:0
# A relative FM_HOME or bin directory would name something else where the job
# runs (its queue and log, the first entry of its PATH), so it is never
# scheduled: refused before anything is written, with nothing made for it,
# and not refused by this check when no job is wanted.
mkdir -p "$T/opdir"
for setting in FM_HOME FM_BIN_DIR; do
  out=$(cd "$T/opdir" && env "$setting=relative-$setting" FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
  check "a relative $setting is refused while the scan is scheduled, before anything is written" \
    "$status:$(unchanged):$([ -e "$T/opdir/relative-$setting" ] && printf created || printf none)" 2:unchanged:none
  has "the refusal names $setting" "$out" "$setting must be an absolute path while the retro scan is scheduled"
  out=$(cd "$T/opdir" && env "$setting=relative-$setting" FM_RETRO_SCAN=off FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1)
  check "with the scan off, a relative $setting is not refused by this check" "$(printf '%s' "$out" | grep -c 'must be an absolute path while the retro scan is scheduled')" 0
done
model="$T/odd 'model' & <x>/classify"
mkdir -p "$(dirname "$model")" && printf '#!/bin/sh\nexit 0\n' > "$model" && chmod +x "$model"
out=$(FM_RETRO_MODEL="$model" FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'a classifier path with spaces, quotes, & and < is recorded' "$status" 0
# shellcheck disable=SC2016 # $1 and $FM_RETRO_MODEL belong to the reading shell
check 'it reads back literally through the shell, as fm and the scan read it' "$(env -i /bin/bash -c '. "$1" && printf %s "$FM_RETRO_MODEL"' _ "$env_file")" "$model"
FM_RETRO_MODEL=off FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1
check 'back on no classifier, verify is clean' "$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --verify 2>&1 | tail -n 1)" 'verify: 0 drift item(s), 0 failure(s)'
printf '<!-- an older revision -->\n' >> "$plist"; cp "$plist" "$T/plist-older"
touch "$LAUNCHCTL_STUCK"
out=$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'an outdated job that will not unload fails the install' "$status" 1
has 'it names the unload that did not happen' "$out" 'did not unload the running'
check 'no new plist is written over a registration still running' "$(cmp -s "$plist" "$T/plist-older" && printf kept)" kept
rm -f "$LAUNCHCTL_STUCK"
FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1; status=$?
check 'the next run reloads it' "$status:$(cmp -s "$plist" "$T/plist-before" && printf current)" 0:current
mv "$plist" "$T/plist-away"
out=$(FM_RETRO_SCAN=off FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'a loaded job with no plist of ours behind it is not unloaded' "$status:$(loaded)" 1:loaded
has 'that job is named as unproven' "$out" 'no plist written by this installer backs it'
mv "$T/plist-away" "$plist"
FM_RETRO_SCAN=on FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1 || bad 'restoring the job after the unproven case failed'

# The classifier is an explicit, recorded opt-in.
out=$(FM_RETRO_MODEL=claude "$FMC/install.sh" 2>&1); status=$?
check 'opting into the classifier succeeds' "$status" 0
has 'the opt-in says what leaves the machine' "$out" 'are sent to Claude, off this machine'
has 'the classifier choice is recorded' "$(cat "$env_file")" 'FM_RETRO_MODEL="claude"'
cp "$env_file" "$T/env-before-bad-model"
out=$(FM_RETRO_MODEL=some-model "$FMC/install.sh" 2>&1); status=$?
check 'an unknown classifier is refused' "$status" 2
check 'a refused classifier changes nothing' "$(cmp -s "$env_file" "$T/env-before-bad-model" && printf unchanged)" unchanged
FM_RETRO_MODEL=off "$FMC/install.sh" > /dev/null 2>&1
has 'the classifier can be turned off again' "$(cat "$env_file")" 'FM_RETRO_MODEL="off"'
# The stop switches never depend on a classifier.
cp "$T/stubs/claude" "$T/my-classifier"
FM_RETRO_MODEL="$T/my-classifier" FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1 || bad 'recording a classifier path failed'
mv "$T/my-classifier" "$T/my-classifier.away"
out=$(FM_RETRO_SCAN=off FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'FM_RETRO_SCAN=off works with the recorded classifier gone' "$status:$(loaded)" 0:unloaded
out=$(FM_RETRO_SCAN=on FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'turning the scan back on checks the classifier first' "$status:$(loaded)" 2:unloaded
out=$(FM_RETRO_SCAN=on ALTER_ROOT=none FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" 2>&1); status=$?
check 'ALTER_ROOT=none works with the recorded classifier gone' "$status" 0
mv "$T/my-classifier.away" "$T/my-classifier"
FM_RETRO_MODEL=off FM_RETRO_SCAN=on ALTER_ROOT="$ALTER" FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1 || bad 'restoring scan and classifier failed'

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

# --- pre-reset captain file: warned, reseeded only on request --------------------
printf 'Read $FM_CONFIG_ROOT/firstmate/primary-policy.md\n' > "$FMHOME/data/captain.md"
out=$("$FMC/install.sh" 2>&1)
has 'a pre-reset captain file is named with the reseed command' "$out" 'install.sh --reseed-captain'
check 'the warning alone changes nothing' "$(cat "$FMHOME/data/captain.md")" 'Read $FM_CONFIG_ROOT/firstmate/primary-policy.md'
check 'verify stays clean with only that warning' "$("$FMC/install.sh" --verify 2>&1 | tail -1)" 'verify: 0 drift item(s), 0 failure(s)'
"$FMC/install.sh" --reseed-captain > "$T/reseed.out" 2>&1; status=$?
check 'reseed succeeds' "$status" 0
check 'reseed installs the current template' "$(cat "$FMHOME/data/captain.md")" "$(cat "$FMC/firstmate/captain.md")"
check 'reseed keeps the old file as a backup' "$(cat "$FMHOME"/data/captain.md.bak-*)" 'Read $FM_CONFIG_ROOT/firstmate/primary-policy.md'
check 'the first reseed records its backup for rollback' "$(cat "$(cat "$FMHOME/config/.captain-backup-by-firstmate-config")")" 'Read $FM_CONFIG_ROOT/firstmate/primary-policy.md'
"$FMC/install.sh" --reseed-captain > /dev/null 2>&1; "$FMC/install.sh" --reseed-captain > /dev/null 2>&1
check 'reseeds in quick succession never overwrite a backup' "$(ls "$FMHOME"/data/captain.md.bak-* | wc -l | tr -d ' ')" 3
check 'a later reseed keeps the first record' "$(cat "$(cat "$FMHOME/config/.captain-backup-by-firstmate-config")")" 'Read $FM_CONFIG_ROOT/firstmate/primary-policy.md'
check 'unknown installer argument is refused' "$("$FMC/install.sh" --bogus >/dev/null 2>&1; printf '%s' "$?")" 2

# --- retired links from the pre-reset layout --------------------------------------
mkdir -p "$HOME/.omp/agent/agents" "$HOME/.agents/skills"
ln -s "$FMC/roles/qa/ROLE.md" "$HOME/.omp/agent/agents/fm-qa.md"
ln -s "../../../firstmate-config/skills/qa-acceptance" "$HOME/.agents/skills/qa-acceptance"
rm -f "$HOME/.agents/skills/demo-method"
ln -s "$SKILL_CACHE/addyosmani-agent-skills/skills/demo-method" "$HOME/.agents/skills/demo-method"
ln -s "$SKILL_CACHE/addyosmani-agent-skills/references" "$HOME/.agents/references"
ln -s "$SKILL_CACHE/addyosmani-agent-skills/skills/demo-method" "$HOME/.agents/skills/my-demo"
ln -s "$SKILL_CACHE/mattpocock-skills/skills/engineering/retro" "$HOME/.agents/skills/retro"
ln -s "$T/elsewhere" "$HOME/.agents/skills/foreign"
ln -s "$FMC/firstmate/captain.md" "$HOME/.agents/skills/still-valid"
ln -s "$FMC/skills/qa-acceptance" "$HOME/.agents/skills/my-qa"
ln -s "$FMC/roles/qa/ROLE.md" "$HOME/.omp/agent/agents/fm-reviewer.md"
ln -s "$FMC/skills/personal-not-in-git" "$HOME/.agents/skills/personal-not-in-git"
ln -s "$FMC/roles/made-up/ROLE.md" "$HOME/.omp/agent/agents/fm-made-up.md"
ln -s "$FMC/skills/qa-acceptance tenth-man" "$HOME/.agents/skills/qa-acceptance tenth-man"
ln -s "$FMC/roles/qa refactorist/ROLE.md" "$HOME/.omp/agent/agents/fm-qa refactorist.md"
out=$(ALTER_ROOT=none "$FMC/install.sh" --verify 2>&1)
has 'verify reports a retired role link as drift' "$out" 'remove retired link'
check 'verify removes nothing' "$([ -L "$HOME/.omp/agent/agents/fm-qa.md" ] && printf kept)" kept
ALTER_ROOT=none "$FMC/install.sh" > "$T/retire.out" 2>&1; status=$?
has 'ALTER_ROOT=none opts the machine out of alter' "$(cat "$T/retire.out")" 'alter disabled on this machine'
has 'ALTER_ROOT=none turns the scan off' "$(cat "$T/retire.out")" 'retro scan off on this machine (alter is disabled here'
check 'reconcile with retired links succeeds' "$status" 0
check 'broken role agent link into this checkout is removed' "$([ -L "$HOME/.omp/agent/agents/fm-qa.md" ] && printf kept || printf removed)" removed
check 'broken relative skill link into this checkout is removed' "$([ -L "$HOME/.agents/skills/qa-acceptance" ] && printf kept || printf removed)" removed
check 'old pack link stays while alter is absent' "$([ -L "$HOME/.agents/skills/demo-method" ] && printf kept)" kept
check 'foreign link is never touched' "$(readlink "$HOME/.agents/skills/foreign")" "$T/elsewhere"
check 'a valid link into this checkout is never touched' "$([ -L "$HOME/.agents/skills/still-valid" ] && printf kept)" kept
check 'a broken personal alias into this checkout stays' "$(readlink "$HOME/.agents/skills/my-qa")" "$FMC/skills/qa-acceptance"
check 'a broken link under another role name stays' "$(readlink "$HOME/.omp/agent/agents/fm-reviewer.md")" "$FMC/roles/qa/ROLE.md"
check 'a skill name the old layout never had stays' "$(readlink "$HOME/.agents/skills/personal-not-in-git")" "$FMC/skills/personal-not-in-git"
check 'a role name the old layout never had stays' "$(readlink "$HOME/.omp/agent/agents/fm-made-up.md")" "$FMC/roles/made-up/ROLE.md"
check 'a skill name made of two retired names stays' "$(readlink "$HOME/.agents/skills/qa-acceptance tenth-man")" "$FMC/skills/qa-acceptance tenth-man"
check 'a role name made of two retired names stays' "$(readlink "$HOME/.omp/agent/agents/fm-qa refactorist.md")" "$FMC/roles/qa refactorist/ROLE.md"
has 'each retired link is recorded for rollback' "$(cat "$FMHOME/config/.links-by-firstmate-config")" "retired	$HOME/.omp/agent/agents/fm-qa.md	$FMC/roles/qa/ROLE.md	-"
rm "$HOME/.agents/skills/still-valid" "$HOME/.agents/skills/my-qa" "$HOME/.omp/agent/agents/fm-reviewer.md" \
  "$HOME/.agents/skills/personal-not-in-git" "$HOME/.omp/agent/agents/fm-made-up.md" \
  "$HOME/.agents/skills/qa-acceptance tenth-man" "$HOME/.omp/agent/agents/fm-qa refactorist.md"

# --- alter present: the old pack links are handed over, exactly ---------------------
has 'the opt-out is recorded for fm update and the scan' "$(cat "$env_file")" 'ALTER_ROOT="none"'
touch "$HOME/alter-install-fails"
out=$(ALTER_ROOT="$ALTER" "$FMC/install.sh" 2>&1); status=$?
check 'a failed alter install fails the reconcile' "$status" 1
check 'a link alter did not take over is put back exactly' "$(readlink "$HOME/.agents/skills/demo-method")" "$SKILL_CACHE/addyosmani-agent-skills/skills/demo-method"
check 'the old references link is put back too' "$(readlink "$HOME/.agents/references")" "$SKILL_CACHE/addyosmani-agent-skills/references"
rm -f "$HOME/alter-install-fails"
touch "$HOME/alter-install-fails-late"
out=$(ALTER_ROOT="$ALTER" "$FMC/install.sh" 2>&1); status=$?
check 'an alter install that fails after relinking fails the reconcile' "$status" 1
check 'a name alter relinked before failing is put back exactly' "$(readlink "$HOME/.agents/skills/demo-method")" "$SKILL_CACHE/addyosmani-agent-skills/skills/demo-method"
lacks 'a put-back name leaves no record to undo' "$(cat "$FMHOME/config/.links-by-firstmate-config")" "alter	$HOME/.agents/skills/demo-method	$SKILL_CACHE"
rm -f "$HOME/alter-install-fails-late"
: > "$HOME/alter-calls.log"
ALTER_ROOT="$ALTER" "$FMC/install.sh" > "$T/alter.out" 2>&1; status=$?
has 'choosing a path again records it' "$(cat "$env_file")" "ALTER_ROOT=\"$ALTER\""
check 'reconcile with alter succeeds' "$status" 0
has 'alter installer ran' "$(cat "$HOME/alter-calls.log")" 'alter-install reconcile'
check 'alter linked its own skill' "$(target "$HOME/.agents/skills/alter")" "$ALTER/skills/alter"
check 'an old pack link under a name alter installs is handed over' "$(target "$HOME/.agents/skills/demo-method")" "$ALTER/packs/demo-method"
check 'the old references link is retired' "$([ -L "$HOME/.agents/references" ] && printf kept || printf removed)" removed
check 'a personal alias into the old cache stays' "$(readlink "$HOME/.agents/skills/my-demo")" "$SKILL_CACHE/addyosmani-agent-skills/skills/demo-method"
check 'an old pack link alter does not carry stays' "$(readlink "$HOME/.agents/skills/retro")" "$SKILL_CACHE/mattpocock-skills/skills/engineering/retro"
has 'the old cache is kept while links still use it' "$(cat "$T/alter.out")" 'still linked from: my-demo retro'
check 'verify with alter is clean' "$("$FMC/install.sh" --verify 2>&1 | tail -1)" 'verify: 0 drift item(s), 0 failure(s)'
has 'verify delegates to alter --verify' "$(cat "$HOME/alter-calls.log")" 'alter-install --verify'
rm "$HOME/.agents/skills/alter"
out=$("$FMC/install.sh" --verify 2>&1); status=$?
check 'alter drift is install drift' "$(printf '%s' "$out" | tail -1)" 'verify: 1 drift item(s), 0 failure(s)'
"$FMC/install.sh" > /dev/null 2>&1
rm -f "$HOME/.agents/skills/foreign" "$HOME/.agents/skills/my-demo" "$HOME/.agents/skills/retro"

# --- alter's identity is checked before anything of it is recorded or run ------------
printf '#!/bin/sh\necho ran >> "%s"\n' "$T/foreign-ran" > "$T/install-only.sh"
mkdir -p "$T/not-alter" && printf 'mine\n' > "$T/not-alter/file" && cp "$T/install-only.sh" "$T/not-alter/install.sh"
mkdir -p "$T/not-alter/bin" "$T/not-alter/skills/alter" && cp "$T/install-only.sh" "$T/not-alter/bin/alter"
printf 'x\n' > "$T/not-alter/skills/alter/SKILL.md" && chmod +x "$T/not-alter/install.sh" "$T/not-alter/bin/alter"
out=$(ALTER_ROOT="$T/not-alter" "$FMC/install.sh" 2>&1); status=$?
check 'a directory that only looks like alter fails the install' "$status" 1
has 'it is named, and nothing of it is used' "$out" 'Nothing of it is recorded, linked, scheduled or run'
out=$(ALTER_ROOT="$T/not-alter" "$FMC/install.sh" --verify 2>&1); status=$?
check 'it fails verify' "$status" 1
has 'a failed identity is never recorded' "$(cat "$env_file")" "ALTER_ROOT=\"$ALTER\""
git init -q -b main "$T/not-alter" && git -C "$T/not-alter" add -A && git -C "$T/not-alter" commit -qm mine
git clone -q --bare "$T/not-alter" "$T/not-alter.git" && git -C "$T/not-alter" remote add origin "$T/not-alter.git"
git -C "$T/not-alter" fetch -q origin && git -C "$T/not-alter" branch -q -u origin/main
out=$(ALTER_ROOT="$T/not-alter" "$FMC/install.sh" --verify 2>&1)
has 'a checkout of another origin is refused by name' "$out" "origin is '$T/not-alter.git'"
check 'the look-alike installer never ran' "$(cat "$T/foreign-ran" 2>/dev/null)" ''
check 'the look-alike is left alone' "$(cat "$T/not-alter/file")" mine
git clone -q "$ALTER_REMOTE" "$T/old-alter"
git -C "$T/old-alter" checkout -q --orphan older && git -C "$T/old-alter" commit -qm 'an older alter'
git -C "$T/old-alter" checkout -q -B main older && git -C "$T/old-alter" branch -q -u origin/main
out=$(ALTER_ROOT="$T/old-alter" "$FMC/install.sh" --verify 2>&1); status=$?
check 'an alter without the reviewed commit is refused, even from the right origin' "$status" 1
has 'the refusal names the reviewed revision' "$out" 'older than (or diverged from) the reviewed alter revision'
git -C "$T/old-alter" reset -q --hard origin/main && git -C "$T/old-alter" commit -q --allow-empty -m 'local only'
out=$(ALTER_ROOT="$T/old-alter" "$FMC/install.sh" --verify 2>&1)
has 'an alter with unpublished commits is refused' "$out" 'commits that are not on origin/main'
printf 'x\n' > "$ALTER/untracked-file"
out=$("$FMC/install.sh" --verify 2>&1); status=$?
check 'a dirty alter checkout is refused' "$status" 1
has 'the refusal says why' "$out" 'uncommitted or untracked changes'
rm -f "$ALTER/untracked-file"
out=$(ALTER_ROOT="$FMHOME/projects/alter" "$FMC/install.sh" 2>&1); status=$?
check 'an ALTER_ROOT inside FM_HOME is refused' "$status" 1
check 'nothing is cloned into FM_HOME' "$([ -e "$FMHOME/projects/alter" ] && printf present || printf absent)" absent
out=$(ALTER_ROOT=relative/alter "$FMC/install.sh" 2>&1); status=$?
check 'a relative ALTER_ROOT is refused' "$status" 1
mv "$ALTER_REMOTE" "$T/alter-remote-away"
out=$(ALTER_ROOT="$T/fresh-alter" "$FMC/install.sh" 2>&1); status=$?
check 'an alter clone failure fails the install' "$status" 1
check 'a failed alter clone leaves nothing behind' "$([ -e "$T/fresh-alter" ] && printf present || printf absent)" absent
mv "$T/alter-remote-away" "$ALTER_REMOTE"
ALTER_ROOT="$ALTER" "$FMC/install.sh" > /dev/null 2>&1 || bad 'restoring the alter path failed'

# --- rollback undoes only what this layout added ----------------------------------------
"$FMC/install.sh" --reseed-captain > /dev/null 2>&1
pre_reset=$(cat "$FMHOME/config/.captain-backup-by-firstmate-config")
FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" > /dev/null 2>&1
: > "$LAUNCHCTL_LOG"
# Rollback undoes nothing else while the job is not confirmed gone.
for fault in "$LAUNCHCTL_QUERY_FAIL" "$LAUNCHCTL_STUCK"; do
  touch "$fault"
  out=$(FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --rollback 2>&1); status=$?
  check "rollback stops when the job is not confirmed gone ($(basename "$fault"))" "$status" 1
  has "it says nothing else was undone ($(basename "$fault"))" "$out" 'stopped before undoing anything else'
  check "settings, links and log stay ($(basename "$fault"))" \
    "$(grep -c '^FM_RETRO_SCAN="on"' "$env_file"):$([ -L "$HOME/.agents/skills/alter" ] && printf link):$([ -f "$FMHOME/config/.links-by-firstmate-config" ] && printf log)" 1:link:log
  rm -f "$fault"
done
FM_RETRO_PLATFORM=Darwin "$FMC/install.sh" --rollback > "$T/rollback.out" 2>&1; status=$?
check 'rollback succeeds' "$status" 0
check 'rollback removes the retro scan job' "$([ -e "$plist" ] && printf kept || printf removed)" removed
check 'rollback unloads the job, as launchd reports it' "$(loaded)" unloaded
check 'rollback turns off the ledger it turned on' "$([ -e "$FMHOME/config/fleet-ledger" ] && printf on || printf off)" off
check 'rollback removes alter links' "$([ -L "$HOME/.agents/skills/alter" ] && printf kept || printf removed)" removed
check 'rollback puts a handed-over link back exactly' "$(readlink "$HOME/.agents/skills/demo-method")" "$SKILL_CACHE/addyosmani-agent-skills/skills/demo-method"
check 'rollback puts a retired link back exactly' "$(readlink "$HOME/.omp/agent/agents/fm-qa.md")" "$FMC/roles/qa/ROLE.md"
check 'rollback keeps the alter checkout' "$([ -d "$ALTER/.git" ] && printf kept)" kept
check 'rollback restores the captain file the first reseed replaced' "$(cat "$FMHOME/data/captain.md")" "$(cat "$pre_reset")"
check 'rollback keeps the reset captain file' "$(cat "$FMHOME"/data/captain.md.reset-*)" "$(cat "$FMC/firstmate/captain.md")"
check 'the captain record is used once' "$([ -e "$FMHOME/config/.captain-backup-by-firstmate-config" ] && printf kept || printf cleared)" cleared
has 'rollback says what to do next' "$(cat "$T/rollback.out")" 'run its ./install.sh'
lacks 'rollback leaves an env file older installers accept (no ALTER_ROOT)' "$(cat "$env_file")" 'ALTER_ROOT'
lacks 'rollback leaves an env file older installers accept (no scan settings)' "$(cat "$env_file")" 'FM_RETRO_'
has 'rollback keeps the backend pin' "$(cat "$env_file")" 'FM_BACKEND="hc"'
check 'the fm launcher and dispatch link survive a rollback' "$(target "$FMHOME/config/crew-dispatch.json")" "$FMC/firstmate/crew-dispatch.json"
: > "$FMHOME/config/fleet-ledger"
: > "$HOME/alter-calls.log"
out=$("$FMC/install.sh" --rollback 2>&1); status=$?
check 'a second rollback has nothing left to undo' "$status" 0
check 'a ledger the user turned on is left on' "$([ -e "$FMHOME/config/fleet-ledger" ] && printf on)" on
check 'a second rollback leaves the restored captain file alone' "$(cat "$FMHOME/data/captain.md"):$(ls "$FMHOME"/data/captain.md.reset-* | wc -l | tr -d ' ')" "$(cat "$pre_reset"):1"
check 'rollback runs no alter code' "$(cat "$HOME/alter-calls.log")" ''
ln -s "$ALTER/skills/alter" "$HOME/.agents/skills/alter"
"$FMC/install.sh" > /dev/null 2>&1 || bad 'reinstall after rollback failed'
lacks 'an alter linked before this installer ran is not claimed' "$(cat "$FMHOME/config/.links-by-firstmate-config")" "$HOME/.agents/skills/alter	"
"$FMC/install.sh" --rollback > /dev/null 2>&1
check 'rollback leaves the alter link it did not make' "$(target "$HOME/.agents/skills/alter")" "$ALTER/skills/alter"

# A personalized captain file without the old layout's words is still the one
# a rollback returns to, and custom roots are undone from the record alone.
printf 'my personal captain rules\n' > "$FMHOME/data/captain.md"
FM_RETRO_MODEL="$T/stubs/claude" "$FMC/install.sh" --reseed-captain > /dev/null 2>&1 || bad 'reseeding a personalized captain file failed'
FM_SKILLS_ROOT="$T/custom/skills" "$FMC/install.sh" > /dev/null 2>&1 || bad 'install into a custom skills root failed'
check 'alter links into the custom root' "$(target "$T/custom/skills/alter")" "$ALTER/skills/alter"
mv "$T/stubs/claude" "$T/claude-away"
out=$("$FMC/install.sh" --rollback 2>&1); status=$?
check 'rollback works with the recorded classifier gone' "$status" 0
check 'rollback restores a personalized captain file' "$(cat "$FMHOME/data/captain.md")" 'my personal captain rules'
check 'rollback undoes links under a custom root without being told it' "$([ -L "$T/custom/skills/alter" ] && printf kept || printf removed)" removed
mv "$T/claude-away" "$T/stubs/claude"
"$FMC/install.sh" > /dev/null 2>&1 || bad 'reinstall after the custom-root rollback failed'
# Off macOS this installer never loads a job, and rollback needs no launchctl.
out=$(FM_RETRO_PLATFORM=Linux FM_LAUNCHCTL="$T/no-launchctl" "$FMC/install.sh" --rollback 2>&1); status=$?
check 'rollback without launchctl off macOS succeeds' "$status" 0
has 'it says what to do next' "$out" 'run its ./install.sh'
check 'it retires the link log' "$([ -f "$FMHOME/config/.links-by-firstmate-config" ] && printf kept || printf retired)" retired
"$FMC/install.sh" > /dev/null 2>&1 || bad 'reinstall after the Linux rollback failed'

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
root=$(sed -n 's/^FM_CONFIG_ROOT=//p' "$HARNESS_LOG")
check 'dispatch profile resolves from the launched Captain config root' "$([ -f "$root/firstmate/crew-dispatch.json" ] && printf yes)" yes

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
rm "$HOME/.local/bin/fm" && mkdir "$HOME/.local/bin/fm"
out=$("$FMC/install.sh" --verify 2>&1); status=$?
check 'verify fails when a directory occupies the fm launcher name' "$status" 1
has 'it names the occupied entry' "$out" "$HOME/.local/bin/fm exists and is not one of ours"
out=$("$FMC/install.sh" 2>&1); status=$?
check 'install fails on it too and leaves it' "$status:$([ -d "$HOME/.local/bin/fm" ] && [ ! -L "$HOME/.local/bin/fm" ] && printf kept)" 1:kept

finish
