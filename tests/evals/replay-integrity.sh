#!/usr/bin/env bash
# Validate the shipped fixture corpus, not arbitrary fm-retro replay inputs.
set -euo pipefail

cases=$1 outputs=$2
errors=$(
  for file in "$cases"/*/case.json; do
    dir=${file%/case.json}
    id=${dir##*/}
    jq -ce -s --arg id "$id" --slurpfile output "$outputs/$id.json" '
      if length != 1 or (.[0] | type) != "object" then error("invalid case: \($id)")
      elif ($output | length) != 1 or ($output[0] | type) != "object" then error("invalid output: \($id)")
      else .[0] + {directory: $id, output: $output[0]} end' "$file" || exit 1
  done | jq -sr '
    def positive: .set | IN("test", "tuning");
    # "synthetic" describes the recording, not one shared run.
    def has_run_source: .source | type == "string" and test("\\S") and . != "synthetic";
    def findings: .output | .raw[]?, .verified[]?, .final[]?, .recheck[]?;
    # Missing and null stages carry no findings. Keep nonempty lists, their order, and other metadata.
    def recording_identity: .output
      | reduce ("raw", "verified", "final", "recheck") as $stage (.;
          .[$stage] |= if . == null then [] else . end);
    def matches($case):
      (.what // "" | ascii_downcase) as $what
      | all($case.keywords[]; ascii_downcase as $kw | $what | contains($kw))
        and (($case.where // "") == "" or ((.where // "") | test($case.where)));
    . as $cases
    | ($cases[] | select(.id != .directory) | "case ID differs from directory: \(.directory)"),
      ($cases[] | select(.origin | IN("real", "real-incident", "synthetic") | not) | "invalid origin: \(.id)"),
      ($cases[] | select(positive and .origin == "real" and (has_run_source | not))
        | "missing source run: \(.id)"),
      ($cases[] | select(any(findings; .severity | IN("BLOCKER", "IMPORTANT", "OPTIONAL", "PRE-EXISTING") | not))
        | "missing or invalid finding severity: \(.id)"),
      ($cases[] | select(positive) | (.key | ascii_downcase) as $key
        | select(any(.keywords[]; ascii_downcase as $kw | $key | contains($kw) | not))
        | "keyword not in case key: \(.id)"),
      ([$cases[] | select(positive)] | group_by(recording_identity)[]
        | select((map(.set) | unique) == ["test", "tuning"])
        | "identical output across test and tuning: \(map(.id) | sort | join(", "))"),
      ([$cases[] | select(positive and has_run_source)] | group_by(.source)[]
        | select((map(.set) | unique) == ["test", "tuning"])
        | "same source run across test and tuning: \(.[0].source) (\(map(.id) | sort | join(", ")))"),
      ($cases[] | select(positive) as $positive
        | $cases[] | select(.set == "control" and any(findings; matches($positive)))
        | "control output matches \($positive.id): \(.id)")'
)
if [ -n "$errors" ]; then
  printf '%s\n' "$errors" >&2
  exit 1
fi
