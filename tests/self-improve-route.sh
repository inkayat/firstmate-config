#!/usr/bin/env bash
# self-improve-route.sh - offline automation for bin/fm-self-improve-route, the application
# ring: from a recurring pattern in a fixture retro log, through the improver's proposals
# block (a test double), to a normal workflow task that stops at a fake PR; a proposal whose
# scope or delivered diff reaches the frozen core stays a report. No model, network, real
# home, real record or real forge: everything lives under $T.
# shellcheck source=tests/fixture.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"

ROUTE="$FIX_SRC/bin/fm-self-improve-route"
RETRO="$FIX_SRC/bin/fm-retro"
W="$FIX_SRC/bin/fm-workflow"
export FM_HOME="$T/fm" FM_CONFIG_ROOT="$FIX_SRC" FM_SKILLS_ROOT="$T/skills-root"
D="$FM_HOME/data"
FM_FROZEN_GIT=$(command -v git) FM_FROZEN_JQ=$(command -v jq)
export FM_FROZEN_GIT FM_FROZEN_JQ
mkdir -p "$D" "$T/reports" "$T/prs"

# The trusted firstmate-config stand-in: the real authority, checker and review rules, ordinary
# and protected files. FORGE is the fake remote a PR branch is pushed to; nothing is merged.
CFG="$T/trusted"
mkdir -p "$CFG/firstmate" "$CFG/bin" "$CFG/roles/qa"
cp "$FIX_SRC/firstmate/frozen-core.json" "$CFG/firstmate/frozen-core.json"
cp "$FIX_SRC/bin/fm-frozen-core" "$CFG/bin/fm-frozen-core"
cp "$FIX_SRC/REVIEW.md" "$CFG/REVIEW.md"
mkdir -p "$CFG/workflows" && cp "$FIX_SRC/workflows/selection.json" "$CFG/workflows/selection.json"
printf 'qa role\n' > "$CFG/roles/qa/ROLE.md"
printf 'engine\n' > "$CFG/bin/fm-workflow"
printf 'readme\n' > "$CFG/README.md"
git init -q -b main "$CFG"
git -C "$CFG" add -A && git -C "$CFG" commit -qm 'trusted target'
TARGET=$(git -C "$CFG" rev-parse HEAD)
FORGE="$T/forge.git"
git init -q --bare -b main "$FORGE"
git -C "$CFG" push -q "$FORGE" main

run() { OUT=$("$@" 2>&1); RC=$?; }
o() { printf '%s' "$OUT" | jq -r "$1" 2>/dev/null; }
dec() { o ".decisions[] | select(.id == \"$1\") | $2"; }
route() { run "$ROUTE" route --report "$1" --repo "$CFG" --target "$TARGET" --root "$D"; }
# mkreport <file> <proposals json array> [extra prose] [status]: an improver report ending in its proposals block
mkreport() {
  { printf 'status: %s\nNothing was applied: proposals only.\n\n2. Proposals\n' "${4:-done}"
    printf '%s' "$2" | jq -r '.[] | "[\(.id // "PROP-?")] class \(.class // "?")"'
    [ -z "${3:-}" ] || printf '%s\n' "$3"
    printf '\n```proposals\n'
    printf '%s' "$2" | jq '{proposals: .}'
    printf '```\n'; } > "$1"
}
prop() { # <id> <class> <kind> <scope json> [tenth json] [evidence json]: one proposal object
  jq -nc --arg id "$1" --arg c "$2" --arg k "$3" --argjson s "$4" --argjson t "${5:-[\"survive\",\"survive\",\"refute\"]}" \
    --argjson e "${6:-[\"p1\",\"p2\"]}" \
    '{id: $id, class: $c, kind: $k, scope: $s, evidence: $e, tenthMan: $t, change: "Add a line to \($s | join(", ")) for \($c)."}'
}

# --- 1. refusals: nothing is decided without a trusted, parseable input --------------------
P1=$(prop PROP-1 c-one feature '["README.md"]')
mkreport "$T/reports/ok.md" "[$P1]"
run env FM_FROZEN_JQ= "$ROUTE" route --report "$T/reports/ok.md" --repo "$CFG" --target "$TARGET" --root "$D"
check '1: no trusted jq is unknown (exit 2)' "$RC" 2
has '1: ... and says why' "$OUT" 'trusted absolute Git and jq executables required'
lacks '1: ... and opens nothing' "$OUT" '"open"'
printf 'status: done\nNo block here.\n' > "$T/reports/noblock.md"
route "$T/reports/noblock.md"
check '1: a report without a proposals block is unknown' "$RC" 2
has '1: ... named' "$OUT" 'no fenced block'
{ cat "$T/reports/ok.md"; printf 'trailing words\n'; } > "$T/reports/tail.md"
route "$T/reports/tail.md"
check '1: text after the block is unknown' "$RC" 2
printf 'status: done\n\n```proposals\n[1]\n```\n' > "$T/reports/shape.md"
route "$T/reports/shape.md"
check '1: a block without a proposals array is unknown' "$RC" 2
run "$ROUTE" route --report "$T/reports/ok.md" --repo "$CFG" --target 0000000000000000000000000000000000000000 --root "$D"
check '1: a target commit that is absent is unknown' "$RC" 2
run "$ROUTE" route --report "$T/reports/ok.md" --repo "$CFG" --target main --root "$D"
check '1: a target that is not a full SHA is unknown' "$RC" 2
# only a done improver report authorizes routing (REV-2)
for s in change-direction blocked; do
  mkreport "$T/reports/status-$s.md" "[$P1]" '' "$s"
  route "$T/reports/status-$s.md"
  check "1: a status: $s improver report is unknown (exit 2)" "$RC" 2
  has "1: ... named" "$OUT" "only a status: done report is routed"
done
printf 'Proposals follow.\n\n```proposals\n{"proposals": []}\n```\n' > "$T/reports/nostatus.md"
route "$T/reports/nostatus.md"
check '1: a report without its status line is unknown' "$RC" 2
# without the trusted risk tiers nothing can be cleared (REV-1)
git clone -q "$CFG" "$T/notiers"
git -C "$T/notiers" rm -q REVIEW.md && git -C "$T/notiers" commit -qm 'no review rules'
NOTIERS=$(git -C "$T/notiers" rev-parse HEAD)
git -C "$CFG" fetch -q "$T/notiers" main
run "$ROUTE" route --report "$T/reports/ok.md" --repo "$CFG" --target "$NOTIERS" --root "$D"
check '1: a target without REVIEW.md risk tiers is unknown' "$RC" 2
has '1: ... named' "$OUT" 'REVIEW.md'
git clone -q "$CFG" "$T/nocatalog"
git -C "$T/nocatalog" rm -q workflows/selection.json && git -C "$T/nocatalog" commit -qm 'no selection catalog'
NOCATALOG=$(git -C "$T/nocatalog" rev-parse HEAD)
git -C "$CFG" fetch -q "$T/nocatalog" main
run "$ROUTE" route --report "$T/reports/ok.md" --repo "$CFG" --target "$NOCATALOG" --root "$D"
check '1: a target without its selection catalog is unknown' "$RC" 2
has '1: ... named' "$OUT" 'workflows/selection.json'

# --- 2. per-proposal decisions --------------------------------------------------------------
before_repo=$(find "$CFG/.git" -type f -exec cksum {} + | sort)
before_data=$(find "$D" | sort)
PROPS="[$(prop PROP-1 c-open feature '["README.md","docs/new.md"]'),
  $(prop PROP-2 c-protected feature '["roles/qa/ROLE.md","bin/fm-workflow"]'),
  $(prop PROP-3 c-reserved refactor '["firstmate/self-improvement/criteria.md"]'),
  $(prop PROP-4 c-case feature '["Bin/FM-Retro"]'),
  $(prop PROP-5 c-empty feature '[]'),
  $(prop PROP-6 c-dir feature '["roles/"]'),
  $(prop PROP-7 c-dotdot feature '["../outside.md"]'),
  $(prop PROP-8 c-below-file feature '["roles/qa/ROLE.md/x"]'),
  $(prop PROP-9 c-rejected feature '["README.md"]' '["refute","refute","survive"]'),
  $(prop PROP-10 c-untested feature '["README.md"]' '["survive","survive"]'),
  $(prop PROP-11 c-one-case feature '["README.md"]' '["survive","survive","survive"]' '["p1","p1"]'),
  $(prop PROP-12 c-trivial trivial '["README.md"]'),
  $(prop PROP-13 c-bogus-kind nonsense '["README.md"]'),
  $(prop PROP-14 c-open feature '["docs/new.md","README.md"]'),
  {\"id\":\"PROP-15\",\"class\":\"c-malformed\",\"kind\":\"feature\",\"scope\":[\"README.md\"],\"evidence\":[\"p1\",\"p2\"],\"tenthMan\":[\"survive\",\"survive\",\"survive\"]},
  $(prop PROP-16 c-nonascii feature '["docs/caf\u00e9.md"]'),
  $(prop PROP-17 c-judge feature '["roles/tenth-man/ROLE.md"]'),
  $(prop PROP-18 c-install feature '["install.sh"]'),
  $(prop PROP-19 c-select feature '["workflows/selection.json"]'),
  $(prop PROP-20 c-policy feature '["firstmate/policy/8-workflows.md"]'),
  $(prop PROP-21 c-launcher feature '["docs/x.md","bin/fm"]'),
  $(prop PROP-22 c-decision decision '["docs/decision.md"]')]"
mkreport "$T/reports/mixed.md" "$PROPS" '[PROP-99] class c-not-in-block'
route "$T/reports/mixed.md"
check '2: a parsed report exits 0' "$RC" 0
check '2: a prose proposal missing from the block makes the coverage incomplete' "$(o .status)" incomplete
check '2: ... and is named' "$(o '.coverage.uncovered | join(",")')" PROP-99
check '2: every block proposal has exactly one decision' "$(o '[.decisions[].id] | join(",")')" \
  'PROP-1,PROP-2,PROP-3,PROP-4,PROP-5,PROP-6,PROP-7,PROP-8,PROP-9,PROP-10,PROP-11,PROP-12,PROP-13,PROP-14,PROP-15,PROP-16,PROP-17,PROP-18,PROP-19,PROP-20,PROP-21,PROP-22'
check '2: an unprotected, challenged proposal opens a workflow task' "$(dec PROP-1 '[.action, .workflow, .delivery] | join(" ")')" 'open build-test-review direct-pr'
has '2: ... whose brief carries the change' "$(dec PROP-1 .brief)" 'Add a line to README.md, docs/new.md for c-open.'
has '2: ... and stops at the PR' "$(dec PROP-1 .brief)" 'never merge'
has '2: ... titled with the proposal, so its squash commit binds the ledger merge' "$(dec PROP-1 .brief)" 'Title the PR "[PROP-1] class c-open"'
check '2: ... with a stable self-improvement task id' "$(dec PROP-1 .task | grep -cE '^si-[0-9a-f]{12}$')" 1
check '2: a protected scope stays a report' "$(dec PROP-2 '[.action, .classification] | join(" ")')" 'report protected'
check '2: ... naming only the protected path' "$(dec PROP-2 '.protected_paths | join(",")')" bin/fm-workflow
check '2: a reserved prefix is protected before it exists' "$(dec PROP-3 '[.action, .classification] | join(" ")')" 'report protected'
check '2: a case variant of a protected path is protected' "$(dec PROP-4 .classification)" protected
for id in PROP-5 PROP-6 PROP-7 PROP-8 PROP-16; do
  check "2: $id (uncomparable scope) is unknown and stays a report" "$(dec "$id" '[.action, .classification] | join(" ")')" 'report unknown'
done
has '2: an empty scope is named' "$(dec PROP-5 .reason)" 'no scope'
has '2: a path below a file is a conflict with the target tree' "$(dec PROP-8 .reason)" 'conflicts with the target tree'
check '2: two refutations of three reject the proposal' "$(dec PROP-9 .action)" rejected
check '2: fewer than three tenth-man verdicts stays a report' "$(dec PROP-10 .action)" report
has '2: ... named' "$(dec PROP-10 .reason)" 'three tenth-man'
has '2: one distinct cited task stays a report' "$(dec PROP-11 .reason)" 'two distinct'
has '2: a kind that runs no workflow stays a report' "$(dec PROP-12 '[.action, .reason] | join(" ")')" 'report kind trivial runs no workflow'
check '2: an unknown kind stays a report' "$(dec PROP-13 .action)" report
check '2: the same class, kind and scope in one block is a duplicate' "$(dec PROP-14 '[.action, .task] | join(" ")')" "duplicate $(dec PROP-1 .task)"
has '2: a proposal without its change is malformed' "$(dec PROP-15 '[.action, .reason] | join(" ")')" 'report malformed proposal'
# REV-1: surfaces the trusted REVIEW.md places in its high or medium tier stay reports, even with clear paths
for id in PROP-17 PROP-18 PROP-19 PROP-20 PROP-21; do
  check "2: $id (gate, army or install surface) stays a report" "$(dec "$id" '[.action, .classification] | join(" ")')" 'report automation-surface'
done
check '2: ... naming the tier paths only' "$(dec PROP-21 '.protected_paths | join(",")')" bin/fm
has '2: ... and why' "$(dec PROP-17 .reason)" 'R-13'
# REV-4: a kind whose workflow cannot commit and deliver never opens
check '2: a kind whose workflow has no delivery stays a report' "$(dec PROP-22 '[.action, .workflow // "-"] | join(" ")')" 'report -'
has '2: ... named' "$(dec PROP-22 .reason)" 'research-decide cannot end in a PR'
check '2: the summary counts each action' "$(o '.summary | [.open, .report, .rejected, .duplicate] | join(" ")')" '1 19 1 1'
check '2: routing wrote nothing to the trusted repository' "$(find "$CFG/.git" -type f -exec cksum {} + | sort)" "$before_repo"
check '2: routing wrote nothing to the data root' "$(find "$D" | sort)" "$before_data"

# --- 2b. workflow selection: a trusted catalog kind, a checked selector, allowlisted identifiers ----
KP="[$(prop PROP-1 c-pathkind ../workflows/build-test-review '["docs/a.md"]'),
  $(prop PROP-2 c-optionkind --none '["docs/b.md"]'),
  $(prop PROP-3 c-goodkind feature '["docs/c.md"]')]"
mkreport "$T/reports/kinds.md" "$KP"
route "$T/reports/kinds.md"
for id in PROP-1 PROP-2; do
  check "2b: $id (a kind outside the trusted catalog) stays a report" "$(dec "$id" '[.action, .reason] | join(": ")')" \
    'report: the kind is not in the trusted selection catalog'
done
lacks '2b: ... and no decision carries path input as a workflow' "$(o '[.decisions[] | .workflow // empty] | join(",")')" '/'
check '2b: a catalog kind still opens its allowlisted workflow' "$(dec PROP-3 '[.action, .workflow] | join(" ")')" 'open build-test-review'
git clone -q "$CFG" "$T/badcatalog"
jq '.kinds.feature.workflow = "../build-test-review"' "$CFG/workflows/selection.json" > "$T/badcatalog/workflows/selection.json"
git -C "$T/badcatalog" commit -qam 'catalog names a path'
git -C "$CFG" fetch -q "$T/badcatalog" main
run "$ROUTE" route --report "$T/reports/ok.md" --repo "$CFG" --target "$(git -C "$T/badcatalog" rev-parse HEAD)" --root "$D"
check '2b: a catalog workflow that is not an identifier stays a report' "$(dec PROP-1 '[.action, .reason] | join(": ")')" \
  'report: the trusted catalog does not name an allowlisted workflow identifier for this kind'
# a selector that fails, prints a path, or disagrees with the catalog: a router copy beside a fake selector
mkdir -p "$T/fakeroot/bin"
cp "$ROUTE" "$T/fakeroot/bin/fm-self-improve-route"
cat > "$T/fakeroot/bin/fm-workflow" <<'EOF'
#!/bin/bash
case $FAKE_SELECT in
  fail) printf 'selector diagnostic: /tmp/elsewhere\n' >&2; exit 1 ;;
  path) printf 'workflow: ../../elsewhere\nkind: feature - x\n' ;;
  other) printf 'workflow: bug-fix\nkind: feature - x\n' ;;
esac
EOF
chmod +x "$T/fakeroot/bin/fm-workflow"
for mode in fail path other; do
  run env FAKE_SELECT=$mode "$T/fakeroot/bin/fm-self-improve-route" route --report "$T/reports/ok.md" --repo "$CFG" --target "$TARGET" --root "$D"
  case $mode in fail) want='the workflow selector failed' ;; *) want='the workflow selector output does not match the trusted catalog' ;; esac
  check "2b: a selector that answers $mode stays a report" "$RC $(dec PROP-1 '[.action, .reason] | join(": ")')" "0 report: $want"
  lacks "2b: ... repeating no selector diagnostic or path ($mode)" "$OUT" 'elsewhere'
done
# one validation on the raw JSON: no shell-normalized copy may pass a value the JSON does not hold
CHP=$(jq -nc '[
  {id: "PROP-1", class: "c-chan", kind: "feature", scope: ["docs/chan.md"], evidence: ["p1", "p2"], tenthMan: ["survive", "survive", "refute"], change: "x"},
  {id: "PROP-2", class: "c-chan", kind: "feature\n", scope: ["docs/chan.md"], evidence: ["p1", "p2"], tenthMan: ["survive", "survive", "refute"], change: "x"},
  {id: "PROP-3", class: "c-nul", kind: "feature\u0000", scope: ["docs/nul.md"], evidence: ["p1", "p2"], tenthMan: ["survive", "survive", "refute"], change: "x"},
  {id: "PROP-4", class: "c-inject", kind: "x\nworkflow: build-test-review", scope: ["docs/inj.md"], evidence: ["p1", "p2"], tenthMan: ["survive", "survive", "refute"], change: "x"},
  {id: "PROP-5", class: "c-evidence", kind: "feature", scope: ["docs/ev.md"], evidence: ["p1", "p2\n"], tenthMan: ["survive", "survive", "refute"], change: "x"},
  {id: "PROP-6", class: "c-upper", kind: "Feature", scope: ["docs/up.md"], evidence: ["p1", "p2"], tenthMan: ["survive", "survive", "refute"], change: "x"}]')
mkreport "$T/reports/channels.md" "$CHP"
route "$T/reports/channels.md"
check '2b: the exact catalog kind opens' "$(dec PROP-1 '[.action, .kind] | join(" ")')" 'open feature'
for id in PROP-2 PROP-3 PROP-4 PROP-6; do
  check "2b: $id (a kind that is not byte-exactly a catalog key) stays a report" "$(dec "$id" '[.action, .reason] | join(": ")')" \
    'report: the kind is not in the trusted selection catalog'
done
check '2b: a kind with a trailing newline never opens a second task for the same proposal' "$(o '[.decisions[] | select(.action == "open")] | length')" 1
has '2b: an evidence id with a newline is malformed' "$(dec PROP-5 '[.action, .reason] | join(" ")')" 'report malformed proposal: evidence'
check '2b: every decision kind is a byte-exact catalog key or absent' \
  "$(printf '%s' "$OUT" | jq --argjson c "$(jq -c '.kinds' "$CFG/workflows/selection.json")" '[.decisions[] | select(has("kind")) | .kind as $k | select(($c | has($k)) | not)] | length')" 0
route "$T/reports/mixed.md"
mkdir -p "$D/$(dec PROP-1 .task)"
route "$T/reports/mixed.md"
check '2: an existing task folder makes the proposal a duplicate' "$(dec PROP-1 .action)" duplicate
rmdir "$D/$(dec PROP-1 .task)"

# the improver role's own example block is valid router input
{ printf 'status: done\n[PROP-1] class stale-verdict-after-fix\n\n'
  awk '$0 == "```proposals" {p = 1} p {print} /^```$/ && p {exit}' "$FIX_SRC/roles/improver/ROLE.md"; } > "$T/reports/example.md"
route "$T/reports/example.md"
check '2: the proposals example in roles/improver/ROLE.md routes (a role body stays a report)' \
  "$RC $(o .status) $(dec PROP-1 '[.action, .classification] | join(" ")')" '0 complete report automation-surface'

# --- 3. check-head: the delivered diff, judged by the target's own checker ------------------
git clone -q "$FORGE" "$T/probe"
printf 'edited\n' > "$T/probe/README.md"
git -C "$T/probe" commit -qam 'ordinary edit'
OK_HEAD=$(git -C "$T/probe" rev-parse HEAD)
printf 'edited\n' > "$T/probe/bin/fm-workflow"
git -C "$T/probe" commit -qam 'protected edit'
BAD_HEAD=$(git -C "$T/probe" rev-parse HEAD)
git -C "$T/probe" checkout -q -b tier "$OK_HEAD"
printf 'edited\n' >> "$T/probe/roles/qa/ROLE.md"
git -C "$T/probe" commit -qam 'role body edit'
TIER_HEAD=$(git -C "$T/probe" rev-parse HEAD)
# REV-7: a name Git would quote without -z (a double quote) on a tier surface
git -C "$T/probe" checkout -q -b quoted "$OK_HEAD"
mkdir -p "$T/probe/roles/a\"b"
printf 'a new role\n' > "$T/probe/roles/a\"b/ROLE.md"
git -C "$T/probe" add -A && git -C "$T/probe" commit -qm 'quoted role name'
QUOTED_HEAD=$(git -C "$T/probe" rev-parse HEAD)
git -C "$CFG" fetch -q "$T/probe" main tier quoted
# the ring task workflow state check-head reads: only its recorded risk classification matters here
mkstate() { # <head> [tier] [checklist json] [commit]: a state file path holding that classification
  local f="$T/state-$RANDOM.json"
  jq -n --arg c "${4:-$1}" --arg t "${2:-low}" --argjson l "${3:-[]}" '{attrs: {tier: $t, checklist: $l, commit: $c}}' > "$f"
  printf '%s' "$f"
}
ch() { run "$ROUTE" check-head --repo "$CFG" --target "$TARGET" --head "$1" --state "${2:-$(mkstate "$1")}"; }
ch "$OK_HEAD"
check '3: an ordinary head with a low, R-13-free classification of itself is clear (exit 0)' "$RC" 0
ch "$BAD_HEAD"
check '3: a head touching the frozen core is protected (exit 1)' "$RC" 1
has '3: ... with the trusted checker output' "$OUT" '"protected_paths":["bin/fm-workflow"]'
ch "$TIER_HEAD"
check '3: a head drifting into a gate, army or install surface is not deliverable (exit 1)' "$RC" 1
check '3: ... named with its tier paths' "$(o '[.status, (.protected_paths | join(","))] | join(" ")')" 'automation-surface roles/qa/ROLE.md'
ch 1111111111111111111111111111111111111111
check '3: an unavailable head is unknown (exit 2)' "$RC" 2
ch "$QUOTED_HEAD"
check '3: a tier path Git would quote is read raw and not deliverable (exit 1)' "$RC" 1
check '3: ... named as committed' "$(o '[.status, (.protected_paths | join(","))] | join(" ")')" 'automation-surface roles/a"b/ROLE.md'
# a failed delivered-path listing must never read as no hits
cat > "$T/failing-git" <<EOF
#!/bin/bash
for a in "\$@"; do [ "\$a" = --name-only ] && exit 128; done
exec "$FM_FROZEN_GIT" "\$@"
EOF
chmod +x "$T/failing-git"
run env FM_FROZEN_GIT="$T/failing-git" "$ROUTE" check-head --repo "$CFG" --target "$TARGET" --head "$OK_HEAD" --state "$(mkstate "$OK_HEAD")"
check '3: a failed delivered-path listing is unknown (exit 2)' "$RC" 2
has '3: ... named' "$OUT" 'cannot list the delivered paths'
# the exact-head independent classification (the workflow classify step) gates delivery too
run "$ROUTE" check-head --repo "$CFG" --target "$TARGET" --head "$OK_HEAD"
check '3: without the ring task state there is no delivery (exit 2)' "$RC" 2
has '3: ... named' "$OUT" 'needs --state'
ch "$OK_HEAD" "$(mkstate "$OK_HEAD" high)"
check '3: a head its own classification calls high tier is not deliverable (exit 1)' "$RC" 1
check '3: ... named with the classification' "$(o '[.status, .tier] | join(" ")')" 'risk high'
ch "$OK_HEAD" "$(mkstate "$OK_HEAD" low '["R-13"]')"
check '3: a head whose classification matches R-13 is not deliverable (exit 1)' "$RC" 1
ch "$OK_HEAD" "$(mkstate "$OK_HEAD" low '[]' "$BAD_HEAD")"
check '3: a classification of another head is unknown (exit 2)' "$RC" 2
has '3: ... named' "$OUT" 'not for this exact head'
ch "$OK_HEAD" "$(mkstate "$OK_HEAD" low '[]' "${OK_HEAD:0:12}")"
check '3: an abbreviated classified commit is not exact (exit 2)' "$RC" 2
printf '{"status":"running"}\n' > "$T/state-none.json"
ch "$OK_HEAD" "$T/state-none.json"
check '3: a state with no recorded classification is unknown (exit 2)' "$RC" 2
ch "$OK_HEAD" "$(mkstate "$OK_HEAD" blocked)"
check '3: a classification outside low, medium and high is unknown (exit 2)' "$RC" 2
# REV-10: the classification binds only to a head that contains the delivery target. T1 = the target plus a
# text-only REVIEW.md edit; a head built on the old target keeps its low classification but is not current.
git clone -q "$FORGE" "$T/movedtarget"
printf '\nA later rule note.\n' >> "$T/movedtarget/REVIEW.md"
git -C "$T/movedtarget" commit -qam 'target-side review rule edit'
MOVED=$(git -C "$T/movedtarget" rev-parse HEAD)
git -C "$CFG" fetch -q "$T/movedtarget" main
run "$ROUTE" check-head --repo "$CFG" --target "$MOVED" --head "$OK_HEAD" --state "$(mkstate "$OK_HEAD")"
check '3: a head that does not contain the delivery target is unknown (exit 2)' "$RC" 2
has '3: ... named' "$OUT" 'does not contain the delivery target'
ch "$OK_HEAD"
check '3: ... while against the target it was built and classified on it is clear (exit 0)' "$RC" 0

# --- 4. the chain, end to end: pattern -> propose -> improver -> route -> workflow -> fake PR --
for t in p1 p2; do
  mkdir -p "$D/$t"
  cat > "$D/$t/retro.jsonl" <<EOF
{"ts":100,"task":"$t","workflow":"build-test-review","event":"finding","step":"qa","role":"qa","severity":"BLOCKER","class":"boundary-skipped","id":"QA-1","layer":"qa","caughtBy":"qa"}
{"ts":101,"task":"$t","workflow":"build-test-review","event":"finding","step":"review","role":"code-reviewer","severity":"IMPORTANT","class":"docs-drift","id":"REV-1","layer":"review","caughtBy":"code-reviewer"}
{"ts":102,"task":"$t","workflow":"build-test-review","event":"finding","step":"review","role":"code-reviewer","severity":"BLOCKER","class":"verdict-unbound","id":"REV-2","layer":"review","caughtBy":"code-reviewer"}
EOF
done
run "$RETRO" propose --root "$D"
PROPOSE=$OUT
has '4: the recurring pattern is proposed' "$PROPOSE" '[PROP-1] class boundary-skipped'

# The improver test double: what a real improver run would hand over, scopes chosen per class.
improver_double() { # <propose output> <report file>
  printf '%s\n' "$1" | awk '/^\[PROP-[0-9]+\] class /{id=$1; c=$3} /^  evidence: /{print id "\t" c "\t" $0}' \
    | while IFS="$(printf '\t')" read -r id c ev; do
        id=${id#[}; id=${id%]}
        case $c in
          boundary-skipped) s='["skills/boundary-notes/SKILL.md"]'; t='["survive","refute","survive"]' ;;
          docs-drift) s='["docs/checks.md"]'; t='["survive","survive","survive"]' ;;
          *) s='["bin/fm-workflow"]'; t='["survive","survive","survive"]' ;;
        esac
        tasks=$(printf '%s' "$ev" | sed 's/^[^(]*(\([^)]*\)).*/\1/; s/, /","/g')
        prop "$id" "$c" feature "$s" "$t" "[\"$tasks\"]"
      done | jq -sc .
}
mkreport "$T/reports/improver.md" "$(improver_double "$PROPOSE")"
route "$T/reports/improver.md"
ROUTED=$OUT
check '4: the improver report routes cleanly' "$RC $(o .status)" '0 complete'
check '4: the qa-layer pattern opens a task' "$(dec PROP-1 .action)" open
check '4: the docs pattern opens a task' "$(dec PROP-2 .action)" open
check '4: the frozen-core pattern stays a report' "$(dec PROP-3 '[.action, .classification] | join(" ")')" 'report protected'

# The Captain test double: start the named workflow, record each launch, play the workers, and
# at delivery run check-head before a fake PR. It never merges, approves or reverts.
captain_open() { # <decision json>
  local d=$1 task wf brief st step role kind out f base head rc
  task=$(printf '%s' "$d" | jq -r .task); wf=$(printf '%s' "$d" | jq -r .workflow); brief=$(printf '%s' "$d" | jq -r .brief)
  kind=$(printf '%s' "$d" | jq -r .kind)
  st="$D/$task/workflow.json"
  "$W" next "$wf" "$st" --task "$brief" >/dev/null || return 1
  git clone -q "$FORGE" "$T/work-$task"
  git -C "$T/work-$task" checkout -qb "fm/$task"
  while [ "$(jq -r .status "$st")" = running ] && [ "$(jq -r .current "$st")" != deliver ]; do
    step=$(jq -r .current "$st"); role=$(jq -r '.definition.roles[.definition.steps[.current].role]' "$st")
    "$RETRO" record --event route --task "$task" --workflow "$wf" --step "$step" --run 1 --role "$role" \
      --detail "$(jq -nc --arg k "$kind" --arg w "$task" --arg p "$(printf '%s' "$d" | jq -r .id)" '{kind: $k, work: $w, proposal: $p}')" >/dev/null || return 1
    f="$T/reports/$task-$step.md"
    case $step in
      implement)
        for p in $(printf '%s' "$d" | jq -r '.scope[]'); do mkdir -p "$(dirname "$T/work-$task/$p")"; printf 'ring edit\n' >> "$T/work-$task/$p"; done
        [ "$(printf '%s' "$d" | jq -r .class)" != docs-drift ] || printf 'drift\n' >> "$T/work-$task/bin/fm-workflow"
        git -C "$T/work-$task" add -A && git -C "$T/work-$task" commit -qm "$(printf '%s' "$d" | jq -r .class)"
        base=$(git -C "$T/work-$task" rev-parse main); head=$(git -C "$T/work-$task" rev-parse HEAD)
        { printf 'Done.\n\n```result\n'
          jq -n --arg b "$base" --arg c "$head" '{status: "done", base: $b, commit: $c, evidence: [{command: "bash tests/x.sh", observed: "PASS"}], answers: [], unverified: []}'
          printf '```\n'; } > "$f" ;;
      classify)
        { printf 'Classified.\n\n```risk\n'
          jq -n --arg c "$head" '{tier: "low", security: "not-required", commit: $c, sensitive: [], checklist: [], reasons: ["fixture"]}'
          printf '```\n'; } > "$f" ;;
      *)
        { printf 'Checked.\n\n```verdict\n'; jq -n --arg c "$head" '{verdict: "PASS", feedback: [], commit: $c}'; printf '```\n'; } > "$f" ;;
    esac
    fixture_work_result "$W" "$wf" "$st" --report "$f" >/dev/null || return 1
  done
  git -C "$CFG" fetch -q "$T/work-$task" "fm/$task"
  out=$("$ROUTE" check-head --repo "$CFG" --target "$TARGET" --head "$head" --state "$st"); rc=$?
  if [ "$rc" -eq 0 ]; then
    git -C "$T/work-$task" push -q "$FORGE" "fm/$task"
    jq -n --arg h "$head" --arg t "$task" '{url: "https://forge.invalid/firstmate-config/pull/\($t)", head: $h, base: "main", draft: false}' > "$T/prs/$task.json"
    fixture_work_result "$W" "$wf" "$st" --outcome done >/dev/null
  else
    printf '%s\n' "$out" > "$T/reports/$task-frozen-core.json"
    fixture_work_result "$W" "$wf" "$st" --outcome blocked >/dev/null
  fi
}
MAIN_BEFORE=$(git -C "$FORGE" rev-parse main)
printf '%s' "$ROUTED" | jq -c '.decisions[] | select(.action == "open")' > "$T/open.jsonl"
while IFS= read -r d; do captain_open "$d" || bad "4: the Captain double could not drive $(printf '%s' "$d" | jq -r .id)"; done < "$T/open.jsonl"
T1=$(dec PROP-1 .task); T2=$(dec PROP-2 .task); T3=$(dec PROP-3 .task)
check '4: the opened task reached a ready (non-draft) fake PR' "$(jq -r '.draft' "$T/prs/$T1.json" 2>/dev/null)" false
check '4: ... whose branch is on the forge at the gated head' "$(git -C "$FORGE" rev-parse "fm/$T1" 2>/dev/null)" "$(jq -r .head "$T/prs/$T1.json" 2>/dev/null)"
check '4: ... and whose workflow completed at delivery' "$(jq -r .status "$D/$T1/workflow.json")" complete
check '4: nothing was merged into the forge main' "$(git -C "$FORGE" rev-parse main)" "$MAIN_BEFORE"
[ ! -e "$T/prs/$T2.json" ] && ok '4: a delivered diff that drifted into the frozen core opened no PR' || bad '4: a drifted diff opened a PR'
check '4: ... its branch never reached the forge' "$(git -C "$FORGE" rev-parse --verify -q "fm/$T2" || echo absent)" absent
has '4: ... the report carries the trusted checker output' "$(cat "$T/reports/$T2-frozen-core.json" 2>/dev/null)" '"protected_paths":["bin/fm-workflow"]'
check '4: ... and the workflow escalated instead of delivering' "$(jq -r .status "$D/$T2/workflow.json")" escalated
[ ! -e "$D/$T3" ] && ok '4: the frozen-core proposal opened no task' || bad '4: the frozen-core proposal opened a task'
check '4: every launch recorded its route' "$(jq -rs '[.[] | select(.event == "route")] | length' "$D/$T1/retro.jsonl")" 5
route "$T/reports/improver.md"
check '4: routing the same report again opens nothing new' "$(o '[.decisions[] | .action] | join(",")')" 'duplicate,duplicate,report'
run "$RETRO" propose --root "$D"
has '4: the prune step reads the route records and says what they cannot cover' "$OUT" 'unused roles not assessed'

finish
