---
trigger: model_decision
description: Orchestrator vs. worker separation, single-branch execution (one commit per issue, tests per issue, single PR at end of run), Gemini 4 role-based routing (Neon default orchestrator, planning & complex execution; Hydrogen preferred for delegated execution & fast scan; Carbon strictly gated behind user approval), and handoff contracts for /work and /backlog.
---

# Backlog & Work Execution: Single-Branch Pipeline, Role-Based Model Routing, & Context Preservation

When executing an issue queue specified in GitHub issues or driven by `/backlog` and `/work`:

## Orchestrator vs. Worker Separation & Context-Churn Reduction
To prevent context exhaustion in multi-issue workflows, avoid unnecessary token spend, and minimize GitHub Actions runner minutes:
1. **The Main Agent Session is Strictly a Lightweight Orchestrator** (Default **Gemini 4 Neon Medium** `gemini-4-neon-medium` in default Gemini runs, **Orchestrator (Neon)** `gemini-pro-orchestrator-neon` when `--swarm` / `swarm` is explicitly passed, or **Claude Opus 5.5 Medium** `claude-opus-5-5-medium` when `--claude` is passed):
   - The main session manages argument parsing, issue/Story/sub-issue enumeration, dependency ordering, user confirmations via `ask_question`, Planning Validator dispatch, subagent dispatch (or Swarm coordination **only** when `--swarm` / `swarm` is explicitly passed), reactive waiting (zero-tool-call subagent wakeup, or `swarm_wait` under `--swarm`), changed-file-scoped deterministic checks, the **5-subagent Pre-Merge Critique Gate**, single-PR shipping, and OpenSpec archival / `.planning/` cleanup.
   - The main session must never view application source files, search the codebase, run build or test commands, or inspect diffs.
   - **Neon Orchestration & Planning + Hydrogen Subagent Delegation**: Keep the coordinator session on **Gemini 4 Neon (Medium)** (`gemini-4-neon-medium`) so `work-plan` and complex `work-exec-neon` run directly on Neon via `Model: "inherit"` with zero switches. When delegating standard execution (`work-exec`), scouting (`work-scout`), or remediation (`remediator`) to **Gemini 4 Hydrogen**, switch the session via `swarm{action: "model", model: "gemini-4-hydrogen-high"}` (or `gemini-4-hydrogen-xhigh` / `gemini-4-hydrogen-medium`) right before `invoke_subagent(..., Model: "inherit")` and restore `gemini-4-neon-medium` on the coordinator turn when planning or orchestrating.
2. **Single-Branch E2E Feature Delivery, Changed-File Testing, & 5-Subagent Critique Gate (No PR Stacks, No Mandatory `act`)**:
   - **Never use PR stacks (`--stack`) for `/work` or `/backlog` runs.** Zero partial merges: large PRs are permitted when required to deliver a complete vertical slice.
   - **Single Source of Truth (OpenSpec + GSD + Native Sub-Issues)**:
     - Behavioral specs live in `openspec/` (`openspec/specs/` and `openspec/changes/<feature-slug>/`). Never copy full specs into GitHub issues — link the path.
     - Locked technical/UI decisions live in `.planning/CONTEXT.md`; running progress lives in `.planning/STATE.md`.
     - Stories (`story` label) own native GitHub sub-issues (`gh api repos/{owner}/{repo}/issues/<STORY_NUMBER>/sub_issues`). Before coding a Story, run a **Planning Validator** subagent to verify 100% OpenSpec/criteria coverage, integration completeness, UI states, and tests.
   - **One Run Branch (`{run_branch}`)**: Create a single branch from `{integration_branch}` at the start of the run (`feat/<feature-slug>`, `{type}/{n}-{slug}`, or `feat/backlog-{first}-{last}` / `feat/work-{first}-{last}`) and stay on `{run_branch}` for the entire run.
   - **Preflight & Metadata Pre-Computation (`backlog-preflight.sh`)**: Checks out or stays on `{run_branch}`, verifies parent issues are already committed on `{run_branch}` (or closed on GitHub), records `base_tip`, fetches issue JSON, pre-greps living-doc line numbers into `.agents/plans/issue-{n}.preflight.json`, and sets `skip_scout=1` whenever the repo map exists, the issue names explicit files, or an earlier issue in the run has already completed. Under `--claude`, writes `.agents/claude-active` so `pre-commit.sh` uses Claude credits.
   - **Scout Stage (`work-scout` — Skipped by Default When Warm)**: Skipped (`skip_scout=1`) on virtually all runs once a repo map exists or explicit files are named. Only runs on a cold unmapped repository (`skip_scout=0`), delegated to `gemini-4-hydrogen-high` / `medium` (`Model: "inherit"`).
   - **Plan Stage (`work-plan` — Gemini 4 Neon Medium / Opus Medium Default)**: Runs on `gemini-4-neon-medium` (`Model: "inherit"` — 0 switches from the Neon orchestrator; or `claude-opus-5-5-medium` under `--claude`), reads `.preflight.json`, `openspec/changes/<slug>/`, `.planning/CONTEXT.md`, `.planning/STATE.md`, `docs/architecture.md`, and `docs/ui-norms.md` (when present), upgrades thin issue bodies in place if needed, writes the 7-section plan file at `.agents/plans/issue-{n}.md`, and returns `<plan-path> · exec=<hydrogen|hydrogen-xhigh|neon|neon-high|carbon> · <1-line summary>`.
   - **Per-Issue / Sub-Issue Fresh-Context Exec, Changed-File Testing, & Commit Stage (`work-exec` [Hydrogen Default] vs. `work-exec-neon` [Neon Complex] vs. `work-exec-carbon` [User-Approved Carbon])**:
     - **Default Delegated Execution (`hydrogen` / `hydrogen-high` / `hydrogen-xhigh`)**: Switch session to `gemini-4-hydrogen-high` (or `gemini-4-hydrogen-xhigh`) and dispatch `work-exec` (`Model: "inherit"`), restoring `gemini-4-neon-medium` on return; under `--claude`, inherits `claude-opus-5-5-medium`.
     - **Complex / Architectural Execution (`neon` / `neon-high` / `pro` / `opus`)**: When the plan's `## Exec model` selects `neon` or `neon-high`, dispatches `work-exec-neon` (`Model: "inherit"` on `gemini-4-neon-medium` with 0 switches, or switches to `gemini-4-neon-high` for `neon-high`; `claude-opus-5-5-medium` / `high` under `--claude`).
     - **Frontier Execution (`carbon` / `best` / `opus-high` — USER APPROVAL REQUIRED)**: **Never** auto-dispatched or auto-escalated. Only when the user explicitly passed `carbon`/`best` on the CLI or explicitly approves an `ask_question` prompt, switches session to `gemini-4-carbon-medium` (or `claude-opus-5-5-high`) and dispatches `work-exec-carbon` (`Model: "inherit"`), restoring `gemini-4-neon-medium` on return.
     - **Changed-File-Scoped Verification & `.planning/STATE.md` Update**: The exec subagent implements issue `#{n}` on `{run_branch}`, runs **changed-file-scoped** tests until passing (skipping tests on docs-only changes; running both API and UI tests when API/backend/shared/contracts change), updates `.planning/STATE.md`, and creates **one commit** (`<type>(<scope>): <summary> (#{n})` + `Co-authored-by: Gemini <noreply@google.com>`) on `{run_branch}` before returning.
     - **Zero-Churn Transition to Next Issue**: On `<SYSTEM_MESSAGE>`, the orchestrator kills the subagent, runs `backlog-teardown.sh {n} --keep-branch` + the next issue's `backlog-preflight.sh {next_n} --branch "{run_branch}"` in one command, and dispatches the next issue in the **same turn**.
   - **Hard Pre-Merge Critique Gate & Single PR Ship Phase (`run-local-ci.sh` + 5 Critique Subagents + `ship-branch.sh`)**: Once all queued issues/sub-issues are committed on `{run_branch}`:
     1. Run `scripts/run-local-ci.sh --branch "{run_branch}" --base "{integration_branch}"` (changed-file-scoped deterministic checks; skips CI on `docs-only`; no `act` required).
     2. For non-docs diffs, spawn the **5 parallel pre-merge critique subagents** (A: E2E/OpenSpec, B: Code Quality/Formatting/Docs, C: Minimal Diff, D: Live UI/UX if UI changed, E: Aggressive Test Critique) per `skills/work/references/e2e-delivery.md`, fixing any `FAIL` findings and re-verifying until all applicable subagents return `PASS`.
     3. Run `scripts/ship-branch.sh --branch "{run_branch}" --issues "{n1},{n2},..." --integration "{integration_branch}" --repo "{owner}/{repo}" [--automerge]` to push `{run_branch}` once and open/merge **a single PR** closing the parent Story and sub-issues, then archive `openspec/changes/<slug>/` (if present) and reset `.planning/STATE.md` / `.planning/CONTEXT.md`.
3. **Zero-Tool-Call Reactive Waiting, `swarm_wait`, & Tier Escalation**:
   - **Subagent Two-Phase Lifecycle**: On spawn (`invoke_subagent`), end turn with **zero tool calls** (`tool_calls: []`). Only after `<SYSTEM_MESSAGE>` from `sender=<id>` arrives, call `manage_subagents(Action: "kill", ConversationIds: ["<id>"])` and dispatch the next stage in the same turn.
   - **Failure Escalation (`Hydrogen High → Neon Medium / Neon High` → User-Approved `Carbon`)**: If a default `hydrogen` exec stage times out or blocks, retry once on `work-exec-neon` (`gemini-4-neon-medium` / `gemini-4-neon-high`; or `claude-opus-5-5-high` under `--claude`) with the diagnosed root cause injected. Never escalate to **Gemini 4 Carbon** without explicit user approval via `ask_question`.
4. **Strict Handoff Contract**:
   - Subagents and swarm board posts must never dump full diffs, file contents, plan bodies, or verbose command logs into the coordinator's context.
   - All detailed artifacts live on disk (`.agents/plans/issue-{n}.context.md`, `.agents/plans/issue-{n}.md`) and subagents return single-line status summaries.

## Core Rules & Guardrails
1. **Surgical Precision & Actionable Discoveries (No Parked Findings)**:
   - Implement the plan's `## Definition of done` completely.
   - Fix reasonably small or tangential discoveries directly in `{run_branch}`; open a GitHub issue (`gh issue create`) for product/architectural decisions or large out-of-scope refactors.
2. **Complete Implementations Only**:
   - NEVER leave `// TODO`, placeholder implementations, or stubbed mock responses.
3. **Strict Git, Single-Branch Commit Discipline, & Changed-File-Scoped Verification**:
   - Execute the full run on `{run_branch}`; commit each completed issue/sub-issue as its own commit (`<type>(<scope>): <summary> (#{n})`) after its changed-file-scoped tests pass.
   - Never pass `--no-verify` and never set `SKIP_HOOKS` or `SKIP_REVIEW` (enforced by `pre-run-command.sh`).
4. **Changed-File-Scoped Verification, 5-Subagent Critique Gate & Process Hygiene**:
   - Run and pass changed-file-scoped tests before committing each issue/sub-issue (skipping tests on docs-only changes; running both API and UI tests when API/backend/shared/contracts change), then run `run-local-ci.sh` and the 5-subagent Pre-Merge Critique Gate before opening the single end-of-run PR.
   - Ensure every process spawned during a stage terminates before the stage returns (`stage-processes.sh`).

## Handling Ambiguity or Regressions
- If an issue's acceptance criteria conflict with existing functionality, STOP and flag the discrepancy with a clear explanation before proceeding.
- If fixing the issue breaks unrelated existing tests, treat the regression as a blocking failure and isolate why the interface changed before committing.
