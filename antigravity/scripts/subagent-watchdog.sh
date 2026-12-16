#!/usr/bin/env bash
# subagent-watchdog.sh — Zero-LLM-turn background liveness watchdog for Antigravity subagents.
#
# Polls a running subagent's transcript.jsonl and .system_generated/tasks/*.log files on disk.
# While the subagent makes progress, the watchdog stays silent (0 LLM turns, 0 polling tool calls).
# When the subagent completes, the watchdog exits 0 cleanly.
# If the subagent hangs (e.g., Vitest/Jest watch mode, open handles, deadlocked test suite, or silent stall),
# the watchdog exits non-zero with a compact diagnostic snapshot so Antigravity's reactive wakeup
# immediately alerts the parent orchestrator.
#
# Usage:
#   subagent-watchdog.sh --subagent <conversation_id> [options]
#
# Exit codes:
#   0   SUBAGENT_COMPLETED (or SUBAGENT_ACTIVE in --once mode)
#   1   SUBAGENT_STALLED (no transcript/task-log progress for >= --stall-threshold seconds)
#   2   SUBAGENT_STUCK_WATCH_MODE (Vitest/Jest watch-mode prompt idle >= --watch-grace seconds)
#   3   SUBAGENT_TIMEOUT (elapsed runtime >= --max-runtime seconds)
#   4   SUBAGENT_MISSING (subagent directory never appeared / not found in --once mode)
#   64  Usage error

set -u

DEFAULT_BRAIN_DIR="${ANTIGRAVITY_APP_DATA_DIR:+$ANTIGRAVITY_APP_DATA_DIR/brain}"
BRAIN_DIR="${AGY_BRAIN_DIR:-${DEFAULT_BRAIN_DIR:-$HOME/.gemini/antigravity-cli/brain}}"
SUBAGENT_ID=""
PARENT_ID="${ANTIGRAVITY_CONVERSATION_ID:-${CONVERSATION_ID:-}}"
PARENT_TRANSCRIPT=""
WORKSPACE=""
INTERVAL=30
STALL_THRESHOLD=300
WATCH_GRACE=30
MAX_RUNTIME=1800
ONCE=0

usage() {
  cat <<'EOF'
usage: subagent-watchdog.sh --subagent <conversation_id> [options]

Options:
  --subagent ID            Required. Subagent conversationId to monitor.
  --parent-id ID           Parent conversationId (resolves parent transcript).
  --parent-transcript PATH Explicit path to parent transcript.jsonl.
  --brain-dir PATH         Override brain dir (default: $HOME/.gemini/antigravity-cli/brain).
  --workspace PATH         Workspace/repo path for filtering running test processes.
  --interval SEC           Poll interval in seconds (default: 30).
  --stall-threshold SEC    Idle seconds before SUBAGENT_STALLED (default: 300).
  --watch-grace SEC        Idle seconds on watch-mode prompt before SUBAGENT_STUCK_WATCH_MODE (default: 30).
  --max-runtime SEC        Hard runtime ceiling before SUBAGENT_TIMEOUT (default: 1800).
  --once                   Run a single synchronous check and exit immediately.
EOF
}

need_arg() {
  if [ "$1" -lt 2 ]; then
    printf 'error: option %s requires a value\n' "$2" >&2
    usage >&2
    exit 64
  fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    --subagent)          need_arg "$#" "$1"; SUBAGENT_ID="$2"; shift 2 ;;
    --parent-id)         need_arg "$#" "$1"; PARENT_ID="$2"; shift 2 ;;
    --parent-transcript) need_arg "$#" "$1"; PARENT_TRANSCRIPT="$2"; shift 2 ;;
    --brain-dir)         need_arg "$#" "$1"; BRAIN_DIR="$2"; shift 2 ;;
    --workspace)         need_arg "$#" "$1"; WORKSPACE="$2"; shift 2 ;;
    --interval)          need_arg "$#" "$1"; INTERVAL="$2"; shift 2 ;;
    --stall-threshold)   need_arg "$#" "$1"; STALL_THRESHOLD="$2"; shift 2 ;;
    --watch-grace)       need_arg "$#" "$1"; WATCH_GRACE="$2"; shift 2 ;;
    --max-runtime)       need_arg "$#" "$1"; MAX_RUNTIME="$2"; shift 2 ;;
    --once)              ONCE=1; shift ;;
    -h|--help)           usage; exit 0 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; usage >&2; exit 64 ;;
  esac
done

if [ -z "$SUBAGENT_ID" ]; then
  printf 'error: --subagent <conversation_id> is required\n' >&2
  usage >&2
  exit 64
fi

case "$SUBAGENT_ID" in
  */*|*..*)
    printf 'error: invalid --subagent id: %s\n' "$SUBAGENT_ID" >&2
    exit 64
    ;;
esac

if [ -n "$PARENT_ID" ]; then
  case "$PARENT_ID" in
    */*|*..*)
      printf 'error: invalid --parent-id: %s\n' "$PARENT_ID" >&2
      exit 64
      ;;
  esac
fi

for num_var in INTERVAL STALL_THRESHOLD WATCH_GRACE MAX_RUNTIME; do
  val="${!num_var}"
  case "$val" in
    ''|*[!0-9]*)
      printf 'error: %s must be a non-negative integer (got %s)\n' "$num_var" "$val" >&2
      exit 64
      ;;
  esac
done
[ "$INTERVAL" -ge 1 ] || INTERVAL=1

# Resolve parent transcript if --parent-id was given or auto-discover recent parent transcript
if [ -z "$PARENT_TRANSCRIPT" ] && [ -n "$PARENT_ID" ]; then
  PARENT_TRANSCRIPT="$BRAIN_DIR/$PARENT_ID/.system_generated/logs/transcript.jsonl"
fi

discover_parent_transcript() {
  [ -z "$PARENT_TRANSCRIPT" ] || return 0
  [ -d "$BRAIN_DIR" ] || return 0
  local candidate
  while IFS= read -r candidate; do
    [ -r "$candidate" ] || continue
    case "$candidate" in
      *"/$SUBAGENT_ID/"*) continue ;;
    esac
    if grep -qF -- "$SUBAGENT_ID" "$candidate" 2>/dev/null; then
      PARENT_TRANSCRIPT="$candidate"
      return 0
    fi
  done <<EOF
$(find "$BRAIN_DIR" -maxdepth 4 -name 'transcript.jsonl' -mtime -2 2>/dev/null)
EOF
}

SUB_DIR="$BRAIN_DIR/$SUBAGENT_ID"
SUB_TRANSCRIPT="$SUB_DIR/.system_generated/logs/transcript.jsonl"
SUB_TASKS_DIR="$SUB_DIR/.system_generated/tasks"

file_mtime_size() {
  local f="$1"
  stat -c '%Y:%s' "$f" 2>/dev/null || stat -f '%m:%z' "$f" 2>/dev/null || printf '0:0'
}

file_mtime() {
  local f="$1"
  stat -c '%Y' "$f" 2>/dev/null || stat -f '%m' "$f" 2>/dev/null || printf '0'
}

strip_ansi() {
  perl -pe 's/\e\[[0-9;?]*[ -\/]*[@-~]//g; s/\r//g' 2>/dev/null || cat
}

parent_reports_done() {
  discover_parent_transcript
  [ -n "$PARENT_TRANSCRIPT" ] && [ -r "$PARENT_TRANSCRIPT" ] || return 1
  if grep -qF "sender=$SUBAGENT_ID " "$PARENT_TRANSCRIPT" 2>/dev/null; then
    return 0
  fi
  if awk -v id="$SUBAGENT_ID" '
    index($0, "Successfully killed") && index($0, id) { found=1; exit }
    kill_window > 0 {
      if (index($0, "Successfully killed")) { found=1; exit }
      kill_window--
    }
    index($0, id) && index($0, "manage_subagents") && tolower($0) ~ /"kill"|kill_all/ { kill_window=2 }
    END { exit (found ? 0 : 1) }
  ' "$PARENT_TRANSCRIPT" 2>/dev/null; then
    return 0
  fi
  return 1
}

# Collect fingerprint across subagent transcript and task logs; sets LAST_FP, LAST_LATEST_MTIME, and LAST_LATEST_LOG
LAST_FP=""
LAST_LATEST_MTIME=0
LAST_LATEST_LOG=""
collect_activity() {
  local fp="" m ms f
  LAST_FP=""
  LAST_LATEST_MTIME=0
  LAST_LATEST_LOG=""
  local latest_log_mtime=0

  if [ -f "$SUB_TRANSCRIPT" ]; then
    ms=$(file_mtime_size "$SUB_TRANSCRIPT")
    m="${ms%%:*}"
    fp="transcript=$ms"
    [ "$m" -gt "$LAST_LATEST_MTIME" ] 2>/dev/null && LAST_LATEST_MTIME="$m"
  fi

  if [ -d "$SUB_TASKS_DIR" ]; then
    for f in "$SUB_TASKS_DIR"/*.log; do
      [ -f "$f" ] || continue
      ms=$(file_mtime_size "$f")
      m="${ms%%:*}"
      fp="${fp}|$(basename "$f")=$ms"
      [ "$m" -gt "$LAST_LATEST_MTIME" ] 2>/dev/null && LAST_LATEST_MTIME="$m"
      if [ "$m" -ge "$latest_log_mtime" ] 2>/dev/null; then
        latest_log_mtime="$m"
        LAST_LATEST_LOG="$f"
      fi
    done
  fi

  LAST_FP="$fp"
}

# Returns 0 if the latest task log tail matches a known interactive watch-mode prompt
WATCH_PROMPT_REGEX='(Waiting for file changes|press h to show help|press a to run all tests|Press a to run all tests|Press q to quit|Watch Usage)'
detect_watch_mode_log() {
  local log_file="$1"
  [ -n "$log_file" ] && [ -r "$log_file" ] || return 1
  local tail_clean
  tail_clean=$(tail -n 30 "$log_file" 2>/dev/null | strip_ansi)
  if printf '%s\n' "$tail_clean" | grep -Eq "$WATCH_PROMPT_REGEX"; then
    return 0
  fi
  return 1
}

print_diagnostics() {
  local status_code="$1" idle_sec="$2" elapsed_sec="$3"
  printf '%s subagent=%s idle=%ss elapsed=%ss\n' "$status_code" "$SUBAGENT_ID" "$idle_sec" "$elapsed_sec"
  if [ -r "$SUB_TRANSCRIPT" ]; then
    printf '  Last transcript entries (%s):\n' "$SUB_TRANSCRIPT"
    tail -n 5 "$SUB_TRANSCRIPT" 2>/dev/null | cut -c1-200 | sed 's/^/    /'
  else
    printf '  Subagent transcript not found: %s\n' "$SUB_TRANSCRIPT"
  fi
  if [ -n "$LAST_LATEST_LOG" ] && [ -r "$LAST_LATEST_LOG" ]; then
    printf '  Latest task log tail (%s):\n' "$LAST_LATEST_LOG"
    tail -n 15 "$LAST_LATEST_LOG" 2>/dev/null | strip_ansi | cut -c1-200 | sed 's/^/    /'
  fi
  local test_procs
  if [ -n "$WORKSPACE" ]; then
    test_procs=$(ps -Ao pid=,etime=,command= 2>/dev/null | grep -E '(vitest|jest|playwright|pytest|cargo test|go test|swift test)' | grep -F -- "$WORKSPACE" | grep -v 'subagent-watchdog' | grep -v 'grep -E' | head -n 8 || true)
  else
    test_procs=$(ps -Ao pid=,etime=,command= 2>/dev/null | grep -E '(vitest|jest|playwright|pytest|cargo test|go test|swift test)' | grep -v 'subagent-watchdog' | grep -v 'grep -E' | head -n 8 || true)
  fi
  if [ -n "$test_procs" ]; then
    printf '  Matching test processes:\n'
    printf '%s\n' "$test_procs" | cut -c1-200 | sed 's/^/    /'
  fi
  if [ "$status_code" = "SUBAGENT_STUCK_WATCH_MODE" ]; then
    printf '  Hint: Test runner entered interactive watch mode (e.g. Vitest/Jest without CI=true or `vitest run`).\n'
  fi
  printf '  Action: Kill subagent %s via manage_subagents(Action: "kill", ConversationIds: ["%s"]), sweep orphans, and retry/escalate with this root cause.\n' "$SUBAGENT_ID" "$SUBAGENT_ID"
}

# --- One-shot synchronous mode (--once) ---
if [ "$ONCE" -eq 1 ]; then
  if parent_reports_done; then
    printf 'SUBAGENT_COMPLETED subagent=%s\n' "$SUBAGENT_ID"
    exit 0
  fi
  if [ ! -d "$SUB_DIR" ]; then
    printf 'SUBAGENT_MISSING subagent=%s path=%s\n' "$SUBAGENT_ID" "$SUB_DIR"
    exit 4
  fi
  now=$(date +%s)
  collect_activity
  if [ "$LAST_LATEST_MTIME" -le 0 ] 2>/dev/null; then
    dir_mtime=$(file_mtime "$SUB_DIR")
    LAST_LATEST_MTIME="$dir_mtime"
  fi
  idle_sec=$((now - LAST_LATEST_MTIME))
  [ "$idle_sec" -ge 0 ] || idle_sec=0
  if [ -n "$LAST_LATEST_LOG" ] && detect_watch_mode_log "$LAST_LATEST_LOG"; then
    log_mtime=$(file_mtime "$LAST_LATEST_LOG")
    log_idle=$((now - log_mtime))
    [ "$log_idle" -ge 0 ] || log_idle=0
    if [ "$idle_sec" -ge "$WATCH_GRACE" ] && [ "$log_idle" -ge "$WATCH_GRACE" ]; then
      print_diagnostics "SUBAGENT_STUCK_WATCH_MODE" "$log_idle" "$idle_sec"
      exit 2
    fi
  fi
  if [ "$idle_sec" -ge "$STALL_THRESHOLD" ]; then
    print_diagnostics "SUBAGENT_STALLED" "$idle_sec" "$idle_sec"
    exit 1
  fi
  printf 'SUBAGENT_ACTIVE subagent=%s idle=%ss\n' "$SUBAGENT_ID" "$idle_sec"
  exit 0
fi

# --- Background polling loop ---
SLEEP_PID=""
cleanup_watchdog() {
  if [ -n "$SLEEP_PID" ]; then
    kill -TERM "$SLEEP_PID" 2>/dev/null || true
    wait "$SLEEP_PID" 2>/dev/null || true
  fi
  exit 0
}
trap cleanup_watchdog TERM INT HUP

start_epoch=$(date +%s)
collect_activity
last_fp="$LAST_FP"
if [ "$LAST_LATEST_MTIME" -gt 0 ] 2>/dev/null; then
  last_activity_epoch="$LAST_LATEST_MTIME"
else
  last_activity_epoch="$start_epoch"
fi
watch_first_seen=0

while true; do
  if parent_reports_done; then
    printf 'SUBAGENT_COMPLETED subagent=%s elapsed=%ss\n' "$SUBAGENT_ID" "$(( $(date +%s) - start_epoch ))"
    exit 0
  fi

  now=$(date +%s)
  collect_activity
  cur_fp="$LAST_FP"

  if [ -n "$cur_fp" ] && [ "$cur_fp" != "$last_fp" ]; then
    last_fp="$cur_fp"
    last_activity_epoch="$now"
    watch_first_seen=0
  fi

  idle_sec=$((now - last_activity_epoch))
  [ "$idle_sec" -ge 0 ] || idle_sec=0
  elapsed=$((now - start_epoch))
  [ "$elapsed" -ge 0 ] || elapsed=0

  # Fast-detect interactive watch-mode hangs (Vitest / Jest) when overall activity is also idle
  if [ -n "$LAST_LATEST_LOG" ] && detect_watch_mode_log "$LAST_LATEST_LOG"; then
    log_mtime=$(file_mtime "$LAST_LATEST_LOG")
    log_idle=$((now - log_mtime))
    [ "$log_idle" -ge 0 ] || log_idle=0
    if [ "$watch_first_seen" -eq 0 ]; then
      watch_first_seen="$now"
    fi
    watch_seen_age=$((now - watch_first_seen))
    if [ "$idle_sec" -ge "$WATCH_GRACE" ] && { [ "$log_idle" -ge "$WATCH_GRACE" ] || [ "$watch_seen_age" -ge "$WATCH_GRACE" ]; }; then
      print_diagnostics "SUBAGENT_STUCK_WATCH_MODE" "$log_idle" "$elapsed"
      exit 2
    fi
  else
    watch_first_seen=0
  fi

  # General stall detection
  if [ "$idle_sec" -ge "$STALL_THRESHOLD" ]; then
    if [ ! -d "$SUB_DIR" ]; then
      printf 'SUBAGENT_MISSING subagent=%s idle=%ss elapsed=%ss path=%s\n' "$SUBAGENT_ID" "$idle_sec" "$elapsed" "$SUB_DIR"
      exit 4
    fi
    print_diagnostics "SUBAGENT_STALLED" "$idle_sec" "$elapsed"
    exit 1
  fi

  # Hard max-runtime ceiling
  if [ "$elapsed" -ge "$MAX_RUNTIME" ]; then
    print_diagnostics "SUBAGENT_TIMEOUT" "$idle_sec" "$elapsed"
    exit 3
  fi

  sleep "$INTERVAL" &
  SLEEP_PID=$!
  wait "$SLEEP_PID" 2>/dev/null || true
  SLEEP_PID=""
done
