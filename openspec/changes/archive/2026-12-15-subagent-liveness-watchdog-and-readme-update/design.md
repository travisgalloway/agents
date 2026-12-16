# Design

## Context

See `proposal.md` for motivation. Antigravity's `workflow-suite` enforces a strict zero-tool-call reactive wakeup discipline (`pre-manage-polling.sh` blocks tight `schedule()` loops and repeated `manage_subagents(list)`/`manage_task(status)` calls). While this eliminates token-burning polling loops, it leaves autonomous orchestrators blind if a subagent silently stalls or if a JS/TS test runner (`vitest` / `jest`) enters interactive watch mode or hangs on open handles.

## Goals / Non-Goals

**Goals:**
- Prevent Vitest/Jest watch-mode hangs before they start (`CI=true` injection + expanded monorepo/prefixed test-runner detection in `pre-run-command.sh`).
- Provide zero-LLM-turn background liveness polling (`subagent-watchdog.sh`) that automatically wakes the parent orchestrator via Antigravity's native background-task `<SYSTEM_MESSAGE>` if a subagent stalls, enters watch mode, or hits max runtime.
- Allow safe, immediate `manage_subagents(Action: "kill")` in `pre-manage-polling.sh` once the watchdog confirms a stall, without weakening guards against premature kills or tight polling loops.
- Keep `README.md` accurate with Antigravity as primary daily driver (as of Nov 2026) and `claude/` clearly marked stale.

**Non-Goals:**
- Re-enabling tight LLM-turn polling (`schedule(DurationSeconds: 10)` or repeated `manage_subagents(list)`).
- Replacing Antigravity's native reactive wakeup mechanism when subagents are healthy.
- Updating or maintaining the stale `claude/` skill suite.

## Architecture & Flow

```mermaid
sequenceDiagram
    participant O as Orchestrator (Neon)
    participant S as Subagent (work-exec)
    participant H as pre-run-command.sh
    participant W as subagent-watchdog.sh (bg task)

    O->>S: invoke_subagent(...) -> sub_id
    O->>W: run_command(subagent-watchdog.sh --subagent sub_id, WaitMsBeforeAsync=500)
    Note over O: Ends turn with zero tool calls (reactive wakeup)

    S->>H: run_command("pnpm --filter web test")
    H-->>S: Overwrite: CI=true + run-with-timeout.sh 180

    loop Every --interval (30s) while healthy (0 LLM turns)
        W->>W: Check parent transcript for completion/kill
        W->>W: Stat subagent transcript.jsonl & tasks/*.log
        W->>W: Scan active task logs for Vitest/Jest watch-mode prompts
    end

    alt Normal completion
        S-->>O: <SYSTEM_MESSAGE> sender=sub_id
        W-->>W: Sees sender=sub_id in parent transcript -> exit 0
        O->>S: manage_subagents(kill, [sub_id])
    else Watch-mode hang (>=30s) or Stall (>=300s) or Timeout (>=1800s)
        W-->>O: <SYSTEM_MESSAGE> exit 1/2/3 (SUBAGENT_STALLED / SUBAGENT_STUCK_WATCH_MODE / SUBAGENT_TIMEOUT)
        O->>S: manage_subagents(kill, [sub_id]) (allowed by pre-manage-polling.sh)
        O->>O: Sweep orphans & escalate/retry with diagnostics
    end
```

## Decisions

### 1. Background bash watchdog (`subagent-watchdog.sh`) vs. LLM-turn cron polling
- **Decision:** Run a single background `bash` script (`subagent-watchdog.sh`) per long-running subagent with `WaitMsBeforeAsync: 500`, relying on Antigravity's background-task completion `<SYSTEM_MESSAGE>` to wake the orchestrator only on stall/watch-mode/timeout.
- **Rationale:** Costs 0 LLM turns and 0 tokens while the subagent is healthy, never trips tight-polling guards, observes both `transcript.jsonl` and `tasks/*.log` directly on disk, and delivers a rich diagnostic snapshot (last transcript lines, task log tail, running test PIDs) in the wakeup message.
- **Alternative considered:** Recurring `schedule(CronExpression: "*/5 * * * *")` waking the parent every 5 minutes. Rejected as primary mechanism because it burns parent context/turns even when healthy and competes with `pre-manage-polling.sh`. (`subagent-watchdog.sh --once` still supports on-demand synchronous checks if ever needed.)

### 2. Dual-layer Vitest hang defense (Prevention + Fast Detection)
- **Decision:** Inject `CI=true` in `pre-run-command.sh` for JS/TS test commands (when `CI=` and `--watch`/`watch` are absent) AND detect watch-mode strings (`Waiting for file changes`, `press h to show help`, `Watch Usage`) in `subagent-watchdog.sh` after `--watch-grace` (30s).
- **Rationale:** `CI=true` stops 95%+ of Vitest watch-mode hangs immediately (including `npm test` / `pnpm --filter X test` scripts that wrap `vitest`). Fast detection in the watchdog catches edge cases where a project's script explicitly invokes watch mode or ignores `CI=true`.

### 3. Narrow exemption in `pre-manage-polling.sh` for watchdog-confirmed stalls
- **Decision:** In `pre-manage-polling.sh` §2a (premature kill guard), allow `manage_subagents(Action: "kill")` for `<cid>` if the parent transcript contains `SUBAGENT_(STALLED|STUCK_WATCH_MODE|TIMEOUT)` alongside `<cid>`.
- **Rationale:** Preserves the premature-kill guard for healthy subagents while ensuring the orchestrator is never blocked from recovering a confirmed-hung subagent.

### 4. Keeping `work/SKILL.md` and `backlog/SKILL.md` under 24,000 bytes
- **Decision:** Document the detailed watchdog CLI flags and recovery protocol in `rules/AGENTS.md` and `rules/backlog-orchestration.md`, and add concise 2–3 line dispatch/recovery hooks in `skills/{work,backlog,work-spec,backlog-spec,automerge}/SKILL.md`.
- **Rationale:** `work/SKILL.md` (~23.4 KB) and `backlog/SKILL.md` (~23.1 KB) sit close to Antigravity's 24,000-byte skill body cap enforced by `lint-skills-and-agents.sh`.

## Risks / Trade-offs

- **[Parent transcript auto-discovery latency on large brain dirs]** → Support explicit `--parent-id <id>` / `--parent-transcript <path>` flags, and when auto-discovering, restrict search to recent `transcript.jsonl` files modified within the last 24 hours.
- **[`CI=true` breaking a command that intentionally tests watch mode]** → Skip `CI=true` injection whenever the command already contains `CI=` or `--watch` / `vitest watch`.
- **[Watchdog lingering briefly after subagent completes]** → Use a short default check interval (`30s`, configurable) and instruct orchestrators to kill the watchdog task (`manage_task(Action: "kill")`) or let it self-exit `0` on its next tick once `sender=<sub_id>` arrives.
