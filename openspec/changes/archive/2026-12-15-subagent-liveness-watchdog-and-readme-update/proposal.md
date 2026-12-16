# Proposal

## Why

Autonomous and long-running Antigravity workflows (`/work`, `/backlog`, `/work-spec`, `/backlog-spec`, `/automerge`) rely on reactive wakeup while waiting on subagents, which causes orchestrators to hang indefinitely when a subagent gets stuck in a test suite — especially `vitest` entering interactive watch mode or hanging on open handles. Meanwhile, the repository's top-level `README.md` still claims Claude Code is the active setup and Antigravity is reserved, even though Antigravity has been the primary daily driver since Nov 2026 and the `claude/` skills are now stale.

## What Changes

- Add a dedicated `antigravity/scripts/subagent-watchdog.sh` script that polls an in-flight subagent's transcript and background task logs without burning LLM turns, fast-detects interactive watch-mode hangs (Vitest/Jest), alerts on general stalls or max-runtime ceilings, and exits cleanly once the subagent completes.
- Update `antigravity/scripts/hooks/pre-run-command.sh` and `antigravity/scripts/lib/run-with-timeout.sh` to:
  - Detect monorepo/prefixed JS/TS test commands (`pnpm --filter`, `pnpm -C`, `npm --prefix`, `yarn --cwd`, `pnpm exec`, `npm exec`, `node_modules/.bin/vitest`, and leading `ENV=val` prefixes).
  - Automatically inject `CI=true` on Vitest/Jest/package-manager test invocations (when `CI=` and `--watch` are not explicitly set) so Vitest never enters interactive watch mode.
  - Exclude `subagent-watchdog.sh` from `run-with-timeout.sh` auto-wrapping.
  - Surface Vitest/Jest watch-mode and open-handle diagnostic hints on timeout in `run-with-timeout.sh`.
- Update `antigravity/scripts/hooks/pre-manage-polling.sh` so killing a subagent that `subagent-watchdog.sh` has flagged as `SUBAGENT_STALLED`, `SUBAGENT_STUCK_WATCH_MODE`, or `SUBAGENT_TIMEOUT` in the parent transcript is allowed immediately (bypassing the 600s premature-kill cooldown), while preserving tight-polling loop guards.
- Wire the subagent liveness watchdog protocol into autonomous workflow rules and skills (`antigravity/rules/AGENTS.md`, `antigravity/rules/backlog-orchestration.md`, `antigravity/skills/work/SKILL.md`, `antigravity/skills/backlog/SKILL.md`, `antigravity/skills/work-spec/SKILL.md`, `antigravity/skills/backlog-spec/SKILL.md`, `antigravity/skills/automerge/SKILL.md`).
- Add comprehensive automated tests covering `subagent-watchdog.sh` (active, completed, watch-mode hang, stall, timeout, `--once` mode), `pre-run-command.sh` (`CI=true` injection and monorepo/prefixed Vitest wrapping), and `pre-manage-polling.sh` (watchdog-confirmed kill allowance).
- Rewrite `README.md` to reflect the current repository state: Antigravity (`antigravity/` `workflow-suite` plugin) as the primary daily driver as of Nov 2026, accurate installation/testing/layout docs, and a clear notice that `claude/` skills and configuration are stale.

## Capabilities

### New Capabilities

- `subagent-liveness-watchdog`: Zero-LLM-turn background liveness polling, watch-mode hang detection, stall/timeout diagnostics, and hook-authorized recovery for autonomous workflow subagents.
- `test-runner-hang-prevention`: Pre-command hook normalization (`CI=true` injection, monorepo/prefixed test command detection) and timeout diagnostics preventing Vitest/Jest watch-mode and open-handle hangs.
- `repository-documentation`: Up-to-date top-level repository documentation reflecting Antigravity as the primary daily driver as of Nov 2026 and marking `claude/` skills as stale.

### Modified Capabilities

<!-- None: this is the initial OpenSpec specification set for this repository. -->

## Impact

- `antigravity/scripts/subagent-watchdog.sh` (new)
- `antigravity/scripts/hooks/pre-run-command.sh`
- `antigravity/scripts/hooks/pre-manage-polling.sh`
- `antigravity/scripts/lib/run-with-timeout.sh`
- `antigravity/rules/AGENTS.md`
- `antigravity/rules/backlog-orchestration.md`
- `antigravity/skills/{work,backlog,work-spec,backlog-spec,automerge}/SKILL.md`
- `antigravity/tests/hooks-guards.sh` and `antigravity/tests/subagent-watchdog.sh` (wired into `antigravity/tests/run-all.sh`)
- `README.md`
