# test-runner-hang-prevention Specification

## Purpose

Prevents JavaScript/TypeScript test runners (especially Vitest and Jest) from entering interactive watch mode or bypassing wall-clock timeouts when invoked with monorepo filters, package-manager exec wrappers, or leading environment variables.

## Requirements

### Requirement: Automatic non-interactive `CI=true` injection for JS/TS test runners
The `pre-run-command.sh` hook SHALL inject `CI=true` when wrapping Vitest, Jest, or package-manager test commands (`npm`, `pnpm`, `yarn`, `bun`) unless `CI=` or an explicit watch flag (`--watch`, `watch`) is already present in the command.

#### Scenario: Bare `npx vitest` command
- **WHEN** an agent invokes `run_command` with `CommandLine: "npx vitest"` or `"pnpm vitest"`
- **THEN** `pre-run-command.sh` rewrites `CommandLine` to set `CI=true` and wrap the command in `run-with-timeout.sh` so Vitest executes in single-run mode instead of hanging in watch mode

#### Scenario: Command already specifies `CI=` or explicit `--watch`
- **WHEN** an agent invokes `run_command` with `CI=false vitest` or `npx vitest --watch`
- **THEN** `pre-run-command.sh` does not override the explicit `CI=` assignment or watch flag

### Requirement: Monorepo and prefixed test-runner detection
The `pre-run-command.sh` hook SHALL detect and timeout-wrap test runner commands invoked via monorepo filter/directory flags (`pnpm --filter`, `pnpm -C`, `npm --prefix`, `yarn --cwd`), exec wrappers (`pnpm exec vitest`, `npm exec vitest`), direct binaries (`node_modules/.bin/vitest`, `node_modules/.bin/jest`), and leading environment variable assignments (`NODE_ENV=test vitest`).

#### Scenario: Monorepo filtered Vitest invocation
- **WHEN** an agent invokes `run_command` with `pnpm --filter web test` or `NODE_ENV=test pnpm exec vitest`
- **THEN** `pre-run-command.sh` injects `CI=true` and wraps the command in `run-with-timeout.sh` with `WaitMsBeforeAsync: 10000`

#### Scenario: Watchdog script excluded from test timeout wrapping
- **WHEN** an orchestrator invokes `subagent-watchdog.sh` via `run_command`
- **THEN** `pre-run-command.sh` allows the command without wrapping it in `run-with-timeout.sh` and preserves its requested `WaitMsBeforeAsync`

### Requirement: Vitest and Jest timeout diagnostics
When `run-with-timeout.sh` terminates a timed-out command whose command string or hung process tree indicates Vitest, Jest, or Node test workers, it SHALL emit actionable diagnostics referencing watch mode (`CI=true` / `vitest run`), open handles/timers/servers, and worker pool cleanup.

#### Scenario: Timed-out Vitest command prints Vitest-specific diagnostics
- **WHEN** `run-with-timeout.sh` kills a command containing `vitest` after its timeout elapses
- **THEN** stderr includes exit code `124` notice plus Vitest-specific remediation guidance (non-watch `vitest run` / `CI=true` and open-handle teardown)
