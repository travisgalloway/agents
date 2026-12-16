#!/usr/bin/env bash
# pre-manage-polling.sh — Antigravity PreToolUse hook for matcher "manage_task|manage_subagents|schedule|invoke_subagent".
#
# Prevents tight polling/respawn loops where the agent:
#   1. Calls schedule(DurationSeconds: 10, Prompt: "noop") or stage watchdog timers
#   2. Prematurely calls manage_subagents(Action: "kill") on the turn immediately after
#      invoke_subagent before the subagent has sent any completion message
#   3. Repeatedly calls invoke_subagent while the just-spawned sequential subagent is still running
#   4. Repeatedly calls manage_task(Action: "status" | "list") or manage_subagents(Action: "list")
# instead of ending its turn with zero tool calls for Antigravity's reactive wakeup.

set -u

INPUT=$(cat 2>/dev/null || true)
if ! command -v jq >/dev/null 2>&1; then
  printf '{"decision":"allow"}\n'
  exit 0
fi

tool_name=$(printf '%s' "$INPUT" | jq -r '.toolCall.name // .tool_name // empty' 2>/dev/null)
transcript=$(printf '%s' "$INPUT" | jq -r '.transcriptPath // empty' 2>/dev/null)
workspace=$(printf '%s' "$INPUT" | jq -r '.workspacePaths[0] // empty' 2>/dev/null)

# Expand leading ~ in transcriptPath if present
case "$transcript" in
  "~/"*) transcript="$HOME/${transcript#\~/}" ;;
esac

# Exempt dedicated native Agent Swarm `swarm_monitor` workers, whose SKILL.md protocol requires
# `schedule(CronExpression: "*/3 * * * *", IsDaemon: true)` and `manage_task(Action: "list")`
# on wakeup to verify its stall-detection cron is still alive.
if [ -n "$transcript" ] && [ -r "$transcript" ]; then
  if grep -qE '(swarm_monitor|\[monitor\][[:space:]]+tick:)' "$transcript" 2>/dev/null; then
    printf '{"decision":"allow"}\n'
    exit 0
  fi
fi

# 0. Guard `invoke_subagent` against duplicate spawns when a sequential subagent was just spawned
#    and is still running (e.g. right after a premature kill was blocked). Isolated `branch` and
#    `share` worktree subagents are parallel-safe and allowed.
if [ "$tool_name" = "invoke_subagent" ]; then
  ws_mode=$(printf '%s' "$INPUT" | jq -r '.toolCall.args.Workspace // .parameters.Workspace // .tool_input.Workspace // "inherit"' 2>/dev/null)
  ws_mode=$(printf '%s' "$ws_mode" | sed -e 's/^"//' -e 's/"$//')
  if [ "$ws_mode" != "branch" ] && [ "$ws_mode" != "share" ] && [ -n "$transcript" ] && [ -r "$transcript" ]; then
    last_cid=$(tail -n 10 "$transcript" 2>/dev/null | sed -n 's/.*\\"conversationId\\":[[:space:]]*\\"\([0-9a-fA-F-]\{36\}\)\\".*/\1/p' | tail -n 1)
    if [ -n "$last_cid" ]; then
      # Check if $last_cid was neither killed, returned a message, nor flagged stalled by watchdog since it was created
      after_lines=$(awk -v id="$last_cid" 'found { print } index($0, id) { found=1 }' "$transcript" 2>/dev/null || true)
      last_cid_re=$(printf '%s' "$last_cid" | sed 's/[][\\.^$*+?(){}|]/\\&/g')
      if ! printf '%s\n' "$after_lines" | grep -qE "(sender=${last_cid_re} |Successfully killed|SUBAGENT_(STALLED|STUCK_WATCH_MODE|TIMEOUT)[[:space:]]+subagent=${last_cid_re}([^A-Za-z0-9_-]|$))" 2>/dev/null; then
        jq -cn --arg id "$last_cid" '{
          decision: "deny",
          reason: ("Subagent " + $id + " is ALREADY running in the background and has not finished yet. Do NOT call invoke_subagent or any other tool right now! Output ONLY a 1-sentence status message with ZERO tool calls to end your turn and wait for subagent " + $id + " to complete.")
        }'
        exit 0
      fi
    fi
  fi
  printf '{"decision":"allow"}\n'
  exit 0
fi

# 1. Guard `schedule` tool calls against polling timers ("10s: noop", watchdog timers, subagent waits)
if [ "$tool_name" = "schedule" ]; then
  cron_expr=$(printf '%s' "$INPUT" | jq -r '.toolCall.args.CronExpression // .parameters.CronExpression // .tool_input.CronExpression // empty' 2>/dev/null)
  duration=$(printf '%s' "$INPUT" | jq -r '.toolCall.args.DurationSeconds // .parameters.DurationSeconds // .tool_input.DurationSeconds // empty' 2>/dev/null)
  prompt=$(printf '%s' "$INPUT" | jq -r '.toolCall.args.Prompt // .parameters.Prompt // .tool_input.Prompt // empty' 2>/dev/null)
  timer_cond=$(printf '%s' "$INPUT" | jq -r '.toolCall.args.TimerCondition // .parameters.TimerCondition // .tool_input.TimerCondition // empty' 2>/dev/null)

  prompt_clean=$(printf '%s' "$prompt" | sed -e 's/^"//' -e 's/"$//' | tr '[:upper:]' '[:lower:]')
  timer_cond_clean=$(printf '%s' "$timer_cond" | sed -e 's/^"//' -e 's/"$//')
  duration_clean=$(printf '%s' "$duration" | sed -e 's/^"//' -e 's/"$//')
  case "$duration_clean" in ''|*[!0-9]*) duration_num=0 ;; *) duration_num="$duration_clean" ;; esac

  if [ -z "$cron_expr" ]; then
    deny_schedule=0

    # 1a. Polling / noop / watchdog prompt keywords
    if [ -z "$prompt_clean" ] || printf '%s\n' "$prompt_clean" | grep -Eq '(^|[[:space:]"'\''])(noop|no-op|poll|polling|wait|waiting|check|watchdog|expired|remediator|subagent|stage|status|sleep|ping|continue|timer|idle)([[:space:]"'\''.,!?:;]|$)'; then
      deny_schedule=1
    fi

    # 1b. Subagent TimerCondition watchdogs (cause extra background-task turns that trigger 10s: noop cascades)
    if [ -n "$timer_cond_clean" ] && [ "$timer_cond_clean" != "never" ]; then
      deny_schedule=1
    fi

    # 1c. Short one-shot timers (< 300s)
    if [ "$duration_num" -gt 0 ] && [ "$duration_num" -lt 300 ] 2>/dev/null; then
      deny_schedule=1
    fi

    # 1d. Active /work, /backlog, /automerge, or Agent Swarm sentinels in the workspace
    if [ "$deny_schedule" -eq 0 ] && [ -n "$workspace" ]; then
      repo_root=$(git -C "$workspace" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$workspace")
      if [ -d "$repo_root/.agents" ]; then
        for s in "$repo_root"/.agents/work-active* "$repo_root"/.agents/automerge-active* "$repo_root"/.agents/swarm-active*; do
          if [ -f "$s" ]; then
            deny_schedule=1
            break
          fi
        done
      fi
    fi

    # 1e. Recent subagent dispatch or schedule call in the conversation transcript
    if [ "$deny_schedule" -eq 0 ] && [ -n "$transcript" ] && [ -r "$transcript" ]; then
      recent_sched=$(tail -n 15 "$transcript" 2>/dev/null | grep -cE '"name"[[:space:]]*:[[:space:]]*"(schedule|invoke_subagent)"' || true)
      if [ "${recent_sched:-0}" -ge 1 ] 2>/dev/null; then
        deny_schedule=1
      fi
    fi

    if [ "$deny_schedule" -eq 1 ]; then
      jq -cn '{
        decision: "deny",
        reason: "Blocked schedule() timer call. NEVER call schedule() to wait for, poll, or watchdog a subagent or background task (such as \"10s: noop\" or stage timers). Do NOT call any more tools on this turn: output a brief status message with ZERO tool calls to end your turn immediately — Antigravity automatically wakes you when the subagent or background task completes."
      }'
      exit 0
    fi
  fi

  printf '{"decision":"allow"}\n'
  exit 0
fi

# 2. Guard `manage_task` and `manage_subagents`
action=$(printf '%s' "$INPUT" | jq -r '.toolCall.args.Action // .parameters.Action // .tool_input.Action // empty' 2>/dev/null)
action=$(printf '%s' "$action" | sed -e 's/^"//' -e 's/"$//')

# 2a. Block premature `manage_subagents(Action: "kill")` right after `invoke_subagent` when the
#     subagent has NOT sent a completion message yet!
if [ "$tool_name" = "manage_subagents" ] && { [ "$action" = "kill" ] || [ "$action" = "kill_all" ]; }; then
  if [ -n "$transcript" ] && [ -r "$transcript" ]; then
    conv_ids=$(printf '%s' "$INPUT" | jq -r '
      (.toolCall.args.ConversationIds // .parameters.ConversationIds // .tool_input.ConversationIds // empty)
      | if type == "string" then (fromjson? // [.]) elif type == "array" then . else [] end
      | .[]
    ' 2>/dev/null || true)

    for cid in $conv_ids; do
      cid=$(printf '%s' "$cid" | sed -e 's/^"//' -e 's/"$//')
      [ -n "$cid" ] || continue
      # If this subagent has NOT sent any message back to the parent transcript yet:
      if ! grep -qF "sender=$cid " "$transcript" 2>/dev/null; then
        # Allow immediate kill if subagent-watchdog.sh already flagged this subagent as stalled/stuck/timed out
        cid_re=$(printf '%s' "$cid" | sed 's/[][\\.^$*+?(){}|]/\\&/g')
        if grep -qE "SUBAGENT_(STALLED|STUCK_WATCH_MODE|TIMEOUT)[[:space:]]+subagent=$cid_re([^A-Za-z0-9_-]|$)" "$transcript" 2>/dev/null; then
          continue
        fi
        # Check if it was spawned recently (in the last 10 transcript steps or < 600s old)
        recently_spawned=0
        if tail -n 10 "$transcript" 2>/dev/null | grep -qF "$cid"; then
          recently_spawned=1
        fi
        sub_dir="$HOME/.gemini/antigravity-cli/brain/$cid"
        if [ "$recently_spawned" -eq 0 ] && [ -d "$sub_dir" ]; then
          now=$(date +%s)
          mtime=$(stat -f %m "$sub_dir" 2>/dev/null || stat -c %Y "$sub_dir" 2>/dev/null || echo "$now")
          if [ $((now - mtime)) -lt 600 ] 2>/dev/null; then
            recently_spawned=1
          fi
        fi
        if [ "$recently_spawned" -eq 1 ]; then
          jq -cn --arg id "$cid" '{
            decision: "deny",
            reason: ("Blocked premature manage_subagents(Action: \"kill\") for in-flight subagent " + $id + ". Subagent " + $id + " was just spawned and is STILL RUNNING (it has not sent its completion message yet). Do NOT kill it and do NOT call any tools right now! Output ONLY a 1-sentence status message with ZERO tool calls to end your turn and wait for subagent " + $id + " to finish.")
          }'
          exit 0
        fi
      fi
    done
  fi

  printf '{"decision":"allow"}\n'
  exit 0
fi

# Always allow send_input and task kill
case "$action" in
  kill|kill_all|send_input)
    printf '{"decision":"allow"}\n'
    exit 0
    ;;
esac

# 2b. Guard `manage_task` and `manage_subagents` against status/list polling during active workflows or loops
if [ -n "$workspace" ]; then
  repo_root=$(git -C "$workspace" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$workspace")
  if [ -d "$repo_root/.agents" ]; then
    for s in "$repo_root"/.agents/work-active* "$repo_root"/.agents/automerge-active* "$repo_root"/.agents/swarm-active*; do
      if [ -f "$s" ]; then
        jq -cn --arg tool "$tool_name" --arg act "$action" '{
          decision: "deny",
          reason: ("Blocked polling call to " + $tool + "(Action: \"" + $act + "\") while a /work, /backlog, /automerge, or Swarm run is active. Never poll in-flight background tasks or subagents. Stop calling tools to end your turn immediately (or call swarm_wait in a swarm) — Antigravity automatically resumes your turn when work completes.")
        }'
        exit 0
      fi
    done
  fi
fi

if [ -n "$transcript" ] && [ -r "$transcript" ]; then
  recent_polls=$(tail -n 6 "$transcript" 2>/dev/null | grep -cE '"name"[[:space:]]*:[[:space:]]*"(manage_task|manage_subagents)".*"Action"[[:space:]]*:[[:space:]]*"\\?(status|list)\\?"' || true)
  if [ "${recent_polls:-0}" -ge 1 ] 2>/dev/null; then
    jq -cn --arg tool "$tool_name" --arg act "$action" '{
      decision: "deny",
      reason: ("Blocked repeated polling call to " + $tool + "(Action: \"" + $act + "\"). Never poll in-flight background tasks or subagents in a loop. Stop calling tools to end your turn immediately — Antigravity automatically resumes your turn when the background task or subagent completes.")
    }'
    exit 0
  fi
fi

printf '{"decision":"allow"}\n'
exit 0
