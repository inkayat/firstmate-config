#!/usr/bin/env bash
# fm-stack-manifest.sh - the one parsing owner for firstmate/stack-manifest.tsv,
# the single source of the official FirstMate repository, branch and validated
# commit, and of the alter repository, branch and reviewed commit. Sourced by
# install.sh, bin/fm-update and bin/fm-retro-scan; never fork this parsing
# between them - extend this file instead.
#
# Public interface:
#   stack_manifest_load <path>
#     Sets the SM_* globals below from a strict key<TAB>value manifest file.
#     Returns 1 and sets SM_LOAD_ERROR on: a missing file; a file missing any
#     required key; a duplicate required key (the first occurrence wins the
#     error, never a silent last-value overwrite); a schema_version other
#     than the one this parser supports; an invalid branch name; or a
#     validated commit that is not a full 40-hex SHA. Every SM_*
#     global is reset to empty first, so a failed load can never leave a stale
#     value from a previous call. Unknown keys are ignored but can never
#     overwrite a known field.
#
#   stack_commit_relation <repo> <baseline-full-sha>
#     Prints exact, descendant, ancestor, diverged, or unknown: reasons from
#     the local Git graph only, never fetches, never guesses.
#       - exact: <repo>'s HEAD is the baseline commit.
#       - descendant: HEAD is a descendant of the baseline (newer,
#         unvalidated).
#       - ancestor: HEAD is an ancestor of the baseline (older than the
#         validated baseline).
#       - diverged: neither is an ancestor of the other.
#       - unknown: HEAD cannot be resolved, or the baseline commit is not
#         present in <repo>'s local object graph (this function never
#         fetches to find out).
#
#   stack_alter_check <root> <fm_home> [source|target]
#     The one fail-closed identity check that every alter entry point (install,
#     verify, rollback, fm update, the retro scan) runs before it records
#     ALTER_ROOT, retires a link, schedules the scan, fetches alter or runs any
#     alter code. Prints nothing and returns 0 for a separate, persistent alter
#     checkout of the reviewed source; otherwise prints the first reason and
#     returns 1. Reads local Git state only: never fetches, never writes.
#       - <root> is absolute and outside <fm_home>, so FirstMate's project
#         checkouts and operational state are never adopted as alter;
#       - it is the root of a Git checkout whose configured and effective
#         origin are exactly alter_repo, on alter_branch tracking
#         origin/<alter_branch>;
#       - its tree is clean (no tracked change, no untracked file) with no
#         unfinished Git operation;
#       - HEAD contains alter_validated_commit, so an older revision is refused
#         even at the right origin, and HEAD has no commit missing from
#         origin/<alter_branch>. fm update, which must not fetch before the
#         source is known, runs "source" (everything but the revision) first,
#         then fetches and runs "target": origin/<alter_branch> must contain
#         the reviewed commit, and fm update checks local commits itself;
#       - install.sh and bin/alter are executable and skills/alter/SKILL.md
#         exists.

# shellcheck disable=SC2034 # public interface: read by install.sh/fm-update after stack_manifest_load
SM_SCHEMA_VERSION=
SM_FIRSTMATE_REPO=
SM_FIRSTMATE_BRANCH=
SM_FIRSTMATE_COMMIT=
SM_ALTER_REPO=
SM_ALTER_BRANCH=
SM_ALTER_COMMIT=
SM_LOAD_ERROR=

# The schema_version this parser understands. Bump this only alongside a
# parser change that actually reads a new/changed key; a tracked manifest
# whose schema_version disagrees fails closed rather than being guessed at.
SM_SUPPORTED_SCHEMA_VERSION=5

stack_manifest_load() { # <path>
  local file=$1 key value missing='' field seen=' '
  SM_SCHEMA_VERSION=; SM_FIRSTMATE_REPO=; SM_FIRSTMATE_BRANCH=; SM_FIRSTMATE_COMMIT=; SM_LOAD_ERROR=
  SM_ALTER_REPO=; SM_ALTER_BRANCH=; SM_ALTER_COMMIT=

  if [ ! -f "$file" ]; then
    SM_LOAD_ERROR="manifest not found: $file"
    return 1
  fi

  while IFS="$(printf '\t')" read -r key value || [ -n "${key:-}" ]; do
    case ${key:-} in
      ''|\#*) continue ;;
      schema_version|firstmate_repo|firstmate_branch|firstmate_validated_commit|alter_repo|alter_branch|alter_validated_commit)
        case $seen in
          *" $key "*)
            SM_LOAD_ERROR="manifest $file has duplicate key: $key"
            return 1
            ;;
        esac
        seen="$seen$key "
        ;;
    esac
    case ${key:-} in
      schema_version) SM_SCHEMA_VERSION=$value ;;
      firstmate_repo) SM_FIRSTMATE_REPO=$value ;;
      firstmate_branch) SM_FIRSTMATE_BRANCH=$value ;;
      firstmate_validated_commit) SM_FIRSTMATE_COMMIT=$value ;;
      alter_repo) SM_ALTER_REPO=$value ;;
      alter_branch) SM_ALTER_BRANCH=$value ;;
      alter_validated_commit) SM_ALTER_COMMIT=$value ;;
    esac
  done < "$file"

  for field in SM_SCHEMA_VERSION SM_FIRSTMATE_REPO SM_FIRSTMATE_BRANCH SM_FIRSTMATE_COMMIT SM_ALTER_REPO SM_ALTER_BRANCH SM_ALTER_COMMIT; do
    [ -n "${!field}" ] || missing="$missing ${field#SM_}"
  done
  if [ -n "$missing" ]; then
    SM_LOAD_ERROR="manifest $file missing required key(s):$missing"
    return 1
  fi

  if [ "$SM_SCHEMA_VERSION" != "$SM_SUPPORTED_SCHEMA_VERSION" ]; then
    SM_LOAD_ERROR="manifest $file has unsupported schema_version '$SM_SCHEMA_VERSION' (this parser supports only $SM_SUPPORTED_SCHEMA_VERSION)"
    return 1
  fi
  if ! git check-ref-format "refs/heads/$SM_FIRSTMATE_BRANCH" >/dev/null 2>&1; then
    SM_LOAD_ERROR="manifest $file firstmate_branch is not a valid branch: $SM_FIRSTMATE_BRANCH"
    return 1
  fi
  if ! git check-ref-format "refs/heads/$SM_ALTER_BRANCH" >/dev/null 2>&1; then
    SM_LOAD_ERROR="manifest $file alter_branch is not a valid branch: $SM_ALTER_BRANCH"
    return 1
  fi

  if ! [[ $SM_FIRSTMATE_COMMIT =~ ^[0-9A-Fa-f]{40}$ ]]; then
    SM_LOAD_ERROR="manifest $file firstmate_validated_commit is not a full 40-hex SHA: $SM_FIRSTMATE_COMMIT"
    return 1
  fi
  if ! [[ $SM_ALTER_COMMIT =~ ^[0-9A-Fa-f]{40}$ ]]; then
    SM_LOAD_ERROR="manifest $file alter_validated_commit is not a full 40-hex SHA: $SM_ALTER_COMMIT"
    return 1
  fi

  return 0
}

stack_commit_relation() { # <repo> <baseline-full-sha> -> exact|descendant|ancestor|diverged|unknown
  local repo=$1 baseline=${2:-} head
  [ -n "$baseline" ] || { printf unknown; return; }
  head=$(git -C "$repo" rev-parse HEAD 2>/dev/null) || { printf unknown; return; }
  if [ "$head" = "$baseline" ]; then printf exact; return; fi
  git -C "$repo" cat-file -e "$baseline^{commit}" 2>/dev/null || { printf unknown; return; }
  if git -C "$repo" merge-base --is-ancestor "$baseline" HEAD 2>/dev/null; then
    printf descendant; return
  fi
  if git -C "$repo" merge-base --is-ancestor HEAD "$baseline" 2>/dev/null; then
    printf ancestor; return
  fi
  printf diverged
}

# stack_alter_path_check <root> <fm_home>: the part of stack_alter_check that
# holds before anything exists at <root> (install.sh runs it before a clone).
stack_alter_path_check() {
  local root=$1 home=${2:-} phys home_phys
  case $root in
    /*) ;;
    *) printf 'ALTER_ROOT must be an absolute path, not %s' "$root"; return 1 ;;
  esac
  [ -n "$home" ] || return 0
  case "$root/" in
    "${home%/}"/*) printf '%s is inside the FirstMate home %s; alter needs its own persistent checkout' "$root" "$home"; return 1 ;;
  esac
  phys=$root
  if [ -d "$root" ]; then phys=$(CDPATH='' cd -P "$root" 2>/dev/null && pwd -P) || phys=$root; fi
  if home_phys=$(CDPATH='' cd -P "$home" 2>/dev/null && pwd -P); then
    case "$phys/" in
      "$home_phys"/*) printf '%s is inside the FirstMate home %s; alter needs its own persistent checkout' "$root" "$home"; return 1 ;;
    esac
  fi
  return 0
}

# stack_alter_check <root> <fm_home> [mode]: silent 0, or prints a reason and
# returns 1. Every mode checks identity: the checkout root, exactly alter's
# origin, the tracked branch, no unfinished operation, a clean status.
#   full    (default; install.sh, the scan, --alter: alter code is about to
#           run) also: contains the reviewed revision, is published, and its
#           working files are the interface.
#   source  (fm update, before fetching) identity only: an older checkout,
#           even one that predates the interface, is fast-forwarded, never run.
#   target  (fm update, after fetching, before moving) also: the revision it
#           moves to contains the reviewed one and its tree is the interface.
stack_alter_check() {
  local root=$1 home=${2:-} mode=${3:-full} phys top urls effective branch git_dir op status
  stack_alter_path_check "$root" "$home" || return 1
  [ -d "$root" ] || { printf '%s is not a directory' "$root"; return 1; }
  phys=$(CDPATH='' cd -P "$root" 2>/dev/null && pwd -P) || { printf 'cannot resolve %s' "$root"; return 1; }
  top=$(git -C "$phys" rev-parse --show-toplevel 2>/dev/null) || { printf 'not a Git checkout'; return 1; }
  [ "$(CDPATH='' cd -P "$top" 2>/dev/null && pwd -P)" = "$phys" ] || { printf 'inside %s, not the root of a checkout' "$top"; return 1; }
  urls=$(git -C "$phys" config --get-all remote.origin.url 2>/dev/null) || urls=''
  [ "$urls" = "$SM_ALTER_REPO" ] \
    || { printf "origin is '%s', expected exactly %s" "$(printf '%s' "$urls" | tr '\n' ' ')" "$SM_ALTER_REPO"; return 1; }
  effective=$(git -C "$phys" remote get-url origin 2>/dev/null) || effective=''
  [ "$effective" = "$SM_ALTER_REPO" ] \
    || { printf "origin is rewritten to '%s' by Git config; expected exactly %s" "$effective" "$SM_ALTER_REPO"; return 1; }
  branch=$(git -C "$phys" symbolic-ref --quiet --short HEAD 2>/dev/null) \
    || { printf 'detached HEAD; expected branch %s' "$SM_ALTER_BRANCH"; return 1; }
  [ "$branch" = "$SM_ALTER_BRANCH" ] || { printf "on '%s', expected %s" "$branch" "$SM_ALTER_BRANCH"; return 1; }
  if [ "$(git -C "$phys" config --get "branch.$branch.remote" 2>/dev/null)" != origin ] \
     || [ "$(git -C "$phys" config --get "branch.$branch.merge" 2>/dev/null)" != "refs/heads/$SM_ALTER_BRANCH" ]; then
    printf "branch '%s' does not track origin/%s" "$branch" "$SM_ALTER_BRANCH"; return 1
  fi
  git_dir=$(git -C "$phys" rev-parse --absolute-git-dir 2>/dev/null) || { printf 'cannot resolve its Git directory'; return 1; }
  for op in MERGE_HEAD rebase-merge rebase-apply CHERRY_PICK_HEAD REVERT_HEAD BISECT_LOG; do
    [ ! -e "$git_dir/$op" ] || { printf 'unfinished Git operation (%s)' "$op"; return 1; }
  done
  # Untracked files are always listed: a status.showUntrackedFiles=no setting
  # must not make a checkout with extra files look clean.
  status=$(git -C "$phys" status --porcelain --untracked-files=normal 2>/dev/null) || { printf 'cannot read its Git status'; return 1; }
  [ -z "$status" ] || { printf 'has uncommitted or untracked changes; alter runs only from a clean checkout'; return 1; }
  if [ "$mode" != source ]; then
    git -C "$phys" cat-file -e "$SM_ALTER_COMMIT^{commit}" 2>/dev/null \
      || { printf 'does not contain the reviewed alter revision %s' "$SM_ALTER_COMMIT"; return 1; }
  fi
  if [ "$mode" = target ]; then
    git -C "$phys" merge-base --is-ancestor "$SM_ALTER_COMMIT" "refs/remotes/origin/$SM_ALTER_BRANCH" 2>/dev/null \
      || { printf 'origin/%s does not contain the reviewed alter revision %s' "$SM_ALTER_BRANCH" "$SM_ALTER_COMMIT"; return 1; }
    # The revision fm update is about to fast-forward to must have the same
    # interface full mode checks in the working checkout.
    stack_alter_tree_check "$phys" "refs/remotes/origin/$SM_ALTER_BRANCH" \
      || { printf 'origin/%s has no executable install.sh, bin/alter and skills/alter/scripts/lesson with skills/alter/SKILL.md' "$SM_ALTER_BRANCH"; return 1; }
  elif [ "$mode" = full ]; then
    git -C "$phys" merge-base --is-ancestor "$SM_ALTER_COMMIT" HEAD 2>/dev/null \
      || { printf 'is older than (or diverged from) the reviewed alter revision %s; fm update fast-forwards it' "$SM_ALTER_COMMIT"; return 1; }
    git -C "$phys" merge-base --is-ancestor HEAD "refs/remotes/origin/$SM_ALTER_BRANCH" 2>/dev/null \
      || { printf 'has commits that are not on origin/%s; only published alter revisions run here' "$SM_ALTER_BRANCH"; return 1; }
    if ! { [ -f "$phys/install.sh" ] && [ -x "$phys/install.sh" ] && [ -f "$phys/bin/alter" ] && [ -x "$phys/bin/alter" ] \
           && [ -f "$phys/skills/alter/SKILL.md" ] && [ -f "$phys/skills/alter/scripts/lesson" ] && [ -x "$phys/skills/alter/scripts/lesson" ]; }; then
      printf 'has no executable install.sh, bin/alter and skills/alter/scripts/lesson with skills/alter/SKILL.md'; return 1
    fi
  fi
  return 0
}

# stack_alter_tree_check <repo> <revision>: that revision's tree has an
# executable install.sh, bin/alter and skills/alter/scripts/lesson, and a
# skills/alter/SKILL.md, each a regular file (a directory is not a file).
stack_alter_tree_check() {
  local entries path
  entries=$(git -C "$1" ls-tree "$2" -- install.sh bin/alter skills/alter/scripts/lesson skills/alter/SKILL.md 2>/dev/null) || return 1
  for path in install.sh bin/alter skills/alter/scripts/lesson; do
    printf '%s\n' "$entries" | grep -q "^100755 blob [0-9a-f]*	$path\$" || return 1
  done
  printf '%s\n' "$entries" | grep -Eq "^100(644|755) blob [0-9a-f]*	skills/alter/SKILL\.md\$"
}
