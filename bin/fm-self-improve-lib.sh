# shellcheck shell=bash
# fm-self-improve-lib.sh - the improver ledger shared by bin/fm-self-improve-trigger and
# bin/fm-self-improve-ledger. Sourced, never run; the caller defines die.
#
# The ledger is the `improver` records in $FM_HOME/data/retro/misc.jsonl, one per event:
#   queued       the trigger, at a workflow completion: a request for one improver task, named
#                by the row's attempt (the task id; its data folder holds the report)
#   proposed     a done improver report names one [PROP-n] proposal for the pattern
#   rejected     a tenth-man FAIL verdict naming that proposal, or the Captain; also for the id
#                of a done report whose own helpers refuted it, so it was never proposed
#   merged       the commit applying it is on this checkout's origin/HEAD branch, committed
#                after the proposal; its commit time (mergedAt) is the merge date
#   ineffective  a merged pattern recurred: the fix did not work (written with its new queue row)
# Only those two commands write it, and never from a task session (FM_TASK_ID set): the
# improver and every other worker only report. A record without its evidence fields counts
# for nothing, so a hand-written row changes no state.
FM_DATA="${FM_HOME:-$HOME/.firstmate}/data"
MISC="$FM_DATA/retro/misc.jsonl"
LOCK="$FM_DATA/.improver-trigger.lock"

# si_claim: refuse a task session, take the lock, then require a readable, well-formed
# queue log outside any repository. Every refusal comes before a write.
si_claim() {
  [ -z "${FM_TASK_ID:-}" ] || die "refused inside task session $FM_TASK_ID: only the Captain or the engine writes the improver ledger"
  [ -d "$FM_DATA" ] || die "no data folder $FM_DATA"
  mkdir "$LOCK" 2>/dev/null || die "cannot claim $LOCK; another run is active or was interrupted, resolve it before retrying"
  trap 'rmdir -- "$LOCK"' EXIT
  if git -C "$FM_DATA" rev-parse --is-inside-work-tree >/dev/null 2>&1 && ! git -C "$FM_DATA" check-ignore -q "$MISC" 2>/dev/null; then
    die "the ledger must live outside a repository (or be git-ignored): $MISC"
  fi
  [ -e "$MISC" ] || return 0
  [ -f "$MISC" ] && [ -r "$MISC" ] || die "cannot read $MISC; nothing was written"
  jq -R -n -e '[inputs | select(test("\\S")) | (try fromjson catch null) | type == "object"] | all' "$MISC" >/dev/null \
    || die "malformed line in $MISC, the queue log; nothing was written"
}

# si_records: every queue-log record as one JSON array (empty without a log).
si_records() {
  if [ -e "$MISC" ]; then jq -R -n -c '[inputs | select(test("\\S")) | fromjson]' "$MISC"; else printf '[]\n'; fi
}

# si_append <outcome> <class> <detail json object>
si_append() {
  local line
  line=$(jq -nc --argjson ts "$(date +%s)" --arg o "$1" --arg c "$2" --argjson d "$3" \
    '{ts: $ts, event: "improver", outcome: $o, class: $c, detail: $d}') || die 'could not build the ledger record'
  mkdir -p "$(dirname "$MISC")" || die "cannot create $(dirname "$MISC")"
  printf '%s\n' "$line" >> "$MISC" || die "cannot append to $MISC"
}

# jq definitions. ledger($recs; $c): the pattern's last evidenced state (new, proposed,
# rejected, merged or ineffective) with its time, proposal and commit; pending is a queue
# row after it, queuedAt the first such row's time, attempts their improver task ids. A merged
# state's time is its verified commit time (mergedAt), never the time the merge was recorded.
# Read by the sourcing commands.
# shellcheck disable=SC2034
SI_JQ='
def evidenced: (.ts | type) == "number" and (.class | type) == "string" and (.detail | type) == "object"
  and (.detail as $d | .outcome
    | if . == "queued" then ($d.completion | type) == "string" and ($d.attempt | type) == "string"
      elif . == "proposed" then ($d.proposal | type == "string" and test("^PROP-[0-9]+$"))
        and ($d.reportSha256 | type == "string" and test("^[0-9a-f]{64}$"))
      elif . == "rejected" then ($d.proposal | type) == "string"
        and (($d.by == "tenth-man" and ($d.verdictSha256 | type) == "string") or ($d.by == "captain" and ($d.reason | type) == "string"))
      elif . == "merged" then ($d.proposal | type) == "string" and ($d.commit | type == "string" and test("^[0-9a-f]{40}$"))
        and ($d.mergedAt | type) == "number"
      elif . == "ineffective" then ($d.proposal | type) == "string"
      else false end);
def ledger($recs; $c): reduce ($recs[] | select(.event == "improver" and .class == $c and evidenced)) as $r
  ({state: "new", pending: false, attempts: []};
   if $r.outcome == "queued" then .pending = true | .queuedAt = (.queuedAt // $r.ts) | .attempts += [$r.detail.attempt]
   else {state: $r.outcome, ts: (if $r.outcome == "merged" then $r.detail.mergedAt else $r.ts end), pending: false, attempts: [],
         proposal: $r.detail.proposal, commit: $r.detail.commit} end);
'
