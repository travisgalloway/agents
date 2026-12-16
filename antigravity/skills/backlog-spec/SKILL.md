---
name: backlog-spec
description: Multi-spec, multi-repo autonomous orchestration pipeline (backlog equivalent of work-spec): parses OpenSpec proposals, GitHub issues, or a multi-phase plan, clusters related issues/tasks into cohesive OpenSpec changes in dependency order, confirms once (bypassed with auto), and orchestrates worktrees, spec propose/apply, adversarial E2E/formal verification, remediation & workflow docs, code-review + auto-fix, PR shipping, and spec sync + archive backed by a durable JSONL ledger.
---

# Backlog-Spec Skill

Orchestrate a batch of OpenSpec changes, GitHub issues, or a free-form multi-phase execution plan across one or multiple repositories autonomously — combining `/backlog`'s dependency-ordered, ledger-backed orchestration with `/work-spec`'s OpenSpec lifecycle (**Skip-or-Propose → Apply → Adversarial Verification, Remediation & Workflow Docs → Code Review & Fix → Commit/PR → Sync & Archive**).

The main session acts strictly as **orchestrator**: it parses the plan, manages worktrees/branches, dispatches model-independent subagents (`Model: "inherit" | "flash" | "pro"`), verifies state via `git`/`gh`/`openspec`, and records progress in the ledger — it never reads application source code or implements tasks inline.

## Usage & Flags

```text
/backlog-spec [auto] [--store <id>] [--schema <name>] [--swarm] [parallel=N] [inherit|flash|pro] [resume] <specs | issues | multi-phase plan text>
```

- **Input forms**:
  - **List of OpenSpec change slugs**: e.g., `unify-places-geouuid-cutover align-tiles-overture-styles-and-serving`
  - **List of GitHub issues** (single-repo or `repo#N` cross-repo): e.g., `places#17-21 mosaic#144 geog#589,#590`
  - **Free-form text / multi-phase plan**: paste a multi-phase execution plan containing cross-repo OpenSpec units, repo-local `/work` / `/backlog` units, and final verification steps (e.g., `/audit dry-run`).
  - **Empty input**: discovers all active OpenSpec changes (`openspec list --json`) in the current workspace/store and queues them in dependency order.
- **`auto`**: Bypasses the initial plan confirmation gate and enables `--automerge` when shipping PRs (except any Carbon model approval gate).
- **`resume`**: Resumes an interrupted run from `<workspace_root>/.agents/plans/_spec-backlog-ledger.jsonl`, skipping already `completed` / `archived` units.
- **`--store <id>`**: Sticky OpenSpec store flag passed to every OpenSpec CLI command that accepts it (`new change`, `status`, `instructions`, `list`, `show`, `validate`, `archive`, `doctor`, `context`, `schemas`, `view`).
- **`--schema <name>`**: Override OpenSpec schema when proposing new changes.
- **`--swarm`**: Opt-in only (`{use_swarm} = false` by default). `parallel=N` **never** sets `{use_swarm}` on its own.
- **Capability-tier override**: `inherit` (default), `flash` (fast/routine), or `pro` (complex / cross-repo).

---

## Step 1: Workspace, Repo & OpenSpec Discovery

1. **Detect workspace topology**:
   - Check if the current working directory (`{workspace_root}`) is a single git repo (`git rev-parse --show-toplevel`) or a multi-repo parent directory containing sibling git repositories (e.g., `places/`, `tiles/`, `mosaic/`, `maps/`, `geog/`).
   - For each discovered repo `<repo_dir>`, run:
     ```bash
     (cd "<repo_dir>" && bash ~/.gemini/config/plugins/workflow-suite/scripts/branches.sh)
     ```
     Record `{owner}`, `{repo}`, `{repo_root}`, `{integration_branch}`, and `{release_branch}` per repo.
2. **Discover OpenSpec root (never initialize as a side effect)**:
   - Run `openspec context --json` (with `--store "<id>"` if set) from `{workspace_root}` (or from the primary repo if `{workspace_root}` is a multi-repo parent without a top-level `openspec/`).
   - If `no_openspec_root` is returned and any unit requires OpenSpec, stop before writing and ask the user whether to run `openspec init`, pass `--store <id>`, or cancel.
   - Run `openspec list --json` (with `--store "<id>"` if set) to inventory all existing active changes (`existing_changes`).
3. **Resume check**:
   - Ledger path: `{workspace_root}/.agents/plans/_spec-backlog-ledger.jsonl`.
   - If `resume` was passed (or an unfinished ledger exists), read completed unit IDs from the ledger so completed units are skipped cleanly. Otherwise rotate any finished ledger before starting a new run.

---

## Step 2: Parse Input, Cluster Related Issues into Spec Changes & Build Phased Dependency Plan

1. **Fetch & parse GitHub issues (whenever issue numbers/ranges are present)**:
   - Expand all selectors (`#N`, `#1,#2`, `#A-B`, `repo#17-21`) and fetch each issue via `gh issue view <N> --repo "<owner>/<repo>" --json number,title,body,labels,milestone,comments` plus native sub-issues (`gh api repos/{owner}/{repo}/issues/<N>/sub_issues`, best-effort).
   - Extract explicit dependency links (`Blocked by #N`, `Depends on #N`, `Requires #N`, `Needs #N`) and any existing `openspec/changes/<slug>/` references.

2. **Cluster related issues/tasks into cohesive OpenSpec changes**:
   - **Combine** issues/tasks that share a capability/domain, parent Story, overlapping files/contracts, or tightly coupled cross-repo boundary into **one OpenSpec change** (`<slug>`).
   - **Split** unrelated domains/capabilities into **separate OpenSpec changes** so each change has a focused proposal, delta specs, design, tasks, worktree/PR, and clean archive entry.
   - **Match against `existing_changes`**: If a cluster unambiguously matches an active change in `openspec list --json`, set `Spec Action = Skip propose (reuse <slug>)`; otherwise `Propose <slug>`.
   - **Unique slugs & archive pre-check**: Ensure every planned `<slug>` is unique across all units and does not collide with an existing `<planningHome.changesDir>/archive/YYYY-MM-DD-<slug>` (disambiguate upfront before starting Step 4).
   - Prefer `cross-repo-spec` (cluster spans ≥2 repos) or `repo-spec` (cluster scoped to 1 repo) for all issue clusters. Use `repo-backlog` only when a multi-phase plan explicitly requests non-spec `/work` or `/backlog` execution.

3. **Normalize into ordered Phases & Units**:

| Unit Kind | When Selected | Execution Strategy |
|---|---|---|
| `cross-repo-spec` | An OpenSpec change (reused or clustered from issues) spanning ≥2 repos | Synchronized `<repo>/.worktrees/<slug>` across touched repos → Skip-or-Propose → Apply → Per-Repo CI/Tests → Adversarial E2E/Formal Verification, Remediation & Workflow Docs → Code Review & Fix (max 2 rounds) → Commit & PR per touched repo → Sync & Archive OpenSpec |
| `repo-spec` | An OpenSpec change (reused or clustered from issues) scoped to 1 repo | `<repo>/.worktrees/<slug>` (or feature branch) → `/work-spec` lifecycle (Skip-or-Propose → Apply → CI/Tests → Adversarial Verification, Remediation & Workflow Docs → Code Review & Fix max 2 rounds) → Commit & PR → Sync & Archive OpenSpec |
| `repo-backlog` | Explicit non-spec `/work #A,#B` or `/backlog` step in a multi-phase plan | Single-branch `/work` or `/backlog` execution inside `<repo>` (1 commit per issue, `run-local-ci.sh`, adversarial E2E/invariant verification + remediation + workflow docs, critique gate, 1 PR per repo, archive linked OpenSpec change when merged) |
| `verify` | Final verification or audit step (e.g., `/audit dry-run`, smoke suite) | Execute verification in target repo/workspace and capture verdict in ledger |

For every unit, determine:
- **Unit ID & Change Slug**: stable slug (e.g., `phase1-unify-places-geouuid-cutover`, `phase2-geog-billing`, `phase3-audit`) and the exact issue numbers clustered into it.
- **Depends on**: prior phase(s) or explicit upstream unit IDs derived from issue dependency links and cross-repo contracts (upstream spec changes MUST sync & archive before dependent downstream changes propose). Validate the DAG has zero cycles (cycle = hard error).
- **Spec status**: `reuse` (matches an active change in `existing_changes` — skip `openspec-propose` if all required artifacts are `done`/`skipped`, or complete only missing artifacts) vs. `propose` (new change to scaffold) vs. `none` (pure backlog/verify).
- **Target repos & worktree/branch names**: Always place worktrees at `<repo>/.worktrees/<slug>` (never `/tmp`, `../`, or repo root) and ensure `.worktrees/` is listed in `<repo>/.git/info/exclude`.
- **Exec capability tier**:
  - `cross-repo-spec`: default **`pro`** (`work-exec`, `Model: "pro"`) due to cross-repo producer/consumer contracts.
  - `repo-spec` / `repo-backlog`: default **`inherit`** (`work-exec`, `Model: "inherit"`), escalating to `Model: "pro"` on complex tasks or retry.

---

## Step 3: Mandatory Execution Plan Output & Confirmation Gate

1. **ALWAYS output the Execution Plan to the user** after parsing the request and before dispatching any unit — **even when `auto` is passed** (`auto` bypasses `ask_question`, never the plan summary). Use this exact structure:
   ```markdown
   ### Execution Plan (`/backlog-spec ...`)

   - **Repository / Workspace**: `<owner/repo>` (`integration_branch = <branch>`, OpenSpec root: `<path>` — list every discovered repo for multi-repo runs)
   - **Mode**: `<interactive | auto>` (PR/merge policy: commit + open PR per touched repo; `--automerge` only when `auto` is passed; note if downstream phases stack or wait on Phase 1 PRs)
   - **Ledger**: `<workspace_root>/.agents/plans/_spec-backlog-ledger.jsonl`

   | Unit | Repo(s) / Issues | Kind | Spec Action | Worktree / Branch | Depends On | Exec Tier |
   |---|---|---|---|---|---|---|
   | `<unit-id>` | `<repo#N, ...>` | `<cross-repo-spec \| repo-spec \| repo-backlog \| verify>` | `<Skip propose (reuse <slug>) \| Propose <slug> \| Linked <slug> \| —>` | `<.worktrees/<slug> (feat/<slug>)>` | `<— \| upstream unit>` | `<inherit \| flash \| pro>` |
   ```
2. **Confirmation gate**:
   - If `{automerge}` is `false`: output the Execution Plan above and call `ask_question` once to confirm starting the run (or adjusting phases/units).
   - If `{automerge}` is `true` (`auto` passed): bypass `ask_question`, initialize the ledger, call `update_steps`, dispatch the first unit, and **include the full Execution Plan above in your visible message for that turn**.
3. Initialize `{workspace_root}/.agents/plans/_spec-backlog-ledger.jsonl` with a `run_start` entry and call `update_steps` with one checklist item per unit/phase (group small units if >10).

---

## Step 4: Autonomous Orchestration Loop

Process phases strictly in order. Within each phase, execute units sequentially by default (or concurrently across disjoint repos only when `parallel=N` is set and repos do not overlap).

> **Reactive Wakeup, Liveness Watchdog & Mandatory Subagent Teardown**:
> - Whenever `invoke_subagent` returns `Created the following subagent` (`<sub_id>`), launch `bash ~/.gemini/config/plugins/workflow-suite/scripts/subagent-watchdog.sh --subagent "<sub_id>" --parent-id "${ANTIGRAVITY_CONVERSATION_ID:-${CONVERSATION_ID:-}}" --workspace "{workspace_root}"` (`WaitMsBeforeAsync: 500`), then output a 1-sentence status update with **zero further tool calls** and wait for `<SYSTEM_MESSAGE>`.
> - As soon as a subagent's completion `<SYSTEM_MESSAGE>` (`sender=<conversation_id>`) arrives, **immediately terminate it** via `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` (and kill the watchdog task if still running) before dispatching the next step.
> - **Stuck / Watchdog Escalation (`inherit`/`flash` → `pro`)**: If a `work-exec` subagent times out, blocks, or `subagent-watchdog.sh` wakes you with `SUBAGENT_STALLED` / `SUBAGENT_STUCK_WATCH_MODE` / `SUBAGENT_TIMEOUT`, kill it (permitted immediately by `pre-manage-polling.sh`), sweep orphans (`bash ~/.gemini/config/plugins/workflow-suite/scripts/reap-orphans.sh --kill`), and retry once on `work-exec` (`Model: "pro"`) with the watchdog diagnostics injected. If the `pro` retry fails, record `blocked` in the ledger, mark downstream dependent units `skipped`, and continue independent units (or stop if the failed unit blocks all remaining phases).

### 4A. Executing `cross-repo-spec` and `repo-spec` Units

1. **Prepare synchronized worktree(s)**:
   For each touched `<repo_dir>`:
   ```bash
   mkdir -p "<repo_dir>/.worktrees"
   grep -qxF '.worktrees/' "<repo_dir>/.git/info/exclude" 2>/dev/null || printf '.worktrees/\n' >> "<repo_dir>/.git/info/exclude"
   git -C "<repo_dir>" fetch origin "<integration_branch>"
   git -C "<repo_dir>" worktree add "<repo_dir>/.worktrees/<slug>" -b "feat/<slug>" "<base_ref>"
   ```
   - **Base ref for `<base_ref>`**: Use `origin/<integration_branch>` by default. In non-`auto` mode, if this unit depends on an upstream same-repo unit `A` whose PR is still open (unmerged), either branch from `feat/<slug-A>` (noting the stacked PR dependency) or pause the downstream unit until `A`'s PR merges into `<integration_branch>`.
   - *(If the branch/worktree already exists from a prior interrupted run, reuse it cleanly.)*

2. **Skip-or-Propose (`openspec-propose`)**:
   - Check `openspec list --json` and `openspec status --change "<slug>" --json`.
   - If the change already exists and every required artifact in the transitive `applyRequires` closure is `done` or `skipped`, **skip propose completely** and log `propose_skipped` in the ledger.
   - Otherwise, dispatch a planning subagent (`work-plan`, `Model: "inherit"`) to scaffold the change (if new) and generate any missing required artifacts (`proposal`, `specs`, `design`, `tasks`) grounded in the target repo(s). Wait reactively and kill on return.

3. **Apply (`openspec-apply-change`) & Per-Repo Verification**:
   - Run `openspec instructions apply --change "<slug>" --json` to read `contextFiles` and task progress.
   - Dispatch `work-exec` (`Model: "pro"` for `cross-repo-spec` or complex `repo-spec`; `Model: "inherit"` for standard `repo-spec`) with:
     - Exact worktree path(s) (`<repo_dir>/.worktrees/<slug>`)
     - OpenSpec `contextFiles` paths and `--store` flag (if any)
     - Instruction to implement all pending tasks faithfully, check off `- [x]` at each task's `sourcePath:line`, and run changed-file-scoped verification (`bash ~/.gemini/config/plugins/workflow-suite/scripts/run-local-ci.sh` or native test/typecheck/lint commands) in **every touched repo** until all pass.
   - Wait reactively and kill the subagent on return. Verify via `openspec list --json` that `completedTasks == totalTasks`.

4. **Adversarial Flow Verification, Remediation & Workflow Docs (`/qa --fix --docs`)**:
   - Follow `rules/qa.md`, `~/.gemini/config/plugins/workflow-suite/skills/qa/SKILL.md` (`--fix --docs`, adding `--deep` for `cross-repo-spec` or high-risk auth/billing/state-machine units), and `~/.gemini/config/plugins/workflow-suite/skills/work-spec/references/docs-and-adversarial-verification.md`. Skip only if all touched repos have strictly docs-only changes.
   - **Pass A — Adversarial Flow Verifier & Remediator**: Dispatch `work-exec` (`Model: "pro"` for `cross-repo-spec` or complex `repo-spec`; `Model: "inherit"` for standard `repo-spec`) with `Role: "Adversarial Flow Verifier"` across the touched worktree(s) and OpenSpec delta specs. Mandate: challenge implementation correctness against specs and logical human/agent workflows (**never** write tests merely to align with current state), remediate unclear or poorly implemented behavior directly in code, and add/run repo-appropriate E2E workflow tests (Playwright/Cypress, XCUITest/Swift Testing, HTTP/gRPC/CLI integration flows) + formal or property-based/invariant verification. Wait reactively and **kill on return**. If Pass A surfaces an unresolvable product/design ambiguity, mark the unit `blocked` in the ledger and do not ship PRs.
   - **Pass B — Workflow Documenter**: Run **after Pass A** so docs reflect remediated, verified behavior. Dispatch `work-exec` (`Model: "inherit"` or `"flash"`, `Role: "Workflow Documenter"`; may fan out per disjoint repo when `parallel=N` is set) to draft/update end-user workflow docs for logical human workflows — or internal/operator/agent workflow docs when a repo has no end-user doc surface — and update doc indexes/nav. Wait reactively and **kill on return**.
   - Record `adversarial_verified` and `docs_updated` in `_spec-backlog-ledger.jsonl`.

5. **Code Review & Auto-Fix (Max 2 Rounds)**:
   - Skip if all touched repos have strictly docs-only changes.
   - For `round` in `1..2`:
     - Dispatch `code-reviewer` (`Model: "inherit"`; or `--swarm` 3-specialist review only if `--swarm` was explicitly passed) across the working-tree diffs of all touched worktrees (including Step 4A.4 remediations, E2E/formal tests, and workflow docs) and the OpenSpec delta specs. Wait reactively and **kill on return**.
     - If **0 findings** across `high`, `medium`, and `low`: break.
     - Otherwise, dispatch `work-exec` (`Model: "inherit"`) to fix **all** verified findings (`high`, `medium`, `low`) and re-run tests/typecheck/lint in affected worktrees; kill on return.
   - If any `high` finding or failing test remains after Round 2, mark the unit `blocked` in the ledger and do **not** open PRs or archive the spec.

6. **Commit & Open PR per Touched Repo**:
   - For each touched worktree with changes:
     - Stage (`git -C "<wt>" add -A`) and commit with a Conventional Commit message referencing the repo's issue numbers and ending with:
       ```text
       Co-authored-by: Gemini <noreply@google.com>
       ```
     - Ship the branch via:
       ```bash
       (cd "<wt>" && bash ~/.gemini/config/plugins/workflow-suite/scripts/ship-branch.sh \
         --branch "feat/<slug>" --issues "<repo_issues>" \
         --integration "<integration_branch>" --repo "<owner>/<repo>" {--automerge_if_auto})
       ```
     - Record each PR URL and state (`pr-open` or `merged`) in `_spec-backlog-ledger.jsonl`.
     - If `ship-branch.sh` exits `2` (`CI_FAILED`) or `3` (`REVIEWS_PENDING`), dispatch `remediator` (`Model: "inherit"`, escalating to `work-exec` with `Model: "pro"` after 2 attempts), wait reactively, kill on return, and re-run `ship-branch.sh`.

7. **Auto-Sync Delta Specs & Archive**:
   - Once all touched repos for the unit have committed & shipped (or merged when `auto` is set):
     - Verify archive target `<planningHome.changesDir>/archive/<target-name>` does not collide (`YYYY-MM-DD-<slug>`, never stacking a second date).
     - If `artifactPaths.specs.existingOutputPaths` is non-empty, fetch `openspec instructions specs --change "<slug>" --json` once, perform the canonical inline delta-to-main spec merge into `<planningHome.root>/openspec/specs/<capability-path>/spec.md`, and run `openspec validate --specs` (with `--store "<id>"` if set). Stop without archiving if validation fails.
     - Move `changeRoot` to `<planningHome.changesDir>/archive/<target-name>`.
     - Clean up merged/shipped worktrees only when safe (clean working tree and pushed to remote): `git -C "<repo_dir>" worktree remove "<wt>"`.
   - Record `archived` in `_spec-backlog-ledger.jsonl` and update `update_steps`.

### 4B. Executing `repo-backlog` Units

For repo-local `/work <issues>` or `/backlog` units:
1. If a linked OpenSpec change is named (e.g., `openspec/changes/<slug>/`), pass its path as required context and verify whether it already exists (never re-propose an existing change).
2. Run the standard single-branch `/work` or `/backlog` loop inside `<repo_dir>` (1 commit per issue after changed-file-scoped tests pass).
3. Before opening the PR (unless all changes are strictly docs-only), run Step 4A.4's adversarial E2E/invariant verification, remediation, and workflow docs pass (`docs-and-adversarial-verification.md`) so shipped user/agent workflows are challenged, verified, and documented (end-user or internal as appropriate), then run the Pre-Merge Critique Gate and ship 1 PR via `ship-branch.sh` with `--automerge` iff `auto`.
4. If the unit has a linked OpenSpec change and the PR shipped/merged, auto-sync its delta specs (`openspec validate --specs`) and archive it.
5. Record unit status, commit SHAs, and PR URL in `_spec-backlog-ledger.jsonl`.

### 4C. Executing `verify` Units

Run the requested verification command (e.g., `/audit dry-run` or cross-repo verification suite) in the target repo/workspace, capture its exit status and report path, and append a `verify` entry to `_spec-backlog-ledger.jsonl`.

---

## Step 5: Final Burndown Summary

Mark all steps complete via `update_steps` and present a concise burndown report derived directly from `_spec-backlog-ledger.jsonl`, `git`, `gh pr view`, and `openspec list --json`:
- **Phases & Units**: status per unit (`archived` / `pr-open` / `merged` / `blocked` / `skipped`)
- **PRs Opened / Merged**: grouped by repository with clickable PR URLs and CI state
- **OpenSpec Changes**: synced capabilities and archive paths (plus any changes left active due to blockers)
- **Adversarial Verification & Workflow Docs**: remediations applied, E2E/formal verification coverage, and end-user or internal workflow docs updated per repo
- **Verification / Audit Verdict**: outcome of any final verification phase
- **Resume Command** (if any unit was `blocked` or `skipped`): `/backlog-spec resume`
