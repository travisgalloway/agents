#!/usr/bin/env bash
# stop-guard.sh — Antigravity Stop hook for workflow-suite.
#
# Ports the bounded-wait continuation guard from claude/hooks/automerge-rewake.sh and the
# session/orphan teardown from claude/hooks/session-cleanup.sh to Antigravity's Stop contract.
#
# Input (stdin JSON):
#   {
#     "executionNum": 1,
#     "terminationReason": "model_stop",
#     "error": "",
#     "fullyIdle": true,
#     "conversationId": "...",
#     "workspacePaths": ["..."],
#     "transcriptPath": "...",
#     "artifactDirectoryPath": "...",
#     "modelName": "..."
#   }
#
# Output (stdout JSON):
#   {"decision": "allow"}
#   or
#   {"decision": "continue", "reason": "..."}

set -u

INPUT=$(cat 2>/dev/null || true)
if ! command -v jq >/dev/null 2>&1; then
  printf '{"decision":"allow"}\n'
  exit 0
fi

fully_idle=$(printf '%s' "$INPUT" | jq -r 'if has("fullyIdle") then (.fullyIdle | tostring) else "true" end' 2>/dev/null)
term_reason=$(printf '%s' "$INPUT" | jq -r '.terminationReason // "model_stop"' 2>/dev/null)
session=$(printf '%s' "$INPUT" | jq -r '.conversationId // empty' 2>/dev/null)
workspace=$(printf '%s' "$INPUT" | jq -r '.workspacePaths[0] // empty' 2>/dev/null)

# 1. If background tasks or subagents are still running (fullyIdle == false), allow the stop!
# Antigravity's reactive wakeup will automatically resume the turn when the background task
# or subagent finishes.
if [ "$fully_idle" = "false" ]; then
  printf '{"decision":"allow"}\n'
  exit 0
fi

# Do not force-continue on hard system errors or max_steps_exceeded
if [ "$term_reason" = "error" ] || [ "$term_reason" = "max_steps_exceeded" ]; then
  printf '{"decision":"allow"}\n'
  exit 0
fi

_script_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." 2>/dev/null && pwd) || _script_dir="$HOME/.gemini/config/plugins/workflow-suite/scripts"
repo_root=""
if [ -n "$workspace" ]; then
  repo_root=$(git -C "$workspace" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$workspace")
fi

: "${REWAKE_NUDGE_INTERVAL:=$((10 * 60))}"
: "${AUTOMERGE_CAP:=$((2 * 60 * 60))}"
: "${WORK_CAP:=$((2 * 60 * 60))}"

now=$(date +%s)

drop_sentinel() {
  local s="$1"
  rm -f "$s" "$s.rewakes" "$s.capped" "$s.progress" 2>/dev/null || true
}

# 2. Check active /automerge and /work sentinels in $repo_root/.agents/ when fullyIdle == true
if [ -n "$repo_root" ] && [ -d "$repo_root/.agents" ]; then
  # 2a. Check .agents/automerge-active* sentinels
  for sentinel in "$repo_root"/.agents/automerge-active "$repo_root"/.agents/automerge-active-*; do
    [ -f "$sentinel" ] || continue
    case "$sentinel" in *.rewakes|*.capped|*.progress) continue ;; esac

    owner_session=$(jq -r '.session // empty' "$sentinel" 2>/dev/null)
    if [ -n "$owner_session" ] && [ -n "$session" ] && [ "$owner_session" != "$session" ]; then
      continue
    fi

    mtime=$(stat -f %m "$sentinel" 2>/dev/null || stat -c %Y "$sentinel" 2>/dev/null || echo "$now")
    age=$((now - mtime))
    if [ "$age" -gt "$AUTOMERGE_CAP" ] 2>/dev/null; then
      drop_sentinel "$sentinel"
      continue
    fi

    pr=$(jq -r '.pr // empty' "$sentinel" 2>/dev/null)
    if [ -n "$pr" ] && command -v gh >/dev/null 2>&1; then
      pr_state=$(gh pr view "$pr" --json state -q '.state' 2>/dev/null || true)
      if [ "$pr_state" = "MERGED" ] || [ "$pr_state" = "CLOSED" ]; then
        drop_sentinel "$sentinel"
        continue
      fi
      if [ "$pr_state" = "OPEN" ]; then
        last_nudge=0
        [ -f "$sentinel.rewakes" ] && last_nudge=$(cat "$sentinel.rewakes" 2>/dev/null || echo 0)
        case "$last_nudge" in ''|*[!0-9]*) last_nudge=0 ;; esac
        if [ $((now - last_nudge)) -ge "$REWAKE_NUDGE_INTERVAL" ]; then
          printf '%s\n' "$now" > "$sentinel.rewakes" 2>/dev/null || true
          jq -cn --arg pr "$pr" '{
            decision: "continue",
            reason: ("/automerge Stop guard: PR #" + $pr + " is still OPEN and fullyIdle=true (no background waiter is running). Resume the /automerge check cycle or remove .agents/automerge-active-" + $pr + " if stopping on a blocker.")
          }'
          exit 0
        fi
      fi
    fi
  done

  # 2b. Check .agents/work-active* sentinels
  for sentinel in "$repo_root"/.agents/work-active "$repo_root"/.agents/work-active-*; do
    [ -f "$sentinel" ] || continue
    case "$sentinel" in *.rewakes|*.capped|*.progress|*.epoch) continue ;; esac

    owner_session=$(jq -r '.session // empty' "$sentinel" 2>/dev/null)
    if [ -n "$owner_session" ] && [ -n "$session" ] && [ "$owner_session" != "$session" ]; then
      continue
    fi

    mtime=$(stat -f %m "$sentinel" 2>/dev/null || stat -c %Y "$sentinel" 2>/dev/null || echo "$now")
    age=$((now - mtime))
    if [ "$age" -gt "$WORK_CAP" ] 2>/dev/null; then
      drop_sentinel "$sentinel"
      continue
    fi

    issue=$(jq -r '.issue // empty' "$sentinel" 2>/dev/null)
    if [ -z "$issue" ]; then
      case "$(basename "$sentinel")" in
        work-active-*) issue="${sentinel##*work-active-}" ;;
      esac
    fi
    stage=$(jq -r '.stage // empty' "$sentinel" 2>/dev/null)
    [ -n "$stage" ] || stage="work"
    if [ -n "$issue" ]; then
      last_nudge=0
      [ -f "$sentinel.rewakes" ] && last_nudge=$(cat "$sentinel.rewakes" 2>/dev/null || echo 0)
      case "$last_nudge" in ''|*[!0-9]*) last_nudge=0 ;; esac
      if [ $((now - last_nudge)) -ge "$REWAKE_NUDGE_INTERVAL" ]; then
        printf '%s\n' "$now" > "$sentinel.rewakes" 2>/dev/null || true
        jq -cn --arg issue "$issue" --arg stage "$stage" '{
          decision: "continue",
          reason: ("/work Stop guard: Issue #" + $issue + " is still marked active in stage \"" + $stage + "\" and fullyIdle=true (no subagent or background task is running). Advance to the next stage, or remove .agents/work-active-" + $issue + " if the run is complete or blocked.")
        }'
        exit 0
      fi
    fi
  done

  # 2c. Check .agents/swarm-active* sentinels
  for sentinel in "$repo_root"/.agents/swarm-active "$repo_root"/.agents/swarm-active-*; do
    [ -f "$sentinel" ] || continue
    case "$sentinel" in *.rewakes|*.capped|*.progress|*.epoch) continue ;; esac

    owner_session=$(jq -r '.session // empty' "$sentinel" 2>/dev/null)
    if [ -n "$owner_session" ] && [ -n "$session" ] && [ "$owner_session" != "$session" ]; then
      continue
    fi

    mtime=$(stat -f %m "$sentinel" 2>/dev/null || stat -c %Y "$sentinel" 2>/dev/null || echo "$now")
    age=$((now - mtime))
    if [ "$age" -gt "$WORK_CAP" ] 2>/dev/null; then
      drop_sentinel "$sentinel"
      continue
    fi

    last_nudge=0
    [ -f "$sentinel.rewakes" ] && last_nudge=$(cat "$sentinel.rewakes" 2>/dev/null || echo 0)
    case "$last_nudge" in ''|*[!0-9]*) last_nudge=0 ;; esac
    if [ $((now - last_nudge)) -ge "$REWAKE_NUDGE_INTERVAL" ]; then
      printf '%s\n' "$now" > "$sentinel.rewakes" 2>/dev/null || true
      jq -cn '{
        decision: "continue",
        reason: "Swarm Stop guard: .agents/swarm-active is still present and fullyIdle=true (neither swarm_wait nor any swarm worker is active). Read the board / advance waiting workers, park via swarm_wait, or post [done] and remove .agents/swarm-active if the swarm has finished."
      }'
      exit 0
    fi
  done
fi

# 3. Clean stop path: sweep any orphaned dev-server processes and prune stale git worktrees
if [ -x "$_script_dir/reap-orphans.sh" ]; then
  bash "$_script_dir/reap-orphans.sh" --kill >/dev/null 2>&1 || true
fi

if [ -n "$repo_root" ]; then
  git -C "$repo_root" worktree prune >/dev/null 2>&1 || true
fi

printf '{"decision":"allow"}\n'
exit 0
