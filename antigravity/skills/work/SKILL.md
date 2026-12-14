---
name: work
description: Start or resume work on one or more GitHub issues/PRs on a single branch (one commit per issue after tests pass, single PR at the end of the run) using Gemini 4 role-based routing (Neon Medium for orchestration, planning & complex execution; Hydrogen High / XHigh preferred for delegated subagent execution; Carbon strictly gated behind user approval; or Claude Opus 5.5 under --claude).
---

Repo context: run `~/.gemini/config/plugins/workflow-suite/scripts/branches.sh` first to resolve `owner`, `repo`, `repo_root`, `current_branch`, `integration_branch`, and `release_branch`.

Start or resume E2E feature delivery for the issue(s)/Story/PR(s) named by `{selector}` on a **single run branch (`{run_branch}`)** without PR stacks (`--stack`), following [`references/e2e-delivery.md`](./references/e2e-delivery.md):
1. **Single Source of Truth & Zero Partial Merges**: Read `AGENTS.md`, `docs/architecture.md`, `docs/ui-norms.md`, `openspec/changes/<feature-slug>/` (when present), `.planning/CONTEXT.md`, and `.planning/STATE.md`. Never merge partial/stubbed work; large PRs are permitted for complete vertical slices.
2. **Stories, Native Sub-Issues & Planning Validator**: If a queued issue is a `story` with native GitHub sub-issues (`gh api repos/{owner}/{repo}/issues/<STORY>/sub_issues`, falling back to `- [ ] #N` tasklists on API error), expand its open sub-issues in order. For multi-issue Stories, run a fresh **Planning Validator** subagent (`Model: "inherit"`, Neon Medium, max 2 rounds) before coding.
3. **Per-Issue / Sub-Issue Fresh-Context Loop**: On `{run_branch}` (`feat/<feature-slug>`, `{type}/{n}-{slug}`, or `feat/work-{first}-{last}`), implement each issue/sub-issue in a fresh subagent, run **changed-file-scoped tests** until passing (skip on `docs-only`; API + UI when `RUN_UI=1`), update `.planning/STATE.md` (if used), and create **one commit** (`<type>(<scope>): <summary> (#{n})` + `Co-authored-by: Gemini <noreply@google.com>`).
4. **Hard Pre-Merge Critique Gate & Single PR (No Mandatory `act`)**: Once all issues/sub-issues are committed on `{run_branch}`, run changed-file-scoped deterministic checks (`scripts/run-local-ci.sh --branch "{run_branch}" --base "{integration_branch}" --list-scope` + stack checks + `--mark-verified`), run the **risk-tiered Pre-Merge Critique Gate** (1 holistic reviewer for small diffs, or 2+1 parallel reviewers with >80% confidence bar and max 2 fix rounds per `references/e2e-delivery.md`), then ship **a single PR** via `scripts/ship-branch.sh`, archive `openspec/changes/<slug>/` if present, and reset `.planning/` if used.

## Operating Context, Gates, Role-Based Model Routing & Context Efficiency

- **Two modes, different gate sets:**
  - **Inline mode** (single explicit `#N` without `--swarm`/`swarm`): Two user gates — (1) **plan approval** via a native Antigravity Plan Artifact (`<Artifact Directory>/issue-{N}-plan.md` with `ArtifactMetadata: {RequestFeedback: true, UserFacing: true}`), (2) **PR review** via `ask_question` after the Hard Pre-Merge Critique Gate passes and before pushing/opening the single PR.
  - **Orchestrated mode** (multiple issues, Story with sub-issues, description selector, or opt-in `--swarm`/`swarm` flag): **One user gate only** — (1) **queue confirmation** via `ask_question` (bypassed when `auto` is passed), after which per-issue workers, the Pre-Merge Critique Gate, and single-PR shipping run unattended. The main session acts strictly as orchestrator/coordinator, never reading source files, running tests, or inspecting diffs.
- **Role-Based Model Routing (see §0c table)**: Default (`gemini`): orchestrate & plan on **Gemini 4 Neon Medium** (`gemini-4-neon-medium`, 0 switches for `work-plan`/`work-exec-neon`), delegate standard `work-exec`/`remediator`/`work-scout` to **Gemini 4 Hydrogen High** (`gemini-4-hydrogen-high`), and gate **Carbon** behind explicit `ask_question` approval. Under `--claude`: write `.agents/claude-active`, set session to `claude-opus-5-5-medium`, and use `Model: "inherit"` (never `"flash"`/`"pro"`).
- **Context-Churn & Opt-In `--swarm`**: Stay on `{run_branch}` (`backlog-teardown.sh --keep-branch`), skip `work-scout` when warm (`skip_scout=1`), and batch teardown + preflight + next spawn in one turn. Unless `--swarm` (or `swarm`) is explicitly passed, `{use_swarm}` is `false` (use `invoke_subagent`); only read [`references/swarm-execution.md`](./references/swarm-execution.md) when `{use_swarm}` is `true`.

## Step-by-Step Instructions

### 0. Detect Repository (once, before everything)

1. Run `bash ~/.gemini/config/plugins/workflow-suite/scripts/branches.sh` to obtain `{owner}`, `{repo}`, `{repo_root}`, and `{integration_branch}`.
2. If `owner` came back empty, error: `"No GitHub repository found. This command requires a GitHub repo with an authenticated gh CLI."` and stop.

### 0a. Parse the Selector & Build the Issue Queue

Turn the raw argument string into flags plus an ordered queue (token stripping is order-independent):

1. **Strip `auto`** → sets `{automerge} = true`; otherwise `false`.
2. **Strip `--claude` or `claude`** → sets `{model_family} = claude` (writes `{repo_root}/.agents/claude-active` and switches session once to `claude-opus-5-5-medium`); otherwise `{model_family} = gemini` (keeps coordinator on `gemini-4-neon-medium`, or switches to `gemini-pro-orchestrator-neon` when `--swarm`/`swarm` is passed).
3. **Strip `--swarm` or `swarm`** → sets `{use_swarm} = true`; otherwise **`false`** (default OFF).
4. **Strip `parallel=N`** → sets `{parallel} = N` (positive integer; **never** sets `{use_swarm}` on its own). Default `{parallel}` is `3` when `--swarm`/`swarm` was passed alone, else `1`.
5. **Strip model override token** (standalone whitespace-delimited token; passing more than one is a usage error):
   - `hydrogen`, `hydrogen-high`, `good`, or `flash` → `{exec_override} = hydrogen`.
   - `hydrogen-xhigh` or `xhigh` → `{exec_override} = hydrogen-xhigh`.
   - `neon`, `argon`, `pro`, `better`, or `opus` → `{exec_override} = neon` (`opus` also sets `{model_family} = claude`).
   - `neon-high` or `neon-xhigh` → `{exec_override} = neon-high`.
   - `carbon`, `best`, or `opus-high` → `{exec_override} = carbon` (`carbon`/`best` counts as explicit user approval for Carbon in this run; `opus-high` also sets `{model_family} = claude`).
   - `sonnet` → `{exec_override} = sonnet` and `{model_family} = claude`.
   - With none, `{exec_override}` is empty and each issue's exec role comes from its plan's `## Exec model` section (§0c), defaulting to **`hydrogen` (Gemini 4 Hydrogen High / Claude Opus 5.5 Medium)**, using **`neon` / `neon-high`** for complex/architectural tasks, and gating **`carbon`** behind explicit user approval via `ask_question`.
6. The remainder is `{selector}`. Parse `{selector}` into an ordered, de-duplicated, ascending issue queue `{queue}`:
   - `#N` / `N` → `[N]`; `#A-B` / `A-B` → `A..B`; `#1,#3,5` → `[1,3,5]`.
   - **Anything else → description.** Resolve to open issues via `gh issue list --state open --label ... --json number,title` or `gh issue list --state open --search "<text>" --json number,title`.
7. Set `{orchestrated} = true` if `{queue}` has `> 1` issue, came from a description, or `{use_swarm}` is `true`; otherwise `{orchestrated} = false`.
8. **Determine the single `{run_branch}` for the run**:
   - Single issue `#N`: `{run_branch} = "{type}/{N}-{slug}"`.
   - Multiple issues (`first` .. `last`): `{run_branch} = "feat/work-{first}-{last}"`.

### 0b. Confirm the Queue (user gate #1 — orchestrated / swarm mode only)

If `{orchestrated}` is true:
1. Print each resolved item as `#N — title`.
2. State the execution plan: **single branch** (`{run_branch}`, 1 commit per issue/sub-issue after changed-file-scoped tests pass, single PR at end of run), **mode** (`sequential` default, or `swarm` when `--swarm` was passed), **model policy** (`Orchestrator & Plan: Neon Medium / Opus Medium; Default Delegated Exec: Hydrogen High / Opus Medium; Complex Exec: Neon Medium / High; Carbon: user approval required`), **verification policy** (`changed-file-scoped tests per issue — skip docs-only, API+UI on API changes — followed by deterministic checks + 5-subagent Pre-Merge Critique Gate; no act`), and **merge policy** (`auto` squash-merges the single PR + archives OpenSpec; otherwise opens the single PR and checks cloud CI).
3. If `{automerge}` is `false`, call `ask_question` to confirm starting the queue (this is the **only** user gate in orchestrated/swarm mode, except any Carbon approval gate). If `{automerge}` is `true` (`auto` passed), bypass `ask_question` and proceed directly.

### 0c. Plan-file handoff & Choosing the Exec Model (`hydrogen` Default vs. `neon` Complex vs. User-Approved `carbon`)

Every issue's stages hand off through files on disk:
- **Context Path**: `{repo_root}/.agents/plans/issue-{number}.context.md` (written by `work-scout` only when `skip_scout=0`).
- **Plan Path**: `{repo_root}/.agents/plans/issue-{number}.md` (exact absolute path).
- **Seven Required Plan Sections**:
  1. `## Context` — issue number, title, problem/goal.
  2. `## Task checklist` — the issue's `- [ ]` items with current validated state.
  3. `## Files` — specific paths to create / modify / delete.
  4. `## Implementation approach` — ordered steps, edge cases, risks.
  5. `## Verification` — native local test commands and package-scoped typecheck/lint to run and pass before committing the issue.
  6. `## Definition of done` — numbered criteria fixing scope, enumerated edge cases, proof commands, and same-commit `docs/` + `docs/feature-matrix.md` + `docs/test-plan.md` updates.
  7. `## Exec model` — one line: `hydrogen` (**Default — Hydrogen High**), `hydrogen-xhigh` (**Intensive Execution — Hydrogen XHigh**), `neon` / `neon-high` (**Complex / Architectural — Neon Medium / High**), or `carbon` (**User Approval Required — Carbon Medium / Opus High**), plus a one-sentence reason per `agents/work-plan.md`.

After `work-plan` returns, verify `## Definition of done` is non-empty:
```bash
awk '/^## Definition of done/{f=1;next} f&&/^## /{exit} f&&NF{print;exit}' "{plan_file_path}"
```
Empty output is the blocker `plan stage returned without a done contract`. Resolve the issue's exec role:
```bash
awk '/^## Exec model/{f=1;next} f&&/^## /{exit} f&&NF{print;exit}' "{plan_file_path}" \
  | grep -oiE 'hydrogen-xhigh|xhigh|hydrogen-high|hydrogen|neon-xhigh|neon-high|neon|opus-high|carbon|best|opus|argon|better|pro|flash|good|sonnet' | head -1 | tr '[:upper:]' '[:lower:]'
```

| Resolved Exec Role (`{exec_override}` wins over plan) | Default Gemini (`{model_family} == gemini`, orchestrator on `gemini-4-neon-medium`) | Opt-In `--claude` (`{model_family} == claude`, session on `claude-opus-5-5-medium`) | Opt-In `--swarm` `model` ID (`gemini` / `--claude`) |
|---|---|---|---|
| **Hydrogen — DEFAULT DELEGATED EXEC** (`hydrogen` / `hydrogen-high` / `good` / `flash` *or missing*) | `swarm{action: "model", model: "gemini-4-hydrogen-high"}` → `work-exec` (`Model: "inherit"`), restore `gemini-4-neon-medium` on return | `work-exec` (`Model: "inherit"` on `claude-opus-5-5-medium`) | `gemini-4-hydrogen-high` / `claude-opus-5-5-medium` |
| **Hydrogen XHigh — INTENSIVE EXEC** (`hydrogen-xhigh` / `xhigh`) | `swarm{action: "model", model: "gemini-4-hydrogen-xhigh"}` → `work-exec` (`Model: "inherit"`), restore `gemini-4-neon-medium` on return | `work-exec` (`Model: "inherit"` on `claude-opus-5-5-medium`) | `gemini-4-hydrogen-xhigh` / `claude-opus-5-5-medium` |
| **Neon — COMPLEX / ARCHITECTURAL EXEC** (`neon` / `neon-high` / `argon` / `pro` / `better` / `opus`) | `work-exec-neon` (`Model: "inherit"` on `gemini-4-neon-medium` — **0 switches**; or switch to `gemini-4-neon-high` for `neon-high`) | `work-exec-neon` (`Model: "inherit"` on `claude-opus-5-5-medium` / `high`) | `gemini-4-neon-medium` (`gemini-4-neon-high`) / `claude-opus-5-5-medium` |
| **Carbon — USER APPROVAL REQUIRED** (`carbon` / `best` / `opus-high`) | **Ask user via `ask_question` first** (unless `carbon`/`best` passed on CLI); if approved, `swarm{action: "model", model: "gemini-4-carbon-medium"}` → `work-exec-carbon` (`Model: "inherit"`), restore `gemini-4-neon-medium` on return (if declined, use `work-exec-neon` on `gemini-4-neon-high`) | `swarm{action: "model", model: "claude-opus-5-5-high"}` → `work-exec-carbon` (`Model: "inherit"`) | `gemini-4-carbon-medium` (user-approved only) / `claude-opus-5-5-high` |

> **Neon Orchestrator + Hydrogen Delegation**: When `{use_swarm} == false`, **never** call `swarm{action: "add"}`. Keep the coordinator session on `gemini-4-neon-medium` (default) or `claude-opus-5-5-medium` (`--claude`) for orchestration, `work-plan`, and complex `work-exec-neon` (`Model: "inherit"`, 0 switches). When delegating `work-exec`, `work-scout`, or `remediator` to Hydrogen, switch via `swarm{action: "model", model: "gemini-4-hydrogen-high"}` right before `invoke_subagent(..., Model: "inherit")` and restore `gemini-4-neon-medium` on return. Never switch to `gemini-4-carbon-*` without explicit user approval.

---

## Per-Issue Single-Branch Stage Dispatch Instructions (Steps 1–4)

> **Opt-In Swarm Path (`{use_swarm} == true` ONLY)**: When `--swarm` (or `swarm`) was explicitly passed, follow [`references/swarm-execution.md`](./references/swarm-execution.md) and fold each verified issue commit onto `{run_branch}` before Step 5.

For default subagent execution (`{use_swarm} == false`), run Steps 1–4 for each issue `#{n}` in `{queue}` on `{run_branch}`:

> **Reactive Wakeup, Two-Phase Subagent Lifecycle & Escalation**:
> - **Turn A (Spawn)**: When `invoke_subagent` returns `Created the following subagent`, output a 1-sentence status update with **ZERO tool calls (`tool_calls: []`)** to end your turn immediately.
> - **Turn B (Completion `<SYSTEM_MESSAGE>`)**: Once `sender=<conversation_id>` arrives, call `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` and dispatch the next stage in the **same turn**.
> - **Stuck-Subagent Auto-Recovery & Escalation (`Hydrogen → Neon` → User-Approved `Carbon` / `Opus Medium → Opus High`)**: If a stage reports `exit 124`, `BLOCKED`, or stalls:
>   1. Inspect `tail -n 10 ~/.gemini/antigravity-cli/brain/<conversation_id>/.system_generated/logs/transcript.jsonl` to pinpoint the hung command/test.
>   2. Kill the stuck subagent (`manage_subagents(Action: "kill")`) and sweep orphans (`stage-processes.sh sweep {n} --tree "{repo_root}"` and `reap-orphans.sh --kill`).
>   3. **Retry once on `work-exec-neon` (`Model: "inherit"` on `gemini-4-neon-medium` / `gemini-4-neon-high`; or `claude-opus-5-5-high` under `--claude`)** with a `## Prior Attempt Timed Out / Blocked` root-cause section in its prompt. If the Neon retry also fails, ask the user via `ask_question` before escalating to `work-exec-carbon` (`gemini-4-carbon-medium`), or record `BLOCKED` and stop.

### 1. Preflight on `{run_branch}`, Snapshot & Sentinel
```bash
mkdir -p "{repo_root}/.agents/plans"
# On first issue: keep coordinator session on gemini-4-neon-medium (or write .agents/claude-active + switch to claude-opus-5-5-medium under --claude)
bash ~/.gemini/config/plugins/workflow-suite/scripts/backlog-preflight.sh {n} \
  --integration "{integration_branch}" --repo {owner}/{repo} --stash \
  --tree "{repo_root}" --branch "{run_branch}"
printf '{"issue":%s,"stage":"plan","branch":"%s","owner":"%s","repo":"%s","family":"%s","session":"%s"}\n' \
  "{n}" "{run_branch}" "{owner}" "{repo}" "{model_family}" "${CONVERSATION_ID:-}" > "{repo_root}/.agents/work-active-{n}"
bash ~/.gemini/config/plugins/workflow-suite/scripts/stage-processes.sh snapshot {n}
```
Record `head_before=$(jq -r '.base_tip' "{repo_root}/.agents/plans/issue-{n}.preflight.json")`.

### 2. Scout Stage (`work-scout` — Skipped When Warm `skip_scout=1`)
- **Fast-path (`skip_scout=1` — default whenever repo map exists, explicit files are named, or after issue #1)**: Skip `work-scout` and proceed directly to Step 3 (`work-plan`) in the same turn.
- **Cold-cache path (`skip_scout=0`)**: Switch session to `gemini-4-hydrogen-high` (or keep `claude-opus-5-5-medium` under `--claude`) and dispatch `invoke_subagent` (`TypeName: "work-scout"`, `Model: "inherit"`, `Role: "Scout Issue #{n}"`), then **end turn with zero tool calls**:
> Scout issue #{n} from `{repo_root}/.agents/plans/issue-{n}.preflight.json` in `{repo_root}`. Write `{repo_root}/.agents/plans/issue-{n}.context.md` (<150 lines with `path:line` citations), refresh the repo-map cache, and return ONLY the context file's absolute path.

On completion, kill `{scout_id}`, restore `gemini-4-neon-medium`, and dispatch `work-plan` (Step 3) in the **same turn**.

### 3. Plan Stage (`work-plan` — Gemini 4 Neon Medium / Opus Medium Default)
Record `epoch=$(date +%s)` and update `.agents/work-active-{n}` stage to `"plan"`. Dispatch `invoke_subagent` (`TypeName: "work-plan"`, `Model: "inherit"` — inheriting `gemini-4-neon-medium` with zero switches, or `claude-opus-5-5-medium` under `--claude`, `Role: "Plan Issue #{n}"`), then **end turn with zero tool calls**:
> Plan issue #{n} on branch `{run_branch}` (base `{integration_branch}`) in `{repo_root}`. Preflight: `{repo_root}/.agents/plans/issue-{n}.preflight.json`. Scout context (if any): `{context_path}`.
> 1. Establish the done contract from `.preflight.json` (`feature-closure` §B1); upgrade thin issues in place via `gh issue edit` (`decomposition.md` §A2).
> 2. Write the 7-section plan to `{plan_file_path}` (`## Context`, `## Task checklist`, `## Files`, `## Implementation approach`, `## Verification`, `## Definition of done`, and `## Exec model` choosing `hydrogen` [default], `hydrogen-xhigh`, `neon` / `neon-high` [complex/architectural issues >8 files, concurrency/races, security/auth/crypto, complex migrations, or unlocated root causes], or `carbon` [user approval required]).
> 3. Return ONLY `{plan_file_path} · exec=<hydrogen|hydrogen-xhigh|neon|neon-high|carbon> · <1-line summary>`.

On completion, kill `{plan_id}`, resolve `{exec_agent}` and `{exec_model}` per §0c (prompting via `ask_question` if `exec=carbon` and not already approved), and:
- **Inline mode (`{orchestrated} == false`)**: Write `{plan_file_path}` to `<Artifact Directory>/issue-{n}-plan.md` with `ArtifactMetadata: {RequestFeedback: true, UserFacing: true, Summary: "..."}` for user review before Step 4.
- **Orchestrated mode (`{orchestrated} == true`)**: Dispatch Step 4 in the **same turn**.

### 4. Per-Issue / Sub-Issue Fresh-Context Exec, Changed-File Testing, & Commit Stage (`work-exec`, `work-exec-neon`, or `work-exec-carbon`)
Update `.agents/work-active-{n}` stage to `"exec"`, switch session model per §0c if needed, and dispatch `invoke_subagent` (`TypeName: "{exec_agent}"`, `Model: "inherit"`, `Role: "Exec Issue #{n}"`), then **end turn with zero tool calls**:
> Implement issue #{n} on `{run_branch}` (base `{integration_branch}`). Plan: `{plan_file_path}`. Preflight: `{repo_root}/.agents/plans/issue-{n}.preflight.json`.
> 1. Read the parent Story & sub-issue, `openspec/changes/<slug>/` (if present), `.planning/CONTEXT.md`, `.planning/STATE.md`, `docs/architecture.md`, and `docs/ui-norms.md` before coding.
> 2. Implement `## Definition of done` cleanly and completely on `{run_branch}`; update `docs/` contracts, `docs/feature-matrix.md`, `docs/test-plan.md`, `Repo map`, and `.planning/STATE.md`.
> 3. Run **changed-file-scoped** tests (`## Verification`; skip on `docs-only`; run API + UI on API changes) until passing.
> 4. Create **one commit** on `{run_branch}` (`<type>(<scope>): <summary> (#{n})` + `Co-authored-by: Gemini <noreply@google.com>`). Do NOT push, run `/pr`, or `/automerge`.
> 5. Return ONLY: `LOCAL #{n} · branch={run_branch} · committed {short_sha} · {k} follow-up issues · procs=0`.

On completion, kill `{exec_id}`, verify `{run_branch}` advanced past `head_before`, append `{n}` to `{completed_issues}`, and run `backlog-teardown.sh --keep-branch` (plus the next issue's `backlog-preflight.sh` and Step 3 dispatch if issues remain in `{queue}`) in the **same turn**:
```bash
bash ~/.gemini/config/plugins/workflow-suite/scripts/backlog-teardown.sh {n} \
  --integration "{integration_branch}" --root "{repo_root}" --branch "{run_branch}" --keep-branch
```

---

## Hard Pre-Merge Critique Gate & Single PR Phase (Step 5 — Once After All Queued Issues/Sub-Issues Are Committed)

### 5a. Step 1: Deterministic Changed-File-Scoped Checks (No `act`)
1. Run `bash ~/.gemini/config/plugins/workflow-suite/scripts/run-local-ci.sh --branch "{run_branch}" --base "{integration_branch}" --list-scope` to compute `CI_SCOPE`, `SKIP_CI`, `RUN_API`, `RUN_UI`, and `AFFECTED_TOOL`.
2. If `SKIP_CI=1` (`docs-only`), run `run-local-ci.sh --mark-verified`, skip tests and critique, and proceed to Step 5c.
3. Otherwise, run the repo's deterministic build/typecheck/formatter/linter/tests matching `CI_SCOPE` (preferring `.agents/ci.json` or `AFFECTED_TOOL`). Fix failures on `{run_branch}`, then run `run-local-ci.sh --branch "{run_branch}" --base "{integration_branch}" --mark-verified`.

### 5b. Step 2 & 3: Risk-Tiered Pre-Merge Critique Gate & Bounded Fix Loop (Max 2 Rounds)
Per [`references/e2e-delivery.md`](./references/e2e-delivery.md) Phase 4, run against `git diff {integration_branch}...HEAD` with an adversarial >80% confidence blocking bar:
- **Small diff (≤3 code files, `RUN_UI=0`)**: 1 holistic reviewer (`Model: "inherit"`, Neon Medium).
- **Multi-file / high-risk diff**: 2+1 parallel reviewers (Reviewer 1 on Neon Medium: E2E/Spec + Code Quality + Minimal Diff; Reviewer 2 on Hydrogen High: Aggressive Test Signal/Mutation; Reviewer 3 on Neon Medium *only when `RUN_UI=1`*: Live UI/UX).
- If any reviewer returns `FAIL`, fix verified blocking findings on `{run_branch}`, re-run Step 5a, and re-run failing reviewer(s) (**hard cap: max 2 rounds**; escalate remaining items after round 2).

### 5c. Ship Single PR, Merge & Promote Spec (`ship-branch.sh`)
- **Inline mode (`{orchestrated} == false`)**: Present PR title, E2E summary, and critique verdicts via `ask_question` (user gate #2) before pushing.
- Run:
  ```bash
  bash ~/.gemini/config/plugins/workflow-suite/scripts/ship-branch.sh \
    --branch "{run_branch}" --issues "{comma_separated_completed_issues}" \
    --integration "{integration_branch}" --repo "{owner}/{repo}" {--automerge_if_auto}
  ```
  - **Exit `0` (`SHIPPED_AND_MERGED` / `SHIPPED_OPEN`)**: If merged, close parent Story if still open, archive `openspec/changes/<feature-slug>/` into `openspec/specs/` + `openspec/archive/` (if present), and reset/archive `.planning/` (if present).
  - **Exit `2` (`CI_FAILED`) or `3` (`REVIEWS_PENDING`)**: Switch to `gemini-4-hydrogen-high` and dispatch `remediator` (`Model: "inherit"`, or `claude-opus-5-5-medium` under `--claude`; escalate to `work-exec-neon` after 2 failures; ask user via `ask_question` before Carbon), wait reactively, kill on return, restore `gemini-4-neon-medium`, and re-run `ship-branch.sh`.
  - **Exit `5` (`COPILOT_FOLLOWUP_REQUIRED`)**: Create `fix/copilot-review-followup-${pr_num}` from `{integration_branch}`, dispatch `work-exec-neon` to implement `.agents/copilot-followups.jsonl`, test, commit, and ship via `ship-branch.sh --followup-file ... --automerge`.

### 6. Closing Summary
Remove `{repo_root}/.agents/ci-verified` and `{repo_root}/.agents/claude-active`, and report ground-truth `Done` (all commits + single PR URL), `Verification run` (changed-file checks + 5-subagent critique verdicts + cloud CI), `Docs & OpenSpec updated`, `Blockers handled`, and `Follow-up issues opened`.
