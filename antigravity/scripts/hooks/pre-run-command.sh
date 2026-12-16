#!/usr/bin/env bash
# pre-run-command.sh — Antigravity PreToolUse hook for matcher "run_command".
#
# Input (stdin JSON):
#   {
#     "toolCall": {
#       "name": "run_command",
#       "args": {
#         "CommandLine": "...",
#         "Cwd": "...",
#         "WaitMsBeforeAsync": 5000
#       }
#     },
#     "stepIdx": 1,
#     "conversationId": "...",
#     "workspacePaths": ["..."]
#   }
#
# Output (stdout JSON):
#   {"decision": "allow" | "deny", "reason": "...", "overwrite": {...}}

set -u

INPUT=$(cat 2>/dev/null || true)
if ! command -v jq >/dev/null 2>&1; then
  printf '{"decision":"allow"}\n'
  exit 0
fi

tool_name=$(printf '%s' "$INPUT" | jq -r '.toolCall.name // .tool_name // empty' 2>/dev/null)
if [ "$tool_name" != "run_command" ]; then
  printf '{"decision":"allow"}\n'
  exit 0
fi

cmd=$(printf '%s' "$INPUT" | jq -r '.toolCall.args.CommandLine // .parameters.CommandLine // .tool_input.CommandLine // empty' 2>/dev/null)
wait_ms=$(printf '%s' "$INPUT" | jq -r '.toolCall.args.WaitMsBeforeAsync // .parameters.WaitMsBeforeAsync // .tool_input.WaitMsBeforeAsync // 0' 2>/dev/null)
is_daemon=$(printf '%s' "$INPUT" | jq -r '(.toolCall.args.IsDaemon // .toolCall.args.RunPersistent // .parameters.IsDaemon // .tool_input.IsDaemon // false) | tostring' 2>/dev/null)
case "$wait_ms" in ''|*[!0-9]*) wait_ms=0 ;; esac

# 1. Block git hook bypass flags (--no-verify, -n on git commit) and SKIP_* environment overrides
if printf '%s\n' "$cmd" | grep -Eq '(^|[[:space:]])git[[:space:]].*--no-verify([[:space:]]|$)'; then
  jq -cn '{
    decision: "deny",
    reason: "Bypassing git hooks with --no-verify is prohibited by workflow-suite rules. Read the hook failure output, fix the root cause, and retry."
  }'
  exit 0
fi

if printf '%s\n' "$cmd" | grep -Eq '(^|[[:space:]]|;|&&|\|\|)(export[[:space:]]+)?(SKIP_HOOKS|SKIP_REVIEW)='; then
  jq -cn '{
    decision: "deny",
    reason: "Setting SKIP_HOOKS or SKIP_REVIEW is prohibited by workflow-suite rules. Run hooks normally and fix any reported issues."
  }'
  exit 0
fi

# 1b. Enforce creating git worktrees inside <repo>/.worktrees/
if printf '%s\n' "$cmd" | grep -Eq '(^|[[:space:]]|;|&&|\|\|)git([[:space:]]+-C[[:space:]]+[^[:space:]]+|[[:space:]]+-c[[:space:]]+[^[:space:]]+)*[[:space:]]+worktree[[:space:]]+add([[:space:]]|$)'; then
  if ! printf '%s\n' "$cmd" | grep -Eq '(^|[[:space:]"'\''/])\.worktrees/'; then
    jq -cn '{
      decision: "deny",
      reason: "Git worktrees must be created inside <repo>/.worktrees/<name> (with .worktrees/ in .git/info/exclude), never outside the repository or in /tmp."
    }'
    exit 0
  fi
fi

# 2. Block unscoped recursive grep across the current directory (grep -rn . or grep -r .)
if printf '%s\n' "$cmd" | grep -Eq '(^|[[:space:]]|;|&&|\|\|)grep[[:space:]]+-[a-zA-Z]*r[a-zA-Z]*[[:space:]]+(\.([[:space:]]|$)|[^[:space:]]+[[:space:]]+\.([[:space:]]|$)|"[^"]*"[[:space:]]+\.([[:space:]]|$)|'\''[^'\'']*'\''[[:space:]]+\.([[:space:]]|$))'; then
  jq -cn '{
    decision: "deny",
    reason: "Unscoped recursive grep across the repository root scans .venv/, node_modules/, and build artifacts. Use the native grep_search tool, git grep -n, or pass explicit target subdirectories."
  }'
  exit 0
fi

# 3. Block docker ps / docker logs / docker exec polling against in-flight act containers
if printf '%s\n' "$cmd" | grep -Eq '(^|[[:space:]]|;|&&|\|\|)docker[[:space:]]+(exec|logs)[[:space:]].*act'; then
  jq -cn '{
    decision: "deny",
    reason: "Do not run docker exec or docker logs against an in-flight act container. Concurrent docker exec calls cause severe CPU/IO contention. End your turn and wait for reactive wakeup."
  }'
  exit 0
fi

# 4. Automatically wrap unbounded test-runner, one-liner, interpreter, and stream-probe commands in
#    run-with-timeout.sh so background tasks (task-N) can never hang forever on an SSE/ASGITransport
#    deadlock, `aiter_lines(): break` probe, or unclosed server.
is_watchdog_cmd=0
if ! printf '%s\n' "$cmd" | grep -Eq '(&&|\|\||;)' \
  && printf '%s\n' "$cmd" | grep -Eq '(^|[[:space:]]|/)scripts/subagent-watchdog\.sh([[:space:]]|$)|(^|[[:space:]])subagent-watchdog\.sh([[:space:]]|$)'; then
  is_watchdog_cmd=1
fi

new_cmd=""
if [ "$is_daemon" != "true" ]; then
  # Skip commands that already invoke run-with-timeout.sh, pre-run-command.sh, subagent-watchdog.sh, or detach a daemon (nohup / disown)
  if [ "$is_watchdog_cmd" -eq 0 ] && ! printf '%s\n' "$cmd" | grep -Eq '(run-with-timeout\.sh|pre-run-command\.sh|(^|[[:space:]]|;|&&|\|\|)(nohup|disown)([[:space:]]|$))'; then
    target_cmd="$cmd"
    timeout_sec=""

    # 4a. Upgrade `perl -e 'alarm shift; exec @ARGV' <N> <cmd>` to `run-with-timeout.sh <N> -- <cmd>`
    #     so full descendant process trees are killed and diagnostics are printed on timeout.
    if [[ "$cmd" =~ ^[[:space:]]*perl[[:space:]]+-e[[:space:]]+[\'\"].*alarm[[:space:]]+shift.*exec[[:space:]]+@ARGV[\'\"][[:space:]]+([0-9]+)[[:space:]]+(.+)$ ]]; then
      timeout_sec="${BASH_REMATCH[1]}"
      target_cmd="${BASH_REMATCH[2]}"
    elif ! printf '%s\n' "$cmd" | grep -Eq '((^|[[:space:]])(g?timeout)[[:space:]]+[0-9]+|perl[[:space:]]+-e[[:space:]]+.*alarm|--timeout(=|[[:space:]])[0-9]+)'; then
      # 4b. Test runners (180s targeted / 300s full suite or E2E)
      # Detect JS/TS test runners including monorepo flags (--filter, -C, --prefix, --cwd, workspace),
      # exec wrappers (pnpm exec, npm exec, npx, bunx), direct binaries (node_modules/.bin/vitest|jest),
      # and leading ENV=val prefixes.
      if printf '%s\n' "$cmd" | grep -Eq '(^|;|&&|\|\|)[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]+[[:space:]]+)*((npm|pnpm|yarn|bun)([[:space:]]+(--filter(=|[[:space:]]+)[^[:space:]]+|-F[[:space:]]+[^[:space:]]+|-C[[:space:]]+[^[:space:]]+|--dir(=|[[:space:]]+)[^[:space:]]+|--prefix(=|[[:space:]]+)[^[:space:]]+|--cwd(=|[[:space:]]+)[^[:space:]]+|--workspace(=|[[:space:]]+)[^[:space:]]+|-w[[:space:]]+[^[:space:]]+|workspace[[:space:]]+[^[:space:]]+|-r|--recursive))*[[:space:]]+((run[[:space:]]+)?test([[:space:]:]|$)|(exec[[:space:]]+|dlx[[:space:]]+)?([^[:space:]]*/)?(vitest|jest|playwright[[:space:]]+test)([[:space:]]|$))|(npx[[:space:]]+|bunx[[:space:]]+)?([^[:space:]]*/)?(vitest|jest|playwright[[:space:]]+test)([[:space:]]|$))'; then
        timeout_sec="${WORKFLOW_TEST_TIMEOUT_SEC:-180}"
        if printf '%s\n' "$cmd" | grep -Eq '(playwright[[:space:]]+test|test:e2e|(^|[[:space:]])(npm|pnpm|yarn|bun)[[:space:]]+test[[:space:]]*$)'; then
          timeout_sec="${WORKFLOW_SUITE_TIMEOUT_SEC:-300}"
        fi
        # Inject CI=true unless CI=, explicit watch mode, or Playwright E2E is specified,
        # preventing Vitest/Jest from hanging in interactive watch mode without breaking
        # Playwright's local reuseExistingServer / worker config.
        if ! printf '%s\n' "$target_cmd" | grep -Eq '(^|[[:space:];&|])CI=' \
          && ! printf '%s\n' "$target_cmd" | grep -Eq '(--watch([[:space:]]|$)|--watch=true|--watchAll([[:space:]]|$)|--watchAll=true|vitest[[:space:]]+watch([[:space:]]|$))' \
          && ! printf '%s\n' "$target_cmd" | grep -Eq '((^|[[:space:]/])playwright[[:space:]]+test([[:space:]]|$)|(^|[[:space:]])(run[[:space:]]+)?test:e2e([[:space:]]|$))'; then
          target_cmd="export CI=true; ${target_cmd}"
        fi
      elif printf '%s\n' "$cmd" | grep -Eq '(^|;|&&|\|\|)[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]+[[:space:]]+)*(((uv[[:space:]]+run[[:space:]]+|poetry[[:space:]]+run[[:space:]]+|pipenv[[:space:]]+run[[:space:]]+|([^[:space:]]*/)?python3?[[:space:]]+-m[[:space:]]+)?([^[:space:]]*/)?(pytest|unittest)([[:space:]]|$))|(cargo|go|swift)[[:space:]]+test([[:space:]]|$))'; then
        timeout_sec="${WORKFLOW_TEST_TIMEOUT_SEC:-180}"
        if printf '%s\n' "$cmd" | grep -Eq '(^|[[:space:]])(pytest|cargo[[:space:]]+test|swift[[:space:]]+test)[[:space:]]*$'; then
          timeout_sec="${WORKFLOW_SUITE_TIMEOUT_SEC:-300}"
        fi
      # 4c. Ad-hoc one-liners, interpreter invocations (python -c, uv run python, node -e, tsx), and network/stream probes (45s)
      elif printf '%s\n' "$cmd" | grep -Eq '(^|;|&&|\|\|)[[:space:]]*((uv[[:space:]]+run[[:space:]]+|poetry[[:space:]]+run[[:space:]]+|pipenv[[:space:]]+run[[:space:]]+)?([^[:space:]]*/)?python3?([[:space:]]|$)|(npx[[:space:]]+|pnpm[[:space:]]+dlx[[:space:]]+|yarn[[:space:]]+dlx[[:space:]]+|bunx[[:space:]]+)?(node|bun|deno|tsx|ts-node)[[:space:]]+(-e|--eval|eval|run|[^-][^[:space:]]*\.([cm]?[jt]sx?))([[:space:]]|$)|(nc|ncat|socat|websocat)([[:space:]]|$))'; then
        timeout_sec="${WORKFLOW_ONELINER_TIMEOUT_SEC:-45}"
      elif printf '%s\n' "$cmd" | grep -Eq '(^|;|&&|\|\|)[[:space:]]*curl([[:space:]]|$)' && ! printf '%s\n' "$cmd" | grep -Eq '(^|[[:space:]])(-m|--max-time)([[:space:]0-9=])'; then
        timeout_sec="${WORKFLOW_ONELINER_TIMEOUT_SEC:-45}"
      elif printf '%s\n' "$cmd" | grep -Eq '(^|;|&&|\|\|)[[:space:]]*wget([[:space:]]|$)' && ! printf '%s\n' "$cmd" | grep -Eq '(^|[[:space:]])(-T|--timeout)([[:space:]0-9=])'; then
        timeout_sec="${WORKFLOW_ONELINER_TIMEOUT_SEC:-45}"
      # 4d. Upgrade standalone `gh pr checks ... --watch ...` to `wait-pr-checks.sh --checks-only ...`
      #     so stuck GitHub CheckRun `IN_PROGRESS` webhooks never cause a 15-minute hang, and fail-fast
      #     triggers immediately on the first failing job.
      elif [[ "$cmd" =~ ^[[:space:]]*gh[[:space:]]+pr[[:space:]]+checks[[:space:]]+(.+)$ ]] && printf '%s\n' "$cmd" | grep -Eq -- '--watch([[:space:]]|$)'; then
        gh_watch_args="${BASH_REMATCH[1]}"
        target_cmd="bash ~/.gemini/config/plugins/workflow-suite/scripts/wait-pr-checks.sh --checks-only ${gh_watch_args}"
        timeout_sec="${WORKFLOW_GH_WATCH_TIMEOUT_SEC:-630}"
      elif printf '%s\n' "$cmd" | grep -Eq '(^|;|&&|\|\|)[[:space:]]*gh[[:space:]]+(pr[[:space:]]+checks.*--watch|run[[:space:]]+watch)([[:space:]]|$)'; then
        timeout_sec="${WORKFLOW_GH_WATCH_TIMEOUT_SEC:-630}"
      fi
    fi

    if [ -n "$timeout_sec" ]; then
      new_cmd=$(jq -rn --arg cmd "$target_cmd" --arg t "$timeout_sec" '"bash ~/.gemini/config/plugins/workflow-suite/scripts/lib/run-with-timeout.sh " + $t + " -- " + ($cmd | @sh)')
    fi
  fi
fi

# 5. Normalize WaitMsBeforeAsync to 10000ms for builds, tests, git commit/push, gh, and workflow scripts
#    (excluding subagent-watchdog.sh, which intentionally backgrounds immediately with WaitMsBeforeAsync: 500)
need_wait_override=0
if [ "$wait_ms" -lt 10000 ] 2>/dev/null && [ "$is_watchdog_cmd" -eq 0 ]; then
  if [ -n "$new_cmd" ] || printf '%s\n' "$cmd" | grep -Eq '(^|[[:space:]]|;|&&|\|\|)(pytest|uv[[:space:]]+run|npm[[:space:]]+(test|run)|pnpm[[:space:]]+(test|run)|yarn[[:space:]]+(test|build)|cargo[[:space:]]+(test|build|check|clippy)|swift[[:space:]]+(test|build)|go[[:space:]]+(test|build)|git[[:space:]]+(commit|push|pull|fetch)|gh[[:space:]]+(pr|issue|run|api)|act([[:space:]]|$)|bash[[:space:]].*\.sh)'; then
    need_wait_override=1
  fi
fi

if [ -n "$new_cmd" ] && [ "$need_wait_override" -eq 1 ]; then
  jq -cn --arg cmd "$new_cmd" '{
    decision: "allow",
    overwrite: {
      CommandLine: $cmd,
      WaitMsBeforeAsync: 10000
    }
  }'
  exit 0
elif [ -n "$new_cmd" ]; then
  jq -cn --arg cmd "$new_cmd" '{
    decision: "allow",
    overwrite: {
      CommandLine: $cmd
    }
  }'
  exit 0
elif [ "$need_wait_override" -eq 1 ]; then
  jq -cn '{
    decision: "allow",
    overwrite: {
      WaitMsBeforeAsync: 10000
    }
  }'
  exit 0
fi

printf '{"decision":"allow"}\n'
exit 0
