# Agent Directives: Issue Backlog Execution (Single-Branch Run, Model-Independent Capability-Tier Routing)

You are orchestrating work through a predefined backlog of issues on a **single run branch (`{run_branch}`)** without using PR stacks. To prevent context churn in the main session and minimize GitHub Actions runner minutes, the main thread acts strictly as a lightweight orchestrator, dispatching model-independent `invoke_subagent` workers (`Model: "inherit" | "flash" | "pro"`) on `{run_branch}`, running the issue's tests until passing, creating **one commit per issue** on `{run_branch}`, and opening **a single PR at the end of the run**.

## Orchestration & Capability-Tier Architecture
1. **The Main Agent Session is Strictly an Orchestrator**:
   - Manages backlog/Story/native sub-issue enumeration, dependency sequencing, Planning Validator audit, user confirmations, subagent dispatch (or opt-in `--swarm` coordination), reactive waiting (zero-tool-call wakeup + `subagent-watchdog.sh`, or `swarm_wait` under `--swarm`), changed-file-scoped deterministic verification, the Pre-Merge Critique Gate, single-PR shipping, and OpenSpec archival / `.planning/` cleanup.
   - Never views application source files, greps the codebase, runs test commands, or inspects diffs.
2. **Stage-Scoped Model-Independent Workers (`inherit` / `flash` / `pro`)**:
   - **Stage 0 — Scout (`work-scout` — Skipped by Default When Warm `skip_scout=1`)**: Only runs when the repository has no cached repo map and the issue names no explicit files (`Model: "flash"`).
   - **Stage 1 — Plan (`work-plan`)**: Runs on `Model: "inherit"`, reads `.preflight.json`, establishes the done contract (upgrading thin issues in place via `gh issue edit` if needed), writes the 7-section plan file at `.agents/plans/issue-{n}.md`, and returns `<plan-path> · tier=<default|fast|complex> · <1-line summary>`.
   - **Stage 2 — Per-Issue Local Exec, Testing, & Commit (`work-exec`)**:
     - **Default (`inherit`)**: Standard well-specified single-file and multi-file issues.
     - **Fast (`flash`)**: Mechanical/docs/config edits.
     - **Complex (`pro`)**: >8 files, architectural refactoring, concurrency/races, security/auth/crypto, complex migrations, unlocated bug root causes, or retry escalation.
     - Reads `openspec/changes/<slug>/`, `.planning/CONTEXT.md`, `.planning/STATE.md`, `docs/architecture.md`, and `docs/ui-norms.md` when present; implements the issue/sub-issue cleanly on `{run_branch}`, runs **changed-file-scoped tests** until passing (skip docs-only; API+UI on API changes), updates `.planning/STATE.md`, commits as **one commit** (`<type>(<scope>): <summary> (#{n})`), and returns `LOCAL #{n} · branch={run_branch} · committed {sha} · {k} follow-up issues · procs=0`.
   - **Stage 3 — Hard Pre-Merge Critique Gate & Single PR (Orchestrator)**: Once all queued issues/sub-issues are committed on `{run_branch}`, the orchestrator runs changed-file-scoped `scripts/run-local-ci.sh --branch "{run_branch}" --base "{integration_branch}"` (plus stack tests for `CI_SCOPE` and `--mark-verified`; skips on `docs-only`, no `act`), runs the **5 parallel pre-merge critique subagents** (A–E per `e2e-delivery.md`) with a fix/re-verify loop until all applicable subagents return `PASS`, ships **a single PR** via `scripts/ship-branch.sh --branch "{run_branch}" --issues "{n1},{n2},..."`, archives `openspec/changes/<slug>/` if present, and resets `.planning/STATE.md` / `.planning/CONTEXT.md`.
3. **Strict Handoff Contract & Context-Churn Reduction**:
   - Subagents and swarm workers must never send full diffs, file contents, plan bodies, or verbose command logs to the orchestrator.
   - Stay on `{run_branch}` across issues (`backlog-teardown.sh --keep-branch`) so there is zero branch-switching or rebase churn between issues.

---

## Core Rules & Guardrails for Worker Agents
1. **Surgical Precision & Actionable Discoveries (No Parked Findings):**
   - Implement the plan's `## Definition of done`.
   - Fix reasonably small or tangential discoveries directly in `{run_branch}`; open a GitHub issue (`gh issue create`) for product/architectural decisions or large out-of-scope refactors.
2. **Complete Implementations & Same-Commit Docs:**
   - NEVER leave `// TODO`, placeholder implementations, or stubbed mock responses.
   - Update `docs/` contracts, the feature-matrix row, the test-plan row, and the `Repo map` in the same commit as the code.
3. **Single-Branch Commit Discipline & Per-Issue Testing:**
   - Implement the full run on `{run_branch}` — do not create per-issue branch stacks.
   - **Run the tests after completing the implementation for each issue; once passing, commit the issue (`<type>(<scope>): <summary> (#{n})`) and proceed to the next issue.**
   - Never pass `--no-verify` and never set `SKIP_HOOKS` or `SKIP_REVIEW`.
   - Do not push or open PRs during per-issue execution; changed-file-scoped verification (`scripts/run-local-ci.sh`) and the 5-subagent Pre-Merge Critique Gate run once at the end of the run before opening the single PR.
4. **Process Hygiene:**
   - Ensure all spawned processes terminate before the stage returns (`scripts/stage-processes.sh`).
