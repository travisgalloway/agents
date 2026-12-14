# Opt-In Native Agent Swarm Execution (`--swarm`) for `/work` and `/backlog`

> **Strictly Opt-In (`--swarm` / `swarm` flag ONLY)**: Native Agent Swarms consume tokens rapidly across board wakeups, peer verification, and auxiliary workers. Load and execute this runbook **only** when the user explicitly passed `--swarm` (or `swarm`) to `/work` or `/backlog`. Passing `parallel=N` without `--swarm` uses standard `Workspace: "share"` `invoke_subagent` calls — never a swarm.

---

## 1. Model Pinning & Single-Branch Land Discipline in `--swarm` Mode

Default `/work` and `/backlog` runs execute sequentially on a single branch (`{run_branch}`) via lightweight `invoke_subagent` handoffs. When the user explicitly opts into **`--swarm`** (e.g. `/work --swarm #12-18` or `/backlog --swarm`), Antigravity's native **Agent Swarm** (`swarm`, `post_message`, `read_board`, `swarm_wait`) runs file-disjoint issues in parallel worktrees and lands each issue as **one tested commit on the single `{run_branch}`** (producing **one single PR** at the end of the run, never a PR stack):

1. **Coordinator & Role-Based Model Pinning (`Orchestrator (Neon)` Coordinator; Workers: Default Hydrogen High / XHigh; Neon for Complex; User-Approved Carbon)**:
   - **Coordinator (`--swarm` only)**: Pin the coordinator session once at run start via `swarm{action: "model", model: "gemini-pro-orchestrator-neon"}` (`Orchestrator (Neon)`, or `"claude-opus-5-5-medium"` under `--claude`). Because `swarm{action: "add"}` pins each worker's `model` explicitly, the coordinator benefits from dedicated Neon orchestrator reasoning with zero worker model-inheritance conflict.
   - **Default Execution (`hydrogen` / `hydrogen-high`)**: `"gemini-4-hydrogen-high"` (default) or **`"claude-opus-5-5-medium"`** (`--claude`) — default for all well-specified wave issue authors and `@verifier`.
   - **Intensive Execution (`hydrogen-xhigh`)**: `"gemini-4-hydrogen-xhigh"` (default) or **`"claude-opus-5-5-medium"`** (`--claude`) — for dense algorithmic or multi-step test-fix issues.
   - **Complex / Architectural Execution (`neon` / `neon-high` / `argon` / `pro` / `better` / `opus`)**: `"gemini-4-neon-medium"` or `"gemini-4-neon-high"` (default) or **`"claude-opus-5-5-medium"`** (`--claude`) — for complex multi-module, concurrency, security, or architectural issues.
   - **Frontier Escalation (`carbon` / `best` / `opus-high` — USER APPROVAL REQUIRED)**: `"gemini-4-carbon-medium"` (only after explicit user approval via `ask_question` or explicit `carbon`/`best` CLI flag) or **`"claude-opus-5-5-high"`** (`--claude`).
2. **Isolated Shared Worktrees (`workspace: "share"`) Folded into Single `{run_branch}`**:
   - Each wave author works in its `workspace: "share"` worktree off `{run_branch}`, runs its tests until passing, and creates **one commit** (`<type>(<scope>): <summary> (#{n})`).
   - Once `@verifier` verifies an author's commit and tests, the coordinator cherry-picks/fast-forwards that issue's commit onto `{run_branch}` in `{repo_root}` **before** calling `swarm{action: "kill", name: "issue-{n}"}`.
3. **Token-Lean Overhead Policy**:
   - Default `verifier` to **`gemini-4-hydrogen-high`** (or `"claude-sonnet-5-5-medium"` under `--claude`).
   - **Skip `narrator` and `monitor` on small waves (`< 4` concurrent authors)** — only spawn `monitor` (`gemini-4-hydrogen-low`) and `narrator` when `≥ 4` issue authors run concurrently.

---

## 2. Wave Partitioning & Collision Prevention

1. **Plan First**: Run `backlog-preflight.sh` (with `--allow-extra-worktrees` when worktrees are active) and `work-plan` so every issue in the wave has `.agents/plans/issue-{n}.md` with `## Files`, `## Definition of done`, and `## Exec model` (`hydrogen` | `hydrogen-xhigh` | `neon` | `neon-high` | `carbon`).
2. **Partition by Dependency + Disjoint Source Files**:
   - Group ready issues into waves of up to `{parallel}` issues whose planned `## Files` (excluding `docs/feature-matrix.md` and `docs/test-plan.md`) **do not overlap**.
   - Have each wave author edit **only its own capability/issue row** in `docs/feature-matrix.md` and `docs/test-plan.md`.

---

## 3. Starting the Swarm (Turn 1)

`post_message`, `read_board`, and `swarm_wait` appear on the turn **after** your first `swarm{action: "add"}`. On Turn 1:

1. **Write the Swarm Sentinel**:
   ```bash
   printf '{"mode":"swarm","session":"%s","ts":%s}\n' "${CONVERSATION_ID:-}" "$(date +%s)" > "{repo_root}/.agents/swarm-active"
   ```
2. **Title the Swarm**:
   ```json
   {"action": "title", "title": "work: #12, #15, #19"}
   ```
3. **Add `monitor` and `narrator` ONLY for Large Swarms (`≥ 4` concurrent authors)**.
4. **Add 1 `verifier` per 2–4 Issue Authors**:
   ```json
   {
     "action": "add",
     "name": "verifier",
     "model": "{verifier_model_id}",
     "workspace": "inherit",
     "brief": "You are the wave verifier in {repo_root}. Never edit files or commit. When an @issue-N author tags you with sha={sha}, inspect `git -C {repo_root} show --stat {sha}` and verify every criterion in `{repo_root}/.agents/plans/issue-N.md` (## Definition of done, passing test evidence in their post, and updated docs/feature-matrix.md + docs/test-plan.md rows). If anything is missing, @mention ONLY `@issue-N` with exact file:line fixes. When verified, post `@coordinator VERIFIED #N · sha={sha}`."
   }
   ```
5. **Add One Author per Wave Issue (`workspace: "share"`, Default `Hydrogen High`, `Neon Medium / High` for Complex Issues, User-Approved `Carbon`)**:
   - Map `## Exec model` (or `{exec_override}`) to exact `model` ID:
     - `hydrogen` / `hydrogen-high` / `good` / `flash` (**Default**) → `"gemini-4-hydrogen-high"` (or `"claude-opus-5-5-medium"` under `--claude`)
     - `hydrogen-xhigh` / `xhigh` (**Intensive Execution**) → `"gemini-4-hydrogen-xhigh"` (or `"claude-opus-5-5-medium"` under `--claude`)
     - `neon` / `argon` / `pro` / `better` / `opus` (**Complex / Architectural**) → `"gemini-4-neon-medium"` (or `"claude-opus-5-5-medium"` under `--claude`)
     - `neon-high` / `neon-xhigh` (**Deep Complex**) → `"gemini-4-neon-high"` (or `"claude-opus-5-5-high"` under `--claude`)
     - `carbon` / `best` / `opus-high` (**User Approval Required**) → `"gemini-4-carbon-medium"` only after explicit user approval via `ask_question` or CLI flag (or `"claude-opus-5-5-high"` under `--claude`)
   - Spawn each author with a concise brief:
     ```json
     {
       "action": "add",
       "name": "issue-{n}",
       "model": "{pinned_model_id}",
       "workspace": "share",
       "brief": "You own GitHub issue #{n} based on `{run_branch}`. Plan: `{plan_file_path}`. Preflight: `{repo_root}/.agents/plans/issue-{n}.preflight.json`. 1) Checkout a worktree branch from `{run_branch}` (`git checkout -B work-{n} {run_branch}`). 2) Read `openspec/changes/`, `.planning/CONTEXT.md`, `.planning/STATE.md`, `docs/architecture.md`, and `docs/ui-norms.md` when present, implement `## Definition of done` completely, and update `docs/` contracts, `docs/feature-matrix.md`, `docs/test-plan.md`, and `.planning/STATE.md`. 3) Run changed-file-scoped `## Verification` tests until passing (skip docs-only; API+UI on API changes; `WaitMsBeforeAsync: 10000`). 4) Commit as ONE commit (`<type>(<scope>): <summary> (#{n})` + `Co-authored-by: Gemini <noreply@google.com>`). Never push or run `act`. 5) Post `@verifier READY #{n} · sha=<short_sha> · tests=<summary> · followups=<k>`."
     }
     ```
6. **Show the Board & End Turn 1**: Output the board link and **end your turn immediately with no further tool calls**.

---

## 4. Running the Board Loop, Landing Commits on `{run_branch}` & Safe Teardown

On Turn 2+, drive the wave to completion:

1. **Wait Free with `swarm_wait{since: LAST}`**: Track `LAST` as the highest `#seq` read from `read_board`.
2. **Handle Quota Exhaustion or Escalation via `swarm{action: "model"}` (Never `kill` + `add`)**:
   - **Escalation (`Hydrogen High → Neon Medium → Neon High` → User-Approved `Carbon` or `Opus Medium → Opus High`)**: If a default author fails two verification rounds, escalate in place via `swarm{action: "model", name: "issue-{n}", model: "gemini-4-neon-medium"}` or `"gemini-4-neon-high"` (or `"claude-opus-5-5-high"` under `--claude`). Only escalate to `"gemini-4-carbon-medium"` after explicit user approval via `ask_question`.
   - **Quota fallback**: Step down `neon-high → neon-medium → hydrogen-high → hydrogen-low` via `swarm{action: "model"}` if a model hits `[quota]`.
3. **Land Verified Commit onto Single `{run_branch}` BEFORE `swarm{action: "kill"}` (Critical)**:
   - `swarm{action: "kill"}` permanently deletes the worker's `share` workspace.
   - When `@verifier` posts `@coordinator VERIFIED #{n} · sha={sha}`:
     1. Cherry-pick/apply `{sha}` onto `{run_branch}` in `{repo_root}` and verify `git -C "{repo_root}" rev-parse --verify "{run_branch}"` contains the issue commit:
        ```bash
        git -C "{repo_root}" checkout "{run_branch}" && git -C "{repo_root}" cherry-pick "{sha}"
        ```
     2. Only after `{run_branch}` advances in `{repo_root}`, retire the finished author (`swarm{action: "kill", name: "issue-{n}"}`) and run `backlog-teardown.sh {n} --integration "{integration_branch}" --root "{repo_root}" --branch "{run_branch}" --keep-branch`.
4. **Proceed to Next Wave or Single End-of-Run PR**:
   - Once all waves are committed onto `{run_branch}`, retire `verifier`, post `[done] All wave commits landed on {run_branch}; proceeding to changed-file CI, 5-subagent Critique Gate, and single PR`, remove `{repo_root}/.agents/swarm-active`, and execute Step 5 / Step 7 (`run-local-ci.sh --branch "{run_branch}" --base "{integration_branch}"` + 5-subagent Pre-Merge Critique Gate per `e2e-delivery.md` + `ship-branch.sh --branch "{run_branch}" --issues "..."`).
