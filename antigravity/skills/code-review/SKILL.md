---
name: code-review
description: Perform automated senior code review on staged or recent git changes using Neon Medium / Opus Medium by default (Hydrogen High for fast contract/test review; Carbon only with explicit user approval; optional opt-in --swarm review).
---

# Code Review Skill

Perform an automated, senior-level quality, security, and architecture review on staged (or working-tree) git changes.

## Model & Effort Routing (Role-Based `Neon` / `Hydrogen` / User-Approved `Carbon`, `--claude`, & Opt-In `--swarm`)
Optional flags (`/code-review [--claude] [neon|neon-high|hydrogen|hydrogen-xhigh|carbon|better|best|good|opus|opus-high|sonnet] [--swarm]`):
- **Model Family (`Gemini` Default vs. `--claude`)**:
  - **Default (`Gemini`)**: **Architectural & Quality Review (`neon` / `better` — default)** = `gemini-4-neon-medium` (`code-reviewer` on `Model: "inherit"`, or `gemini-4-neon-high` for `neon-high`); **Fast Contract & Test Review (`hydrogen` / `hydrogen-high` / `good`)** = `gemini-4-hydrogen-high`; **Deep Security & Concurrency (`carbon` / `best` — USER APPROVAL REQUIRED)** = `gemini-4-carbon-medium` only when explicitly passed by the user or approved via `ask_question`.
  - **Opt-In `--claude` (or `opus` / `opus-high` / `sonnet` — uses Claude credits)**: Switch session via `swarm{action: "model", model: "..."}` (never `Model: "flash"`/`"pro"`):
    - **Default (`--claude` / `opus`)**: `claude-opus-5-5-medium` (**Claude Opus 5.5 Medium**).
    - **Complex (`--claude carbon` / `best` / `opus-high`)**: `claude-opus-5-5-high` (**Claude Opus 5.5 High**).
    - **Fast (`--claude hydrogen` / `good` / `sonnet`)**: `claude-sonnet-5-5-medium` (**Claude Sonnet 5.5 Medium**).
- **Opt-In Swarm (`/code-review [--claude] --swarm` — OFF by default)**: Because Agent Swarms burn tokens quickly, **only** launch a swarm when `--swarm` (or `swarm`) is explicitly passed. Launches a 3-specialist native **Agent Swarm** (`workspace: "inherit"`) in parallel:
  1. `security-concurrency` (`"gemini-4-neon-high"` default, `"gemini-4-carbon-medium"` only if user explicitly passed `carbon`/`best` or approved, or `"claude-opus-5-5-high"` under `--claude`) — authz, injection, secrets, trust boundaries, race conditions, and subtle invariants.
  2. `architecture-design` (`"gemini-4-neon-medium"` default, or `"claude-opus-5-5-medium"` under `--claude`) — module layering, interface design, error handling, and resource lifecycle.
  3. `contracts-tests` (`"gemini-4-hydrogen-high"` default, or `"claude-sonnet-5-5-medium"` under `--claude`) — API/schema compatibility, living-doc sync, and test coverage verification.
  Specialists post structured findings on the board (`@coordinator`), coordinator deduplicates and presents one unified report, then retires the workers (`swarm{action: "kill"}`).

- **Subagent Teardown**: Whenever a caller dispatches `code-reviewer` via `invoke_subagent`, end the spawn turn with zero tool calls and call `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` as soon as its completion `<SYSTEM_MESSAGE>` arrives so the reviewer does not remain idle.

## Step 1: Discover Diff
1. Check for staged changes (`git diff --cached`); if empty, inspect unstaged changes (`git diff`), or `git diff HEAD~1` when reviewing the latest commit.
2. If no changes exist, report nothing to review and return an empty `findings` list.

## Step 2: Systematic Review Standards
Analyze the diff against core engineering standards:
- **Correctness & Concurrency**: Logic errors, inverted conditions, off-by-one errors, race conditions, unawaited async, unhandled null/exceptions.
- **Security Vulnerabilities**: Hardcoded credentials/tokens, missing handler authorization, injection flaws (SQL, command, XSS), unvalidated external inputs.
- **Breaking Changes**: Incompatible API signatures, database schema breakage without migration, contract drift against `docs/contracts/`.
- **Resource & Performance**: Unclosed resources (files, sockets, DB connections, spawned PIDs), memory leaks, N+1 queries.
- **Test & Maintainability**: Complex new logic lacking test coverage, dead code, missing `docs/feature-matrix.md` or `docs/test-plan.md` updates.

## Step 3: Severity Classification
- **`high`** (Blocker): Security vulnerabilities, data corruption risks, crashers, build/syntax breakages, critical regressions.
- **`medium`** (Warning): Unhandled edge cases, missing error boundaries, potential memory/performance leaks, missing tests.
- **`low`** (Suggestion): Code style, readability improvements, minor refactorings.

## Step 4: Format Structured Findings
Populate structured findings with `file`, `line` (integer), `severity` (`"low"` | `"medium"` | `"high"`), `message`, `suggestion`, and overall `summary`.
