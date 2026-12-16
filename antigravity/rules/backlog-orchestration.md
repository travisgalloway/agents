---
trigger: model_decision
description: Orchestrator vs. worker separation, single-branch execution (one commit per issue, tests per issue, single PR at end of run), model-independent capability-tier routing (inherit/flash/pro), and handoff contracts for /work and /backlog.
---

# Backlog & Work Execution: Single-Branch Pipeline, Model-Independent Routing, & Context Preservation

When executing an issue queue specified in GitHub issues or driven by `/backlog` and `/work`:

## Orchestrator vs. Worker Separation & Context-Churn Reduction
To prevent context exhaustion in multi-issue workflows, avoid unnecessary token spend, and minimize GitHub Actions runner minutes:
1. **The Main Agent Session is Strictly a Lightweight Orchestrator**:
   - The main session manages argument parsing, issue/Story/sub-issue enumeration, dependency ordering, user confirmations via `ask_question`, Planning Validator dispatch, subagent dispatch (or Swarm coordination **only** when `--swarm` / `swarm` is explicitly passed), reactive waiting (zero-tool-call subagent wakeup + `subagent-watchdog.sh`, or `swarm_wait` under `--swarm`), changed-file-scoped deterministic checks, the Pre-Merge Critique Gate, single-PR shipping, and OpenSpec archival / `.planning/` cleanup.
   - The main session must never view application source files, search the codebase, run build or test commands, or inspect diffs.
   - **Model-Independent Subagent Delegation**: All subagents declare `model: inherit`. Route by task complexity using `invoke_subagent`'s native `Model` parameter (`"inherit"` default, `"flash"` for fast scans/mechanical work, `"pro"` for complex/architectural execution or retry escalation) — zero session model switches and zero hardcoded model IDs.
2. **Single-Branch E2E Feature Delivery, Changed-File Testing, & Pre-Merge Critique Gate (No PR Stacks, No Mandatory `act`)**:
   - **Never use PR stacks (`--stack`) for `/work` or `/backlog` runs.** Zero partial merges: large PRs are permitted when required to deliver a complete vertical slice.
   - **Single Source of Truth (OpenSpec + GSD + Native Sub-Issues)**:
     - Behavioral specs live in `openspec/` (`openspec/specs/` and `openspec/changes/<feature-slug>/`). Never copy full specs into GitHub issues — link the path.
     - Locked technical/UI decisions live in `.planning/CONTEXT.md`; running progress lives in `.planning/STATE.md`.
     - Stories (`story` label) own native GitHub sub-issues (`gh api repos/{owner}/{repo}/issues/<STORY_NUMBER>/sub_issues`). Before coding a Story, run a **Planning Validator** subagent (`Model: "inherit"`) to verify 100% OpenSpec/criteria coverage, integration completeness, UI states, and tests.
   - **One Run Branch (`{run_branch}`)**: Create a single branch from `{integration_branch}` at the start of the run (`feat/<feature-slug>`, `{type}/{n}-{slug}`, or `feat/backlog-{first}-{last}` / `feat/work-{first}-{last}`) and stay on `{run_branch}` for the entire run.
   - **Preflight & Metadata Pre-Computation (`backlog-preflight.sh`)**: Checks out or stays on `{run_branch}`, verifies parent issues are already committed on `{run_branch}` (or closed on GitHub), records `base_tip`, fetches issue JSON, pre-greps living-doc line numbers into `.agents/plans/issue-{n}.preflight.json`, and sets `skip_scout=1` whenever the repo map exists, the issue names explicit files, or an earlier issue in the run has already completed.
   - **Scout Stage (`work-scout` — Skipped by Default When Warm)**: Skipped (`skip_scout=1`) on virtually all runs once a repo map exists or explicit files are named. Only runs on a cold unmapped repository (`skip_scout=0`), dispatched with `Model: "flash"`.
   - **Plan Stage (`work-plan`)**: Runs on `Model: "inherit"`, reads `.preflight.json`, `openspec/changes/<slug>/`, `.planning/CONTEXT.md`, `.planning/STATE.md`, `docs/architecture.md`, and `docs/ui-norms.md` (when present), upgrades thin issue bodies in place if needed, writes the 7-section plan file at `.agents/plans/issue-{n}.md`, and returns `<plan-path> · tier=<default|fast|complex> · <1-line summary>`.
   - **Per-Issue / Sub-Issue Fresh-Context Exec, Changed-File Testing, & Commit Stage (`work-exec`)**:
     - Dispatches the single model-independent `work-exec` subagent with `Model: "inherit"` (`default`), `Model: "flash"` (`fast`), or `Model: "pro"` (`complex` — for >8 files across subsystems, architectural refactors, concurrency/security/migrations, or retry escalation).
     - **Changed-File-Scoped Verification & `.planning/STATE.md` Update**: The exec subagent implements issue `#{n}` on `{run_branch}`, runs **changed-file-scoped** tests until passing (skipping tests on docs-only changes; running both API and UI tests when API/backend/shared/contracts change), updates `.planning/STATE.md`, and creates **one commit** (`<type>(<scope>): <summary> (#{n})` + `Co-authored-by: Gemini <noreply@google.com>`) on `{run_branch}` before returning.
     - **Zero-Churn Transition to Next Issue**: On `<SYSTEM_MESSAGE>`, the orchestrator kills the subagent, runs `backlog-teardown.sh {n} --keep-branch` + the next issue's `backlog-preflight.sh {next_n} --branch "{run_branch}"` in one command, and dispatches the next issue in the **same turn**.
   - **Hard Pre-Merge Critique Gate & Single PR Ship Phase (`run-local-ci.sh` + Critique Subagents + `ship-branch.sh`)**: Once all queued issues/sub-issues are committed on `{run_branch}`:
     1. Run `scripts/run-local-ci.sh --branch "{run_branch}" --base "{integration_branch}"` (changed-file-scoped deterministic checks; skips CI on `docs-only`; no `act` required).
     2. For non-docs diffs, run the risk-tiered Pre-Merge Critique Gate per `skills/work/references/e2e-delivery.md`, fixing any `FAIL` findings and re-verifying until all applicable subagents return `PASS`.
     3. Run `scripts/ship-branch.sh --branch "{run_branch}" --issues "{n1},{n2},..." --integration "{integration_branch}" --repo "{owner}/{repo}" [--automerge]` to push `{run_branch}` once and open/merge **a single PR** closing the parent Story and sub-issues, then archive `openspec/changes/<slug>/` (if present) and reset `.planning/STATE.md` / `.planning/CONTEXT.md`.
3. **Zero-Tool-Call Reactive Waiting, Subagent Watchdog, `swarm_wait`, & Tier Escalation**:
   - **Subagent Two-Phase Lifecycle + Liveness Watchdog**: On spawn (`invoke_subagent` → `<id>`), immediately launch `bash ~/.gemini/config/plugins/workflow-suite/scripts/subagent-watchdog.sh --subagent "<id>" --parent-id "${ANTIGRAVITY_CONVERSATION_ID:-${CONVERSATION_ID:-}}" --workspace "{repo_root}"` (`WaitMsBeforeAsync: 500`), then end turn with **zero further tool calls** (`tool_calls: []`). Only after `<SYSTEM_MESSAGE>` from `sender=<id>` (or a watchdog `SUBAGENT_STALLED` / `SUBAGENT_STUCK_WATCH_MODE` / `SUBAGENT_TIMEOUT` wakeup) arrives, call `manage_subagents(Action: "kill", ConversationIds: ["<id>"])`, kill any remaining watchdog task, and dispatch the next stage (or retry/escalate) in the same turn.
   - **Failure Escalation (`inherit`/`flash` → `pro`)**: If a `work-exec` stage times out, stalls (flagged by `subagent-watchdog.sh`), or blocks, kill it, sweep orphans, and retry once on `work-exec` with `Model: "pro"` and the diagnosed root cause injected. If the `pro` retry also fails, record `BLOCKED` and stop/continue per workflow policy.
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
4. **Changed-File-Scoped Verification, Pre-Merge Critique Gate & Process Hygiene**:
   - Run and pass changed-file-scoped tests before committing each issue/sub-issue (skipping tests on docs-only changes; running both API and UI tests when API/backend/shared/contracts change), then run `run-local-ci.sh` and the Pre-Merge Critique Gate before opening the single end-of-run PR.
   - Ensure every process spawned during a stage terminates before the stage returns (`stage-processes.sh`).

## Handling Ambiguity or Regressions
- If an issue's acceptance criteria conflict with existing functionality, STOP and flag the discrepancy with a clear explanation before proceeding.
- If fixing the issue breaks unrelated existing tests, treat the regression as a blocking failure and isolate why the interface changed before committing.
