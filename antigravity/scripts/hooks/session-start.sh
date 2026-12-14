#!/usr/bin/env bash
# session-start.sh — Antigravity SessionStart hook for workflow-suite.
#
# Input (stdin JSON):
#   {
#     "conversationId": "...",
#     "workspacePaths": ["..."],
#     "transcriptPath": "...",
#     "artifactDirectoryPath": "...",
#     "modelName": "..."
#   }
#
# Output (stdout JSON):
#   {} or {"injectSteps": [{"systemMessage": {"systemMessage": "..."}}]}

set -u

INPUT=$(cat 2>/dev/null || true)
if ! command -v jq >/dev/null 2>&1; then
  printf '{}\n'
  exit 0
fi

_script_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." 2>/dev/null && pwd) || _script_dir="$HOME/.gemini/config/plugins/workflow-suite/scripts"
workspace=$(printf '%s' "$INPUT" | jq -r '.workspacePaths[0] // empty' 2>/dev/null)

notes=""

# 1. Sweep orphaned dev-server processes (PPID == 1)
if [ -x "$_script_dir/reap-orphans.sh" ]; then
  reaped=$(bash "$_script_dir/reap-orphans.sh" --kill 2>/dev/null || true)
  if [ -n "$reaped" ]; then
    notes="$reaped"
  fi
fi

# 2. Prune expired .agents/work-active-* and .agents/automerge-active-* sentinels (>2h old)
if [ -n "$workspace" ] && [ -d "$workspace/.agents" ]; then
  now=$(date +%s)
  stale_cap=$((2 * 60 * 60))
  pruned=0
  for sentinel in "$workspace"/.agents/work-active* "$workspace"/.agents/automerge-active*; do
    [ -f "$sentinel" ] || continue
    case "$sentinel" in *.rewakes|*.capped|*.progress) continue ;; esac
    mtime=$(stat -f %m "$sentinel" 2>/dev/null || stat -c %Y "$sentinel" 2>/dev/null || echo "$now")
    age=$((now - mtime))
    if [ "$age" -gt "$stale_cap" ] 2>/dev/null; then
      rm -f "$sentinel" "$sentinel.rewakes" "$sentinel.capped" "$sentinel.progress" 2>/dev/null || true
      pruned=$((pruned + 1))
    fi
  done
  if [ "$pruned" -gt 0 ]; then
    notes="${notes:+$notes; }pruned $pruned expired .agents sentinel(s)"
  fi
fi

# 3. Re-anchor fresh / cleared sessions to pinned or active git worktree
wt_msg=""
if [ -n "$workspace" ] && [ -d "$workspace" ] && git -C "$workspace" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  common_dir=$(git -C "$workspace" rev-parse --git-common-dir 2>/dev/null || true)
  case "$common_dir" in
    /*) ;;
    "") ;;
    *) common_dir="$workspace/$common_dir" ;;
  esac
  main_root=""
  if [ -n "$common_dir" ] && [ -d "$common_dir/.." ]; then
    main_root=$(cd "$common_dir/.." 2>/dev/null && pwd -P || true)
  fi
  ws_top=$(git -C "$workspace" rev-parse --show-toplevel 2>/dev/null || true)
  if [ -n "$ws_top" ] && [ -d "$ws_top" ]; then
    ws_top=$(cd "$ws_top" 2>/dev/null && pwd -P || printf '%s' "$ws_top")
  fi

  pin_file=""
  if [ -n "$main_root" ] && [ -f "$main_root/.agents/active-worktree.json" ]; then
    pin_file="$main_root/.agents/active-worktree.json"
  elif [ -f "$workspace/.agents/active-worktree.json" ]; then
    pin_file="$workspace/.agents/active-worktree.json"
  fi

  if [ -n "$pin_file" ]; then
    pin_wt=$(jq -r '.worktree_path // empty' "$pin_file" 2>/dev/null || true)
    pin_note=$(jq -r '.note // empty' "$pin_file" 2>/dev/null || true)
    if [ -n "$pin_wt" ] && [ -d "$pin_wt" ] && git -C "$pin_wt" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      live_branch=$(git -C "$pin_wt" branch --show-current 2>/dev/null || true)
      [ -n "$live_branch" ] || live_branch="(detached HEAD)"
      live_head=$(git -C "$pin_wt" log -1 --format='%h %s' 2>/dev/null || printf 'unborn')
      dirty_count=$(git -C "$pin_wt" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
      wt_msg="ACTIVE WORKTREE PIN (from /work-clear): Work in ${pin_wt} on branch ${live_branch} (HEAD: ${live_head}; dirty: ${dirty_count} file(s))."
      if [ -n "$pin_note" ]; then
        wt_msg="${wt_msg} Handoff note: ${pin_note}."
      fi
      if [ -n "$main_root" ] && [ "$pin_wt" != "$main_root" ]; then
        wt_msg="${wt_msg} Run all file edits, git commands, and tests inside ${pin_wt} (not the main repo root ${main_root})."
      fi
      wt_msg="${wt_msg} Run /work-clear --reset when finished with this worktree."
    else
      rm -f "$pin_file" 2>/dev/null || true
      notes="${notes:+$notes; }cleared stale worktree pin (${pin_wt:-missing})"
    fi
  elif [ -n "$main_root" ] && [ -n "$ws_top" ]; then
    if [ "$ws_top" != "$main_root" ]; then
      ws_branch=$(git -C "$ws_top" branch --show-current 2>/dev/null || printf '(detached HEAD)')
      wt_msg="Git worktree context: workspace is linked worktree ${ws_top} on branch ${ws_branch} (main repo: ${main_root})."
    else
      linked_summary=$(git -C "$main_root" worktree list --porcelain 2>/dev/null | awk -v m="$main_root" '
        /^worktree / { wt = substr($0, 10); br = "(detached)" }
        /^branch /   { sub(/^branch refs\/heads\//, "", $0); br = $0 }
        /^$/         { if (wt != "" && wt != m) { out = (out ? out ", " : "") wt " (" br ")" }; wt = ""; br = "" }
        END          { if (wt != "" && wt != m) { out = (out ? out ", " : "") wt " (" br ")" }; print out }
      ')
      if [ -n "$linked_summary" ]; then
        main_branch=$(git -C "$main_root" branch --show-current 2>/dev/null || printf '(detached HEAD)')
        wt_msg="Git context: main workspace ${main_root} is on ${main_branch}; active worktree(s): ${linked_summary}. Confirm target worktree or pin with /work-clear before editing."
      fi
    fi
  fi
fi

full_msg=""
if [ -n "$notes" ]; then
  full_msg="workflow-suite SessionStart: $notes"
fi
if [ -n "$wt_msg" ]; then
  full_msg="${full_msg:+$full_msg\n}$wt_msg"
fi

if [ -n "$full_msg" ]; then
  jq -cn --arg msg "$(printf '%b' "$full_msg")" \
    '{injectSteps: [{systemMessage: {systemMessage: $msg}}]}'
else
  printf '{}\n'
fi

exit 0
