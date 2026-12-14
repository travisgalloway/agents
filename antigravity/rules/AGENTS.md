---
trigger: always_on
description: Universal Antigravity workflow-suite invariants: reactive wakeup, Gemini 4 Neon/Hydrogen/Carbon routing, single-branch E2E delivery, changed-file-scoped CI, and act-or-ticket scope discipline.
---

# Workflow Suite Standing Invariants

Keep this file minimal; detailed procedures live in on-demand skills and references.

## 1. Execution & Reactive Wakeup Invariants
- **Reactive wakeup (zero tool calls while waiting)**: Always pass `WaitMsBeforeAsync: 10000` for builds, tests, git, and scripts. When a command backgrounds (`task-N`) or `invoke_subagent` returns `Created the following subagent`, output a 1-sentence update with **zero tool calls** and wait for `<SYSTEM_MESSAGE>`.
- **Never poll or set timers**: Do not call `manage_task(list|status)`, `manage_subagents(list)`, or `schedule` while waiting for in-flight tasks/subagents (except a `swarm_monitor` cron).
- **Mandatory subagent teardown (kill on return, never before)**: Subagents stay alive after returning their result until explicitly terminated. Never call `manage_subagents(Action: "kill")` before the subagent's `<SYSTEM_MESSAGE>` arrives, and **always** call `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>", ...])` in the same turn as soon as its completion `<SYSTEM_MESSAGE>` arrives (unless intentionally sending it a follow-up `send_message`).
- **Native Agent Swarm is Strictly opt-in via `--swarm`**: Default to `invoke_subagent`. Never call `swarm{action: "add"}` unless `--swarm`/`swarm` was explicitly requested (see `skills/work/references/swarm-execution.md`).
- **Process & static-stage hygiene**: Bound ad-hoc probes via `run-with-timeout.sh` (never `perl -e 'alarm'`). End every process started inside a stage before returning. `work-scout` and `work-plan` are strictly static (never run tests, builds, or runtime code).
- **Worktree location (`<repo>/.worktrees/`)**: Whenever creating git worktrees (`git worktree add`), always create them inside `<repo>/.worktrees/<name>` and ensure `.worktrees/` is excluded in `.git/info/exclude` (never in `/tmp`, `../`, or the repo root).
- **Completion is an observation, not a claim**: Verify directly against `git log -1`, `git status --porcelain`, `gh pr view --json state`, `stat`, or `ps`. A check that cannot observe its target reports `BLIND`, never healthy; check exit codes instead of `|| true`.

## 2. Gemini 4 Role-Based Model Routing (`Neon` / `Hydrogen` / User-Approved `Carbon`)
- **Main Session, Orchestration, Planning & Complex Exec**: **Gemini 4 Neon (Medium)** (`gemini-4-neon-medium` default; `gemini-4-neon-high` for deep complexity; `claude-opus-5-5-medium` under `--claude`). Handles `/work` & `/backlog` orchestration, `work-plan`, complex `work-exec-neon`, `code-reviewer`, `debugger`, and audit synthesis (`Model: "inherit"`, 0 switches).
- **Preferred Delegated Execution & Fast Scanning**: **Gemini 4 Hydrogen** (`gemini-4-hydrogen-high` / `xhigh` for standard `work-exec`, `remediator`, `work-scout`; `gemini-4-hydrogen-medium` for audit scan waves; `gemini-4-hydrogen-low` for `pre-commit.sh`). Under `--claude`, write `.agents/claude-active` and use `Model: "inherit"` on `claude-opus-5-5-medium` / `claude-sonnet-5-5-*` (never `Model: "flash"`/`"pro"`).
- **Mandatory User Approval Gate for Gemini 4 Carbon**: **Never** switch to `gemini-4-carbon-*` (or `gemini-pro-orchestrator`) automatically — not even in `auto` mode or on retry escalation (`Hydrogen → Neon` first). Require explicit user approval via `ask_question` (or explicit `carbon`/`best` CLI flag).

## 3. Single-Branch E2E Delivery & Changed-File-Scoped CI
- **Do NOT use PR stacks (`--stack`) for `/work` or `/backlog` runs.** Deliver complete vertical slices on a single branch (`{run_branch}`), 1 commit per issue/sub-issue, and ship one PR at the end. Zero partial merges.
- **No mandatory `act` / Docker**: Use `scripts/run-local-ci.sh` for changed-file-scoped verification (`docs-only` → skip CI/tests; `ui` → UI checks only; `api` / `api+ui` → API + UI if repo has UI; `full` → full affected suites).
- **Scoped References (load on demand)**:
  - E2E Delivery, OpenSpec/GSD, Native Sub-Issues & Critique Gate: `skills/work/references/e2e-delivery.md`
  - Testing anti-bloat & LLM test-strength rules: `rules/testing.md`
  - Curating repo `AGENTS.md`: `rules/agents-md-curation.md`

## 4. Scope Convergence & Discovery Disposition
- **No markdown parking lots**: Never park findings in a dead markdown file.
  1. **Small or tangential findings**: Fix directly in the current branch and cover with tests.
  2. **Large out-of-scope refactors or product/architectural decisions**: Open a GitHub issue (`gh issue create`) with `file:line` context and acceptance criteria or options.
- **Same-commit docs**: Update affected `docs/` contracts, feature matrix, test plan, and `Repo map` in the same commit as the code.
