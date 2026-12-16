#!/usr/bin/env bash
# run-with-timeout.sh — Execute a shell command with a hard wall-clock ceiling and
# full descendant process-tree termination on timeout.
#
# Why this exists:
# In Antigravity, once a `run_command` call crosses `WaitMsBeforeAsync: 10000` (10s)
# and moves to a background task (`task-N`), it has NO built-in wall-clock timeout.
# Furthermore, simple `perl -e 'alarm ...'` only sends SIGALRM to the top-level parent
# process (e.g. `uv` or `npm`), which can leave grandchild test workers (`pytest`,
# `python`, `node`, `workerd`) alive and holding stdout/stderr pipes open forever.
#
# Usage:
#   run-with-timeout.sh <timeout_seconds> [--] <command_string>
#
# Exit codes:
#   124 — Command timed out after <timeout_seconds>; entire process tree was killed.
#   *   — Exact exit status of <command_string> when it completes before timeout.

set -u

if [ $# -lt 2 ]; then
  printf 'usage: run-with-timeout.sh <timeout_seconds> [--] <command_string>\n' >&2
  exit 64
fi

timeout_sec="$1"
shift
if [ "${1:-}" = "--" ]; then
  shift
fi
cmd="$*"

case "$timeout_sec" in
  ''|*[!0-9]*)
    timeout_sec=180
    ;;
esac

marker=$(mktemp "${TMPDIR:-/tmp}/agy-timeout.XXXXXX" 2>/dev/null || printf '/tmp/agy-timeout.%s' "$$")
rm -f "$marker"

# Helper: collect a PID and all of its recursive descendants via BFS pgrep -P
collect_tree() {
  local root="$1"
  local all="$root"
  local frontier="$root"
  local next p children
  while [ -n "$frontier" ]; do
    next=""
    for p in $frontier; do
      children=$(pgrep -P "$p" 2>/dev/null | tr '\n' ' ' || true)
      if [ -n "$children" ]; then
        next="$next $children"
      fi
    done
    # Normalize whitespace
    frontier=$(printf '%s' "$next" | awk '{$1=$1; print}')
    if [ -n "$frontier" ]; then
      all="$all $frontier"
    fi
  done
  printf '%s\n' "$all"
}

# Start the target command in the background
bash -c "$cmd" &
cmd_pid=$!

# Start the detached watchdog with all standard descriptors redirected to /dev/null
# so the watchdog subshell never holds run_command's stdout/stderr pipes open.
(
  sleep "$timeout_sec"
  if kill -0 "$cmd_pid" 2>/dev/null; then
    tree_pids=$(collect_tree "$cmd_pid")
    pid_csv=$(printf '%s' "$tree_pids" | tr ' ' ',' | sed 's/^,*//;s/,*$//;s/,,*/,/g')
    {
      printf 'TIMEOUT\n'
      if [ -n "$pid_csv" ]; then
        ps -p "$pid_csv" -o pid=,etime=,command= 2>/dev/null || true
      fi
    } > "$marker" 2>/dev/null || true

    for p in $tree_pids; do
      kill -TERM "$p" 2>/dev/null || true
    done
    sleep 2
    tree_pids_after=$(collect_tree "$cmd_pid")
    for p in $tree_pids $tree_pids_after; do
      kill -0 "$p" 2>/dev/null && kill -KILL "$p" 2>/dev/null || true
    done
  fi
) </dev/null >/dev/null 2>&1 &
watchdog_pid=$!

# Forward INT/TERM signals to the child tree if run-with-timeout.sh itself is terminated
cleanup_on_signal() {
  local sig="$1"
  local tree_pids
  tree_pids=$(collect_tree "$cmd_pid")
  for p in $tree_pids; do
    kill -"$sig" "$p" 2>/dev/null || true
  done
  kill -TERM "$watchdog_pid" 2>/dev/null || true
}
trap 'cleanup_on_signal TERM; exit 143' TERM
trap 'cleanup_on_signal INT; exit 130' INT

wait "$cmd_pid" 2>/dev/null
rc=$?

# Stop the sleeping watchdog immediately if the command finished on its own
kill -TERM "$watchdog_pid" 2>/dev/null || true
wait "$watchdog_pid" 2>/dev/null || true

if [ -f "$marker" ]; then
  hung_snapshot=$(tail -n +2 "$marker" 2>/dev/null || true)
  rm -f "$marker" 2>/dev/null || true
  {
    printf '\n⏱️ [workflow-suite] Command timed out after %ss and was terminated (exit 124).\n' "$timeout_sec"
    printf '  Command: %s\n' "$cmd"
    if [ -n "$hung_snapshot" ]; then
      printf '  Hung process tree at timeout:\n'
      printf '%s\n' "$hung_snapshot" | sed 's/^/    /'
    fi
    if printf '%s\n%s\n' "$cmd" "$hung_snapshot" | grep -Eiq '(vitest|jest|playwright|node_modules/\.bin/(vitest|jest)|(npm|pnpm|yarn|bun)[[:space:]].*test)'; then
      printf '  Likely cause (Vitest/Jest/Node test hang): interactive watch mode or open handles (unclosed HTTP servers, WebSockets, intervals/timers, or hung tinypool/jsdom workers).\n'
      printf '  Vitest/Jest remediation:\n'
      printf '    - Always run single-shot non-watch mode: `CI=true npx vitest run` (or `vitest --watch=false`, `jest --watchAll=false`).\n'
      printf '    - If tests pass but the runner never exits, close servers/timers/DB pools in `afterAll`/`afterEach` (call `vi.useRealTimers()` if fake timers were used), or try `--pool=forks` / `--testTimeout=15000`.\n'
    else
      printf '  Likely cause: an unbounded stream or async generator (e.g., SSE/WebSocket loop under httpx.ASGITransport or TestClient), an unclosed server/connection, or a deadlock waiting on an event that never fires.\n'
      printf '  CRITICAL httpx.ASGITransport trap: ASGITransport.handle_async_request() awaits self.app(scope, receive, send) to completion and buffers ALL body chunks BEFORE async with client.stream(...) ever enters its body block!\n'
      printf '    - Putting `break` inside `async for line in r.aiter_lines():`, calling `await r.aclose()`, or calling `broadcaster.close()` inside/after `async with client.stream(...)` NEVER EXECUTES if the server generator loops forever.\n'
      printf '    - Do NOT probe this with another unbounded `python -c "... while True: yield ..."` command.\n'
      printf '    - Fix: trigger `broadcaster.close()` (or finite generator exit) from a concurrent `asyncio.create_task(...)` started BEFORE entering `async with client.stream(...)`, and guard with `asyncio.wait_for(..., timeout=5.0)`.\n'
    fi
  } >&2
  exit 124
fi

exit "$rc"
