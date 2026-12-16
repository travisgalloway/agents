---
name: code-review
description: Perform automated senior code review on staged or recent git changes (model-independent via inherit/flash/pro; optional opt-in --swarm 3-specialist review).
---

# Code Review Skill

Perform an automated, senior-level quality, security, and architecture review on staged (or working-tree) git changes.

## Model & Tier Routing (`inherit` / `flash` / `pro` & Opt-In `--swarm`)
Optional flags (`/code-review [inherit|flash|pro] [--swarm]`):
- **Default (`inherit`)**: `code-reviewer` with `Model: "inherit"` (uses the active session's model for architectural, security, and quality review).
- **Fast (`flash`)**: `code-reviewer` with `Model: "flash"` for fast contract/test review.
- **Deep (`pro`)**: `code-reviewer` with `Model: "pro"` for complex security, concurrency, or architectural review.
- **Opt-In Swarm (`/code-review --swarm` — OFF by default)**: Because Agent Swarms burn tokens quickly, **only** launch a swarm when `--swarm` (or `swarm`) is explicitly passed. Launches a 3-specialist native **Agent Swarm** (`workspace: "inherit"`) in parallel (leaving `model` unset so workers inherit the session model):
  1. `security-concurrency` — authz, injection, secrets, trust boundaries, race conditions, and subtle invariants.
  2. `architecture-design` — module layering, interface design, error handling, and resource lifecycle.
  3. `contracts-tests` — API/schema compatibility, living-doc sync, and test coverage verification.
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
