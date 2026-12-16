#!/usr/bin/env bash
# subagent-watchdog.sh — Unit and behavioral tests for antigravity/scripts/subagent-watchdog.sh.
set -u
cd "$(dirname "$0")" || exit 1
. ./lib.sh

AGY_ROOT=$(cd .. && pwd)
WATCHDOG="$AGY_ROOT/scripts/subagent-watchdog.sh"

# Ensure hermetic test runs when invoked inside an Antigravity session
unset ANTIGRAVITY_CONVERSATION_ID CONVERSATION_ID ANTIGRAVITY_APP_DATA_DIR AGY_BRAIN_DIR

TMP=$(mktemp -d "${TMPDIR:-/tmp}/agy-watchdog-test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

BRAIN="$TMP/brain"
PARENT_ID="aaaa1111-bbbb-2222-cccc-333333333333"
mkdir -p "$BRAIN/$PARENT_ID/.system_generated/logs"
PARENT_TX="$BRAIN/$PARENT_ID/.system_generated/logs/transcript.jsonl"
: > "$PARENT_TX"

section "1. --once synchronous inspection mode"

# 1a. Missing subagent -> exit 4
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-id "$PARENT_ID" --subagent "missing-sub-1" --once 2>&1)
rc=$?
assert_eq "--once exits 4 when subagent dir is missing" "4" "$rc"
assert_contains "--once reports SUBAGENT_MISSING" "$out" "SUBAGENT_MISSING"

# 1b. Active subagent -> exit 0 SUBAGENT_ACTIVE
SUB_ACTIVE="sub-active-1111"
mkdir -p "$BRAIN/$SUB_ACTIVE/.system_generated/logs" "$BRAIN/$SUB_ACTIVE/.system_generated/tasks"
printf '{"step_index":1,"type":"TOOL_CALL","name":"read_file"}\n' > "$BRAIN/$SUB_ACTIVE/.system_generated/logs/transcript.jsonl"
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-id "$PARENT_ID" --subagent "$SUB_ACTIVE" --stall-threshold 60 --once 2>&1)
rc=$?
assert_eq "--once exits 0 for active subagent" "0" "$rc"
assert_contains "--once reports SUBAGENT_ACTIVE" "$out" "SUBAGENT_ACTIVE"

# 1c. Completed subagent (parent transcript has sender=<id>) -> exit 0 SUBAGENT_COMPLETED
printf '{"step_index":2,"type":"USER_INPUT","content":"<SYSTEM_MESSAGE>sender=%s content=DONE</SYSTEM_MESSAGE>"}\n' "$SUB_ACTIVE" >> "$PARENT_TX"
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-id "$PARENT_ID" --subagent "$SUB_ACTIVE" --once 2>&1)
rc=$?
assert_eq "--once exits 0 for completed subagent" "0" "$rc"
assert_contains "--once reports SUBAGENT_COMPLETED" "$out" "SUBAGENT_COMPLETED"

# 1d. Stalled subagent (old transcript mtime) -> exit 1 SUBAGENT_STALLED
SUB_STALE="sub-stale-2222"
mkdir -p "$BRAIN/$SUB_STALE/.system_generated/logs"
printf '{"step_index":1,"type":"TOOL_CALL","name":"run_command","cmd":"pnpm test"}\n' > "$BRAIN/$SUB_STALE/.system_generated/logs/transcript.jsonl"
touch -t 202501010000 "$BRAIN/$SUB_STALE/.system_generated/logs/transcript.jsonl"
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-id "$PARENT_ID" --subagent "$SUB_STALE" --stall-threshold 60 --once 2>&1)
rc=$?
assert_eq "--once exits 1 for stalled subagent" "1" "$rc"
assert_contains "--once reports SUBAGENT_STALLED" "$out" "SUBAGENT_STALLED subagent=$SUB_STALE"
assert_contains "--once includes transcript diagnostics" "$out" "pnpm test"

# 1e. Vitest watch-mode hang with ANSI codes -> exit 2 SUBAGENT_STUCK_WATCH_MODE (when transcript is also idle)
SUB_WATCH="sub-watch-3333"
mkdir -p "$BRAIN/$SUB_WATCH/.system_generated/logs" "$BRAIN/$SUB_WATCH/.system_generated/tasks"
printf '{"step_index":1,"type":"TOOL_CALL","name":"run_command","cmd":"npx vitest"}\n' > "$BRAIN/$SUB_WATCH/.system_generated/logs/transcript.jsonl"
printf '\033[32m ✓ src/app.test.ts (3)\033[0m\n\033[2m PASS  Waiting for file changes...\033[0m\n       press h to show help, press q to quit\n' > "$BRAIN/$SUB_WATCH/.system_generated/tasks/task-1.log"
touch -t 202501010000 "$BRAIN/$SUB_WATCH/.system_generated/tasks/task-1.log"
# If transcript.jsonl is still fresh, --once must report SUBAGENT_ACTIVE rather than false-positiving on an old watch-mode log
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-id "$PARENT_ID" --subagent "$SUB_WATCH" --watch-grace 10 --stall-threshold 300 --once 2>&1)
rc=$?
assert_eq "--once reports active when transcript is fresh despite old watch-mode log" "0" "$rc"
assert_contains "--once reports SUBAGENT_ACTIVE on fresh transcript" "$out" "SUBAGENT_ACTIVE"
# Once transcript is also idle past --watch-grace, --once must exit 2 SUBAGENT_STUCK_WATCH_MODE
touch -t 202501010000 "$BRAIN/$SUB_WATCH/.system_generated/logs/transcript.jsonl"
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-id "$PARENT_ID" --subagent "$SUB_WATCH" --watch-grace 10 --stall-threshold 300 --once 2>&1)
rc=$?
assert_eq "--once exits 2 for Vitest watch-mode hang" "2" "$rc"
assert_contains "--once reports SUBAGENT_STUCK_WATCH_MODE" "$out" "SUBAGENT_STUCK_WATCH_MODE subagent=$SUB_WATCH"
assert_contains "--once includes watch-mode hint" "$out" "interactive watch mode"

section "2. Background polling loop mode"

# 2a. Loop exits 0 cleanly when parent transcript receives completion message
SUB_DONE="sub-loop-done-4444"
mkdir -p "$BRAIN/$SUB_DONE/.system_generated/logs"
printf '{"step_index":1}\n' > "$BRAIN/$SUB_DONE/.system_generated/logs/transcript.jsonl"
(
  sleep 1
  printf '{"step_index":10,"content":"sender=%s content=OK"}\n' "$SUB_DONE" >> "$PARENT_TX"
) &
bg_writer=$!
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-id "$PARENT_ID" --subagent "$SUB_DONE" --interval 1 --stall-threshold 10 --max-runtime 15 2>&1)
rc=$?
wait "$bg_writer" 2>/dev/null || true
assert_eq "loop exits 0 when subagent completes" "0" "$rc"
assert_contains "loop reports SUBAGENT_COMPLETED" "$out" "SUBAGENT_COMPLETED subagent=$SUB_DONE"

# 2b. Loop detects stall after --stall-threshold seconds
SUB_HUNG="sub-loop-hung-5555"
mkdir -p "$BRAIN/$SUB_HUNG/.system_generated/logs"
printf '{"step_index":1,"tool":"run_command"}\n' > "$BRAIN/$SUB_HUNG/.system_generated/logs/transcript.jsonl"
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-id "$PARENT_ID" --subagent "$SUB_HUNG" --interval 1 --stall-threshold 2 --max-runtime 15 2>&1)
rc=$?
assert_eq "loop exits 1 when subagent stalls" "1" "$rc"
assert_contains "loop reports SUBAGENT_STALLED" "$out" "SUBAGENT_STALLED subagent=$SUB_HUNG"

# 2c. Loop fast-detects Vitest watch mode before --stall-threshold
SUB_LOOP_WATCH="sub-loop-watch-6666"
mkdir -p "$BRAIN/$SUB_LOOP_WATCH/.system_generated/logs" "$BRAIN/$SUB_LOOP_WATCH/.system_generated/tasks"
printf '{"step_index":1}\n' > "$BRAIN/$SUB_LOOP_WATCH/.system_generated/logs/transcript.jsonl"
printf 'PASS  Waiting for file changes...\n' > "$BRAIN/$SUB_LOOP_WATCH/.system_generated/tasks/task-9.log"
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-id "$PARENT_ID" --subagent "$SUB_LOOP_WATCH" --interval 1 --watch-grace 1 --stall-threshold 30 --max-runtime 60 2>&1)
rc=$?
assert_eq "loop fast-exits 2 on Vitest watch-mode prompt" "2" "$rc"
assert_contains "loop reports SUBAGENT_STUCK_WATCH_MODE" "$out" "SUBAGENT_STUCK_WATCH_MODE subagent=$SUB_LOOP_WATCH"

# 2d. Loop enforces --max-runtime ceiling even when transcript keeps advancing
SUB_MAX="sub-loop-max-7777"
mkdir -p "$BRAIN/$SUB_MAX/.system_generated/logs"
printf '{"step_index":1}\n' > "$BRAIN/$SUB_MAX/.system_generated/logs/transcript.jsonl"
(
  for i in 2 3 4; do
    sleep 1
    printf '{"step_index":%d}\n' "$i" >> "$BRAIN/$SUB_MAX/.system_generated/logs/transcript.jsonl"
  done
) &
bg_ticker=$!
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-id "$PARENT_ID" --subagent "$SUB_MAX" --interval 1 --stall-threshold 10 --max-runtime 2 2>&1)
rc=$?
wait "$bg_ticker" 2>/dev/null || true
assert_eq "loop exits 3 on --max-runtime ceiling" "3" "$rc"
assert_contains "loop reports SUBAGENT_TIMEOUT" "$out" "SUBAGENT_TIMEOUT subagent=$SUB_MAX"

section "3. Adversarial edge cases"

# 3a. Auto-discovery of parent transcript when --parent-id and --parent-transcript are omitted
SUB_AUTO="sub-auto-8888"
mkdir -p "$BRAIN/$SUB_AUTO/.system_generated/logs"
printf '{"step_index":1}\n' > "$BRAIN/$SUB_AUTO/.system_generated/logs/transcript.jsonl"
printf '{"step_index":20,"content":"sender=%s content=AUTO_OK"}\n' "$SUB_AUTO" >> "$PARENT_TX"
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --subagent "$SUB_AUTO" --once 2>&1)
rc=$?
assert_eq "auto-discovers parent transcript and exits 0" "0" "$rc"
assert_contains "auto-discovery reports SUBAGENT_COMPLETED" "$out" "SUBAGENT_COMPLETED subagent=$SUB_AUTO"

# 3b. Successfully killed detection (only for target subagent, NOT unrelated subagent kills)
SUB_KILLED="sub-killed-9001"
SUB_STILL_ALIVE="sub-alive-9002"
mkdir -p "$BRAIN/$SUB_KILLED/.system_generated/logs" "$BRAIN/$SUB_STILL_ALIVE/.system_generated/logs"
printf '{"step_index":1}\n' > "$BRAIN/$SUB_KILLED/.system_generated/logs/transcript.jsonl"
printf '{"step_index":1}\n' > "$BRAIN/$SUB_STILL_ALIVE/.system_generated/logs/transcript.jsonl"
KILL_TX="$TMP/kill_parent_transcript.jsonl"
cat > "$KILL_TX" <<EOF
{"step_index":1,"type":"TOOL_RESPONSE","content":"Created subagent $SUB_STILL_ALIVE"}
{"step_index":2,"type":"TOOL_RESPONSE","content":"Created subagent $SUB_KILLED"}
{"step_index":3,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"manage_subagents","args":{"Action":"kill","ConversationIds":["$SUB_KILLED"]}}]}
{"step_index":4,"type":"TOOL_RESPONSE","content":"Successfully killed 1 subagent(s)"}
EOF
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-transcript "$KILL_TX" --subagent "$SUB_KILLED" --once 2>&1)
rc=$?
assert_eq "detects Successfully killed for killed subagent" "0" "$rc"
assert_contains "reports SUBAGENT_COMPLETED for killed subagent" "$out" "SUBAGENT_COMPLETED subagent=$SUB_KILLED"
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-transcript "$KILL_TX" --subagent "$SUB_STILL_ALIVE" --stall-threshold 60 --once 2>&1)
rc=$?
assert_eq "unrelated subagent kill does not mark alive subagent completed" "0" "$rc"
assert_contains "alive subagent remains SUBAGENT_ACTIVE after unrelated kill" "$out" "SUBAGENT_ACTIVE subagent=$SUB_STILL_ALIVE"

# Prose/diagnostic mentioning subagent ID + 'kill' followed by unrelated Successfully killed must NOT mark it completed
PROSE_TX="$TMP/prose_kill_transcript.jsonl"
cat > "$PROSE_TX" <<EOF
{"step_index":1,"type":"USER_INPUT","content":"Action: Kill subagent $SUB_STILL_ALIVE if stuck"}
{"step_index":2,"type":"TOOL_RESPONSE","content":"Successfully killed 1 subagent(s)"}
EOF
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-transcript "$PROSE_TX" --subagent "$SUB_STILL_ALIVE" --stall-threshold 60 --once 2>&1)
assert_contains "diagnostic prose with kill does not falsely mark subagent completed" "$out" "SUBAGENT_ACTIVE subagent=$SUB_STILL_ALIVE"

# 3c. Multiple task logs: older watch-mode log vs newer active log -> must NOT false-positive
SUB_MULTI="sub-multi-9003"
mkdir -p "$BRAIN/$SUB_MULTI/.system_generated/logs" "$BRAIN/$SUB_MULTI/.system_generated/tasks"
printf '{"step_index":1}\n' > "$BRAIN/$SUB_MULTI/.system_generated/logs/transcript.jsonl"
printf 'PASS  Waiting for file changes...\n' > "$BRAIN/$SUB_MULTI/.system_generated/tasks/task-1.log"
touch -t 202501010000 "$BRAIN/$SUB_MULTI/.system_generated/tasks/task-1.log"
printf 'Running pytest tests/test_api.py...\n' > "$BRAIN/$SUB_MULTI/.system_generated/tasks/task-2.log"
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-id "$PARENT_ID" --subagent "$SUB_MULTI" --watch-grace 1 --stall-threshold 60 --once 2>&1)
rc=$?
assert_eq "newer active task log overrides older watch-mode log" "0" "$rc"
assert_contains "reports SUBAGENT_ACTIVE when newer log is healthy" "$out" "SUBAGENT_ACTIVE subagent=$SUB_MULTI"

# 3d. Loop mode: subagent dir missing initially, then appears and completes
SUB_APPEAR="sub-appear-9004"
(
  sleep 1
  mkdir -p "$BRAIN/$SUB_APPEAR/.system_generated/logs"
  printf '{"step_index":1}\n' > "$BRAIN/$SUB_APPEAR/.system_generated/logs/transcript.jsonl"
  sleep 1
  printf '{"step_index":30,"content":"sender=%s content=APPEARED_OK"}\n' "$SUB_APPEAR" >> "$PARENT_TX"
) &
bg_appear=$!
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-id "$PARENT_ID" --subagent "$SUB_APPEAR" --interval 1 --stall-threshold 10 --max-runtime 15 2>&1)
rc=$?
wait "$bg_appear" 2>/dev/null || true
assert_eq "loop handles subagent dir appearing after startup" "0" "$rc"
assert_contains "loop reports SUBAGENT_COMPLETED after dir appears" "$out" "SUBAGENT_COMPLETED subagent=$SUB_APPEAR"

# 3e. Invalid numeric args and missing option values exit 64 cleanly
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --subagent "x" --interval abc --once 2>&1)
assert_eq "invalid --interval exits 64" "64" "$?"
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --subagent "x" --stall-threshold -5 --once 2>&1)
assert_eq "negative --stall-threshold exits 64" "64" "$?"
out=$(bash "$WATCHDOG" --subagent 2>&1)
assert_eq "missing option value exits 64 without hanging" "64" "$?"
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --subagent "../escape" --once 2>&1)
assert_eq "path traversal in --subagent exits 64" "64" "$?"
out=$(bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-id "bad/id" --subagent "x" --once 2>&1)
assert_eq "slash in --parent-id exits 64" "64" "$?"
# Verify ANTIGRAVITY_CONVERSATION_ID and ANTIGRAVITY_APP_DATA_DIR env defaults work
out=$(ANTIGRAVITY_APP_DATA_DIR="$TMP" ANTIGRAVITY_CONVERSATION_ID="$PARENT_ID" bash "$WATCHDOG" --subagent "$SUB_ACTIVE" --once 2>&1)
assert_eq "honors ANTIGRAVITY_APP_DATA_DIR and ANTIGRAVITY_CONVERSATION_ID defaults" "0" "$?"
assert_contains "reports SUBAGENT_COMPLETED via env defaults" "$out" "SUBAGENT_COMPLETED"

# 3f. Killing watchdog with SIGTERM leaves zero orphaned sleep children
SUB_ORPHAN="sub-orphan-9005"
mkdir -p "$BRAIN/$SUB_ORPHAN/.system_generated/logs"
printf '{"step_index":1}\n' > "$BRAIN/$SUB_ORPHAN/.system_generated/logs/transcript.jsonl"
bash "$WATCHDOG" --brain-dir "$BRAIN" --parent-id "$PARENT_ID" --subagent "$SUB_ORPHAN" --interval 60 --stall-threshold 300 --max-runtime 600 >/dev/null 2>&1 &
wd_pid=$!
sleep 1
sleep_children_before=$(pgrep -P "$wd_pid" 2>/dev/null | tr '\n' ' ')
kill -TERM "$wd_pid" 2>/dev/null || true
wait "$wd_pid" 2>/dev/null || true
orphans_alive=0
for sp in $sleep_children_before; do
  kill -0 "$sp" 2>/dev/null && orphans_alive=$((orphans_alive + 1))
done
assert_eq "SIGTERM cleans up sleep child with zero orphans" "0" "$orphans_alive"

summary
