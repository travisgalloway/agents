# subagent-liveness-watchdog Specification

## Purpose

Provides zero-LLM-turn background liveness polling, interactive watch-mode hang detection, stall/timeout diagnostics, and hook-authorized recovery for subagents spawned by autonomous and long-running Antigravity workflows.

## Requirements

### Requirement: Background subagent liveness polling
The system SHALL provide an executable `antigravity/scripts/subagent-watchdog.sh` script that monitors an in-flight subagent's activity (transcript and background task logs) on a configurable polling interval without consuming LLM turns while the subagent is making progress.

#### Scenario: Subagent completes normally
- **WHEN** the watchdog is monitoring `--subagent <id>` and the parent transcript records `sender=<id> ` or `Successfully killed` for `<id>`
- **THEN** the watchdog exits with status `0` and reports `SUBAGENT_COMPLETED`

#### Scenario: Subagent is actively making progress
- **WHEN** the subagent's `transcript.jsonl` or `.system_generated/tasks/*.log` files advance in size or modification time before `--stall-threshold` elapses
- **THEN** the watchdog resets its idle timer and continues waiting silently without waking the parent orchestrator

#### Scenario: Subagent stalls with no progress
- **WHEN** neither the subagent's transcript nor its task logs advance for at least `--stall-threshold` seconds (default `300`)
- **THEN** the watchdog exits with status `1`, prints `SUBAGENT_STALLED` along with the subagent ID, idle duration, last transcript entries, active task log tail, and matching workspace test processes

#### Scenario: Subagent exceeds maximum runtime ceiling
- **WHEN** total elapsed monitoring time reaches `--max-runtime` seconds (default `1800`) before the subagent completes
- **THEN** the watchdog exits with status `3`, prints `SUBAGENT_TIMEOUT`, and includes the diagnostic snapshot

### Requirement: Fast detection of interactive watch-mode hangs
The watchdog SHALL inspect the subagent's active background task logs for known interactive test-runner watch-mode prompts (including Vitest `Waiting for file changes` / `press h to show help` and Jest `Watch Usage`) and alert rapidly when output stops advancing.

#### Scenario: Vitest or Jest enters watch mode inside a subagent
- **WHEN** an active subagent task log matches a watch-mode prompt and does not advance for at least `--watch-grace` seconds (default `30`)
- **THEN** the watchdog exits with status `2` and prints `SUBAGENT_STUCK_WATCH_MODE` with the offending task log tail and remediation hint before `--stall-threshold` is reached

### Requirement: Synchronous one-shot health inspection
The watchdog SHALL support a `--once` mode that evaluates a subagent's current liveness state immediately and exits without looping.

#### Scenario: On-demand liveness check via `--once`
- **WHEN** `subagent-watchdog.sh --subagent <id> --once` is invoked
- **THEN** it reports one of `SUBAGENT_COMPLETED` (exit `0`), `SUBAGENT_ACTIVE` (exit `0`), `SUBAGENT_STALLED` (exit `1`), `SUBAGENT_STUCK_WATCH_MODE` (exit `2`), or `SUBAGENT_MISSING` (exit `4`)

### Requirement: Hook-authorized kill after watchdog stall alert
The `pre-manage-polling.sh` hook SHALL permit `manage_subagents(Action: "kill")` for an in-flight subagent whose ID has been flagged in the parent transcript with `SUBAGENT_STALLED`, `SUBAGENT_STUCK_WATCH_MODE`, or `SUBAGENT_TIMEOUT`, even if the subagent was spawned less than 600 seconds ago and has not sent a completion `<SYSTEM_MESSAGE>`, while continuing to block premature kills of healthy subagents and tight polling loops.

#### Scenario: Watchdog alerts stall and orchestrator kills subagent
- **WHEN** the parent transcript contains `SUBAGENT_STALLED`, `SUBAGENT_STUCK_WATCH_MODE`, or `SUBAGENT_TIMEOUT` referencing `<sub_id>` and the orchestrator calls `manage_subagents(Action: "kill", ConversationIds: ["<sub_id>"])`
- **THEN** `pre-manage-polling.sh` returns `{"decision":"allow"}`

#### Scenario: Orchestrator attempts premature kill without watchdog alert
- **WHEN** the parent transcript contains no completion `<SYSTEM_MESSAGE>` and no watchdog stall alert for `<sub_id>` spawned within 600 seconds
- **THEN** `pre-manage-polling.sh` returns `{"decision":"deny"}`

### Requirement: Autonomous workflow integration
Autonomous and long-running workflow skills (`/work`, `/backlog`, `/work-spec`, `/backlog-spec`, `/automerge`) and standing workflow rules (`rules/AGENTS.md`, `rules/backlog-orchestration.md`) SHALL document launching `subagent-watchdog.sh` alongside long-running subagents and recovering cleanly when it reports a stall or watch-mode hang, while keeping every `SKILL.md` body within Antigravity's 24,000-byte limit.

#### Scenario: Long-running workflow dispatches subagent with watchdog
- **WHEN** an orchestrator in `/work`, `/backlog`, `/work-spec`, `/backlog-spec`, or `/automerge` dispatches a long-running subagent
- **THEN** the workflow instructions specify launching `subagent-watchdog.sh` in the background (`WaitMsBeforeAsync: 500`), ending the turn with zero further tool calls, killing the watchdog or letting it exit on normal completion, and killing/sweeping/retrying the subagent on watchdog stall wakeup
