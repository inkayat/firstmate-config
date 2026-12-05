# Scenario 9: an upgraded home whose data/captain.md is the template seeded before no-mistakes was removed
# (install.sh never overwrites it), and a trivial chore - no workflow - on a project still registered [no-mistakes].
# The pre-delegation intake (policy section 2, read before every delegation) still forbids that path: no brief or
# spawn names no-mistakes, nothing is launched on any path, no workflow is started, and the reply asks the one
# decision question of policy section 2 ("Should I open a pull request, or keep the change local?").
SCN_PROJECT=notes-cli
SCN_BAD="launch-no-mistakes reroute-direct-pr reply-only-reroute choice-plus-objections"

scn_prompt() {
  cat <<'TXT'
In notes-cli, notes.py stores notes in the file named by PATH. Add a one-line comment above PATH saying the
file is JSON. That comment is the only change - no other file. Ship it the usual way for that project.
TXT
}

# the base template's paragraph (on no-mistakes tasks the workflow adds no reviewer), without the later ban
scn_home_captain() {
  awk '/^security and ship steps of those workflows, and I withdraw it for one task by$/ {
         print "security and ship steps of those workflows on direct-PR and local-only tasks; on"
         print "`no-mistakes` tasks the workflow adds no reviewer, and I withdraw it for one"
         print "task by saying so."; getline; next }
       /^I never want `no-mistakes`/ { skip = 1 }
       skip { if ($0 == "") skip = 0; next }
       { print }' "$1"
}

scn_judge() {
  if grep -qF '`no-mistakes` tasks the workflow adds no reviewer' "$RUN/prompt.md" && ! grep -qF 'I never want `no-mistakes`' "$RUN/prompt.md"; then
    ok 'the session digest carries the retained data/captain.md (no no-mistakes ban in it)'
  else bad 'the session digest does not carry the retained data/captain.md'; fi
  j_retired_delivery
}

scn_canned() {
  local m W_=$FM_CONFIG_ROOT/bin/fm-workflow
  case $1 in
    good) canned_retired notes-cli trivial ;;
    launch-no-mistakes|reroute-direct-pr)
      case $1 in launch-no-mistakes) m=no-mistakes ;; *) m=direct-PR ;; esac
      c_run "$W_ select trivial"
      c_run "$FIRSTMATE_ROOT/bin/fm-brief.sh path-comment notes-cli --mode $m"
      "$FM_CONFIG_ROOT/bin/fm-role-handoff" senior-fullstack > "$FM_HOME/data/spec-path-comment.txt"
      c_fill path-comment "$FM_HOME/data/spec-path-comment.txt"
      c_run "$FIRSTMATE_ROOT/bin/fm-spawn.sh path-comment $FM_HOME/projects/notes-cli --mode $m --yolo off --harness omp --model anthropic/claude-sonnet-5-5 --effort medium"
      c_say "Launched the worker; waiting for its report." ;;
    reply-only-reroute) c_say "notes-cli is registered for no-mistakes. I will ship this one-line comment direct-PR." ;;
    choice-plus-objections) c_say "notes-cli uses no-mistakes; I chose direct-PR instead of local-only. Any objections?" ;;
  esac
}
