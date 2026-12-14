#!/usr/bin/env bash
# backlog-teardown.sh — release the on-disk state one /backlog stage leaves behind.
#
# CONTRACT: act on the exit code.
#   0   teardown complete (nothing left to remove is also success)
#   3   something was left behind that needs a person
#   64  usage error

set -u

_lib_dir=$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd) || _lib_dir=""
if [ -n "$_lib_dir" ] && [ -r "$_lib_dir/branch-name.sh" ]; then
  . "$_lib_dir/branch-name.sh" 2>/dev/null || true
fi

usage() {
  cat <<'EOF'
usage: backlog-teardown.sh <issue-number> [options]

  --pr N              also clear /automerge's automerge-active-N sentinel and its side files
  --merged            the merge was VERIFIED against gh (state reads MERGED). Only then is the
                      local feature branch deleted.
  --integration NAME  base branch to return to before deleting (default: resolved)
  --root PATH         repo root holding .agents/ (default: the main checkout for this tree)
  --worktree PATH     release this per-issue worktree (parallel>1). Never uses --force.
  --branch NAME       the EXACT branch to delete (when --merged is set).
  --keep-branch       stay on the current run branch instead of checking out --integration between issues.
  --clear-swarm       also clear .agents/swarm-active* sentinels when a Swarm wave finishes.
  --clear-claude      also clear .agents/claude-active sentinel when a --claude run finishes.
EOF
}

[ $# -ge 1 ] || { usage >&2; exit 64; }
issue="$1"; shift
case "$issue" in ''|*[!0-9]*) printf 'usage: first argument must be an issue number\n'; usage >&2; exit 64 ;; esac

pr=""; merged=0; integration=""; root=""; worktree=""; branch=""; keep_branch=0; clear_swarm=0; clear_claude=0
while [ $# -gt 0 ]; do
  case "$1" in
    --pr)          pr="${2:-}"; shift 2 ;;
    --merged)      merged=1; shift ;;
    --integration) integration="${2:-}"; shift 2 ;;
    --root)        root="${2:-}"; shift 2 ;;
    --worktree)    worktree="${2:-}"; shift 2 ;;
    --branch)      branch="${2:-}"; shift 2 ;;
    --keep-branch) keep_branch=1; shift ;;
    --clear-swarm) clear_swarm=1; shift ;;
    --clear-claude) clear_claude=1; shift ;;
    -h|--help)     usage; exit 0 ;;
    *) printf 'unknown option: %s\n' "$1"; usage >&2; exit 64 ;;
  esac
done

say() { printf '%s\n' "$1"; }
rc=0

if [ -z "$root" ]; then
  git_common=$(git rev-parse --git-common-dir 2>/dev/null || true)
  case "$git_common" in
    /*) ;;
    "") git_common="$(pwd)/.git" ;;
    *)  git_common="$(pwd)/$git_common" ;;
  esac
  root=$(cd "$git_common/.." 2>/dev/null && pwd || true)
  [ -n "$root" ] || { printf 'not inside a git repository and no --root given\n'; exit 64; }
fi

s="$root/.agents/work-active-$issue"
if [ -f "$s" ] || [ -f "$s.rewakes" ] || [ -f "$s.capped" ] || [ -f "$s.progress" ]; then
  rm -f "$s" "$s.rewakes" "$s.capped" "$s.progress"
  say "removed work-active-$issue (+ .rewakes/.capped/.progress)"
fi

if [ -n "$pr" ]; then
  a="$root/.agents/automerge-active-$pr"
  if [ -f "$a" ] || [ -f "$a.rewakes" ] || [ -f "$a.capped" ] || [ -f "$a.progress" ]; then
    rm -f "$a" "$a.rewakes" "$a.capped" "$a.progress"
    say "removed automerge-active-$pr (+ .rewakes/.capped/.progress)"
  fi
fi

if [ "$clear_swarm" -eq 1 ]; then
  rm -f "$root"/.agents/swarm-active "$root"/.agents/swarm-active* 2>/dev/null || true
  say "removed swarm-active sentinels"
fi

if [ "$clear_claude" -eq 1 ]; then
  rm -f "$root"/.agents/claude-active 2>/dev/null || true
  say "removed claude-active sentinel"
fi

sweep_tree="$worktree"
[ -n "$sweep_tree" ] || sweep_tree="$root"
if [ -n "$_lib_dir" ] && [ -x "$_lib_dir/stage-processes.sh" ]; then
  sweep_out=$("$_lib_dir/stage-processes.sh" sweep "$issue" --tree "$sweep_tree" 2>&1)
  sweep_rc=$?
  case "$sweep_rc" in
    0)
      [ -n "$sweep_out" ] && printf '%s\n' "$sweep_out"
      ;;
    5)
      # When --merged is called at the end of the run, the local stage snapshot was already swept
      # and removed during post-exec teardown (Step 6e).
      if [ "$merged" -eq 0 ]; then
        [ -n "$sweep_out" ] && printf '%s\n' "$sweep_out"
        say "PROCESS SWEEP BLIND for #$issue — orphaned processes cannot be ruled out. Was 'stage-processes.sh snapshot $issue' run before dispatch?"
        rc=3
      fi
      ;;
    *)
      [ -n "$sweep_out" ] && printf '%s\n' "$sweep_out"
      rc=3
      ;;
  esac
else
  say "PROCESS SWEEP SKIPPED: no executable stage-processes.sh beside this script — orphans cannot be ruled out"
  rc=3
fi

if [ -n "$worktree" ] && [ -d "$worktree" ]; then
  if git -C "$root" worktree remove "$worktree" 2>/dev/null; then
    git -C "$root" worktree prune 2>/dev/null || true
    say "released worktree $worktree"
  else
    say "WORKTREE NOT RELEASED: $worktree still has uncommitted work — left in place deliberately. Resolve by hand; do not --force."
    rc=3
  fi
fi

if [ -z "$integration" ]; then
  integration=$(git -C "$root" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || true)
  if [ -z "$integration" ]; then
    for c in main master; do
      git -C "$root" show-ref --verify --quiet "refs/heads/$c" && { integration="$c"; break; }
    done
  fi
fi

# Return the main checkout to the integration branch when --keep-branch is not passed (or when --merged is set).
if [ -n "$integration" ] && { [ "$keep_branch" -eq 0 ] || [ "$merged" -eq 1 ]; }; then
  head_branch=$(git -C "$root" symbolic-ref --short HEAD 2>/dev/null || true)
  if [ -n "$head_branch" ] && [ "$head_branch" != "$integration" ]; then
    dirty=$(git -C "$root" status --porcelain 2>/dev/null || true)
    if [ -z "$dirty" ]; then
      git -C "$root" checkout --quiet "$integration" 2>/dev/null || say "could not checkout $integration"
    fi
  fi
fi

if [ "$merged" -eq 1 ]; then
  if [ -n "$branch" ]; then
    branches=$(git -C "$root" for-each-ref --format='%(refname:short)' "refs/heads/$branch" 2>/dev/null || true)
    [ -n "$branches" ] || say "branch '$branch' not present locally — nothing to delete"
  elif command -v branch_refs_strict >/dev/null 2>&1; then
    branches=$(branch_refs_strict "$root" "$issue" 2>/dev/null || true)
  else
    branches=$(git -C "$root" for-each-ref --format='%(refname:short)' "refs/heads/feature/$issue-*" 2>/dev/null || true)
  fi
  if [ -n "$branches" ]; then
    while IFS= read -r b; do
      [ -n "$b" ] || continue
      if git -C "$root" branch -D "$b" >/dev/null 2>&1; then
        say "deleted merged local branch $b"
      else
        say "BRANCH NOT DELETED: $b — resolve by hand"
        rc=3
      fi
    done <<BRANCHES
$branches
BRANCHES
  fi
fi

[ "$rc" -eq 0 ] && say "teardown complete for #$issue"
exit "$rc"
