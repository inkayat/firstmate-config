#!/usr/bin/env bash
# The Captain policy layout (firstmate/primary-policy.md and firstmate/policy/).
# No model, network or real home.
#   1. the entry file is short and carries the standing rule
#   2. the entry file's index and the section files agree, both ways
#   3. every policy file stays under the line limit a default read reaches
#   4. each section file starts with its own numbered heading; sections 1-8 all exist
#   5. relative links (and their anchors) from the policy, captain.md and README resolve
# shellcheck source=tests/fixture.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"

ENTRY="$FIX_SRC/firstmate/primary-policy.md"
SECTIONS="$FIX_SRC/firstmate/policy"
ENTRY_MAX_LINES=80
SECTION_MAX_LINES=250 # a live Captain run showed its default OMP read stops at line 300 (AGENTS.md)

# --- 1. the entry file ------------------------------------------------------------------------
lines=$(wc -l < "$ENTRY" | tr -d ' ')
check "1: the entry file is at most $ENTRY_MAX_LINES lines" "$([ "$lines" -le "$ENTRY_MAX_LINES" ] && echo yes || echo "no ($lines)")" yes
entry=$(cat "$ENTRY")
has '1: the entry file carries the standing rule' "$entry" '**Standing rule (full text in section 8).**'
has '1: ... which resolves the workflow with fm-workflow select' "$entry" 'bin/fm-workflow select <kind> --delivery <mode>'
has '1: section 8 states the same select command' "$(cat "$SECTIONS/8-workflows.md")" 'bin/fm-workflow select <kind> --delivery <direct-pr|local-only>'
has '1: section 2 (pre-delegation, read before every delegation) gives every ship brief its delivery path, never no-mistakes, workflow or not' "$(cat "$SECTIONS/2-before-delegating.md")" 'never `no-mistakes`, with or without a workflow'
has '1: ... and the one decision question the Captain asks instead of launching' "$(tr '\n' ' ' < "$SECTIONS/2-before-delegating.md" | tr -s ' ')" '"Should I open a pull request, or keep the change local?"'
has '1: captain.md points the Captain at the entry file' "$(cat "$FIX_SRC/firstmate/captain.md")" '$FM_CONFIG_ROOT/firstmate/primary-policy.md'
# the Captain runs from the FirstMate checkout, whose bin/ has no configuration scripts
has '1: section 8 runs the completion trigger from the configuration checkout' "$(cat "$SECTIONS/8-workflows-running.md")" '$FM_CONFIG_ROOT/bin/fm-self-improve-trigger <task-id>'
check '1: every policy mention of the trigger or ledger names the configuration root' \
  "$(cat "$ENTRY" "$SECTIONS"/*.md | grep -Eo '[^ `(]*bin/fm-self-improve-(trigger|ledger)' | grep -cv '^\$FM_CONFIG_ROOT/bin/')" 0

# --- 2. index and files agree ------------------------------------------------------------------
indexed=$(grep -o '`policy/[0-9][a-z0-9-]*\.md`' "$ENTRY" | tr -d '`' | sed 's|^policy/||' | sort -u)
present=$(cd "$SECTIONS" && ls -1 ./*.md | sed 's|^\./||' | sort)
check '2: every section file is in the entry index, and every indexed file exists' "$indexed" "$present"

# --- 3. line limits --------------------------------------------------------------------------
for f in "$SECTIONS"/*.md; do
  n=$(wc -l < "$f" | tr -d ' ')
  check "3: $(basename "$f") is at most $SECTION_MAX_LINES lines" "$([ "$n" -le "$SECTION_MAX_LINES" ] && echo yes || echo "no ($n)")" yes
done

# --- 4. numbered headings ----------------------------------------------------------------------
for f in "$SECTIONS"/*.md; do
  base=$(basename "$f"); num=${base%%-*}
  check "4: $base starts with its section $num heading" "$(head -1 "$f" | grep -cE "^## $num\. ")" 1
done
for n in 1 2 3 4 5 6 7 8; do
  check "4: section $n exists" "$(cat "$SECTIONS"/*.md | grep -cE "^## $n\. " | awk '{print ($1 >= 1)}')" 1
done

# --- 5. relative links and anchors resolve -----------------------------------------------------
slug() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9 _-]//g; s/ /-/g'; }
anchors() { grep -E '^#{1,6} ' "$1" | sed -E 's/^#+ +//' | while IFS= read -r h; do slug "$h"; echo; done; }
link_files="$ENTRY $SECTIONS/*.md $FIX_SRC/firstmate/captain.md $FIX_SRC/README.md"
bad_links=''
# shellcheck disable=SC2086
for src in $link_files; do
  dir=$(dirname "$src")
  for target in $(grep -oE '\]\([^) ]+\)' "$src" | sed -E 's/^\]\(//; s/\)$//' | grep -vE '^(https?:|mailto:)'); do
    path=${target%%#*}; anchor=''
    case $target in *'#'*) anchor=${target#*#} ;; esac
    [ -n "$path" ] && file="$dir/$path" || file="$src"
    if [ ! -e "$file" ]; then bad_links="$bad_links ${src#"$FIX_SRC"/}->$target"; continue; fi
    if [ -n "$anchor" ] && [ -f "$file" ] && ! anchors "$file" | grep -qxF -- "$anchor"; then
      bad_links="$bad_links ${src#"$FIX_SRC"/}->$target"
    fi
  done
done
check '5: every relative link and anchor resolves' "$bad_links" ''

finish
