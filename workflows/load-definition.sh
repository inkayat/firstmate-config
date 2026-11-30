# shellcheck shell=bash

# Print a complete workflow definition. Only the five code-review sources opt
# into the fixed shared file; standalone definitions never read it.
# On failure, pass through jq's stderr and return 2 for source parsing or 1
# for shared definition resolution so callers can keep their own diagnostics.
workflow_definition() {
  local file=$1 definition
  definition=$(jq -c . "$file") || return 2
  if ! jq -e 'type == "object" and .codeReview == true' <<<"$definition" >/dev/null; then
    printf '%s\n' "$definition"
    return
  fi

  # Keep local role and step order: the engine uses step order in ship stamps.
  jq -c --slurpfile shared "$(dirname "$file")/shared/code-review.json" '
    ( $shared | if length == 1 and (.[0] | type) == "object" then .[0]
                else error("expected one shared code-review object") end ) as $common
    | del(.codeReview, .roles, .gates, .loops, .steps) as $metadata
    | ({"$schema": $common["$schema"]} + $metadata) + {
        roles: (.roles + ($common.roles + .roles)),
        gates: ($common.gates + .gates),
        loops: ($common.loops * (.loops // {})),
        steps: (.steps | with_entries(.value = (($common.steps[.key] // {}) * .value)))
      }
  ' <<<"$definition" || return 1
}
