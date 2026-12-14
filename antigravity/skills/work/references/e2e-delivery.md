# Antigravity E2E Feature Delivery Protocol

Shared reference for `/work`, `/backlog`, `feature-closure`, `/audit`, and `/closure-audit`.

## Core Principles

1. **Zero Partial Merges:** Never merge an incomplete, stubbed, or partially usable feature. Large PRs are permitted when required to deliver a complete vertical slice on a single branch.
2. **Logical, Complete Implementation:** Cleanly decomposed and fully wired end-to-end — no shortcuts, dead code paths, or deferred polish.
3. **High Craftsmanship:** Idiomatic, strictly formatted, well-documented code; UI changes fully baked and consistent with `docs/ui-norms.md`.
4. **Right-Sized Single Source of Truth (Avoid Quadruple-Tracking):**
   - **Small / Single-Issue Tasks (when no `openspec/` exists):** GitHub Issue DoD + `git log` (no OpenSpec or `.planning/` ceremony required).
   - **OpenSpec Repos & Multi-Issue Stories / Epics:**
     - **Mandatory OpenSpec Delta Pairing (when `openspec/` exists):** Whenever `openspec/` exists in the repo (or parent multi-repo workspace), pair **every new Story or standalone capability/remediation issue** 1:1 with an OpenSpec delta at `openspec/changes/<change-id>/` (`proposal.md`, delta `specs/`, `design.md`, `tasks.md` — creating it if missing) and link the path in the issue body. Sub-issues link the parent Story's `openspec/changes/<change-id>/` path and their `tasks.md` slice; never copy full specs into issue bodies.
     - **Execution Memory (opt-in):** `.planning/CONTEXT.md` (locked technical/UI decisions) and `.planning/STATE.md` (running ledger). Only create/update `.planning/` for multi-issue Stories or when `.planning/` already exists; untracked `.planning/` is auto-excluded in `.git/info/exclude` by `backlog-preflight.sh`.
     - **Task Tracking:** GitHub Epics (`epic`), Stories (`story`), and native sub-issues via `gh api`.
     - **Repo Guardrails:** `AGENTS.md`, `docs/architecture.md`, and `docs/ui-norms.md`.

---

## Changed-File-Scoped Testing & CI Policy (No Mandatory `act`)

Do **not** require `nektos/act` or Docker. Run `scripts/run-local-ci.sh --branch "{run_branch}" --base "{integration_branch}" --list-scope` to resolve `CI_SCOPE`, `SKIP_CI`, `RUN_API`, `RUN_UI`, and `AFFECTED_TOOL` (preferring `.agents/ci.json` or native affected runners like `turbo`, `nx`, `vitest --changed`, `pytest --testmon`, `go list` rdeps when present):

| Changed File Scope | `CI_SCOPE` | Required Verification |
|---|---|---|
| Strict docs-only (top-level `*.md`/`*.txt`, `docs/`, `openspec/`, `.planning/`, excluding `tests/`, `fixtures/`, `src/`) | `docs-only` | **Skip CI, tests, and agentic critique** |
| UI / frontend only | `ui` | Run **UI** build, typecheck, lint, and UI/E2E tests only |
| API / backend / DB / schema / shared / contracts | `api` (backend-only repo) or `api+ui` (if repo has UI) | Run **API** tests (plus **UI** tests whenever `RUN_UI=1`) |
| Root config / CI / dependency manifests | `full` | Run full affected build, typecheck, lint, and test suites |

---

## Phase 1: Specify & Lock Decisions (Multi-Issue Stories / OpenSpec Repos)

1. **Read Repo Context:** Load `AGENTS.md`, `docs/architecture.md`, and `docs/ui-norms.md` if present.
2. **OpenSpec Change (when `openspec/` is used):** Create or read `openspec/changes/<feature-slug>/` (`proposal.md`, delta `specs/` with `ADDED`/`MODIFIED`/`REMOVED`, `design.md`) using plain file edits.
3. **Lock Decisions (`.planning/CONTEXT.md`, multi-issue Stories only):** Record concrete technical/UI decisions so fresh-context subagents do not improvise conflicting patterns.
4. **Initialize `.planning/STATE.md` (multi-issue Stories only):** Record active feature slug, `{run_branch}`, and initial status.

---

## Phase 2: Topology-Aware Issue / Project Tracking & Planning Validator

Choose the tracking mode based on workspace topology (recorded in `openspec/config.yaml` when present). **If `openspec/` exists in the repo or workspace root, ensure the paired OpenSpec delta (`openspec/changes/<change-id>/`) exists before creating the Story/issue and link it in the body (sub-issues link the parent Story's delta + their `tasks.md` slice).**

1. **Single Monorepo (e.g., React + Go, React + Python):**
   - **Epic (Optional, label `epic`):** Parent tracking issue for multi-story initiatives.
   - **Story (label `story`):** One parent tracking issue (`gh issue create`) representing the complete shippable E2E feature / `openspec/changes/<change-id>/` (link the spec path rather than copying full specs).
   - **Native Sub-Issues (with graceful fallback):** Break `tasks.md` vertical slices into native GitHub sub-issues attached to the parent Story so PRs close sub-issues sequentially and close the parent Story on completion:
     ```bash
     SUB_ID=$(gh api repos/{owner}/{repo}/issues --method POST \
       -f title="<sub-issue title>" \
       -f body="<scope, files, and link to parent story / spec path>" \
       --jq '.id')
     gh api repos/{owner}/{repo}/issues/<STORY_NUMBER>/sub_issues \
       --method POST -F sub_issue_id="$SUB_ID"
     ```
     *Fallback:* If the `sub_issues` endpoint returns `404`/`403`/`422` (disabled on repo or GHES), link sub-issues via a `- [ ] #<num>` tasklist in the parent Story body and `Blocked by #<prev>` lines.

2. **Multi-Repo Workspace (sibling Git repos under a shared `openspec/` root, e.g., TypeScript/Cloudflare + Rust + libs):**
   - **Never cram cross-repo work into a single repo's sub-issues.**
   - Create separate, repository-scoped issues in each affected sibling repository (`gh issue create --repo <owner>/<repo>`) so each repo's PR cleanly references and closes its own local issue (`Closes #<num>`).
   - Add every created cross-repo issue to the workspace's **GitHub Project (v2)**:
     ```bash
     gh project item-add <project-number> --owner <owner> --url <issue-url>
     ```
   - Tag or set the Project item's `openspec-change` field (or item label/status) so the entire cross-repo `openspec/changes/<change-id>/` slice is tracked on one unified Project board.

3. **Planning Validator Subagent (Multi-Issue Stories / Epics Only — Max 2 Rounds):**
   - Dispatch a fresh Neon Medium subagent (`Model: "inherit"`) to verify the Story + sub-issues (or sibling-repo issues in the Project) cover 100% of the spec/acceptance criteria, leave no broken/unintegrated state at completion, and explicitly account for UI states and tests. Kill it via `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` as soon as its `<SYSTEM_MESSAGE>` arrives.
   - Revise until `PASS` (**hard cap: max 2 iterations**; surface any remaining gaps to the user).

---

## Phase 3: Fresh-Context Autonomous Execution

1. **Branching & Strict Dependency Order:**
   - **Monorepo:** Create one `{run_branch}` for the entire Story / queue.
   - **Multi-Repo:** Execute `tasks.md` in strict dependency order across layers and sibling repos (e.g., shared wire schema / Rust crate / DB migration → backend API or Cloudflare Worker → frontend 5-state UI / client consumers), creating one feature branch per affected sibling repo.
2. **Expand Native Sub-Issues (Monorepo):** If a queued issue has label `story`, fetch open native sub-issues via `gh api repos/{owner}/{repo}/issues/<STORY_NUMBER>/sub_issues --jq '.[] | select(.state=="open") | .number'` (falling back to `- [ ] #N` links in the Story body on API error) and execute them in order in fresh subagents.
3. **Required Pre-Coding Reads:** Parent Story + current sub-issue (or repo-scoped issue), `openspec/project.md` & `openspec/changes/<feature-slug>/` (if present), `.planning/CONTEXT.md` & `.planning/STATE.md` (if present), `docs/architecture.md`, and `docs/ui-norms.md`.
4. **Per-Repo Verification & Commit:** Run per-repo typechecks, linters, contract parity audits, changed-file-scoped tests, and (when UI changed) live browser/DOM verification until passing; update `.planning/STATE.md` (if used); create **1 commit** per issue/sub-issue.

---

## Phase 4: Hard Pre-Merge Critique Gate (Risk-Tiered 2+1 Pipeline, Max 2 Rounds)

Once all issues / sub-issues on `{run_branch}` are committed:

### Step 1: Deterministic Changed-File-Scoped Checks
1. Run `bash ~/.gemini/config/plugins/workflow-suite/scripts/run-local-ci.sh --branch "{run_branch}" --base "{integration_branch}" --list-scope` to compute `CI_SCOPE`, `SKIP_CI`, `RUN_API`, `RUN_UI`, and `AFFECTED_TOOL`.
2. If `SKIP_CI=1` (`docs-only`), skip deterministic tests and agentic critique, stamp `.agents/ci-verified` (`run-local-ci.sh --mark-verified`), and proceed to Phase 5.
3. Otherwise, run the repository's deterministic build, typecheck, formatter, linter, and tests matching `CI_SCOPE` (preferring `.agents/ci.json` or `AFFECTED_TOOL`). Fix any failures on `{run_branch}`, then run `run-local-ci.sh --branch "{run_branch}" --base "{integration_branch}" --mark-verified`.

### Step 2: Risk-Tiered Parallel Agentic Critique (Against `git diff {integration_branch}...HEAD`)
Every critique subagent enforces an **adversarial >80% confidence blocking bar**: return `VERDICT: FAIL` **only** for concrete, verified `file:line` defects (real bug, spec gap, dead path, broken UI state, or vacuous/flaky test); downgrade subjective style nits to non-blocking advisories.

- **Small / Low-Risk Diff (≤3 code files, `RUN_UI=0`):** Dispatch **1 holistic reviewer** (`Model: "inherit"`, Neon Medium) covering E2E/spec completeness, code quality/formatting/docs, minimal diff, and test signal in a single window.
- **Multi-File / High-Risk Diff:** Dispatch **2 core parallel reviewers + optional Live UI/UX (2+1)**:
  1. **Reviewer 1 (Neon Medium) — E2E Completeness, Spec Alignment, Code Quality & Minimal Diff:** Verify full end-to-end wiring against `openspec/changes/<slug>/` (if present) and Story acceptance criteria; reject stubs/dead paths; verify clean structure, formatting, docstrings/docs, and minimal diff together in one holistic window (preventing quality-vs-diff ping-pong).
  2. **Reviewer 2 (Hydrogen High) — Aggressive Test Signal & Mutation Critique:** Verify meaningful coverage of public contracts, boundaries, and failure modes per `rules/testing.md`; run a mental mutation check; actively flag assertion-free, tautological, mock-mirroring, or duplicate tests for deletion/consolidation.
  3. **Reviewer 3 (Neon Medium, *only when `RUN_UI=1`*) — Live UI/UX & Visual Consistency:** Inspect the live rendered UI via Antigravity's browser agent or UI harness; verify all interactive states (loading, empty, error, disabled, hover/focus, responsive), `docs/ui-norms.md`, `.planning/CONTEXT.md`, and usability/hierarchy.

### Step 3: Bounded Fix & Re-Verify Loop (**Hard Cap: Max 2 Rounds**)
- As each critique reviewer (and any fix exec subagent) returns its completion `<SYSTEM_MESSAGE>`, terminate it via `manage_subagents(Action: "kill", ConversationIds: [...])`.
- If any reviewer returns `FAIL`, dispatch an exec subagent to fix verified blocking findings on `{run_branch}`, re-run Step 1 deterministic checks, and re-run only the failing reviewer(s) (+ Reviewer 1 if behavior changed).
- **Hard cap: max 2 remediation rounds.** If blocking findings remain after round 2, stop and escalate to the user with the concrete `file:line` report (or open follow-up issues for non-blocking polish).

---

## Phase 5: Merge & Archive Gate

1. **Open / Update PR(s):**
   - **Monorepo:** Link parent Story + sub-issues (`Closes #<story>`), summarize changed-file verification results, and note critique gate verdicts.
   - **Multi-Repo:** Open a PR per affected sibling repo referencing its local issue (`Closes #<num>`), verify per-repo gates, and merge in dependency order.
2. **Merge & Close:** Ship via `ship-branch.sh` (merging under `auto`) and close the parent Story (monorepo) or mark all linked sibling-repo Project items `Done` (multi-repo).
3. **Archive OpenSpec Change (strict gate — only when `openspec/changes/<change-id>/` exists):** Only run `openspec archive <change-id>` (or merge delta specs into `openspec/specs/` and move `openspec/changes/<change-id>/` to `openspec/archive/`) **after** all sub-issues (monorepo) or all linked sibling-repo issues/PRs in the GitHub Project (multi-repo) are closed and marked `Done`.
4. **Clean Up State (only when `.planning/` exists):** Reset or archive `.planning/STATE.md` and `.planning/CONTEXT.md` for the next Story.

---

## Brownfield OpenSpec Onboarding Workflow

Use this workflow when onboarding an existing monorepo or multi-repo workspace to OpenSpec without backfilling specs for untouched legacy modules:

1. **Detect Topology & Initialize `openspec/`:**
   - Identify whether the workspace is a **Monorepo** (e.g., React + Go, React + Python) or a **Multi-Repo Workspace** (parent folder containing sibling Git repos such as TypeScript/Cloudflare, Rust, third-party libs).
   - Run `openspec init` at the workspace/repo root if `openspec/` does not already exist.
2. **Audit Existing Code & Populate `openspec/project.md`:**
   - Inspect real build/dependency manifests (`go.mod`, `pyproject.toml`, `wrangler.toml`, `Cargo.toml`, `package.json`), DB schemas/migrations, auth/RBAC middleware, error envelopes, and frontend layout primitives.
   - Document exact folder structure, stack versions, service/crate boundaries, validation/serialization/error/UI conventions, and a concise **Current Implementation Status** table (completed, partially wired/stubbed, planned gaps).
   - Leave `openspec/specs/` empty for untouched legacy domains.
3. **Configure `openspec/config.yaml`:**
   - Record detected topology and conventions under `context`.
   - For **Multi-Repo Workspaces**, inspect existing GitHub Projects via `gh project list --owner @me` (or ask the user for the target Project number/org) and record `github_project` plus the sibling repository list.
   - Add artifact `rules`:
     - `design`: Lock typed backend/wire schemas (Go structs, Pydantic models, Rust types, Zod/CF bindings) and standard error codes before frontend tasks; use Mermaid diagrams in `design.md` and ASCII box diagrams in terminal plans.
     - `tasks`: Structure work as vertical slices (`Schema/Backend -> Contract Sync -> Frontend 5-State UI -> Verification`), grouped by sibling repo in dependency order for multi-repo workspaces.
4. **Wire `AGENTS.md` (Root & Sibling Repos):**
   - Update root `AGENTS.md` (keeping `CLAUDE.md` symlinked if applicable) to point agents to `openspec/project.md`, active `openspec/changes/`, and the configured tracking mode (GitHub Sub-Issues vs. GitHub Project v2).
   - For multi-repo workspaces, add a concise `AGENTS.md` pointer in each sibling repo directing agents to `../openspec/project.md`, active `../openspec/changes/`, and the shared GitHub Project.
5. **Report & Pause:** Summarize built vs. partially wired modules, confirm the configured tracking mode, and ask which capability or feature to propose first via `/opsx:propose`.
