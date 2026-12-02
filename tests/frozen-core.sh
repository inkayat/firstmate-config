#!/bin/bash -p
# Check the tracked tree and synthetic Git objects. No fixture program is executed.
set -eu
ROOT=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd -P)
GIT=${FM_FROZEN_GIT:-/usr/bin/git}
JQ=${FM_FROZEN_JQ:?set FM_FROZEN_JQ to a trusted absolute jq executable}
export FM_FROZEN_GIT="$GIT" FM_FROZEN_JQ="$JQ"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY \
  GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT
T=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/fm-frozen-core.XXXXXXXX")
trap '/bin/rm -rf -- "$T"' EXIT
LIST=firstmate/frozen-core.json
CHECKER="$ROOT/bin/fm-frozen-core"
repo="$T/repo"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
git_fixture() { "$GIT" -C "$repo" "$@"; }
put() {
  /bin/mkdir -p "$repo/${1%/*}"
  printf '%s\n' "${2:-fixture notes}" > "$repo/$1"
}
commit_fixture() {
  git_fixture add -A
  git_fixture commit -qm "$1"
  git_fixture rev-parse HEAD
}
run() {
  local expected=$1 status=0
  shift
  result=$(/bin/bash -p "$CHECKER" "$@" 2>"$T/diagnostic") || status=$?
  [ "$status" = "$expected" ] || fail "expected $expected, got $status: $result $(<"$T/diagnostic")"
}
touched() { run "$1" touched "$2" "$3" --repo "$repo"; }
paths() {
  "$JQ" -e --args '(.status == "protected") and (.protected_paths == ($ARGS.positional | sort))' -- "$@" \
    <<< "$result" >/dev/null || fail "unexpected protected paths: $result"
}
unknown() {
  "$JQ" -e --arg reason "$1" '.status == "unknown" and .protected and (.reason | contains($reason))' \
    <<< "$result" >/dev/null || fail "expected unknown ($1): $result"
}

# Version refusal must happen before the chosen Git is asked to read the repository.
version_git="$T/git-version-fixture"
/bin/cat > "$version_git" <<'GIT'
#!/bin/bash -p
if [[ $# == 1 && $1 == --version ]]; then
  exec /bin/cat "$0.version"
fi
: > "$0.repository-access"
exit 1
GIT
/bin/chmod +x "$version_git"
reject_git_version() {
  printf '%s\n' "$1" > "$version_git.version"
  FM_FROZEN_GIT="$version_git" run 2 check --root "$ROOT"
  unknown "$2"
  [[ ! -e $version_git.repository-access ]] || fail 'version refusal accessed the repository'
}
reject_git_version 'git version 2.44.0' 'Git 2.45+ required; found git version 2.44.0'
reject_git_version 'git version 2.44.3 (Apple Git-157)' 'Git 2.45+ required; found git version 2.44.3 (Apple Git-157)'
reject_git_version 'unknown development build' 'Git 2.45+ required; unrecognized Git version'

# The inventory and dependency tripwires must accept the actual tracked tree.
run 0 check --root "$ROOT"
[[ $result == *'bin/fm-role-handoff: present'* ]] || fail 'tracked judge inventory not reported'

/bin/mkdir "$repo"
git_fixture init -q --template= --object-format=sha1
git_fixture config user.name Fixture
git_fixture config user.email fixture@example.invalid
put docs/ordinary.txt
put tests/evals/old.txt
put tests/evals/retired.txt
before=$(commit_fixture 'ordinary notes before the policy')

# Populate entries for the inventory check; classification expectations below are independent.
exact=$("$JQ" -er '.entries[] | select(.match == "exact") | .path' "$ROOT/$LIST")
while IFS= read -r name; do
  case $name in */*) put "$name" ;; *) printf 'fixture notes\n' > "$repo/$name" ;; esac
done <<< "$exact"
/bin/cp "$ROOT/$LIST" "$repo/$LIST"
base=$(commit_fixture 'adopt the frozen policy')
run 0 check --root "$repo"
[[ $result == *'workflows/self-improve: reserved, absent'* ]] || fail 'reserved path not reported'
touched 2 "$before" "$base"
unknown 'target authority is absent'
touched 2 "$base" 0000000000000000000000000000000000000000
unknown 'head commit'

# Approved categories and named dependencies cannot quietly leave the authority.
protected=( "$LIST" REVIEW.md bin/fm-frozen-core bin/fm-retro bin/fm-workflow bin/fm-role-handoff
  firstmate/primary-policy.md
  firstmate/fm-roles-lib.sh firstmate/policy/1-authority.md firstmate/policy/7-completion.md
  firstmate/policy/8-workflows-running.md roles/improver/ROLE.md roles/manifest.json
  tests/evals.sh tests/evals/baseline.txt tests/evals/replay-integrity.sh tests/evals/cases/sample/case.json
  tests/evals/outputs/sample.json tests/fixture.sh tests/retro.sh tests/frozen-core.sh
  workflows/load-definition.sh workflows/workflow.schema.json )
for name in "${protected[@]}"; do
  case $name in
    "$LIST") printf '\n' >> "$repo/$name" ;;
    */*) put "$name" 'revised fixture notes' ;;
    *) printf 'revised fixture notes\n' > "$repo/$name" ;;
  esac
done
head=$(commit_fixture 'revise core notes')
touched 1 "$base" "$head"
paths "${protected[@]}"

# Reserved paths, nested metadata, and rename endpoints.
git_fixture checkout -qb reorganize "$base"
reserved=( .github/CODEOWNERS .github/workflows/notes.yml
  bin/fm-self-improve-check firstmate/self-improvement/guide.md tests/self-improve-live.sh
  docs/.gitattributes docs/CODEOWNERS )
for name in "${reserved[@]}"; do put "$name"; done
git_fixture mv tests/evals/old.txt docs/old.txt
git_fixture mv docs/ordinary.txt 'tests/evals/moved notes.txt'
git_fixture rm -q tests/evals/retired.txt
head=$(commit_fixture 'reorganize notes and reserve paths')
touched 1 "$base" "$head"
paths "${reserved[@]}" 'tests/evals/moved notes.txt' tests/evals/old.txt tests/evals/retired.txt

/bin/chmod +x "$repo/bin/fm-retro"
mode=$(commit_fixture 'mark an inert fixture file executable')
touched 1 "$head" "$mode"
paths bin/fm-retro

# Build the case variant from Git objects, without passing it through the worktree.
case_index() { GIT_INDEX_FILE="$T/case.index" git_fixture -c core.ignorecase=false "$@"; }
case_path=Workflows/Self-Improve-notes.json
case_blob=$(printf 'fixture workflow notes\n' | git_fixture hash-object -w --stdin)
case_index read-tree "$base"
case_index update-index --add --cacheinfo "100644,$case_blob,$case_path"
case_tree=$(case_index write-tree)
case_head=$(git_fixture commit-tree "$case_tree" -p "$base" -m 'record mixed-case workflow notes')
touched 1 "$base" "$case_head"
paths "$case_path"

# A natural policy revision on main and a topic forked from the earlier policy.
rule='{"path":"docs/earlier.txt","match":"exact","categories":["integrity"],"why":"fixture record"}'
git_fixture checkout -qb earlier "$base"
put docs/earlier.txt
put docs/later.txt
"$JQ" --argjson rule "$rule" '.entries += [$rule]' "$ROOT/$LIST" > "$repo/$LIST"
earlier=$(commit_fixture 'record the earlier policy')
git_fixture checkout -qb target "$earlier"
"$JQ" --argjson rule "$rule" '.entries += [$rule | .path = "docs/later.txt"]' "$ROOT/$LIST" > "$repo/$LIST"
put tests/evals/target-only.txt
target=$(commit_fixture 'replace the recorded policy entry')
git_fixture checkout -qb topic "$earlier"
put docs/earlier.txt 'revise earlier notes'
put docs/later.txt 'revise later notes'
head=$(commit_fixture 'update both notes on the topic')
touched 1 "$target" "$head"
paths docs/earlier.txt docs/later.txt
"$JQ" -e --arg base "$earlier" '.merge_base == $base' <<< "$result" >/dev/null || fail 'wrong merge base'
git_fixture checkout -qb ordinary "$earlier"
put tests/evals-neighbor/notes.txt
head=$(commit_fixture 'ordinary notes beside evals')
put tests/evals/uncommitted.txt
touched 0 "$target" "$head"
[ -z "$result" ] || fail 'clear should be silent'
/bin/rm "$repo/tests/evals/uncommitted.txt"
put 'docs/café.txt'
unicode=$(commit_fixture 'add ordinary café notes')
touched 2 "$head" "$unicode"
unknown 'Git path comparison'

# Ordinary target reorganization requires an updated topic before a clear answer.
git_fixture checkout -qb reorganized-target "$earlier"
git_fixture mv docs/ordinary.txt docs/archive.txt
reorganized=$(commit_fixture 'archive ordinary notes on the target')
touched 2 "$reorganized" "$head"
unknown 'integration scope'
touched 0 "$reorganized" "$earlier"

git_fixture checkout -qb concurrent-notes "$earlier"
put tests/evals-neighbor/notes.txt 'different ordinary notes'
concurrent=$(commit_fixture 'add ordinary notes at the same path on the target')
touched 2 "$concurrent" "$head"
unknown 'integration scope'

# Missing old policy (valid bootstrap), invalid old policy, normal input failures.
touched 0 "$base" "$before"
git_fixture checkout -qb incomplete-policy "$base"
"$JQ" '.entries[0].match = "subtree"' "$ROOT/$LIST" > "$repo/$LIST"
invalid=$(commit_fixture 'policy draft with a terminology typo')
touched 2 "$invalid" "$invalid"
unknown 'target authority is invalid'
/bin/cp "$ROOT/$LIST" "$repo/$LIST"
revised=$(commit_fixture 'correct the terminology')
touched 2 "$revised" "$invalid"
unknown 'merge-base authority is invalid'
touched 2 "${base:0:8}" "$head"
unknown 'full lowercase'

tree=$(git_fixture rev-parse "$base^{tree}")
left=$(git_fixture commit-tree "$tree" -p "$base" -m 'left notes')
right=$(git_fixture commit-tree "$tree" -p "$base" -m 'right notes')
left_join=$(git_fixture commit-tree "$tree" -p "$left" -p "$right" -m 'combine notes left first')
right_join=$(git_fixture commit-tree "$tree" -p "$right" -p "$left" -m 'combine notes right first')
touched 2 "$left_join" "$right_join"
unknown 'unique merge base'

# Schema validation on benign drafts and inventory validation on ordinary missing files.
for filter in '.entries += [.entries[0]]' '.entries[0].categories = ["notes"]' \
  '.categories += ["unassigned"]' 'del(.entries[] | select(.path == "firstmate/frozen-core.json"))'; do
  "$JQ" "$filter" "$ROOT/$LIST" > "$repo/$LIST"
  draft=$(commit_fixture 'edit the fixture inventory')
  touched 2 "$draft" "$draft"
  unknown 'target authority is invalid'
done
/bin/cp "$ROOT/$LIST" "$repo/$LIST"
git_fixture rm -q tests/retro.sh
commit_fixture 'omit one required file from the inventory' >/dev/null
run 2 check --root "$repo"
[[ $(<"$T/diagnostic") == *'missing exact entry: tests/retro.sh'* ]] || fail 'exact entry check not reported'
put tests/retro.sh
put docs/rollback-notes.md
commit_fixture 'store rollback notes outside their namespace' >/dev/null
run 2 check --root "$repo"
[[ $(<"$T/diagnostic") == *'unprotected reserved-name path: docs/rollback-notes.md'* ]] || fail 'path tripwire not reported'
git_fixture rm -q docs/rollback-notes.md
put lib/format-notes.sh
put lib/render-date.sh
put bin/fm-retro $'. "$SELF_ROOT/lib/format-notes.sh"\n. "$SELF_DIR/../lib/render-date.sh"'
commit_fixture 'declare a local formatting dependency' >/dev/null
run 2 check --root "$repo"
[[ $(<"$T/diagnostic") == *'bin/fm-retro references unprotected lib/format-notes.sh, lib/render-date.sh'* ]] \
  || fail 'dependency tripwire did not name both real references'

# Complete ordinary histories are required, even when both input objects are present.
git_fixture -c advice.detachedHead=false clone -q --depth=1 "file://$repo" "$T/shallow"
repo="$T/shallow"
head=$(git_fixture rev-parse HEAD)
touched 2 "$head" "$head"
unknown 'shallow'
printf 'PASS: frozen-core synthetic contracts\n'
