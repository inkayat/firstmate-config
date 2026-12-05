# shellcheck shell=bash

workflow_uses_code_review() {
  jq -es 'length == 1 and (.[0] | type == "object" and .codeReview == true)' "$@" >/dev/null
}

# Print a complete workflow definition. Only the five code-review sources opt
# into the fixed shared file; standalone definitions never read it.
# On failure, pass through jq's stderr and return 2 for source parsing or 1
# for shared definition resolution so callers can keep their own diagnostics.
workflow_definition() {
  local file=$1 definition
  definition=$(jq -c . "$file") || return 2
  if ! workflow_uses_code_review <<<"$definition"; then
    printf '%s\n' "$definition"
    return
  fi

  # Keep local role and step order: the engine uses step order in ship stamps.
  # The shared judge group applies to every code-review source; a local
  # parallel object overrides its fields (steps is replaced as a unit).
  jq -c --slurpfile shared "$(dirname "$file")/shared/code-review.json" '
    ( $shared | if length == 1 and (.[0] | type) == "object" then .[0]
                else error("expected one shared code-review object") end ) as $common
    | del(.codeReview, .roles, .gates, .loops, .steps, .parallel) as $metadata
    | (($common.parallel // {}) * (.parallel // {})) as $group
    | ({"$schema": $common["$schema"]} + $metadata)
      + (if $group == {} then {} else {parallel: $group} end) + {
        directPrecheck: true,
        roles: (.roles + ($common.roles + .roles)),
        gates: ($common.gates + .gates),
        loops: ($common.loops * (.loops // {})),
        steps: (.steps | with_entries(.value = (($common.steps[.key] // {}) * .value)))
      }
  ' <<<"$definition" || return 1
}
