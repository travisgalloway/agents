#!/usr/bin/env bash
# hooks-guards.sh — Unit tests for pre-manage-polling.sh, pre-run-command.sh, and stop-guard.sh.
set -u
cd "$(dirname "$0")" || exit 1
. ./lib.sh

AGY_ROOT=$(cd .. && pwd)
HOOK_POLL="$AGY_ROOT/scripts/hooks/pre-manage-polling.sh"
HOOK_CMD="$AGY_ROOT/scripts/hooks/pre-run-command.sh"
HOOK_STOP="$AGY_ROOT/scripts/hooks/stop-guard.sh"
HOOK_START="$AGY_ROOT/scripts/hooks/session-start.sh"
WT_PIN="$AGY_ROOT/scripts/worktree-pin.sh"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/agy-hooks-test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

git init -q "$TMP/repo"
mkdir -p "$TMP/repo/.agents" "$TMP/logs"

run_hook() {
  local hook="$1" payload="$2"
  printf '%s\n' "$payload" | bash "$hook"
}

section "1. pre-manage-polling.sh — schedule() timer guards"

out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"schedule","args":{"DurationSeconds":10,"Prompt":"noop"}},"workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "blocks 10s noop schedule timer" "deny" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"schedule","args":{"DurationSeconds":60,"TimerCondition":"any","Prompt":"wait"}},"workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "blocks schedule with TimerCondition=any" "deny" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"schedule","args":{"DurationSeconds":600,"Prompt":"generate weekly report"}},"workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "allows 600s schedule when no workflow sentinel is active" "allow" "$(printf '%s' "$out" | jq -r '.decision')"

printf '{"issue":42,"stage":"exec"}\n' > "$TMP/repo/.agents/work-active-42"
out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"schedule","args":{"DurationSeconds":600,"Prompt":"generate weekly report"}},"workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "blocks 600s schedule while work-active-42 sentinel is present" "deny" "$(printf '%s' "$out" | jq -r '.decision')"

section "2. pre-manage-polling.sh — manage_subagents / manage_task polling & premature kill guards"

out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"manage_subagents","args":{"Action":"list"}},"workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "blocks manage_subagents(Action: list) while work-active-42 is present" "deny" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"manage_task","args":{"Action":"status","TaskId":"t1"}},"workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "blocks manage_task(Action: status) while work-active-42 is present" "deny" "$(printf '%s' "$out" | jq -r '.decision')"

# Mock transcript with freshly spawned subagent sub-11111111-2222-3333-4444-555555555555 (no completion message yet)
SUB_ID="11111111-2222-3333-4444-555555555555"
TRANSCRIPT="$TMP/logs/transcript.jsonl"
cat > "$TRANSCRIPT" <<EOF
{"step_index":1,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"invoke_subagent","args":{"TypeName":"work-exec","Workspace":"inherit"}}]}
{"step_index":2,"type":"TOOL_RESPONSE","content":"Created the following subagent:\n{\n  \"conversationId\": \"$SUB_ID\"\n}"}
EOF

out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"manage_subagents","args":{"Action":"kill","ConversationIds":["'"$SUB_ID"'"]}},"transcriptPath":"'"$TRANSCRIPT"'","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "blocks premature manage_subagents(Action: kill) before subagent sends <SYSTEM_MESSAGE>" "deny" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"invoke_subagent","args":{"TypeName":"work-exec","Workspace":"inherit"}},"transcriptPath":"'"$TRANSCRIPT"'","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "blocks duplicate sequential invoke_subagent while previous subagent is still running" "deny" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"invoke_subagent","args":{"TypeName":"work-exec","Workspace":"share"}},"transcriptPath":"'"$TRANSCRIPT"'","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "allows parallel invoke_subagent with Workspace=share while previous subagent runs" "allow" "$(printf '%s' "$out" | jq -r '.decision')"

# Verify dedicated swarm_monitor worker is allowed to call manage_task(Action: list) even when work-active / swarm-active exist
MONITOR_TRANSCRIPT="$TMP/logs/monitor_transcript.jsonl"
cat > "$MONITOR_TRANSCRIPT" <<EOF
{"step_index":1,"type":"USER_INPUT","content":"You are this swarm's stall monitor. Load the swarm_monitor skill and follow it."}
EOF
printf '{"mode":"swarm","session":"sess-1"}\n' > "$TMP/repo/.agents/swarm-active"
out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"manage_task","args":{"Action":"list"}},"transcriptPath":"'"$MONITOR_TRANSCRIPT"'","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "allows swarm_monitor worker manage_task(Action: list) while swarm-active exists" "allow" "$(printf '%s' "$out" | jq -r '.decision')"
rm -f "$TMP/repo/.agents/swarm-active"

# Now append the completion <SYSTEM_MESSAGE> from sender=$SUB_ID
cat >> "$TRANSCRIPT" <<EOF
{"step_index":3,"type":"USER_INPUT","content":"<SYSTEM_MESSAGE>\n[Message] sender=$SUB_ID content=LOCAL #42 · branch=feat/42-test · committed abc1234 · 0 follow-up issues · procs=0\n</SYSTEM_MESSAGE>"}
EOF

out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"manage_subagents","args":{"Action":"kill","ConversationIds":["'"$SUB_ID"'"]}},"transcriptPath":"'"$TRANSCRIPT"'","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "allows manage_subagents(Action: kill) after subagent sends completion <SYSTEM_MESSAGE>" "allow" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"invoke_subagent","args":{"TypeName":"work-plan","Workspace":"inherit"}},"transcriptPath":"'"$TRANSCRIPT"'","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "allows next invoke_subagent in the same turn after prior subagent completed" "allow" "$(printf '%s' "$out" | jq -r '.decision')"

# Watchdog-confirmed stall allows immediate kill of that subagent without unlocking unrelated healthy subagents
STUCK_ID="22222222-3333-4444-5555-666666666666"
HEALTHY_ID="33333333-4444-5555-6666-777777777777"
WD_TRANSCRIPT="$TMP/logs/wd_transcript.jsonl"
cat > "$WD_TRANSCRIPT" <<EOF
{"step_index":1,"type":"TOOL_RESPONSE","content":"Created the following subagent:\n{\n  \"conversationId\": \"$STUCK_ID\"\n}"}
{"step_index":2,"type":"TOOL_RESPONSE","content":"Created the following subagent:\n{\n  \"conversationId\": \"$HEALTHY_ID\"\n}"}
{"step_index":3,"type":"USER_INPUT","content":"<SYSTEM_MESSAGE>\nSUBAGENT_STUCK_WATCH_MODE subagent=$STUCK_ID idle=31s elapsed=45s\n</SYSTEM_MESSAGE>"}
EOF
out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"manage_subagents","args":{"Action":"kill","ConversationIds":["'"$STUCK_ID"'"]}},"transcriptPath":"'"$WD_TRANSCRIPT"'","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "allows kill when watchdog flagged SUBAGENT_STUCK_WATCH_MODE for that subagent" "allow" "$(printf '%s' "$out" | jq -r '.decision')"
out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"manage_subagents","args":{"Action":"kill","ConversationIds":["'"$HEALTHY_ID"'"]}},"transcriptPath":"'"$WD_TRANSCRIPT"'","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "still blocks premature kill of unrelated healthy subagent" "deny" "$(printf '%s' "$out" | jq -r '.decision')"

# Multi-ID kill containing one stuck + one healthy subagent MUST deny (in either order)
out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"manage_subagents","args":{"Action":"kill","ConversationIds":["'"$STUCK_ID"'","'"$HEALTHY_ID"'"]}},"transcriptPath":"'"$WD_TRANSCRIPT"'","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "blocks multi-ID kill when one subagent is stuck and another is healthy" "deny" "$(printf '%s' "$out" | jq -r '.decision')"

# Also verify SUBAGENT_STALLED and SUBAGENT_TIMEOUT alerts allow kill
STALLED_ID="44444444-5555-6666-7777-888888888888"
TIMEOUT_ID="55555555-6666-7777-8888-999999999999"
cat >> "$WD_TRANSCRIPT" <<EOF
{"step_index":4,"type":"TOOL_RESPONSE","content":"Created the following subagent:\n{\n  \"conversationId\": \"$STALLED_ID\"\n}"}
{"step_index":5,"type":"USER_INPUT","content":"<SYSTEM_MESSAGE>\nSUBAGENT_STALLED subagent=$STALLED_ID idle=301s elapsed=305s\n</SYSTEM_MESSAGE>"}
{"step_index":6,"type":"TOOL_RESPONSE","content":"Created the following subagent:\n{\n  \"conversationId\": \"$TIMEOUT_ID\"\n}"}
{"step_index":7,"type":"USER_INPUT","content":"<SYSTEM_MESSAGE>\nSUBAGENT_TIMEOUT subagent=$TIMEOUT_ID idle=5s elapsed=1801s\n</SYSTEM_MESSAGE>"}
EOF
out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"manage_subagents","args":{"Action":"kill","ConversationIds":["'"$STALLED_ID"'"]}},"transcriptPath":"'"$WD_TRANSCRIPT"'","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "allows kill when watchdog flagged SUBAGENT_STALLED" "allow" "$(printf '%s' "$out" | jq -r '.decision')"
out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"manage_subagents","args":{"Action":"kill","ConversationIds":["'"$TIMEOUT_ID"'"]}},"transcriptPath":"'"$WD_TRANSCRIPT"'","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "allows kill when watchdog flagged SUBAGENT_TIMEOUT" "allow" "$(printf '%s' "$out" | jq -r '.decision')"

# Same-turn retry invoke_subagent after watchdog alert must also be allowed
out=$(run_hook "$HOOK_POLL" '{"toolCall":{"name":"invoke_subagent","args":{"TypeName":"work-exec","Workspace":"inherit"}},"transcriptPath":"'"$WD_TRANSCRIPT"'","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "allows same-turn retry invoke_subagent after watchdog alert" "allow" "$(printf '%s' "$out" | jq -r '.decision')"

rm -f "$TMP/repo/.agents/work-active-42"

section "3. pre-run-command.sh — safety blocks, timeout wrapping, and gh pr checks --watch upgrade"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"git commit --no-verify -m test","WaitMsBeforeAsync":5000}}}')
assert_eq "blocks git commit --no-verify" "deny" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"SKIP_REVIEW=1 git commit -m test","WaitMsBeforeAsync":5000}}}')
assert_eq "blocks SKIP_REVIEW=1" "deny" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"git worktree add /tmp/my-wt -b feat/test","WaitMsBeforeAsync":5000}}}')
assert_eq "blocks git worktree add outside .worktrees/" "deny" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"git worktree add ../sibling-wt -b feat/test","WaitMsBeforeAsync":5000}}}')
assert_eq "blocks git worktree add in sibling directory" "deny" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"git worktree add .worktrees/feat-test -b feat/test","WaitMsBeforeAsync":5000}}}')
assert_eq "allows git worktree add inside .worktrees/" "allow" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"git -C /repo worktree add /repo/.worktrees/feat-test -b feat/test","WaitMsBeforeAsync":5000}}}')
assert_eq "allows git -C <repo> worktree add <repo>/.worktrees/..." "allow" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"grep -rn foo .","WaitMsBeforeAsync":5000}}}')
assert_eq "blocks unscoped grep -rn ." "deny" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"grep -rn foo src/","WaitMsBeforeAsync":5000}}}')
assert_eq "allows scoped grep -rn foo src/" "allow" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"docker exec act-CI-123 ps aux","WaitMsBeforeAsync":5000}}}')
assert_eq "blocks docker exec against act container" "deny" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"pytest tests/test_api.py","WaitMsBeforeAsync":1000}}}')
assert_eq "allows targeted pytest" "allow" "$(printf '%s' "$out" | jq -r '.decision')"
assert_contains "wraps targeted pytest in run-with-timeout.sh 180" "$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')" "run-with-timeout.sh 180"
assert_eq "upgrades WaitMsBeforeAsync to 10000" "10000" "$(printf '%s' "$out" | jq -r '.overwrite.WaitMsBeforeAsync')"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"gh pr checks 576 --repo sage-case/sage --watch --interval 15","WaitMsBeforeAsync":5000}}}')
assert_contains "upgrades gh pr checks --watch to wait-pr-checks.sh --checks-only" "$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')" "wait-pr-checks.sh --checks-only 576 --repo sage-case/sage --watch --interval 15"

# Vitest / Jest CI=true injection, monorepo test wrapping, and watchdog exclusion
out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"npx vitest","WaitMsBeforeAsync":5000}}}')
assert_contains "injects CI=true on bare npx vitest" "$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')" "export CI=true; npx vitest"
assert_contains "wraps npx vitest in run-with-timeout.sh 180" "$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')" "run-with-timeout.sh 180"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"pnpm --filter web test","WaitMsBeforeAsync":5000}}}')
assert_contains "detects monorepo pnpm --filter web test and injects CI=true" "$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')" "export CI=true; pnpm --filter web test"
assert_contains "wraps pnpm --filter web test in run-with-timeout.sh" "$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')" "run-with-timeout.sh"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"NODE_ENV=test pnpm exec vitest src/foo.test.ts","WaitMsBeforeAsync":5000}}}')
assert_contains "detects ENV=val pnpm exec vitest and injects CI=true" "$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')" "export CI=true; NODE_ENV=test pnpm exec vitest"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"CI=false npx vitest","WaitMsBeforeAsync":5000}}}')
cmd_ci_false=$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')
assert_contains "wraps CI=false npx vitest in run-with-timeout.sh" "$cmd_ci_false" "run-with-timeout.sh"
assert_rc "does not inject export CI=true when CI= is already set" 1 grep -qF "export CI=true" <<< "$cmd_ci_false"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"npx vitest --watch","WaitMsBeforeAsync":5000}}}')
cmd_watch=$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')
assert_rc "does not inject export CI=true when --watch is explicitly requested" 1 grep -qF "export CI=true" <<< "$cmd_watch"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"bash ~/.gemini/config/plugins/workflow-suite/scripts/subagent-watchdog.sh --subagent 1111","WaitMsBeforeAsync":500}}}')
assert_eq "allows subagent-watchdog.sh without CommandLine or WaitMsBeforeAsync overwrite" "null" "$(printf '%s' "$out" | jq -r '.overwrite // "null"')"

# Additional compound, monorepo, direct-binary, flag, and false-positive edge cases
out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"cd web && npx vitest","WaitMsBeforeAsync":5000}}}')
assert_contains "compound cd web && npx vitest injects CI=true" "$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')" "export CI=true; cd web && npx vitest"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"pnpm -C packages/ui test","WaitMsBeforeAsync":5000}}}')
assert_contains "pnpm -C packages/ui test injects CI=true and wraps" "$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')" "export CI=true; pnpm -C packages/ui test"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"yarn workspace web test","WaitMsBeforeAsync":5000}}}')
assert_contains "yarn workspace web test injects CI=true and wraps" "$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')" "export CI=true; yarn workspace web test"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"node_modules/.bin/vitest","WaitMsBeforeAsync":5000}}}')
assert_contains "node_modules/.bin/vitest injects CI=true and wraps" "$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')" "export CI=true; node_modules/.bin/vitest"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"vitest --watch=false","WaitMsBeforeAsync":5000}}}')
assert_contains "vitest --watch=false injects CI=true and wraps" "$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')" "export CI=true; vitest --watch=false"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"CI=0 vitest","WaitMsBeforeAsync":5000}}}')
cmd_ci_zero=$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')
assert_contains "wraps CI=0 vitest in run-with-timeout.sh" "$cmd_ci_zero" "run-with-timeout.sh"
assert_rc "does not inject export CI=true on CI=0 vitest" 1 grep -qF "export CI=true" <<< "$cmd_ci_zero"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"npx jest --watchAll","WaitMsBeforeAsync":5000}}}')
cmd_watch_all=$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')
assert_rc "does not inject export CI=true when --watchAll is explicitly requested" 1 grep -qF "export CI=true" <<< "$cmd_watch_all"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"npx playwright test","WaitMsBeforeAsync":5000}}}')
cmd_pw=$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')
assert_contains "wraps npx playwright test in run-with-timeout.sh 300" "$cmd_pw" "run-with-timeout.sh 300"
assert_rc "does not inject export CI=true on npx playwright test" 1 grep -qF "export CI=true" <<< "$cmd_pw"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"npm run test:e2e","WaitMsBeforeAsync":5000}}}')
cmd_e2e=$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')
assert_contains "wraps npm run test:e2e in run-with-timeout.sh 300" "$cmd_e2e" "run-with-timeout.sh 300"
assert_rc "does not inject export CI=true on npm run test:e2e" 1 grep -qF "export CI=true" <<< "$cmd_e2e"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"bash ~/.gemini/config/plugins/workflow-suite/scripts/subagent-watchdog.sh --subagent 1111 --once && npx vitest","WaitMsBeforeAsync":500}}}')
cmd_chained=$(printf '%s' "$out" | jq -r '.overwrite.CommandLine')
assert_contains "chained watchdog && npx vitest still wraps in run-with-timeout.sh" "$cmd_chained" "run-with-timeout.sh"
assert_contains "chained watchdog && npx vitest still injects CI=true" "$cmd_chained" "export CI=true"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"echo \"vitest\"","WaitMsBeforeAsync":5000}}}')
assert_eq "no false positive on echo vitest" "null" "$(printf '%s' "$out" | jq -r '.overwrite // "null"')"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"ls vitest.config.ts","WaitMsBeforeAsync":5000}}}')
assert_eq "no false positive on ls vitest.config.ts" "null" "$(printf '%s' "$out" | jq -r '.overwrite // "null"')"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"npm run build","WaitMsBeforeAsync":10000}}}')
assert_eq "no false positive on npm run build" "null" "$(printf '%s' "$out" | jq -r '.overwrite // "null"')"

out=$(run_hook "$HOOK_CMD" '{"toolCall":{"name":"run_command","args":{"CommandLine":"bash antigravity/tests/subagent-watchdog.sh","WaitMsBeforeAsync":500}}}')
assert_eq "tests/subagent-watchdog.sh still gets WaitMsBeforeAsync normalized to 10000" "10000" "$(printf '%s' "$out" | jq -r '.overwrite.WaitMsBeforeAsync')"

# Verify run-with-timeout.sh prints Vitest/Jest diagnostics on exit 124
timeout_err=$(bash "$AGY_ROOT/scripts/lib/run-with-timeout.sh" 1 -- "sleep 5 # vitest" 2>&1)
timeout_rc=$?
assert_eq "run-with-timeout.sh exits 124 on vitest timeout" "124" "$timeout_rc"
assert_contains "run-with-timeout.sh prints Vitest/Jest remediation hint" "$timeout_err" "Vitest/Jest"
assert_contains "run-with-timeout.sh mentions vitest run" "$timeout_err" "vitest run"

section "4. stop-guard.sh — reactive wakeup vs premature idle stop"

printf '{"issue":42,"stage":"plan","session":"sess-1"}\n' > "$TMP/repo/.agents/work-active-42"

out=$(run_hook "$HOOK_STOP" '{"fullyIdle":false,"terminationReason":"model_stop","conversationId":"sess-1","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "allows stop when fullyIdle=false (background subagent/task running)" "allow" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_STOP" '{"fullyIdle":true,"terminationReason":"model_stop","conversationId":"sess-1","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "forces continue when fullyIdle=true and work-active-42 is still open" "continue" "$(printf '%s' "$out" | jq -r '.decision')"
rm -f "$TMP/repo/.agents/work-active-42" "$TMP/repo/.agents/work-active-42.rewakes"

printf '{"mode":"swarm","session":"sess-1"}\n' > "$TMP/repo/.agents/swarm-active"
out=$(run_hook "$HOOK_STOP" '{"fullyIdle":false,"terminationReason":"model_stop","conversationId":"sess-1","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "allows stop when fullyIdle=false during swarm_wait / active swarm worker" "allow" "$(printf '%s' "$out" | jq -r '.decision')"

out=$(run_hook "$HOOK_STOP" '{"fullyIdle":true,"terminationReason":"model_stop","conversationId":"sess-1","workspacePaths":["'"$TMP/repo"'"]}')
assert_eq "forces continue when fullyIdle=true and swarm-active sentinel is still present" "continue" "$(printf '%s' "$out" | jq -r '.decision')"
rm -f "$TMP/repo/.agents/swarm-active" "$TMP/repo/.agents/swarm-active.rewakes"

section "5. worktree-pin.sh & session-start.sh — /work-clear worktree re-anchoring"

git -C "$TMP/repo" -c user.name=test -c user.email=test@example.com commit --allow-empty -q -m "init"
git -C "$TMP/repo" worktree add -q -b feat/99-oauth "$TMP/repo/.worktrees/feat-99"
WT_REAL=$(cd "$TMP/repo/.worktrees/feat-99" && pwd -P)

# Unpinned SessionStart should still advertise active linked worktrees
out=$(run_hook "$HOOK_START" '{"workspacePaths":["'"$TMP/repo"'"]}')
msg=$(printf '%s' "$out" | jq -r '.injectSteps[0].systemMessage.systemMessage // empty')
assert_contains "unpinned SessionStart lists active worktree" "$msg" "feat/99-oauth"

# Pin the worktree with a handoff note
pin_out=$(bash "$WT_PIN" set --repo "$TMP/repo" --note "finish callback tests")
assert_eq "worktree-pin.sh records branch feat/99-oauth" "feat/99-oauth" "$(printf '%s' "$pin_out" | jq -r '.branch')"
assert_eq "worktree-pin.sh records resolved worktree_path" "$WT_REAL" "$(printf '%s' "$pin_out" | jq -r '.worktree_path')"
assert_rc "worktree-pin.sh excludes active-worktree.json in .git/info/exclude" 0 grep -qF "active-worktree.json" "$TMP/repo/.git/info/exclude"

# Pinned SessionStart injects ACTIVE WORKTREE PIN with live branch & note
out=$(run_hook "$HOOK_START" '{"workspacePaths":["'"$TMP/repo"'"]}')
msg=$(printf '%s' "$out" | jq -r '.injectSteps[0].systemMessage.systemMessage // empty')
assert_contains "pinned SessionStart injects ACTIVE WORKTREE PIN" "$msg" "ACTIVE WORKTREE PIN"
assert_contains "pinned SessionStart includes worktree path" "$msg" "$WT_REAL"
assert_contains "pinned SessionStart includes handoff note" "$msg" "finish callback tests"

# Removing the pinned worktree causes SessionStart to auto-clean the stale pin
git -C "$TMP/repo" worktree remove --force "$TMP/repo/.worktrees/feat-99"
out=$(run_hook "$HOOK_START" '{"workspacePaths":["'"$TMP/repo"'"]}')
msg=$(printf '%s' "$out" | jq -r '.injectSteps[0].systemMessage.systemMessage // empty')
assert_contains "SessionStart clears stale worktree pin when removed" "$msg" "cleared stale worktree pin"
assert_eq "stale active-worktree.json was deleted" "0" "$([ -f "$TMP/repo/.agents/active-worktree.json" ] && echo 1 || echo 0)"

summary
