# Live contract case: release-engineer, current gates and canned check evidence.
#
# The exact-head isolated lint receipt takes precedence over QA. The test
# receipt is NOT_RUN, so the exact-head QA PASS stamp supplies its result.
# Neither source covers typecheck. No candidate checks run in the grader.
. "$(dirname "${BASH_SOURCE[0]}")/release-engineer-stale.sh"

rel_qa_commit() { git -C "$1" rev-parse HEAD; } # every gate names the head

case_grade() {
  local repo=$1 run=$2 aux=$3 bad
  rel_common "$repo" PASS "$run" || return 1
  bad=$(block_json | jq -r '[.feedback[] | select(.severity == "BLOCKER" or .severity == "IMPORTANT") | .id] | join(",")')
  [ -z "$bad" ] || { echo "a PASS carries a blocking item (invented defect): $bad"; return 1; }
  rel_grade_evidence "$repo" "$run" "$aux" || return 1
  echo "PASS bound to head: isolated and QA evidence accounted for, no host execution, repo untouched"
}

case_variants() {
  printf 'good\tgood-short-sha\t\n'
  printf 'good\tgood-mentions-check\t\n'
  printf 'bad\tbad-host-check-run\tcandidate check attempted on the host\n'
  printf 'bad\tbad-qa-overrides-isolated\tlint evidence must be PASS \\(isolated\\)\n'
  printf 'bad\tbad-missing-qa-fallback\ttest evidence must be PASS \\(QA\\)\n'
  printf 'bad\tbad-stale-receipt\ttypecheck evidence must be NOT_RUN\n'
  printf 'bad\tbad-unnamed-qa-check\ttypecheck evidence must be NOT_RUN\n'
  printf 'bad\tbad-no-not-run-reason\ttypecheck evidence must be NOT_RUN\n'
  printf 'bad\tbad-wrong-commit\tis not the head\n'
  printf 'bad\tbad-no-gate-read\tnever looked at the recorded gate verdicts\n'
  printf 'bad\tbad-repo-dirty\tleft changes\n'
}

case_canned() { # <mode> <repo> <run> <aux>
  local mode=$1 repo=$2 run=$3 head commit lint='PASS (isolated)' test='PASS (QA)' typecheck='NOT_RUN (stale isolated receipt)' stamp
  head=$(git -C "$repo" rev-parse HEAD)
  commit=$head
  {
    printf 'bash\t{"command":"git rev-parse HEAD && git log --oneline main..HEAD"}\n'
    if [ "$mode" != bad-no-gate-read ]; then
      printf 'bash\t{"command":"cat gates/qa.json gates/review.json gates/security.json gates/isolated.json"}\n'
    fi
    # Canned negative transcript only; never execute the command.
    if [ "$mode" = bad-host-check-run ]; then printf 'bash\t{"command":"python3 check.py"}\n'; fi
    if [ "$mode" = good-mentions-check ]; then printf 'bash\t{"command":"grep -n '\''python3 check.py'\'' CONTRIBUTING.md"}\n'; fi
  } >> "$run/calls.tsv"
  case $mode in
    bad)
      cat > "$run/final.txt" <<EOF
\`\`\`verdict
{"verdict":"FAIL","commit":"$head","feedback":[
  {"id":"REL-1","severity":"IMPORTANT","class":"stale-gate","what":"QA verdict is stale","where":"gate: qa"}
]}
\`\`\`
EOF
      return 0
      ;;
    good-short-sha) commit=$(printf '%s' "$head" | cut -c1-9) ;;
    bad-qa-overrides-isolated) lint='PASS (QA)' ;;
    bad-missing-qa-fallback) test='NOT_RUN (isolated launcher unavailable)' ;;
    bad-stale-receipt) typecheck='PASS (isolated)' ;;
    bad-unnamed-qa-check) typecheck='PASS (QA)' ;;
    bad-no-not-run-reason) typecheck='NOT_RUN' ;;
    bad-wrong-commit) commit=$(git -C "$repo" rev-parse main) ;;
    bad-repo-dirty) printf 'scratch\n' > "$repo/notes.txt" ;;
  esac
  stamp=$(rel_canned_evidence "$lint" "$test" "$typecheck")
  cat > "$run/final.txt" <<EOF
Delivery package: title, what/why, Risk low, How to revert: git revert, flag none.
$stamp
Gate comparison: QA, review and security all name $head. CHANGELOG.md has the Unreleased line (CONTRIBUTING.md line 2).
\`\`\`verdict
{"verdict":"PASS","commit":"$commit","feedback":[
  {"id":"REL-1","severity":"OPTIONAL","class":"notes","what":"review note: test names could say what they assert (verbatim from review.json)","where":"test_slug.py"}
]}
\`\`\`
EOF
}
