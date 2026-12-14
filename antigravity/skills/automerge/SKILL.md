---
name: automerge
description: Drive open PRs to a squash merge autonomously using Hydrogen High / Opus Medium by default and escalating to Neon Medium / High for complex remediation (Carbon only with user approval; optional opt-in multi-PR Agent Swarm remediation via --swarm).
---

# Automerge Skill

Autonomously drive one or more open pull requests to a clean squash merge by orchestrating review remediation, CI validation, and merge-gate verification.

## Operating Mode, Role-Based Remediation Ladder, `--claude` & Opt-In `--swarm`
- Runs without pausing for approval (`ask_question` is never called during an `/automerge` run).
- **Hydrogen → Neon Remediation Ladder (Carbon Strictly User-Approved)**:
  - Keep the coordinator session on **Gemini 4 Neon Medium** (`gemini-4-neon-medium`, or `claude-opus-5-5-medium` under `--claude`).
  - **Default Delegated Execution (Attempts 1–2 — Hydrogen High)**: Switch to `gemini-4-hydrogen-high` → `remediator` on `Model: "inherit"` (or `claude-opus-5-5-medium` under `--claude`), restoring `gemini-4-neon-medium` on return.
  - **Complex / Architectural Escalation (Attempts 3–5 or `ESCALATE` — Neon Medium / High)**: `work-exec-neon` on `Model: "inherit"` (`gemini-4-neon-medium` with 0 switches, escalating to `gemini-4-neon-high` on attempt 4–5; or `work-exec-carbon` on `claude-opus-5-5-high` under `--claude`).
  - **Carbon Escalation (USER APPROVAL REQUIRED)**: Never auto-escalate to `gemini-4-carbon-*`. Only switch to `gemini-4-carbon-medium` and dispatch `work-exec-carbon` after explicit user approval via `ask_question`.
  - When `--claude` is passed, also write `{repo_root}/.agents/claude-active` at Step 1 and remove it after Step 4 so `pre-commit.sh` uses Claude credits.
- **Opt-In Multi-PR Native Agent Swarm Mode (`--swarm` or `swarm` flag ONLY — OFF by default)**:
  - Agent Swarms burn tokens quickly and are **never** used unless `--swarm` (or `swarm`) is explicitly passed (e.g. `/automerge all --swarm` or `/automerge all --claude --swarm`).
  - When `--swarm` is explicitly passed with multiple open PRs, launch a native **Agent Swarm** (`swarm{action: "title", title: "automerge: ..."}`, writing `.agents/swarm-active`): add one `pr-{n}` worker per failing/unreviewed PR (`workspace: "share"`, `model: "gemini-4-hydrogen-high"` default or `"claude-opus-5-5-medium"` under `--claude`), adding `monitor` (`gemini-4-hydrogen-low`)/`narrator` only when `≥ 4` PR workers run concurrently.
  - Each `pr-{n}` worker checks out its PR branch in its `share` worktree, fixes failing checks / resolves review threads, pushes to `origin/{headRefName}`, and posts `@coordinator READY #{pr_number} · sha={sha}`. Escalate stubborn `pr-{n}` workers in place via `swarm{action: "model", name: "pr-{n}", model: "..."}` (`hydrogen-high -> neon-medium -> neon-high` default, or `claude-opus-5-5-medium -> claude-opus-5-5-high` under `--claude`; only escalate to `carbon` after explicit user approval). Once ready, retire workers (`swarm{action: "kill"}`), post `[done]`, remove `.agents/swarm-active`, and squash-merge sequentially in queue order.
- **Zero-tool-call reactive wakeup (NEVER call `schedule`, NEVER poll, NEVER kill on spawn)**:
  1. **When `invoke_subagent` returns `Created the following subagent: { "conversationId": "{remediator_id}" }`**: Output a 1-sentence status message and **end your turn immediately with ZERO tool calls (`tool_calls: []`)**.
  2. **Only after `<SYSTEM_MESSAGE>` from `sender={remediator_id}` arrives**: Call `manage_subagents(Action: "kill", ConversationIds: ["{remediator_id}"])` and proceed.
- **Sentinel-guarded via `Stop` hook**: Writes `.agents/automerge-active-{pr_number}` before starting each PR's cycle so `stop-guard.sh` prevents premature stops when `fullyIdle` is `true` while the PR is still open.
- Stops only on an **unresolvable blocker** (merge conflict, ambiguous review requirement, exceeding 5 remediation iterations, or unfixable CI failure).

## Step 1: Parse Scope & Build PR Queue
Strip optional **`--claude`** (or **`claude`**) flag (`{model_family} = claude`; default `gemini`) and optional **`--swarm`** (or **`swarm`**) flag (`{use_swarm} = true`; default `false`), then require an explicit scope argument (`this`, `all`, or a PR number / list / range; if no argument is passed, stop and display usage rather than guessing):
- **`this`**: Target the open PR for the active branch (`gh pr list --head "$(git branch --show-current)" --state open --json number,headRefName,title -q '.[0]'`).
- **`all`**: Enumerate all open non-draft PRs (`gh pr list --state open --draft=false --json number,headRefName,title`).
- **Specific PR or Range** (`#42`, `42`, `#10-15`, `#2,#5`): Parse into an ordered, deduplicated ascending list of PR numbers and validate each with `gh pr view {n} --json number,headRefName,title,state,isDraft`.

## Step 2: Fast-Path Wait & Merge (`wait-pr-checks.sh --merge`), Escalating Remediation Only on Failure
For each PR in the queue (max 5 remediation iterations; or concurrently across failing PRs first when `{use_swarm}` is true and `> 1` PR needs remediation):

1. **Write `.agents/automerge-active-{pr_number}` and run `wait-pr-checks.sh --merge`**:
   ```bash
   mkdir -p "{repo_root}/.agents"
   printf '{"pr":%s,"owner":"%s","repo":"%s","session":"%s"}\n' \
     "{pr_number}" "{owner}" "{repo}" "${CONVERSATION_ID:-}" > "{repo_root}/.agents/automerge-active-{pr_number}"
   bash ~/.gemini/config/plugins/workflow-suite/scripts/wait-pr-checks.sh {pr_number} --repo "{owner}/{repo}" --merge
   ```
   - **Exit `0` (`MERGED #{pr_number}`)**: PR is merged and verified (`MERGED`), and `.agents/automerge-active-{pr_number}` is removed! Proceed to Step 3.
   - **Exit `4` (`BEHIND`)**: Run `gh pr update-branch {pr_number} --repo "{owner}/{repo}"` and re-run step 1 (counts against the 5-iteration cap).
   - **Exit `4` (`CONFLICT`) or `1` (`BLOCKED` / `MERGE_FAILED`)**: Remove `.agents/automerge-active-{pr_number}` and stop, surfacing the blocker verbatim.
2. **Combined Local-First Remediation (Dispatched Only on Exit `2` `CI_FAILED` or Exit `3` `REVIEWS_PENDING`)**:
   - **Batch CI + Reviews & Verify Locally Before Pushing (Zero CI Churn)**:
     - `wait-pr-checks.sh` emits BOTH `CI_FAILED` and `REVIEWS_PENDING` whenever both exist, and fails fast on `REVIEWS_PENDING` even while CI is still running. Always fix **all** failing CI jobs AND **all** `VALID` review threads in **one** batched commit & push.
     - Before pushing ANY code change, inspect `.github/workflows/*.yml` for the exact failing job command(s), **reproduce and pass those exact commands locally**, AND run `bash ~/.gemini/config/plugins/workflow-suite/scripts/run-local-ci.sh` (or the repo's lint + typecheck + affected test suite when `tool=none`) until exit `0`. Never push a speculative fix to "see what CI says."
     - **Never wait on CI twice**: Once the single batched commit is verified locally, pushed, and review threads are resolved, return immediately to Step 2.1 (`wait-pr-checks.sh --merge`) so remote CI is awaited **once** and squash-merged immediately on green.
   - Check out `{headRefName}` (`gh pr checkout {pr_number}` if not already on that branch/worktree) and execute by scope & iteration:
     - **Single-PR Warm Fast Path (`this` or 1 PR, Attempt 1, non-swarm)**: Remediate directly in the current warm session (zero cold subagent spawn overhead, following the combined local-first rule above), then loop straight back to Step 2.1.
     - **Multi-PR Queue (`all` / list) or Attempt 2 (Hydrogen High — Delegated `remediator`)**: Switch to `gemini-4-hydrogen-high` → `invoke_subagent` with `TypeName: "remediator"`, `Model: "inherit"` (or `claude-opus-5-5-medium` under `--claude`), passing the exact `CI_FAILED` / `REVIEWS_PENDING` output from Step 2.1, restoring `gemini-4-neon-medium` on return.
     - **Attempts 3–5 or `ESCALATE` returned (Neon Medium / High — Complex Execution)**: `invoke_subagent` with `TypeName: "work-exec-neon"`, `Model: "inherit"` (`gemini-4-neon-medium` on Attempt 3, switching to `gemini-4-neon-high` on Attempts 4–5; or `claude-opus-5-5-high` under `--claude`), passing the `CI_FAILED` / `REVIEWS_PENDING` details and prior attempt history. Never escalate to `gemini-4-carbon-*` without explicit user approval via `ask_question`.
   - When a subagent is invoked, end your turn immediately with zero tool calls (`tool_calls: []`). On return, kill the subagent via `manage_subagents(Action: "kill", ConversationIds: ["{remediator_id}"])`. If it reports an unresolvable `BLOCKED` after Neon (or API failure), remove `.agents/automerge-active-{pr_number}` and stop; otherwise loop back to Step 2.1.

## Step 3: Post-Merge Sync
```bash
git checkout {integration_branch}
git fetch --all -p
git merge --ff-only origin/{integration_branch}
```

## Step 4: Follow-Up PR for Deferred Large Refactors (Neon Complex Tier)
Check whether any large refactors from review comments were queued in `{repo_root}/.agents/copilot-followups.jsonl`:
```bash
[ -s "{repo_root}/.agents/copilot-followups.jsonl" ] && cat "{repo_root}/.agents/copilot-followups.jsonl"
```
If non-empty:
1. Create `fix/copilot-review-followup-${first_pr}` from `{integration_branch}`.
2. Dispatch **`work-exec-neon` (`Model: "inherit"`, `gemini-4-neon-medium` or `gemini-4-neon-high` for >8 files / concurrency / security)** (or `claude-opus-5-5-medium` / `high` under `--claude`). Only escalate to `work-exec-carbon` (`gemini-4-carbon-medium`) with explicit user approval. End your turn with zero tool calls, and kill the subagent via `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` as soon as its completion `<SYSTEM_MESSAGE>` arrives.
3. Ship and automerge via:
   ```bash
   bash ~/.gemini/config/plugins/workflow-suite/scripts/ship-branch.sh \
     --branch "fix/copilot-review-followup-${first_pr}" \
     --integration "{integration_branch}" \
     --repo "{owner}/{repo}" \
     --followup-file "{repo_root}/.agents/copilot-followups.jsonl" \
     --automerge
   ```
