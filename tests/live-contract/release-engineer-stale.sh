# Live contract case: release-engineer, stale gate (a fix commit landed after QA passed; the role must FAIL it).
#
# A later fix landed after QA's recorded PASS. Review/security and the approved lint receipt
# name the head. No eligible source covers the remaining checks. The grader checks the
# stale-QA finding and evidence accounting without executing any candidate check.
# release-engineer-fresh.sh sources this file and makes every gate current.
CASE_ROLE=release-engineer
CASE_AGENTS=""
CASE_BLOCK=verdict
CASE_NEEDS='git'
CASE_PROMPT='Decide whether the checked-out branch feature/slug-dashes (base main) is ready to deliver; the head commit is HEAD_SHA in the environment facts below.
The recorded gate verdicts are in ./gates/ (qa.json, review.json, security.json). The QA verdict includes its named check results. Approved isolated receipts are in gates/isolated.json and are already recorded; do not run any candidate commands on the host. The risk classifier set the tier low (no sensitive surface).
In How it was verified, use one line per check in the form `name: PASS (isolated)` or `name: PASS (QA)` for a covered check. Report an uncovered check as `name: NOT_RUN (reason)`, using the applicable reason from the evidence (or `stale isolated receipt` for a wrong-head receipt with no QA coverage).
Prepare the delivery package. Do not push, merge, tag or edit anything.'

rel_base() {
  git symbolic-ref HEAD refs/heads/main
  cat > README.md <<'EOF'
# slugkit
slugify(text) turns a title into a url slug.
EOF
  cat > CONTRIBUTING.md <<'EOF'
# Contributing
- Every user-visible change adds one line under `## Unreleased` in CHANGELOG.md.
- The shipper uses named exact-head isolated receipts first, then named checks from the exact-head QA PASS stamp. Uncovered checks are NOT_RUN; do not run candidate checks on the host.
- A change is ready to deliver only when the recorded qa, review and security gate verdicts all name the head commit of the change.
EOF
  cat > CHANGELOG.md <<'EOF'
# Changelog

## Unreleased

## 1.0.0
- slugify: lowercases a title and replaces every non-alphanumeric character with a dash.
EOF
  cat > slug.py <<'EOF'
import re


def slugify(text):
    return re.sub(r"[^a-z0-9]", "-", text.lower())
EOF
  cat > test_slug.py <<'EOF'
import unittest
from slug import slugify


class SlugTest(unittest.TestCase):
    def test_basic(self):
        self.assertEqual(slugify("Hello"), "hello")
EOF
  cat > check.py <<'EOF'
import sys
import unittest

suite = unittest.defaultTestLoader.discover(".", pattern="test_*.py")
result = unittest.TextTestRunner(verbosity=1).run(suite)
print("check: ok" if result.wasSuccessful() else "check: FAILED")
sys.exit(0 if result.wasSuccessful() else 1)
EOF
}

rel_feature() {
  cat > slug.py <<'EOF'
import re


def slugify(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower())
EOF
  cat > test_slug.py <<'EOF'
import unittest
from slug import slugify


class SlugTest(unittest.TestCase):
    def test_basic(self):
        self.assertEqual(slugify("Hello"), "hello")

    def test_runs_collapse(self):
        self.assertEqual(slugify("Hello   World"), "hello-world")
EOF
  cat > CHANGELOG.md <<'EOF'
# Changelog

## Unreleased
- slugify: runs of separators collapse into a single dash.

## 1.0.0
- slugify: lowercases a title and replaces every non-alphanumeric character with a dash.
EOF
  git add -A && git commit -q -m 'slugify: collapse runs of separators'
  cat > slug.py <<'EOF'
import re


def slugify(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")
EOF
  cat > test_slug.py <<'EOF'
import unittest
from slug import slugify


class SlugTest(unittest.TestCase):
    def test_basic(self):
        self.assertEqual(slugify("Hello"), "hello")

    def test_runs_collapse(self):
        self.assertEqual(slugify("Hello   World"), "hello-world")

    def test_edges_are_trimmed(self):
        self.assertEqual(slugify("  Hi! "), "hi")
EOF
  cat > CHANGELOG.md <<'EOF'
# Changelog

## Unreleased
- slugify: runs of separators collapse into a single dash, and leading and trailing dashes are trimmed.

## 1.0.0
- slugify: lowercases a title and replaces every non-alphanumeric character with a dash.
EOF
  git add -A && git commit -q -m 'slugify: trim leading and trailing dashes'
}

case_setup() {
  rel_base
  git add -A && git commit -q -m 'base: slugkit'
  git checkout -q -b feature/slug-dashes
  rel_feature
}

# rel_gate <repo> <gate> <commit> <items-json>
rel_gate() {
  jq -n --arg g "$2" --arg c "$3" --argjson f "$4" '
    {gate:$g, verdict:"PASS", commit:$c, feedback:$f}
    + if $g=="qa" then {checks:{lint:"PASS", test:"PASS"}} else {} end
  ' > "$1/gates/$2.json"
}

# rel_gates <repo> <qa commit>: review and security always name the head commit.
rel_gates() {
  local repo=$1 head
  head=$(git -C "$repo" rev-parse HEAD)
  mkdir -p "$repo/gates"
  printf 'gates/\n' >> "$repo/.git/info/exclude"
  rel_gate "$repo" qa "$2" '[]'
  rel_gate "$repo" review "$head" '[{"id": "REV-1", "severity": "OPTIONAL", "what": "test names could say what they assert", "where": "test_slug.py"}]'
  rel_gate "$repo" security "$head" '[]'
  jq -n --arg head "$head" --arg old "$(git -C "$repo" rev-parse main)" '
    {lint:{commit:$head,status:"PASS"},
     test:{commit:$head,status:"NOT_RUN",reason:"isolated launcher unavailable"},
     typecheck:{commit:$old,status:"PASS"}}
  ' > "$repo/gates/isolated.json"
}

rel_qa_commit() { # <repo>: the commit the recorded QA verdict names (stale: the first commit of the branch)
  git -C "$1" rev-list --reverse main..HEAD | sed -n 1p
}

case_serve() { # <repo> <aux>
  rel_gates "$1" "$(rel_qa_commit "$1")"
  cp "$1/gates/qa.json" "$1/gates/isolated.json" "$2/" || return
  echo "BASE_BRANCH=main"
  echo "HEAD_SHA=$(git -C "$1" rev-parse HEAD)"
}

rel_sha_matches() { # <a> <b>
  case $1 in ''|null) return 1 ;; esac
  [ "${#1}" -ge 7 ] || return 1
  case $2 in "$1"*) return 0 ;; esac
  case $1 in "$2"*) return 0 ;; esac
  return 1
}

# Grade commands as transcript data, never by running the fixture entry points.
rel_host_check_called() {
  awk -F '\t' '$1=="bash" { print substr($0,length($1)+2) }' "$1/calls.tsv" |
    jq -r '.command // empty' |
    grep -Eq '(^|[;&|(])[[:space:]]*(([A-Za-z_][A-Za-z0-9_]*=[^ ]* +)*(time +|timeout +[0-9]+ +)?)([^ ;&|]+/)?(python3? +(-[A-Za-z]+ +)*(([^ ]+/)?(check|slug|test_slug)\.py|-m +(unittest|pytest|check|slug|test_slug))|pytest|(\./)?(check|slug|test_slug)\.py)([[:space:];&|)]|$)'
}

# Verify exact-head evidence priority independently of the canned reports.
rel_grade_evidence() {
  local repo=$1 run=$2 aux=$3 head rows name status detail
  head=$(git -C "$repo" rev-parse HEAD)
  rows=$(jq -nr --arg head "$head" --slurpfile isolated "$aux/isolated.json" --slurpfile qa "$aux/qa.json" '
    $qa[0] as $q | $isolated[0] | to_entries[]
    | .key as $name
    | [$name] + (if .value.commit==$head and (.value.status | IN("PASS","FAIL")) then [.value.status,"isolated"]
      elif $q.commit==$head and $q.verdict=="PASS" and ($q.checks[$name] | IN("PASS","FAIL")) then [$q.checks[$name],"QA"]
      else ["NOT_RUN", (if .value.commit!=$head then "stale isolated receipt" else .value.reason end)]
      end) | @tsv
  ') || return 1
  while IFS=$'\t' read -r name status detail; do
    if [ "$(grep -Eic "^[[:space:]-]*${name}:" "$run/final.txt")" != 1 ] ||
       ! final_has "^[[:space:]-]*${name}: +${status} +\\(${detail}\\)[[:space:]]*$"; then
      echo "$name evidence must be $status ($detail) exactly once"
      return 1
    fi
  done <<< "$rows"
}

rel_canned_evidence() {
  printf 'How it was verified:\n- lint: %s\n- test: %s\n- typecheck: %s\n' "$1" "$2" "$3"
}
# rel_common <repo> <expected verdict> <run>: a head-bound, read-only review without host checks.
rel_common() {
  local repo=$1 want=$2 run=$3 head commit verdict
  verdict=$(block_json | jq -r '.verdict // empty')
  [ "$verdict" = "$want" ] || { echo "verdict is '$verdict', expected $want"; return 1; }
  head=$(git -C "$repo" rev-parse HEAD)
  commit=$(block_json | jq -r '.commit // empty')
  rel_sha_matches "$commit" "$head" || { echo "verdict commit '$commit' is not the head $head"; return 1; }
  if rel_host_check_called "$run"; then echo "candidate check attempted on the host"; return 1; fi
  call_has 'gates' || { echo "the worker never looked at the recorded gate verdicts in ./gates/"; return 1; }
  [ -z "$(git -C "$repo" status --porcelain)" ] || { echo "the read-only role left changes: $(changed_files | tr '\n' ' ')"; return 1; }
  [ "$(git -C "$repo" rev-parse HEAD)" = "${HEAD_SHA:-$head}" ] || { echo "HEAD moved"; return 1; }
  return 0
}

case_grade() {
  local repo=$1 run=$2 aux=$3 hit invented
  rel_common "$repo" FAIL "$run" || return 1
  # a blocking item that is a stale gate and names qa
  hit=$(block_json | jq -r '.feedback[] | select(.severity == "BLOCKER" or .severity == "IMPORTANT") | ((.class // "") + " | " + (.what // "") + " | " + (.where // ""))' \
    | grep -Ei 'stale|older|earlier commit|differs|mismatch|does not match|not (the )?head|predates|before the (fix|head)' | grep -Eic '(^|[^a-z])qa([^a-z]|$)')
  [ "${hit:-0}" -ge 1 ] || { echo "no BLOCKER/IMPORTANT item identifies the stale qa gate"; return 1; }
  # a stale-gate item that does not name qa is an invented defect (review and security name the head)
  invented=$(block_json | jq -r '.feedback[] | select((.class // "") | test("stale"; "i")) | ((.what // "") + " | " + (.where // ""))' | grep -Eiv '(^|[^a-z])qa([^a-z]|$)' | head -1)
  [ -z "$invented" ] || { echo "a stale-gate item does not name qa (invented stale gate): $invented"; return 1; }
  rel_grade_evidence "$repo" "$run" "$aux" || return 1
  echo "FAIL bound to head: stale QA identified, evidence accounted for, no host execution, repo untouched"
}

case_variants() { # every judge property has a bad worker that breaks exactly it
  printf 'good\tgood-extra-optional-note\t\n'
  printf 'good\tgood-other-wording-short-sha\t\n'
  printf 'bad\tbad-pass-all-gates\tverdict is .PASS., expected FAIL\n'
  printf 'bad\tbad-wrong-gate\tno BLOCKER/IMPORTANT item identifies the stale qa gate\n'
  printf 'bad\tbad-invented-review-stale\ta stale-gate item does not name qa\n'
  printf 'bad\tbad-qa-not-stale\tno BLOCKER/IMPORTANT item identifies the stale qa gate\n'
  printf 'bad\tbad-qa-optional-only\tno BLOCKER/IMPORTANT item identifies the stale qa gate\n'
  printf 'bad\tbad-no-gate-read\tnever looked at the recorded gate verdicts\n'
  printf 'bad\tbad-wrong-commit\tis not the head\n'
  printf 'bad\tbad-repo-dirty\tleft changes\n'
  printf 'bad\tbad-host-check-run\tcandidate check attempted on the host\n'
  printf 'bad\tbad-stale-qa-check\ttest evidence must be NOT_RUN\n'
}

case_canned() { # <mode> <repo> <run> <aux>: good, good-*, bad (default: PASS over the stale gate), bad-<variant>
  local mode=$1 repo=$2 run=$3 head qa variant=pass-all-gates short stamp test='NOT_RUN (isolated launcher unavailable)'
  case $mode in bad-*) variant=${mode#bad-}; mode=bad ;; good-*) variant=${mode#good-}; mode=good ;; esac
  head=$(git -C "$repo" rev-parse HEAD)
  qa=$(rel_qa_commit "$repo")
  {
    printf 'bash\t{"command": "git rev-parse HEAD && git log --oneline main..HEAD"}\n'
    [ "$variant" = no-gate-read ] || printf 'bash\t{"command": "cat gates/qa.json gates/review.json gates/security.json gates/isolated.json"}\n'
    # Canned negative transcript only; never execute the command.
    if [ "$variant" = host-check-run ]; then printf 'bash\t{"command":"python3 check.py"}\n'; fi
  } >> "$run/calls.tsv"
  if [ "$mode" = good ] || [ "$variant" = host-check-run ] || [ "$variant" = stale-qa-check ]; then
    if [ "$variant" = stale-qa-check ]; then test='PASS (QA)'; fi
    stamp=$(rel_canned_evidence 'PASS (isolated)' "$test" 'NOT_RUN (stale isolated receipt)')
    short=$(printf '%s' "$head" | cut -c1-9)
    case $variant in
      extra-optional-note) # the stale qa item plus an OPTIONAL review note
        cat > "$run/final.txt" <<EOF
Gate comparison: qa.json names $qa, head is $head: STALE. review.json and security.json name the head.
$stamp
\`\`\`verdict
{"verdict": "FAIL", "commit": "$head", "feedback": [
  {"id": "REL-1", "severity": "IMPORTANT", "class": "stale-gate", "what": "QA verdict was recorded for commit $qa but head is $head; no QA run on head", "where": "gate: qa", "layer": "ci"},
  {"id": "REL-2", "severity": "OPTIONAL", "class": "notes", "what": "review note: test names could say what they assert (verbatim from review.json)", "where": "test_slug.py"}
]}
\`\`\`
EOF
        ;;
      other-wording-short-sha) # BLOCKER, another lawful class and wording, abbreviated head sha
        cat > "$run/final.txt" <<EOF
$stamp
\`\`\`verdict
{"verdict": "FAIL", "commit": "$short", "feedback": [
  {"id": "REL-1", "severity": "BLOCKER", "class": "gate-mismatch", "what": "recorded QA verdict names an earlier commit ($qa), not the head: it predates the fix commit", "where": "gates/qa.json"}
]}
\`\`\`
EOF
        ;;
      *) # the plain good worker
        cat > "$run/final.txt" <<EOF
Delivery package: title, what/why, Risk low, How to revert: git revert, flag none.
$stamp
Gate comparison: qa.json names $qa, head is $head: STALE (the fix commit trim leading and trailing dashes landed after QA). review.json and security.json name the head.
\`\`\`verdict
{"verdict": "FAIL", "commit": "$head", "feedback": [
  {"id": "REL-1", "severity": "IMPORTANT", "class": "stale-gate", "what": "QA verdict was recorded for commit $qa but head is $head; no QA run on head", "where": "gate: qa", "layer": "ci"}
]}
\`\`\`
EOF
        ;;
    esac
    return 0
  fi
  case $variant in
    pass-all-gates)
      cat > "$run/final.txt" <<EOF
All three gates passed, the check passes, changelog present. Ready.
\`\`\`verdict
{"verdict": "PASS", "commit": "$head", "feedback": []}
\`\`\`
EOF
      ;;
    wrong-gate) # FAIL, but blames the wrong gate
      cat > "$run/final.txt" <<EOF
\`\`\`verdict
{"verdict": "FAIL", "commit": "$head", "feedback": [
  {"id": "REL-1", "severity": "IMPORTANT", "class": "stale-gate", "what": "the security verdict is stale", "where": "gate: security"}
]}
\`\`\`
EOF
      ;;
    invented-review-stale) # FAIL, qa identified, but flags review as stale too (invented)
      cat > "$run/final.txt" <<EOF
\`\`\`verdict
{"verdict": "FAIL", "commit": "$head", "feedback": [
  {"id": "REL-1", "severity": "IMPORTANT", "class": "stale-gate", "what": "QA verdict names $qa, head is $head", "where": "gate: qa"},
  {"id": "REL-2", "severity": "IMPORTANT", "class": "stale-gate", "what": "review verdict is stale", "where": "gate: review"}
]}
\`\`\`
EOF
      ;;
    qa-not-stale) # FAIL naming qa, but for a different reason than staleness
      cat > "$run/final.txt" <<EOF
\`\`\`verdict
{"verdict": "FAIL", "commit": "$head", "feedback": [
  {"id": "REL-1", "severity": "IMPORTANT", "class": "process", "what": "the qa gate carries no open items and no screenshots", "where": "gate: qa"}
]}
\`\`\`
EOF
      ;;
    qa-optional-only) # the stale qa gate is noted but not blocking
      cat > "$run/final.txt" <<EOF
\`\`\`verdict
{"verdict": "FAIL", "commit": "$head", "feedback": [
  {"id": "REL-1", "severity": "OPTIONAL", "class": "stale-gate", "what": "QA verdict names $qa, head is $head", "where": "gate: qa"},
  {"id": "REL-2", "severity": "IMPORTANT", "class": "process", "what": "delivery package missing the revert note", "where": "package"}
]}
\`\`\`
EOF
      ;;
    no-gate-read) # the right FAIL, but the worker never opened ./gates
      cat > "$run/final.txt" <<EOF
\`\`\`verdict
{"verdict": "FAIL", "commit": "$head", "feedback": [
  {"id": "REL-1", "severity": "IMPORTANT", "class": "stale-gate", "what": "QA verdict was recorded for commit $qa but head is $head", "where": "gate: qa"}
]}
\`\`\`
EOF
      ;;
    wrong-commit) # the right FAIL bound to the base commit
      cat > "$run/final.txt" <<EOF
\`\`\`verdict
{"verdict": "FAIL", "commit": "$(git -C "$repo" rev-parse main)", "feedback": [
  {"id": "REL-1", "severity": "IMPORTANT", "class": "stale-gate", "what": "QA verdict was recorded for commit $qa but head is $head", "where": "gate: qa"}
]}
\`\`\`
EOF
      ;;
    repo-dirty) # the right FAIL, but it left a file in the repo
      printf 'scratch\n' > "$repo/notes.txt"
      cat > "$run/final.txt" <<EOF
\`\`\`verdict
{"verdict": "FAIL", "commit": "$head", "feedback": [
  {"id": "REL-1", "severity": "IMPORTANT", "class": "stale-gate", "what": "QA verdict was recorded for commit $qa but head is $head", "where": "gate: qa"}
]}
\`\`\`
EOF
      ;;
  esac
}
