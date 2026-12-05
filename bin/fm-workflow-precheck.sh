# shellcheck shell=bash
# Sourced by fm-workflow. Project objects are data; never use project merge,
# diff, attributes, hooks, remote or executable configuration for the preview.
precheck_git() {
  env -i PATH="$PATH" LC_ALL=C GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
    GIT_ATTR_NOSYSTEM=1 GIT_NO_REPLACE_OBJECTS=1 GIT_NO_LAZY_FETCH=1 \
    GIT_TERMINAL_PROMPT=0 git --no-pager -c core.attributesFile=/dev/null "$@"
}

precheck_config() { # <object-only git dir> <base sha>
  precheck_git --git-dir="$1" cat-file blob "$2:.firstmate/precheck.json" 2>/dev/null
}

precheck_run_checks() ( # <object-only git dir> <source archive> <trusted base> <head> <checks field>
  set -o pipefail
  local gitdir=$1 archive=$2 base=$3 head=$4 field=$5
  local runner="$HOME/.local/libexec/firstmate-precheck-vz" config checks result='{}' unavailable keys='["lint","typecheck","test"]' label='observe'
  if [ "$field" = shipChecks ]; then keys='["build","lint","typecheck","test"]'; label='ship'; fi
  config=$(precheck_config "$gitdir" "$base") || config='{}'
  if ! checks=$(jq -ces --arg field "$field" --argjson keys "$keys" '
      if length != 1 or (.[0] | type) != "object" then error("invalid declaration") else .[0] end
      | if has($field) then .[$field] else {} end
      | if type == "object" and all(to_entries[]; (.key as $k | $keys | index($k) != null) and
          (.value | type == "array" and length > 0 and all(.[]; type == "string" and (contains("\u0000") | not)) and .[0] != ""))
        then . else error("invalid checks") end' <<<"$config" 2>/dev/null); then
    checks='{}'; unavailable='invalid base declaration'
  elif [ "$checks" = '{}' ]; then
    unavailable='not declared on the base'
  elif [ ! -x "$runner" ] || [ ! -x /usr/bin/perl ]; then
    unavailable='isolated launcher unavailable'
  elif ! precheck_git --git-dir="$gitdir" archive --format=tar --output="$archive" "$head^{tree}"; then
    unavailable='could not materialize candidate snapshot'
  else
    unavailable='isolated launcher supplied no result (unavailable, invalid, or timed out)'
    # The operator-owned launcher has a total five-minute lease; the host alarm
    # also bounds a launcher that loses its own deadline. No shell runs argv.
    result=$(jq -nc --arg base "$base" --arg head "$head" --argjson checks "$checks" \
      '{protocol:1, timeoutSeconds:300, base:$base, head:$head, checks:$checks}' \
      | (cd "$(dirname "$archive")" && env -i PATH=/usr/bin:/bin LC_ALL=C /usr/bin/perl \
        -e 'alarm 300; exec @ARGV or exit 126' "$runner" "$archive") \
      | jq -ces 'if length == 1 and (.[0] | type == "object") then .[0] else empty end' 2>/dev/null) || result='{}'
  fi
  jq -nc --arg base "$base" --arg head "$head" --argjson checks "$checks" --argjson receipt "$result" \
    --arg why "$unavailable" --arg label "$label" --argjson keys "$keys" '
    {base:$base, head:$head, eligible: ($checks | length > 0), mode:$label}
    + (if ($receipt.platform | type) == "string" and $receipt.platform != "" then {platform:$receipt.platform} else {} end)
    + {results:
      (reduce $keys[] as $k ({};
        .[$k] = (if ($checks | has($k) | not) then
                    {status:"NOT_RUN", reason:(if $why == "invalid base declaration" then $why else "not declared on the base" end)}
                 elif ($receipt[$k] | IN("PASS","FAIL","NOT_RUN")) then {status:$receipt[$k], argv:$checks[$k]}
                 else {status:"NOT_RUN", argv:$checks[$k], reason:$why} end)))}'
)

# The project's versioned mandatory-check contract: `required` in the trusted
# base's .firstmate/precheck.json. A check's identity is its exact argv (plus
# the head it ran on and, when named, its platform), never its name: each entry
# carries that argv and an optional platform. Prints {checks}, {reason} when no
# contract is declared, or {invalid:true, reason} when one is declared but cannot
# be read: ship blocks on that, never treating it as no contract. No host path
# or installed tool is ever the source of what a project requires.
precheck_required() { # <object-only git dir> <trusted base>
  local config
  config=$(precheck_config "$1" "$2") || config='{}'
  # Slurp: a present file must hold exactly one JSON value; a blank or
  # multi-document file is a declaration error with its own reason, never no output.
  jq -cs '
    def invalid($why): {invalid:true, reason:"the trusted base mandatory-check declaration (.firstmate/precheck.json required) is invalid\($why)"};
    def argv: type == "array" and length > 0 and all(.[]; type == "string" and (contains("\u0000") | not)) and .[0] != "";
    if length != 1 then invalid(": the file holds \(length) JSON values, not exactly one")
    else .[0]
    | if type != "object" or (has("required") | not) then
        {reason:"the trusted base declares no mandatory checks (.firstmate/precheck.json required)"}
      else .required
        | if type == "object" and length > 0 and all(to_entries[];
              (.key | IN("build", "lint", "typecheck", "test")) and (.value | type == "object")
              and (.value.argv | argv)
              and all(.value | to_entries[]; .key == "argv" or (.key == "platform" and (.value | type == "string" and length > 0))))
          then {checks:.} else invalid("") end
      end
    end' <<<"$config" 2>/dev/null \
    || printf '%s\n' '{"invalid":true,"reason":"the trusted base mandatory-check declaration (.firstmate/precheck.json required) is invalid"}'
}

# Mandatory coverage over executed records, all of one shape:
# {mode, base, head, platform?, results:{<name>:{status, argv, ...}}}. A record
# matches a mandatory check only by exact argv, the exact head and, when the
# contract names one, the platform: a same-named check with other argv never
# stands in. Any FAIL of the exact argv on the head marks the check failed.
# Provenance: only runner_receipts, the isolated runner output the engine itself
# captured into the state, may cover a mandatory check. Worker-written QA
# receipts (fm-workflow receipt) are supporting evidence: the file they live in
# is writable by anything, so a matching shape proves nothing about who ran what.
PRECHECK_JQ_COVERAGE='
def runner_receipts: [.deterministic.shipChecks, .deterministic.checks];
def receipt_runs($receipts; $head):
  [$receipts[] | select(. != null and .head == $head)
   | (if .mode == "ship" or .mode == "qa" then .mode else "fast" end) as $kind
   | (.platform // null) as $platform
   | .results | to_entries[] | select(.value.argv != null)
   | {kind:$kind, check:.key, status:.value.status, argv:.value.argv}
     + (if $platform != null then {platform:$platform} else {} end)
     + (if .value.reason then {reason:.value.reason} else {} end)];
def mandatory_coverage($required; $runs):
  [$required.checks // {} | to_entries[] | .key as $k | .value.argv as $a | .value.platform as $p
   | [$runs[] | select(.argv == $a)] as $same
   | ([$same[] | select(.status == "FAIL") | .kind] | unique) as $failed
   | ([$same[] | select(.status == "PASS" and ($p == null or .platform == $p))] | first) as $hit
   | {check:$k, argv:$a} + (if $p != null then {platform:$p} else {} end)
     + (if $failed != [] then {status:"failed", failedIn:$failed}
        elif $hit != null then {status:"satisfied", kind:$hit.kind}
        else {status:"pending"} end)];
def coverage_line: "\(.check) \(.argv | tojson)" + (if .platform then " on platform \(.platform)" else "" end);
'

# The worker-recorded QA receipts beside the state file (fm-workflow receipt), as one array.
precheck_qa_receipts() { # <state-file>
  if [ -f "$1.receipts.jsonl" ]; then
    jq -cR 'fromjson? | select(type == "object" and .mode == "qa")' "$1.receipts.jsonl" | jq -cs .
  else printf '[]\n'; fi
}

# Run argv in the clean checkout at <head>, print its output and append the
# executed record: exact argv, head, platform, exit code and output digest.
# Exits with the command's exit code; a command that moves HEAD records nothing.
precheck_receipt() ( # <state-file> <check name> <checkout> <head> <argv...>
  local state=$1 name=$2 dir=$3 head=$4 base machine platform log rc digest a argv='' record
  shift 4
  base=$(jq -r '.change.base // empty' "$state")
  machine=$(uname -m)
  case $machine in aarch64) machine=arm64 ;; esac
  platform="$(uname -s | tr '[:upper:]' '[:lower:]')-$machine"
  log=$(mktemp "${TMPDIR:-/tmp}/fm-receipt.XXXXXX") || die 'cannot capture the command output'
  trap 'rm -f -- "$log"' EXIT
  ( cd "$dir" && exec "$@" ) 2>&1 | tee "$log"
  rc=${PIPESTATUS[0]}
  [ "$(git -C "$dir" rev-parse --verify 'HEAD^{commit}')" = "$head" ] || die 'the command moved HEAD; nothing recorded'
  digest=$( { shasum -a 256 "$log" 2>/dev/null || sha256sum "$log"; } | cut -d' ' -f1)
  [ -n "$digest" ] || die 'cannot digest the command output'
  for a in "$@"; do argv="$argv$(jq -cn --arg a "$a" '$a')"$'\n'; done
  record=$(printf '%s' "$argv" | jq -cs --arg name "$name" --arg base "$base" --arg head "$head" --arg platform "$platform" \
    --argjson rc "$rc" --arg digest "$digest" --argjson at "$(date +%s)" '
    {mode:"qa", base:(if $base == "" then null else $base end), head:$head, platform:$platform, at:$at,
     results:{($name):{status:(if $rc == 0 then "PASS" else "FAIL" end), argv:., exit:$rc, outputDigest:("sha256:" + $digest)}}}') \
    || die 'cannot build the receipt'
  printf '%s\n' "$record" >> "$state.receipts.jsonl" || die "cannot append to $state.receipts.jsonl"
  printf 'fm-workflow: receipt %s %s at %s on %s (exit %s)\n' "$name" "$([ "$rc" -eq 0 ] && echo PASS || echo FAIL)" "$head" "$platform" "$rc" >&2
  exit "$rc"
)

# Upstream paths (old base..new base) that the change touches on either side
# or directly uses. Writes NUL lists to <out>: old-paths, new-paths, selected.
precheck_relevant() ( # <object-only git dir> <out dir> <old base> <old head> <new base> <new head>
  local work=$1 out=$2 ob=$3 oh=$4 nb=$5 nh=$6 path config tree i=0
  local -a filters=()
  pg() { precheck_git --git-dir="$work" "$@"; }
  pg diff --no-renames --name-only -z "$ob" "$oh" > "$out/old-paths" || return
  pg diff --no-renames --name-only -z "$nb" "$nh" > "$out/new-paths" || return
  for tree in "$ob" "$nb"; do
    config=$(precheck_config "$work" "$tree") || continue
    jq -c '.dependencies | objects' <<<"$config" 2>/dev/null || true
  done > "$out/dependencies.jsonl"
  # Quoted relative paths in changed JS/TS files are evidence of direct use.
  # Resolve literal paths only; dynamic aliases still need a declaration.
  literal_paths() {
    local src=$1
    case "$src" in *.js|*.jsx|*.mjs|*.cjs|*.ts|*.tsx) ;; *) return 0 ;; esac
    for tree in "$oh" "$nh"; do
      pg cat-file blob "$tree:$src" 2>/dev/null | /usr/bin/perl -ne '
        BEGIN { $dir = shift @ARGV; $dir =~ s{[^/]*$}{} }
        while (m{(["\x27])((?:\.\.?/)[A-Za-z0-9._/-]+)\1}g) {
          @parts = (); $ok = 1;
          for $part (split m{/}, "$dir$2") {
            next if $part eq "." || $part eq "";
            if ($part eq "..") { if (!@parts) {$ok = 0; last} pop @parts }
            else { push @parts, $part }
          }
          next unless $ok && @parts;
          $path = join "/", @parts;
          print "$path\0";
          print "$path$_\0" for $parts[-1] =~ /\./ ? () : qw(.js .jsx .ts .tsx .mjs .cjs);
        }' -- "$src"
    done
  }
  # Include both sides of renames and intersect with the actual upstream paths.
  while IFS= read -r -d '' path; do
    filters[i++]=$path
    while IFS= read -r -d '' tree; do filters[i++]=$tree; done < <(
      jq -j --arg p "$path" '.[$p] | arrays[] | strings | select(length > 0 and (contains("\u0000") | not)) | ., "\u0000"' "$out/dependencies.jsonl"
      literal_paths "$path")
  done < <(cat "$out/old-paths" "$out/new-paths")
  : > "$out/selected" || return
  if [ "$i" -gt 0 ]; then
    printf '%s\0' "${filters[@]}" > "$out/relevant"
    pg diff --no-renames --name-only -z "$ob" "$nb" > "$out/upstream" || return
    /usr/bin/perl -0ne 'if ($ARGV eq $ARGV0) { $wanted{$_}=1 } elsif ($wanted{$_}) { print } BEGIN { $ARGV0=$ARGV[0] }' \
      "$out/relevant" "$out/upstream" > "$out/selected" || return
  fi
)

precheck_delta() ( # <object-only git dir> <task dir> <old base> <old head> <new base> <new head>
  local work=$1 dir=$2 ob=$3 oh=$4 nb=$5 nh=$6 path i=0
  local range upstream
  local -a filters=()
  range=$(mktemp "$dir/range-diff.XXXXXX") || return
  upstream=$(mktemp "$dir/upstream-diff.XXXXXX") || return
  pg() { precheck_git --git-dir="$work" "$@"; }
  emit_delta() {
    jq -nc --arg ob "$ob" --arg oh "$oh" --arg nb "$nb" --arg nh "$nh" --arg r "$range" --arg u "$upstream" \
      '{oldBase:$ob, oldHead:$oh, newBase:$nb, newHead:$nh, rangeDiff:$r, upstreamDiff:$u}'
  }
  pg range-diff --no-color --no-notes --no-ext-diff --no-textconv --diff-merges=first-parent "$ob..$oh" "$nb..$nh" > "$range" || return
  if [ "$ob" = "$nb" ]; then emit_delta; return; fi
  precheck_relevant "$work" "$work" "$ob" "$oh" "$nb" "$nh" || return
  while IFS= read -r -d '' path; do filters[i++]=$path; done < "$work/selected"
  if [ "$i" -gt 0 ]; then
    pg --literal-pathspecs diff --binary --full-index --no-color --no-ext-diff --no-textconv --no-renames \
      "$ob" "$nb" -- "${filters[@]}" > "$upstream" || return
  fi
  emit_delta
)

# The post-rebase tier (docs/deterministic-prechecks.md): Git facts and fixed
# rules only, no model. Prints one JSON record. A checker error, an
# indeterminate input or an unclassified case is the full path (row 4 with
# fallback), never a weaker tier.
precheck_rebase_tier() ( # <object-only git dir> <task dir> <old base> <old head> <new base> <new head>
  set -o pipefail
  local work=$1 dir=$2 ob=$3 oh=$4 nb=$5 nh=$6 tmp rc=0 counts pairs unequal path record overlap refresh=false merged
  pg() { precheck_git --git-dir="$work" "$@"; }
  list() { jq -Rsc 'split("\u0000")[:-1]' < "$1"; }
  fallback() {
    jq -nc --arg ob "$ob" --arg oh "$oh" --arg nb "$nb" --arg nh "$nh" --arg why "$1" \
      '{row:4, gates:"full", fallback:true, rationale:$why, oldBase:$ob, oldHead:$oh, newBase:$nb, newHead:$nh,
        paths:{conflicts:[], changed:[], overlap:[], rules:[]}}'
    exit 0
  }
  normalized() { sed -e '/^index /d' -e 's/^@@ -[0-9,]* +[0-9,]* @@.*/@@/'; }
  tmp=$(mktemp -d "$dir/rebase-tier.XXXXXX") || fallback 'checker error: no scratch directory'
  trap "rm -rf -- $(printf %q "$tmp")" EXIT
  pg merge-base --is-ancestor "$ob" "$nb" 2>/dev/null || {
    [ "$?" -eq 1 ] && fallback "indeterminate: the old base $ob is not an ancestor of the new base $nb (rewritten upstream)"
    fallback 'checker error: git merge-base failed'
  }
  # A history-preserving refresh of a published head: the new head merges the
  # exact new base into the exact old head, and its tree is Git's own clean
  # merge of the two. The change's commits are untouched by construction, so
  # they pair unchanged; any other shape goes through git range-diff.
  if [ "$(pg rev-list --parents -n 1 "$nh" 2>/dev/null)" = "$nh $oh $nb" ] &&
     merged=$(pg merge-tree --write-tree --no-messages "$oh" "$nb" 2>/dev/null) &&
     [ "$merged" = "$(pg rev-parse --verify -q "$nh^{tree}")" ]; then
    refresh=true
    pairs=$(pg rev-list --count --no-merges "$ob..$oh") || fallback 'checker error: cannot count the change commits'
    unequal=0
  else
    pg range-diff --no-color --no-notes --no-ext-diff --no-textconv --diff-merges=first-parent "$ob..$oh" "$nb..$nh" \
      > "$tmp/range-diff" 2>/dev/null || fallback 'checker error: git range-diff failed'
    # Pair lines only; patch lines are indented by four spaces.
    counts=$(/usr/bin/perl -ne '
      if (/^ {0,3}(?:\d+|-+): +(?:[0-9a-f]+|-+) ([=!<>]) +(?:\d+|-+): +(?:[0-9a-f]+|-+)(?: |$)/) { $n++; $d++ if $1 ne "=" }
      END { printf "%d %d\n", $n, $d }' "$tmp/range-diff") || fallback 'checker error: cannot read the range-diff'
    read -r pairs unequal <<<"$counts"
  fi
  precheck_relevant "$work" "$tmp" "$ob" "$oh" "$nb" "$nh" 2>/dev/null || fallback 'checker error: cannot compare upstream and change paths'
  pg diff --no-renames --name-only -z "$ob" "$nb" > "$tmp/upstream-all" 2>/dev/null || fallback 'checker error: git diff failed'
  # The conflicts the author had to resolve: the old change replayed on the new base.
  pg merge-tree --write-tree --name-only --no-messages -z --merge-base="$ob" "$nb" "$oh" > "$tmp/merge" 2>/dev/null || rc=$?
  case $rc in
    0) : > "$tmp/conflicts" ;;
    1) /usr/bin/perl -0ne 'print if $. > 1 && $_ ne "\0"' "$tmp/merge" > "$tmp/conflicts" || fallback 'checker error: cannot read conflicts' ;;
    *) fallback 'checker error: git merge-tree could not replay the old change on the new base' ;;
  esac
  # Paths whose own patch changed, ignoring line numbers and blob ids.
  : > "$tmp/changed"
  /usr/bin/perl -0ne 'print unless $seen{$_}++' "$tmp/old-paths" "$tmp/new-paths" > "$tmp/change-paths" || fallback 'checker error: cannot list change paths'
  while IFS= read -r -d '' path; do
    pg --literal-pathspecs diff --binary --full-index --no-color --no-ext-diff --no-textconv --no-renames \
      "$ob" "$oh" -- "$path" 2>/dev/null | normalized > "$tmp/before" || fallback 'checker error: git diff failed'
    pg --literal-pathspecs diff --binary --full-index --no-color --no-ext-diff --no-textconv --no-renames \
      "$nb" "$nh" -- "$path" 2>/dev/null | normalized > "$tmp/after" || fallback 'checker error: git diff failed'
    cmp -s "$tmp/before" "$tmp/after" || printf '%s\0' "$path" >> "$tmp/changed"
  done < "$tmp/change-paths"
  # The trusted frozen-core authority on either base protects more paths; an
  # unreadable one is indeterminate, never ignored.
  local authority='[]' tree blob
  for tree in "$ob" "$nb"; do
    blob=$(pg cat-file blob "$tree:firstmate/frozen-core.json" 2>/dev/null) || continue
    authority=$(jq -c --argjson known "$authority" '
      if (.entries | type) == "array" and all(.entries[]; (.path | type) == "string" and (.match | IN("exact", "prefix", "basename")))
      then $known + [.entries[] | {path, match}] else error("invalid") end' <<<"$blob" 2>/dev/null) \
      || fallback "indeterminate: the frozen-core authority at $tree is unreadable"
  done
  record=$(jq -nc --arg ob "$ob" --arg oh "$oh" --arg nb "$nb" --arg nh "$nh" \
    --argjson pairs "$pairs" --argjson unequal "$unequal" --argjson refresh "$refresh" --argjson upstream "$(list "$tmp/upstream-all")" \
    --argjson conflicts "$(list "$tmp/conflicts")" --argjson changed "$(list "$tmp/changed")" \
    --argjson overlap "$(list "$tmp/selected")" --argjson authority "$authority" '
    # Upstream edits to these change the rules a judge applies, as do paths
    # the trusted frozen-core authority protects.
    def protected: . as $p | any($authority[]; .path as $q | (.match == "exact" and $p == $q)
      or (.match == "prefix" and ($p | startswith($q))) or (.match == "basename" and ($p | split("/") | last) == $q));
    def rule: test("(^|/)(REVIEW|AGENTS|CLAUDE)\\.md$") or test("^(roles|workflows|firstmate/policy|\\.firstmate)/")
      or test("(^|/)crew-dispatch\\.json$") or . == "firstmate/primary-policy.md" or protected;
    # Prose that defines no behavior. Skills and rule files are configuration;
    # a .txt file outside doc/ or docs/ may be data (requirements.txt): code.
    def doc: (rule | not) and (test("\\.(md|markdown|rst|adoc|asciidoc)$"; "i") or test("(^|/)docs?/.*\\.txt$"; "i"))
      and (test("(^|/)SKILL\\.md$") | not) and (startswith("skills/") | not);
    def names: join(", ");
    ($upstream | map(select(rule))) as $rules
    | {oldBase:$ob, oldHead:$oh, newBase:$nb, newHead:$nh, fallback:false,
       rangeDiff:{pairs:$pairs, changed:$unequal, refresh:$refresh},
       paths:{conflicts:$conflicts, changed:$changed, overlap:$overlap, rules:$rules}} as $facts
    | def row($n; $gates; $why): $facts + {row:$n, gates:$gates, rationale:$why};
      def full($why): row(4; "full"; $why) + {fallback:($why | test("^(indeterminate|unclassified)"))};
      def how: if $refresh then "a clean merge of the new base into the judged head" else "empty range-diff" end;
    if $pairs == 0 then full("indeterminate: git range-diff paired no commits")
    elif $unequal == 0 then
      if ($conflicts | length) > 0 then full("indeterminate: Git replays conflicts in \($conflicts | names) but the patch series is unchanged")
      # An unchanged series must leave every path patch the same, except where upstream overlaps.
      elif ($changed - $overlap - $rules | length) > 0 then
        full("indeterminate: the patch series is unchanged but the change differs in \($changed - $overlap - $rules | names)")
      elif ($overlap + $rules | length) == 0 then
        row(1; "tests-and-ci"; "\(how); upstream touched no path of the change, no declared or literal direct dependency, and no rule file")
      else row(2; "tests-and-overlap-review"; "\(how); upstream touched \($overlap + $rules | unique | names) without conflict")
      end
    elif ($conflicts | length) == 0 then
      if ($changed | length) == 0 then full("indeterminate: the range-diff changed but no path patch changed")
      elif all($changed[]; doc) then full("unclassified: document changes without a resolved conflict in \($changed | names)")
      else full("the patch series changed without a resolved conflict in \($changed | names)") end
    else
      # Strongest condition first: a code or rule-file conflict, or a changed
      # code or rule-file patch, is row 4; a clean upstream overlap or rule
      # change beside document conflicts is row 2; document conflicts alone are row 3.
      [ ($conflicts | map(select(rule)) | select(length > 0) | "rule-file conflicts resolved in \(names)"),
        ($conflicts | map(select((doc or rule) | not)) | select(length > 0) | "code conflicts resolved in \(names)"),
        ($changed | map(select(doc | not)) | select(length > 0) | "code or rule-file range-diff changed in \(names)") ] as $stronger
      | ($overlap - $conflicts + $rules | unique) as $clean
      | if ($stronger | length) > 0 then full($stronger | join("; "))
        elif ($changed | length) == 0 then full("indeterminate: conflicts resolved but no path patch changed")
        elif ($changed - $conflicts | length) > 0 then full("unclassified: document changes beyond the resolved conflicts in \($changed - $conflicts | names)")
        elif ($clean | length) > 0 then
          row(2; "tests-and-overlap-review"; "only document conflicts were resolved in \($conflicts | names), and upstream touched \($clean | names) without conflict")
        else row(3; "tests"; "only document or text conflicts were resolved in \($conflicts | names)") end
    end') || fallback 'checker error: cannot classify the facts'
  if [ "$(jq -r .row <<<"$record")" = 2 ]; then
    local -a scope=()
    local n=0
    overlap=$(mktemp "$dir/rebase-overlap.XXXXXX") || fallback 'checker error: no overlap artifact'
    while IFS= read -r -d '' path; do scope[n++]=$path; done < <(jq -j '.paths | .overlap + .rules | unique[] | ., "\u0000"' <<<"$record")
    [ "$n" -gt 0 ] || fallback 'checker error: no overlap paths'
    pg --literal-pathspecs diff --binary --full-index --no-color --no-ext-diff --no-textconv --no-renames \
      "$ob" "$nb" -- "${scope[@]}" > "$overlap" || fallback 'checker error: cannot write the overlap artifact'
    record=$(jq -c --arg d "$overlap" '.overlapDiff = $d' <<<"$record") || fallback 'checker error: cannot record the overlap artifact'
  fi
  printf '%s\n' "$record"
)

# Use the judge's last comparison point if it has one; a verdict carried by a
# rebase tier points back to the range it was judged on. Otherwise, the
# pre-rebase branch explains what moved but does not scope the first review.
# At the group's entry only its active members judge (fm-workflow's JQ_LIB).
precheck_judge_deltas() {
  local gitdir=$1 dir=$2 state=$3 jobs judge ob oh nb nh supplemental cached current_diff=''
  jobs=$(jq -cr "$JQ_LIB"'
    select(.deterministic.rebaseFrom != null)
    | (if .current == parallel_steps[0] then group_members[] else .current end) as $judge
    | select(any(.definition.steps[$judge].input[]?; .from=="delta"))
    | ([.history[] | select(.step==$judge and .base!=null and .commit!=null and .outcome!="redo")] | last) as $prior
    | ($prior.carried.fromBase // $prior.base // .deterministic.rebaseFrom.base) as $ob
    | ($prior.carried.from // $prior.commit // .deterministic.rebaseFrom.head) as $oh
    | select($ob!=null and [$ob,$oh]!=[.change.base,.change.head])
    | [$judge,$ob,$oh,.change.base,.change.head,($prior==null)] | @tsv
  ' <<<"$state") || return
  if [ -n "$jobs" ]; then
    while IFS=$'\t' read -r judge ob oh nb nh supplemental; do
      cached=$(jq -c --arg ob "$ob" --arg oh "$oh" --arg nb "$nb" --arg nh "$nh" '
        [.deterministic.deltas[]? | select([.oldBase,.oldHead,.newBase,.newHead]==[$ob,$oh,$nb,$nh])] | first // empty
      ' <<<"$state") || return
      if [ -z "$cached" ]; then
        # Unreadable history (pruned objects, a rewritten range) must not abort the
        # full path: judge the current change alone, which stays readable.
        cached=$(precheck_delta "$gitdir" "$dir" "$ob" "$oh" "$nb" "$nh" 2>/dev/null) \
          || cached=$(jq -nc --arg ob "$ob" --arg oh "$oh" --arg nb "$nb" --arg nh "$nh" \
            '{oldBase:$ob, oldHead:$oh, newBase:$nb, newHead:$nh, rangeDiff:null, upstreamDiff:null,
              unavailable:"historical comparison unavailable: Git could not compare \($ob)..\($oh) with \($nb)..\($nh)"}') \
          || return
      fi
      if jq -e '.unavailable != null' <<<"$cached" >/dev/null; then supplemental=unavailable; fi
      # Range-diff is navigation, not a coverage proof. Materialize the exact
      # current PR patch once per accepted head, independent of judge or pairing.
      if [ "$supplemental" != true ] && [ -z "$current_diff" ]; then
        current_diff=$(jq -r '[.deterministic.deltas[]? | .currentDiff // empty] | first // empty' <<<"$state") || return
        if [ -z "$current_diff" ]; then
          current_diff=$(mktemp "$dir/current-diff.XXXXXX") || return
          precheck_git --git-dir="$gitdir" diff --binary --full-index --no-color --no-ext-diff --no-textconv --no-renames \
            "$nb" "$nh" -- > "$current_diff" || die "cannot read the current change $nb..$nh for $judge"
        fi
      fi
      state=$(jq --arg judge "$judge" --argjson delta "$cached" --arg supplemental "$supplemental" --arg diff "$current_diff" '
        .deterministic.deltas[$judge]=($delta | .supplemental=($supplemental != "false")
          | if $supplemental == "true" then del(.currentDiff) else .currentDiff=$diff end)
      ' <<<"$state") || return
    done <<<"$jobs"
  fi
  printf '%s\n' "$state"
}

# Exact-head gate facts shared by the delivery guard and the rebase tiers.
PRECHECK_JQ_GATES='
def latest($s): [.history[] | select(.step==$s and .outcome!="redo")] | last;
def current_pass($s; $head): latest($s) | .outcome=="pass" and .commit==$head;
def verified_pass($step; $verify; $head):
  [.history[] | select(.step==$step or .step==$verify) | select(.outcome!="redo")] as $reports
  | $reports[-1] as $last
  | if $last.step==$step then $last.outcome=="pass" and $last.commit==$head
    else $reports[-2] as $review
      | ($last.feedback + $last.dropped | map(.id)) as $answered
      | $last.outcome=="pass" and $last.commit==$head and $review.step==$step
        and $review.outcome=="fail" and $review.commit==$head
        and all($review.feedback[] | select(.severity=="BLOCKER" or .severity=="IMPORTANT"); .id as $id | $answered | index($id)!=null)
    end;
def gates_pass($head):
  .attrs.commit==$head and current_pass("qa"; $head) and verified_pass("review"; "verify-review"; $head)
  and (if .definition.steps["ui-verify"] != null then current_pass("ui-verify"; $head) else true end)
  and (if .attrs.security=="required" then verified_pass("security"; "verify-security"; $head) else true end);
'

# Route an accepted rebase by its tier. Carried verdicts bind the previous
# head's verdicts, unchanged, to the exact new head; they are records of a
# judgment, not a new one, and always name the head and base actually judged.
# Row 1 carries classification too; rows 2 and 3 classify again (QA entry then
# applies precheck_tier_route). QA and ship carry only when the project's
# versioned contract (precheck_required) declares its mandatory checks and an
# exact-head receipt on the trusted base passes each exact argv, on its
# required platform when one is named; a same-named check with other argv is
# not that check. Runner declarations alone are optional, not a mandatory
# inventory: without that proof QA runs the tests on the exact new head and
# ship judges it. A missing verdict, an isolated fast-check FAIL or a further
# target move takes the full path.
precheck_apply_tier() { # stdin: proposed state; <previous state> <tier> <target tip> <new base> <ship receipt|null> <required>
  jq --argjson old "$1" --argjson tier "$2" --arg tip "$3" --arg nb "$4" --argjson receipt "$5" --argjson required "$6" "$PRECHECK_JQ_GATES$PRECHECK_JQ_COVERAGE"'
    def demote($why): .rationale = "\($why); the checker proposed row \(.row): \(.rationale)" | .row = 4 | .gates = "full";
    $old.change.head as $oh | $old.change.base as $ob | .change.head as $nh
    | (.deterministic.checks // {} | .head == $nh and any(.results[]?; .status == "FAIL")) as $fast_fail
    | ($tier | if .row == 4 then .
        elif ($old | gates_pass($oh) | not) then demote("no complete set of passing verdicts at the previous head \($oh) to carry")
        elif $fast_fail then demote("an isolated fast check failed on the rebased head, so independent QA judges it")
        elif $tip != $nb then demote("the target moved to \($tip) during the rebase")
        else . end) as $t
    | ([$receipt, .deterministic.checks] | map(select(. != null and .head == $nh and .base == $nb))) as $receipts
    | receipt_runs($receipts; $nh) as $declared
    # A pass in one stage never masks a FAIL of the same argv in another.
    | mandatory_coverage($required; $declared) as $coverage
    # Any FAIL on this head, required or not, keeps QA and ship fresh: no approval is carried over it.
    | ($required.checks != null and ($coverage | length) > 0 and all($coverage[]; .status == "satisfied")
       and all($declared[]; .status != "FAIL")) as $tested
    | (if $tested then ["qa"] else [] end) as $tests
    | (["review", "verify-review", "security", "verify-security"] + (if $tested then ["ship"] else [] end)) as $judged_later
    | (if $t.row == 1 then ["classify"] + $tests + ["ui-verify"] + $judged_later
       elif $t.row == 2 then $tests + ["ui-verify"]
       elif $t.row == 3 then $tests + ["ui-verify"] + $judged_later
       else [] end) as $steps
    | ({"1":"rebase/unchanged", "2":"rebase/overlap-review", "3":"rebase/document-conflict"}[$t.row | tostring]) as $record
    | ([ $steps[] as $s | $old.history | to_entries | map(select(.value.step == $s and .value.outcome != "redo")) | last
         | select(. != null and .value.commit == $oh and ($s != "ship" or .value.outcome == "pass")) ]
       | sort_by(.key)
       | map(.value + {commit:$nh, base:$nb, carried:{from:(.value.carried.from // $oh), fromBase:(.value.carried.fromBase // $ob),
                                                     row:$t.row, record:$record}})) as $carried
    | .deterministic.tier = ($t
        + (if $t.row < 4 then {tested:$tested, receipts:$declared,
             mandatory:({coverage:$coverage} + (if $required.checks != null then {} else {reason:$required.reason} end))}
             + (if $tested then {} else {rerunTests:"qa"} end)
           else {} end)
        + (if $t.row == 2 or $t.row == 3 then {previous:($old.attrs | {tier, security, commit})} else {} end))
    | (if $t.row < 4 then .deterministic.required = ($required + {base:$nb}) else . end)
    | .emit += [{event:"rebase-tier", step:$old.current, run:$old.runs[$old.current], commit:$nh,
                 detail:(.deterministic.tier + {carried:[$carried[].step]})}]
    | if $t.row == 4 then .
      elif $t.row == 1 then
        .attrs = ($old.attrs + {commit:$nh, carried:{from:($old.attrs.carried.from // $oh), row:$t.row}})
        | .history += $carried
        | (if ($tested | not) then "qa" elif any($carried[]; .step == "ship") then .definition.steps.ship.on.pass else "ship" end) as $next
        | .runs[.current] -= 1 | .current = $next | .runs[$next] = ((.runs[$next] // 0) + 1)
        | .deterministic.shipChecks = $receipt
      else
        .history += $carried
        | if $t.row == 3 then .deterministic.shipChecks = $receipt else . end
      end'
}

# At QA entry after a row-2 or row-3 rebase, the fresh classification decides:
# unchanged or lower, the row continues (row 2: the overlap review; row 3: ship
# or delivery). A higher tier or a newly required security review adds the
# security judge before ship. Without proven mandatory coverage QA runs here first.
precheck_tier_route() { # stdin: proposed state at QA entry
  jq "$PRECHECK_JQ_GATES"'
    def rank: if . == null then 3 else ({"low":0, "medium":1, "high":2}[.] // 3) end;
    .change.head as $h | (.deterministic.tier // null) as $t
    | if (.engine // 0) < 6 or $t == null or ($t.row != 2 and $t.row != 3) or $t.newHead != $h then .
      else
        ($t.previous // {}) as $p
        | {tier:.attrs.tier, security:.attrs.security} as $now
        | (($now.tier | rank) > ($p.tier | rank) or ($now.security == "required" and $p.security != "required")) as $rose
        | (if $rose then
             .deterministic.tier.escalated = {from:{tier:$p.tier, security:$p.security}, to:$now}
             | .attrs.security = "required" | .attrs.addedJudges = ["security"]
           else . end)
        | (if (current_pass("qa"; $h) | not) then .current
           elif $t.row == 2 then "review" elif $rose then "security"
           elif current_pass("ship"; $h) then .definition.steps.ship.on.pass else "ship" end) as $next
        | .emit += [{event:"rebase-tier-route", step:.current, run:.runs[.current], commit:$h,
                     detail:{row:$t.row, rose:$rose, next:$next, from:{tier:$p.tier, security:$p.security}, to:$now}}]
        | if $next == .current then . else .runs[.current] -= 1 | .current = $next | .runs[$next] = ((.runs[$next] // 0) + 1) end
      end'
}

# After a fresh judgment in rows 1-3, pass over judges whose verdicts were
# carried to this head. A classification rise reruns security and ship.
precheck_tier_skip() { # stdin: proposed state
  jq "$PRECHECK_JQ_GATES"'
    def carried_pass($s; $h): latest($s) as $e | $e != null and $e.commit == $h and $e.carried != null
      and (if $s == "review" then verified_pass("review"; "verify-review"; $h)
           elif $s == "security" then verified_pass("security"; "verify-security"; $h)
           else $e.outcome == "pass" end);
    def target($s): .attrs as $a | .definition.steps[$s].on.pass
      | if type == "string" then .
        elif type == "array" then [.[] | select((.when // {}) | to_entries
          | all(.[]; . as $c | ($a[$c.key] // null) as $v | $v != null and ($c.value | index($v)) != null)) | .to] | first
        else .to end;
    def skippable: if .deterministic.tier.escalated != null then ["ui-verify", "review"] else ["ui-verify", "review", "security", "ship"] end;
    def skip($h): if (.current as $c | skippable | index($c)) != null and carried_pass(.current; $h)
      then target(.current) as $n | .runs[.current] -= 1 | .current = $n | .runs[$n] = ((.runs[$n] // 0) + 1) | skip($h)
      else . end;
    .change.head as $h
    | if .status == "running" and (.engine // 0) >= 6 and (.deterministic.tier.newHead // null) == $h
         and (.deterministic.tier.row // 4) < 4 then skip($h) else . end'
}

# Consume the graph's proposed next state, before assigning any worker or making
# a delivery available. Holds the existing workflow writer lock through commit.
precheck_advance() (
  local state=$1 mode=$2 dir=$3 new old step cur report_base head tip target owner branch repo ref work objects format rc
  local issue='' check='null' tier='null' receipt='null' required='{}' action
  new=$(cat) || return
  old=$(jq -c . "$state") || return
  cur=$(jq -r .current <<<"$old")
  owner=$(jq -r '.branchOwner // empty' <<<"$new")
  head=$(jq -r '.change.head // empty' <<<"$new")
  target=$(jq -r '.deterministic.request.base // empty' <<<"$old")
  action=$(jq -r '.history[-1].outcome // empty' <<<"$new")
  if [ "$(jq -r .status <<<"$new")" != running ] || [ "$action" = redo ]; then printf '%s\n' "$new"; return; fi
  if [ "$mode" = advance ]; then new=$(precheck_tier_skip <<<"$new") || return; fi
  step=$(jq -r .current <<<"$new")

  if [ "$mode" = prepare ]; then
    [ "$cur" = deliver ] || die '--prepare-delivery requires a ship verdict on the current head'
    action=ship
  elif [ "$action" = 'done' ] && [ "$(jq -r '.definition.steps[.current].commits' <<<"$old")" = true ]; then
    action=commit
  elif [ "$step" = ship ] && [ "$step" != "$cur" ]; then
    action=ship
  elif [ "$step" = qa ] && [ "$cur" != "$step" ]; then
    action=qa-entry
  elif [ "$cur" != "$step" ] && jq -e '
    .deterministic.rebaseFrom != null and any(.definition.steps[.current].input[]?; .from=="delta")
  ' <<<"$new" >/dev/null; then
    action='delta'
  else
    printf '%s\n' "$new"; return
  fi

  repo=$(jq -r .deterministic.repo <<<"$old")
  ref=$(jq -r .deterministic.baseRef <<<"$old")
  [ -n "$head" ] && [ -n "$owner" ] || die 'deterministic check needs the reported head and its branch owner'
  branch="$(jq -r .deterministic.branchPrefix <<<"$old")$owner"
  [ "$(precheck_git -C "$repo" rev-parse --verify "refs/heads/$branch^{commit}")" = "$head" ] \
    || die "branch $branch is not at the exact reported head $head"
  tip=$(precheck_git -C "$repo" rev-parse --verify "$ref^{commit}") || die "cannot resolve delivery base $ref"
  objects=$(precheck_git -C "$repo" rev-parse --path-format=absolute --git-path objects) || return
  format=$(precheck_git -C "$repo" rev-parse --show-object-format) || return
  work=$(mktemp -d "$dir/git-preview.XXXXXX") || return
  trap 'rm -rf -- "$work"' EXIT
  precheck_git init -q --bare --template= --object-format="$format" "$work" || return
  printf '%s\n' "$objects" > "$work/objects/info/alternates" || return
  # Candidate attributes cannot drop or alter source sent to the guest.
  mkdir -p "$work/info" && printf '* -export-ignore -export-subst\n' > "$work/info/attributes" || return
  pg() { precheck_git --git-dir="$work" "$@"; }

  if [ "$action" != delta ]; then
    local merge_base
    merge_base=$(pg merge-base "$tip" "$head") || die 'cannot establish the merge base of the target and change'
    rc=0
    if [ "$merge_base" != "$tip" ]; then
      pg merge-tree --quiet --write-tree "$tip" "$head" || rc=$?
      [ "$rc" -le 1 ] || die 'Git could not determine mergeability; no delivery or QA authorized'
    fi
    if [ "$rc" -eq 1 ]; then issue=conflict; fi
  fi
  if [ "$action" = delta ] || { [ "$action" = qa-entry ] && [ -z "$issue" ]; }; then
    if [ "$action" = qa-entry ]; then new=$(precheck_tier_route <<<"$new") || return; fi
    precheck_judge_deltas "$work" "$dir" "$new"
    return
  fi
  if [ "$action" = commit ]; then
    report_base=$(jq -r '.history[-1].reportedBase' <<<"$new")
    pg rev-parse --verify "$report_base^{commit}" >/dev/null || die 'implementer must report a real base commit'
    new=$(jq --arg b "$merge_base" --argjson previous "$(jq -c .change <<<"$old")" '
      if $previous != null and $previous.base != $b then .deterministic.rebaseFrom=$previous else . end
      | .change.base=$b | .history[-1].base=$b | .attrs={} | .deterministic.deltas={}
      | .deterministic.delivery=null | del(.deterministic.shipChecks) | del(.deterministic.required)
      | if .engine >= 6 then .deterministic.tier=null | .deterministic.mergeAsk=null else . end' <<<"$new") || return
    if [ "$step" != classify ]; then printf '%s\n' "$new"; return; fi
    local old_base
    old_base=$(jq -r '.change.base // empty' <<<"$old")
    if [ -z "$issue" ] && [ -n "$target" ] && ! pg merge-base --is-ancestor "$target" "$head"; then issue=incomplete; fi
    if [ -z "$issue" ] && [ -n "$old_base" ] && [ "$old_base" != "$merge_base" ]; then
      check=$(precheck_run_checks "$work" "$work/source.tar" "$merge_base" "$head" checks) || return
      if [ "$(jq -r .engine <<<"$old")" -ge 6 ]; then
        tier=$(precheck_rebase_tier "$work" "$dir" "$old_base" "$(jq -r .change.head <<<"$old")" "$merge_base" "$head") || return
        if [ "$(jq -r .row <<<"$tier")" != 4 ]; then
          receipt=$(precheck_run_checks "$work" "$work/source.tar" "$merge_base" "$head" shipChecks) || return
          required=$(precheck_required "$work" "$merge_base")
        fi
      fi
    fi
  elif [ "$action" = ship ] && [ "$merge_base" != "$tip" ] && [ -z "$issue" ]; then
    issue=lagging
  elif [ "$action" = ship ] && [ -z "$issue" ] && [ "$tip" != "$(jq -r '.change.base' <<<"$new")" ]; then
    # The head contains the target, yet the target is not the base this head
    # was judged on (rewound or rewritten): the PR range differs from the judged one.
    issue=rewound
  fi

  new=$(jq --arg mode "$mode" --arg action "$action" --arg issue "$issue" --arg tip "$tip" --arg target "$target" --arg from "$cur" --arg next "$step" --argjson check "$check" "$PRECHECK_JQ_GATES"'
    def move($to): .current=$to | .runs[$to]=((.runs[$to] // 0)+1);
    def pre_event($name; $detail): {event:$name, step:$from, run:.runs[$from], commit:.change.head, detail:$detail};
    .change.head as $head
    | .deterministic.rebases as $n | .deterministic.maxRebases as $max
    | .deterministic.delivery as $prior
    | (if $action=="ship" and (gates_pass($head) | not)
       then error("ship requires current-head classification, QA, review, and any required UI and security verdicts") else . end)
    | if $action=="ship" then .deterministic.delivery=null else . end
    | if $issue=="conflict" then .emit += [pre_event("merge-conflict"; {target:$tip, preventedRounds:(if $action=="commit" or $action=="qa-entry" then 1 else 0 end)})] else . end
    | if $action=="qa-entry" then .runs[$next] -= 1 else . end
    # Engine 6: only a checker-confirmed conflict handed back spends the
    # rebase budget; a clean sync is always requested, even at the cap; a
    # reported head without the requested target is bounded on its own.
    # Earlier engines keep one shared budget for every request.
    | ((.engine // 0) >= 6) as $tiered
    | (.deterministic.incompleteSyncs // 0) as $k
    | def request($counted):
        .definition.steps.ship.on.fail.to as $fix
        | (if $counted then .deterministic.rebases += 1 else . end)
        | .deterministic.request={step:$fix, reason:$issue, base:$tip, head:$head, round:(if $counted then $n+1 else $n end), counted:$counted}
        | .emit += [pre_event("rebase-request"; .deterministic.request)]
        | move($fix);
      if $issue=="rewound" then
        .status="escalated"
        | .escalation={reason:"Target rewound: \($tip) is contained in head \($head) but is not its judged base \(.change.base), so the PR range against it was never judged. Nothing is delivered or asked; revalidate this head against the current target in a fresh run.",step:$from}
        | .emit += [pre_event("escalation"; {reason:"target is not the judged base", target:$tip, base:.change.base})]
      elif $tiered and $issue=="lagging" then request(false)
      elif $tiered and $issue=="incomplete" and $k<$max then .deterministic.incompleteSyncs=$k+1 | request(false)
      elif $tiered and $issue=="incomplete" then
        .status="escalated"
        | .escalation={reason:"Sync not completed: \($k) reported heads lacked the requested target; \($head) does not contain \($target)",step:$from,loop:"rebase"}
        | .emit += [pre_event("round-cap"; {loop:"sync", max:$max, status:"incomplete", target:$target}),
                    pre_event("escalation"; {reason:"reported head without the requested target at the sync cap",target:$target})]
      elif $issue!="" and $n<$max then request(true)
      elif $issue=="conflict" then
        .status="escalated"
        | .escalation={reason:"Rebase limit reached: merge conflict with \($tip) at \($head)",step:$from,loop:"rebase"}
        | .emit += [pre_event("round-cap"; {loop:"rebase", max:$max, status:"conflict", target:$tip}),
                    pre_event("escalation"; {reason:"conflict at rebase cap",target:$tip})]
      else
        .deterministic.request=null
        | if $check!=null then .deterministic.checks=$check
          | .emit += [pre_event("fast-check"; $check + {counterfactualRounds:(if any($check.results[]; .status=="FAIL") then 1 else 0 end), preventedRounds:0})]
          else . end
        | if $action=="ship" then
            .deterministic.disclosure=(if $issue=="lagging" then
              "Rebase limit reached (\($max) requests): reviewed head \($head) does not contain target \($tip), but Git merge preview was clean. Open for review only; this does not authorize merge."
              else null end)
            | if $mode=="prepare" then
                if current_pass("ship"; $head) then .deterministic.delivery={head:$head, base:$tip}
                else error("delivery requires a current-head ship verdict") end
                | if .deterministic.disclosure!=null and .deterministic.delivery!=$prior then
                    .emit += [pre_event("round-cap"; {loop:"rebase",max:$max,status:"clean",target:$tip})]
                  else . end
              else . end
          else . end
      end' <<<"$new") || return
  if [ "$action" = ship ] && [ "$mode" = advance ] &&
     jq -e '.status == "running" and .current == "ship"' <<<"$new" >/dev/null; then
    check=$(precheck_run_checks "$work" "$work/source.tar" "$merge_base" "$head" shipChecks) || return
    required=$(precheck_required "$work" "$merge_base")
    jq --argjson receipt "$check" --argjson required "$required" --arg base "$merge_base" \
      '.deterministic.shipChecks=$receipt | .deterministic.required=($required + {base:$base})' <<<"$new"
  elif [ "$action" = commit ] && [ -z "$issue" ] && [ "$step" = classify ]; then
    if [ "$tier" != null ]; then
      new=$(precheck_apply_tier "$old" "$tier" "$tip" "$merge_base" "$receipt" "$required" <<<"$new") || return
    fi
    precheck_judge_deltas "$work" "$dir" "$new"
  else
    printf '%s\n' "$new"
  fi
)

# Immediately before a merge-approval ask: the delivered head must still be
# the live PR head and contain the current target, and hosted CI must have
# passed on it. A stale head is withheld and returned to its own author
# (preview only, never a rebase here); a CI failure returns to the author.
precheck_merge_ask() ( # <state file> <task dir> <live PR head> <passed|failed|pending>
  local state=$1 dir=$2 pr_head=$3 ci=$4 st head owner branch repo ref tip work objects format merge_base rc=0
  local fresh=true preview=clean rewound=false
  st=$(jq -c . "$state") || return
  jq -e '.status == "complete" and .deterministic.delivery != null and .deterministic.delivery.head == .change.head' <<<"$st" >/dev/null \
    || die 'merge ask requires a delivered workflow: record delivery of the exact head first'
  head=$(jq -r .change.head <<<"$st")
  [ "$pr_head" = "$head" ] || die "the live PR head $pr_head is not the delivered head $head: do not ask"
  owner=$(jq -r '.branchOwner // empty' <<<"$st")
  repo=$(jq -r .deterministic.repo <<<"$st")
  ref=$(jq -r .deterministic.baseRef <<<"$st")
  branch="$(jq -r .deterministic.branchPrefix <<<"$st")$owner"
  [ -n "$owner" ] && [ "$(precheck_git -C "$repo" rev-parse --verify "refs/heads/$branch^{commit}")" = "$head" ] \
    || die "branch $branch is not at the delivered head $head"
  tip=$(precheck_git -C "$repo" rev-parse --verify "$ref^{commit}") || die "cannot resolve delivery base $ref"
  objects=$(precheck_git -C "$repo" rev-parse --path-format=absolute --git-path objects) || return
  format=$(precheck_git -C "$repo" rev-parse --show-object-format) || return
  work=$(mktemp -d "$dir/git-preview.XXXXXX") || return
  trap 'rm -rf -- "$work"' EXIT
  precheck_git init -q --bare --template= --object-format="$format" "$work" || return
  printf '%s\n' "$objects" > "$work/objects/info/alternates" || return
  merge_base=$(precheck_git --git-dir="$work" merge-base "$tip" "$head") || die 'cannot establish the merge base of the target and change'
  if [ "$merge_base" != "$tip" ]; then
    fresh=false
    precheck_git --git-dir="$work" merge-tree --quiet --write-tree "$tip" "$head" || rc=$?
    [ "$rc" -le 1 ] || die 'Git could not determine mergeability; do not ask'
    if [ "$rc" -eq 1 ]; then preview=conflict; fi
  elif [ "$tip" != "$(jq -r .change.base <<<"$st")" ]; then
    # Contained but not the judged base (rewound or rewritten target): the PR
    # range against it was never judged, so no ask is ready.
    rewound=true
  fi
  jq --arg tip "$tip" --arg ci "$ci" --argjson fresh "$fresh" --argjson rewound "$rewound" --arg preview "$preview" --argjson at "$(date +%s)" "$JQ_LIB $JQ_APPLY"'
    .change.head as $h
    | def ask_event($name; $detail): {event:$name, step:"deliver", run:.runs.deliver, commit:$h, detail:$detail};
    (if ($fresh | not) then "stale" elif $rewound then "target-rewound" elif $ci == "passed" then "ready" elif $ci == "pending" then "ci-pending" else "ci-failed" end) as $why
    | .deterministic.mergeAsk = {ready:($why == "ready"), reason:$why, head:$h, target:$tip, ci:$ci, at:$at}
    | .emit = [ask_event("merge-ask"; {ready:($why == "ready"), reason:$why, ci:$ci, target:$tip}
                + (if $fresh then {} else {preview:$preview} end))]
    | if $why == "target-rewound" then
        .status = "escalated" | .deterministic.delivery = null
        | .escalation = {reason:"Merge ask withheld: target rewound: \($tip) is contained in head \($h) but is not its judged base \(.change.base), so the PR range against it was never judged. Revalidate this head against the current target in a fresh run.", step:"deliver"}
        | .emit += [ask_event("escalation"; {reason:"target is not the judged base", target:$tip, base:.change.base})]
      elif $why == "stale" then
        .status = "running" | .deterministic.delivery = null
        | (if $preview == "conflict" then "conflict" else "lagging" end) as $issue
        | (if $issue == "conflict" then .emit += [ask_event("merge-conflict"; {target:$tip, preventedRounds:0})] else . end)
        | .deterministic.rebases as $n | .deterministic.maxRebases as $max
        # Only a conflict spends the budget, and only a conflict at the cap escalates.
        | if $issue == "lagging" or $n < $max then
            .definition.steps.ship.on.fail.to as $fix
            | ($issue == "conflict") as $counted
            | (if $counted then .deterministic.rebases += 1 else . end)
            | .deterministic.request = {step:$fix, reason:$issue, base:$tip, head:$h, round:(if $counted then $n + 1 else $n end), counted:$counted}
            | .emit += [ask_event("rebase-request"; .deterministic.request)]
            | enter_step($fix)
          else
            .status = "escalated"
            | .escalation = {reason:"Merge ask withheld: rebase limit reached (\($max) conflict rebases); head \($h) does not contain target \($tip) (merge preview: \($preview))", step:"deliver", loop:"rebase"}
            | .emit += [ask_event("round-cap"; {loop:"rebase", max:$max, status:$preview, target:$tip}),
                        ask_event("escalation"; {reason:"stale at merge ask at the rebase cap", target:$tip})]
          end
      elif $why == "ci-failed" then
        .status = "running" | .deterministic.delivery = null
        | .runs.ship as $run
        | {id:"CI-1", severity:"BLOCKER", class:"ci-failure", layer:"ci",
           what:"hosted CI failed on the delivered head \($h)", where:"the required hosted CI checks of the PR at \($h)"} as $item
        | .feedback += [{step:"ship", run:$run, outcome:"fail", open:true, items:[$item], commit:$h}]
        | .emit += [{event:"finding", step:"ship", run:$run, role:"hosted-ci", caughtBy:"hosted-ci", outcome:"fail",
                     severity:"BLOCKER", class:"ci-failure", id:"CI-1", what:$item.what, where:$item.where,
                     layer:"ci", disposition:"open", commit:$h}]
        | route("ship"; "fail"; {parsed:null})
      else . end' <<<"$st"
)
