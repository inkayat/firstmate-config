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
    {base:$base, head:$head, eligible: ($checks | length > 0), mode:$label, results:
      (reduce $keys[] as $k ({};
        .[$k] = (if ($checks | has($k) | not) then
                    {status:"NOT_RUN", reason:(if $why == "invalid base declaration" then $why else "not declared on the base" end)}
                 elif ($receipt[$k] | IN("PASS","FAIL","NOT_RUN")) then {status:$receipt[$k], argv:$checks[$k]}
                 else {status:"NOT_RUN", argv:$checks[$k], reason:$why} end)))}'
)

precheck_delta() ( # <object-only git dir> <task dir> <old base> <old head> <new base> <new head>
  local work=$1 dir=$2 ob=$3 oh=$4 nb=$5 nh=$6 path config i=0
  local range upstream old_paths new_paths deps tree
  local -a filters=()
  range=$(mktemp "$dir/range-diff.XXXXXX") || return
  upstream=$(mktemp "$dir/upstream-diff.XXXXXX") || return
  old_paths="$work/old-paths"; new_paths="$work/new-paths"
  deps="$work/dependencies.jsonl"
  pg() { precheck_git --git-dir="$work" "$@"; }
  emit_delta() {
    jq -nc --arg ob "$ob" --arg oh "$oh" --arg nb "$nb" --arg nh "$nh" --arg r "$range" --arg u "$upstream" \
      '{oldBase:$ob, oldHead:$oh, newBase:$nb, newHead:$nh, rangeDiff:$r, upstreamDiff:$u}'
  }
  pg range-diff --no-color --no-notes --no-ext-diff --no-textconv --diff-merges=first-parent "$ob..$oh" "$nb..$nh" > "$range" || return
  if [ "$ob" = "$nb" ]; then emit_delta; return; fi
  pg diff --no-renames --name-only -z "$ob" "$oh" > "$old_paths" || return
  pg diff --no-renames --name-only -z "$nb" "$nh" > "$new_paths" || return
  for tree in "$ob" "$nb"; do
    config=$(precheck_config "$work" "$tree") || continue
    jq -c '.dependencies | objects' <<<"$config" 2>/dev/null || true
  done > "$deps"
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
      jq -j --arg p "$path" '.[$p] | arrays[] | strings | select(length > 0 and (contains("\u0000") | not)) | ., "\u0000"' "$deps"
      literal_paths "$path")
  done < <(cat "$old_paths" "$new_paths")
  if [ "$i" -gt 0 ]; then
    printf '%s\0' "${filters[@]}" > "$work/relevant"
    pg diff --no-renames --name-only -z "$ob" "$nb" > "$work/upstream" || return
    /usr/bin/perl -0ne 'if ($ARGV eq $ARGV0) { $wanted{$_}=1 } elsif ($wanted{$_}) { print } BEGIN { $ARGV0=$ARGV[0] }' \
      "$work/relevant" "$work/upstream" > "$work/selected" || return
    filters=(); i=0
    while IFS= read -r -d '' path; do filters[i++]=$path; done < "$work/selected"
    if [ "$i" -gt 0 ]; then
      pg --literal-pathspecs diff --binary --full-index --no-color --no-ext-diff --no-textconv --no-renames \
        "$ob" "$nb" -- "${filters[@]}" > "$upstream" || return
    fi
  fi
  emit_delta
)

# Use the judge's last comparison point if it has one. Otherwise, the
# pre-rebase branch explains what moved but does not scope the first review.
# At the group's entry only its active members judge (fm-workflow's JQ_LIB).
precheck_judge_deltas() {
  local gitdir=$1 dir=$2 state=$3 jobs judge ob oh nb nh supplemental cached current_diff=''
  jobs=$(jq -cr "$JQ_LIB"'
    select(.deterministic.rebaseFrom != null)
    | (if .current == parallel_steps[0] then group_members[] else .current end) as $judge
    | select(any(.definition.steps[$judge].input[]?; .from=="delta"))
    | ([.history[] | select(.step==$judge and .base!=null and .commit!=null and .outcome!="redo")] | last) as $prior
    | ($prior.base // .deterministic.rebaseFrom.base) as $ob
    | ($prior.commit // .deterministic.rebaseFrom.head) as $oh
    | select($ob!=null and [$ob,$oh]!=[.change.base,.change.head])
    | [$judge,$ob,$oh,.change.base,.change.head,($prior==null)] | @tsv
  ' <<<"$state") || return
  if [ -n "$jobs" ]; then
    while IFS=$'\t' read -r judge ob oh nb nh supplemental; do
      cached=$(jq -c --arg ob "$ob" --arg oh "$oh" --arg nb "$nb" --arg nh "$nh" '
        [.deterministic.deltas[]? | select([.oldBase,.oldHead,.newBase,.newHead]==[$ob,$oh,$nb,$nh])] | first // empty
      ' <<<"$state") || return
      if [ -z "$cached" ]; then
        cached=$(precheck_delta "$gitdir" "$dir" "$ob" "$oh" "$nb" "$nh") || die "cannot derive rebase delta for $judge"
      fi
      # Range-diff is navigation, not a coverage proof. Materialize the exact
      # current PR patch once per accepted head, independent of judge or pairing.
      if [ "$supplemental" = false ] && [ -z "$current_diff" ]; then
        current_diff=$(jq -r '[.deterministic.deltas[]? | .currentDiff // empty] | first // empty' <<<"$state") || return
        if [ -z "$current_diff" ]; then
          current_diff=$(mktemp "$dir/current-diff.XXXXXX") || return
          precheck_git --git-dir="$gitdir" diff --binary --full-index --no-color --no-ext-diff --no-textconv --no-renames \
            "$nb" "$nh" -- > "$current_diff" || return
        fi
      fi
      state=$(jq --arg judge "$judge" --argjson delta "$cached" --argjson supplemental "$supplemental" --arg diff "$current_diff" '
        .deterministic.deltas[$judge]=($delta | .supplemental=$supplemental
          | if $supplemental then del(.currentDiff) else .currentDiff=$diff end)
      ' <<<"$state") || return
    done <<<"$jobs"
  fi
  printf '%s\n' "$state"
}

# Consume the graph's proposed next state, before assigning any worker or making
# a delivery available. Holds the existing workflow writer lock through commit.
precheck_advance() (
  local state=$1 mode=$2 dir=$3 new old step cur report_base head tip target owner branch repo ref work objects format rc
  local issue='' check='null' action
  new=$(cat) || return
  old=$(jq -c . "$state") || return
  cur=$(jq -r .current <<<"$old")
  step=$(jq -r .current <<<"$new")
  owner=$(jq -r '.branchOwner // empty' <<<"$new")
  head=$(jq -r '.change.head // empty' <<<"$new")
  target=$(jq -r '.deterministic.request.base // empty' <<<"$old")
  action=$(jq -r '.history[-1].outcome // empty' <<<"$new")
  if [ "$(jq -r .status <<<"$new")" != running ] || [ "$action" = redo ]; then printf '%s\n' "$new"; return; fi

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
    precheck_judge_deltas "$work" "$dir" "$new"
    return
  fi
  if [ "$action" = commit ]; then
    report_base=$(jq -r '.history[-1].reportedBase' <<<"$new")
    pg rev-parse --verify "$report_base^{commit}" >/dev/null || die 'implementer must report a real base commit'
    new=$(jq --arg b "$merge_base" --argjson previous "$(jq -c .change <<<"$old")" '
      if $previous != null and $previous.base != $b then .deterministic.rebaseFrom=$previous else . end
      | .change.base=$b | .history[-1].base=$b | .attrs={} | .deterministic.deltas={}
      | .deterministic.delivery=null | del(.deterministic.shipChecks)' <<<"$new") || return
    if [ "$step" != classify ]; then printf '%s\n' "$new"; return; fi
    local old_base
    old_base=$(jq -r '.change.base // empty' <<<"$old")
    if [ -z "$issue" ] && [ -n "$target" ] && ! pg merge-base --is-ancestor "$target" "$head"; then issue=incomplete; fi
    if [ -z "$issue" ] && [ -n "$old_base" ] && [ "$old_base" != "$merge_base" ]; then
      check=$(precheck_run_checks "$work" "$work/source.tar" "$merge_base" "$head" checks) || return
    fi
  elif [ "$action" = ship ] && [ "$merge_base" != "$tip" ] && [ -z "$issue" ]; then
    issue=lagging
  fi

  new=$(jq --arg mode "$mode" --arg action "$action" --arg issue "$issue" --arg tip "$tip" --arg from "$cur" --arg next "$step" --argjson check "$check" '
    def move($to): .current=$to | .runs[$to]=((.runs[$to] // 0)+1);
    def pre_event($name; $detail): {event:$name, step:$from, run:.runs[$from], commit:.change.head, detail:$detail};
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
    .change.head as $head
    | .deterministic.rebases as $n | .deterministic.maxRebases as $max
    | .deterministic.delivery as $prior
    | (if $action=="ship" and (
         .attrs.commit==$head and current_pass("qa"; $head) and verified_pass("review"; "verify-review"; $head)
         and (if .definition.steps["ui-verify"] != null then current_pass("ui-verify"; $head) else true end)
         and (if .attrs.security=="required" then verified_pass("security"; "verify-security"; $head) else true end)
       | not) then error("ship requires current-head classification, QA, review, and any required UI and security verdicts") else . end)
    | if $action=="ship" then .deterministic.delivery=null else . end
    | if $issue=="conflict" then .emit += [pre_event("merge-conflict"; {target:$tip, preventedRounds:(if $action=="commit" or $action=="qa-entry" then 1 else 0 end)})] else . end
    | if $action=="qa-entry" then .runs[$next] -= 1 else . end
    | if $issue!="" and $n<$max then
        .definition.steps.ship.on.fail.to as $fix
        | .deterministic.rebases += 1
        | .deterministic.request={step:$fix, reason:$issue, base:$tip, head:$head, round:($n+1)}
        | .emit += [pre_event("rebase-request"; .deterministic.request)]
        | move($fix)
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
    jq --argjson receipt "$check" '.deterministic.shipChecks=$receipt' <<<"$new"
  elif [ "$action" = commit ] && [ -z "$issue" ] && [ "$step" = classify ]; then
    precheck_judge_deltas "$work" "$dir" "$new"
  else
    printf '%s\n' "$new"
  fi
)
