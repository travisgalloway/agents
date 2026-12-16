# Tasks

## 1. Test-Runner Hang Prevention (`pre-run-command.sh` & `run-with-timeout.sh`)

- [x] 1.1 Update `antigravity/scripts/hooks/pre-run-command.sh` to detect monorepo/prefixed JS/TS test commands (`pnpm --filter`, `pnpm -C`, `npm --prefix`, `yarn --cwd`, `pnpm exec`, `npm exec`, `node_modules/.bin/vitest|jest`, leading `ENV=val`), inject `CI=true` when `CI=` and `--watch`/`watch` are absent, and exclude `subagent-watchdog.sh` from timeout wrapping; verify with unit tests in `antigravity/tests/hooks-guards.sh`.
- [x] 1.2 Update `antigravity/scripts/lib/run-with-timeout.sh` to print Vitest/Jest watch-mode and open-handle diagnostics when a JS/TS test command times out (exit `124`); verify via a short timeout test in `antigravity/tests/hooks-guards.sh`.

## 2. Subagent Liveness Watchdog & Hook Recovery

- [x] 2.1 Create executable `antigravity/scripts/subagent-watchdog.sh` supporting `--subagent`, `--parent-id`, `--parent-transcript`, `--workspace`, `--interval`, `--stall-threshold`, `--watch-grace`, `--max-runtime`, and `--once`, with clean completion exit (`0`), stall detection (`1`), watch-mode hang detection (`2`), max-runtime timeout (`3`), and missing subagent detection (`4`); verify via new test suite `antigravity/tests/subagent-watchdog.sh` wired into `antigravity/tests/run-all.sh`.
- [x] 2.2 Update `antigravity/scripts/hooks/pre-manage-polling.sh` to allow `manage_subagents(Action: "kill")` immediately when the parent transcript records `SUBAGENT_STALLED`, `SUBAGENT_STUCK_WATCH_MODE`, or `SUBAGENT_TIMEOUT` for that subagent ID, while preserving premature-kill blocks for healthy subagents; verify with unit tests in `antigravity/tests/hooks-guards.sh`.

## 3. Autonomous Workflow Rules & Skill Integration

- [x] 3.1 Update `antigravity/rules/AGENTS.md`, `antigravity/rules/backlog-orchestration.md`, and autonomous workflow skills (`antigravity/skills/{work,backlog,work-spec,backlog-spec,automerge}/SKILL.md`) to document launching `subagent-watchdog.sh` alongside long-running subagents and recovering on stall/watch-mode alerts; verify all skills pass `antigravity/tests/lint-skills-and-agents.sh` (including the 24,000-byte body limit and `agy plugin validate --strict`).

## 4. Repository Documentation (`README.md`)

- [x] 4.1 Rewrite `README.md` to reflect the current repository state: Antigravity (`antigravity/` `workflow-suite` plugin) as the primary daily driver as of Nov 2026 with accurate layout, install (`install/antigravity.sh`), validation, and test instructions, and clearly mark `claude/` skills and configuration as stale; verify all referenced paths exist on disk.

## 5. End-to-End Verification

- [x] 5.1 Run `bash antigravity/tests/lint-skills-and-agents.sh`, `bash antigravity/tests/hooks-guards.sh`, `bash antigravity/tests/subagent-watchdog.sh`, and `bash install/antigravity.sh install --dry-run` (plus `agy plugin validate antigravity --strict`) and confirm all pass cleanly.

## Workflow follow-up

- Run adversarial flow verification, remediation, and workflow documentation (Stage 3).
- Run code review and fix all findings (Stage 4).
- Sync delta specs to main specs (`openspec validate --specs`) and archive the change (Stage 5).
