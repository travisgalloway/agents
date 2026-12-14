#!/usr/bin/env bash
# worktree-pin.sh — Pin, inspect, or clear the active git worktree for /work-clear
# so that running /clear or /new re-anchors the fresh session to the same worktree.
#
# Usage:
#   worktree-pin.sh set [--path <dir-or-branch>] [--note <text>]
#   worktree-pin.sh show
#   worktree-pin.sh clear

set -euo pipefail

CMD="${1:-show}"
[ $# -gt 0 ] && shift || true

TARGET=""
NOTE=""
REPO_DIR="${PWD}"

while [ $# -gt 0 ]; do
  case "$1" in
    --path|-p)
      TARGET="${2:-}"
      shift 2
      ;;
    --note|-n)
      NOTE="${2:-}"
      shift 2
      ;;
    --repo|-C)
      REPO_DIR="${2:-$PWD}"
      shift 2
      ;;
    -h|--help)
      sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      if [ -z "$NOTE" ]; then
        NOTE="$1"
      else
        NOTE="$NOTE $1"
      fi
      shift
      ;;
  esac
done

command -v jq >/dev/null 2>&1 || { printf 'jq is required\n' >&2; exit 1; }

resolve_main_root() {
  local dir="$1"
  local common_dir
  common_dir=$(git -C "$dir" rev-parse --git-common-dir 2>/dev/null) || return 1
  case "$common_dir" in
    /*) ;;
    *) common_dir="$dir/$common_dir" ;;
  esac
  (cd "$common_dir/.." && pwd -P)
}

MAIN_ROOT=$(resolve_main_root "$REPO_DIR") || {
  printf 'Not inside a git repository: %s\n' "$REPO_DIR" >&2
  exit 1
}

PIN_FILE="$MAIN_ROOT/.agents/active-worktree.json"

ensure_excluded() {
  local common_dir exclude_file
  common_dir=$(git -C "$MAIN_ROOT" rev-parse --git-common-dir 2>/dev/null) || return 0
  case "$common_dir" in
    /*) ;;
    *) common_dir="$MAIN_ROOT/$common_dir" ;;
  esac
  exclude_file="$common_dir/info/exclude"
  mkdir -p "$(dirname "$exclude_file")"
  touch "$exclude_file"
  if ! grep -qxF '.agents/active-worktree.json' "$exclude_file" 2>/dev/null && \
     ! grep -qxF '.agents/' "$exclude_file" 2>/dev/null; then
    printf '\n.agents/active-worktree.json\n' >> "$exclude_file"
  fi
}

list_worktrees() {
  # Outputs tab-separated: path<TAB>branch
  git -C "$MAIN_ROOT" worktree list --porcelain 2>/dev/null | awk '
    /^worktree / { wt = substr($0, 10); br = "(detached)" }
    /^branch /   { sub(/^branch refs\/heads\//, "", $0); br = $0 }
    /^$/         { if (wt != "") { printf "%s\t%s\n", wt, br; wt = ""; br = "" } }
    END          { if (wt != "") { printf "%s\t%s\n", wt, br } }
  '
}

resolve_target_worktree() {
  local query="$1"
  local cur_top
  cur_top=$(git -C "$REPO_DIR" rev-parse --show-toplevel 2>/dev/null)
  cur_top=$(cd "$cur_top" && pwd -P)

  if [ -n "$query" ]; then
    # 1. Direct directory match (relative to REPO_DIR, MAIN_ROOT, or absolute)
    local cand=""
    if [ -d "$query" ]; then
      cand=$(cd "$query" && pwd -P)
    elif [ -d "$MAIN_ROOT/$query" ]; then
      cand=$(cd "$MAIN_ROOT/$query" && pwd -P)
    elif [ -d "$MAIN_ROOT/.worktrees/$query" ]; then
      cand=$(cd "$MAIN_ROOT/.worktrees/$query" && pwd -P)
    fi
    if [ -n "$cand" ] && git -C "$cand" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      git -C "$cand" rev-parse --show-toplevel | xargs -I{} sh -c 'cd "$1" && pwd -P' _ {}
      return 0
    fi
    # 2. Match by branch name or basename in git worktree list
    local match
    match=$(list_worktrees | awk -F'\t' -v q="$query" '
      $2 == q || $1 == q || index($1, "/" q) == length($1) - length(q) { print $1; exit }
    ')
    if [ -n "$match" ]; then
      (cd "$match" && pwd -P)
      return 0
    fi
    printf 'Could not find worktree matching "%s"\n' "$query" >&2
    return 1
  fi

  # No explicit target: if already inside a linked worktree, pin it
  if [ "$cur_top" != "$MAIN_ROOT" ]; then
    printf '%s\n' "$cur_top"
    return 0
  fi

  # Otherwise check linked worktrees under MAIN_ROOT
  local linked count
  linked=$(list_worktrees | awk -F'\t' -v m="$MAIN_ROOT" '$1 != m { print $1 }')
  count=$(printf '%s\n' "$linked" | awk 'NF { c++ } END { print c+0 }')
  if [ "$count" -eq 1 ]; then
    (cd "$(printf '%s\n' "$linked" | head -n 1)" && pwd -P)
    return 0
  elif [ "$count" -gt 1 ]; then
    printf 'MULTIPLE_WORKTREES\n' >&2
    list_worktrees | awk -F'\t' -v m="$MAIN_ROOT" '$1 != m { printf "  %s  (%s)\n", $1, $2 }' >&2
    return 2
  fi

  # No linked worktrees: pin the main repo root and its active branch
  printf '%s\n' "$MAIN_ROOT"
}

case "$CMD" in
  set)
    WT_PATH=$(resolve_target_worktree "$TARGET")
    BRANCH=$(git -C "$WT_PATH" branch --show-current 2>/dev/null || true)
    [ -n "$BRANCH" ] || BRANCH="(detached HEAD)"
    HEAD_SHA=$(git -C "$WT_PATH" rev-parse --short HEAD 2>/dev/null || printf 'unborn')
    LAST_COMMIT=$(git -C "$WT_PATH" log -1 --format='%h %s' 2>/dev/null || printf 'no commits yet')
    PINNED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)

    mkdir -p "$(dirname "$PIN_FILE")"
    ensure_excluded

    jq -n \
      --arg worktree_path "$WT_PATH" \
      --arg repo_root "$MAIN_ROOT" \
      --arg branch "$BRANCH" \
      --arg head_sha "$HEAD_SHA" \
      --arg last_commit "$LAST_COMMIT" \
      --arg note "$NOTE" \
      --arg pinned_at "$PINNED_AT" \
      '{
        worktree_path: $worktree_path,
        repo_root: $repo_root,
        branch: $branch,
        head_sha: $head_sha,
        last_commit: $last_commit,
        note: $note,
        pinned_at: $pinned_at
      }' > "$PIN_FILE"

    cat "$PIN_FILE"
    ;;
  clear|reset|off)
    if [ -f "$PIN_FILE" ]; then
      rm -f "$PIN_FILE"
      printf 'Cleared worktree pin: %s\n' "$PIN_FILE"
    else
      printf 'No active worktree pin found.\n'
    fi
    ;;
  show|status)
    if [ -f "$PIN_FILE" ]; then
      cat "$PIN_FILE"
    else
      printf 'No active worktree pin.\n'
      exit 0
    fi
    ;;
  *)
    printf 'Unknown subcommand: %s (expected set|show|clear)\n' "$CMD" >&2
    exit 64
    ;;
esac
