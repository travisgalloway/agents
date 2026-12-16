---
name: backlog
description: Drive an open backlog in dependency order on a single run branch (one commit per issue after tests pass, single PR at the end of the run) using model-independent capability tiers (inherit/flash/pro). Ledger-backed at .agents/plans/_run-ledger.jsonl.
---

Repo context: run `~/.gemini/config/plugins/workflow-suite/scripts/branches.sh` first to resolve `owner`, `repo`, `repo_root`, `current_branch`, `integration_branch`, and `release_branch`.

Drive every open issue / Story (and its native sub-issues) in scope to completion in dependency order on a **single run branch (`{run_branch}`)** and open a **single PR at the end of the run** (merged when `auto` is given), following [`../work/references/e2e-delivery.md`](../work/references/e2e-delivery.md). Do **not** use PR stacks (`--stack`):
- **Single branch & Zero Partial Merges (`{run_branch}`)**: Create `{run_branch}` once from `{integration_branch}` (`feat/<feature-slug>`, `{type}/{n}-{slug}`, or `feat/backlog-{first}-{last}`) and keep `HEAD` on `{run_branch}` across all issues/sub-issues in the run. Never merge partial or stubbed features; large PRs are permitted for complete vertical slices.
- **Single Source of Truth (OpenSpec + GSD + Native Sub-Issues)**: Read `AGENTS.md`, `docs/architecture.md`, `docs/ui-norms.md`, `openspec/changes/<feature-slug>/` (when present), `.planning/CONTEXT.md`, and `.planning/STATE.md`. When a queued issue has the `story` label, expand its native GitHub sub-issues (`gh api repos/{owner}/{repo}/issues/<STORY>/sub_issues`) in order and run a **Planning Validator** subagent (`Model: "inherit"`) before coding (revise until `PASS`).
- **Per-issue / sub-issue fresh-context execution → changed-file-scoped tests → commit**: For each issue/sub-issue `#{n}` in `{queue}`, implement cleanly in a fresh `work-exec` subagent on `{run_branch}`, run **changed-file-scoped tests** until passing (skip on `docs-only`; run both API and UI on API changes), update `.planning/STATE.md`, and create **one commit** (`<type>(<scope>): <summary> (#{n})` + `Co-authored-by: Gemini <noreply@google.com>`) before proceeding.
- **Model-Independent Capability-Tier Routing**: All subagents (`work-scout`, `work-plan`, `work-exec`, `remediator`, `code-reviewer`) declare `model: inherit` with zero hardcoded model IDs and zero session model switches. Dispatch with `invoke_subagent`'s native `Model` tier: `"inherit"` (default), `"flash"` (fast scans / mechanical work), or `"pro"` (complex/architectural work or retry escalation).
- **Context-churn minimization**: Skip `work-scout` whenever the repo map exists or after the first issue (`skip_scout=1`), stay on `{run_branch}` with `backlog-teardown.sh --keep-branch`, and batch teardown + next-issue preflight + subagent spawn into one turn.
- **Hard Pre-Merge Critique Gate & Single PR (No Mandatory `act`)**: After all queued issues/sub-issues are committed on `{run_branch}`, run changed-file-scoped deterministic checks (`scripts/run-local-ci.sh --branch "{run_branch}" --base "{integration_branch}"`), then run the Pre-Merge Critique Gate (fixing any `FAIL` until all applicable reviewers return `PASS`), then push and ship **a single PR** via `scripts/ship-branch.sh`, archive `openspec/changes/<slug>/` if present, and reset `.planning/STATE.md` / `.planning/CONTEXT.md`.

The main session is strictly an **orchestrator**: it dispatches, verifies against `git`/`gh`, and records in the ledger — it never reads application source code, never writes an implementation, and never holds a plan file body in context.

## Operating Context & Capability-Tier Routing

- **One user gate for the whole run (bypassed when `auto` is passed)**: queue confirmation via `ask_question` (Step 5), skipped when `{automerge} == true`. After it (or immediately when `auto` is passed), every stage runs unattended.
- **Stage Tiers**:
  1. **Scout (`work-scout` — Skipped When Warm `skip_scout=1`)**: Only runs on a cold unmapped repo (`skip_scout=0`), dispatched with `Model: "flash"`, writing `.agents/plans/issue-{n}.context.md` and refreshing the repo map.
  2. **Plan (`work-plan`)**: Runs on `Model: "inherit"`, upgrades thin issues in place (`decomposition.md` §A2), writes `.agents/plans/issue-{n}.md` with all 7 sections including `## Definition of done` and `## Exec tier` (`default` | `fast` | `complex`), and returns `{plan_file} · tier=<default|fast|complex> · <1-line summary>`.
  3. **Per-Issue Local Exec, Testing, & Commit (`work-exec`)**: Dispatched with `Model: "inherit"` (`default`), `Model: "flash"` (`fast`), or `Model: "pro"` (`complex` or retry escalation) — implements the issue on `{run_branch}`, runs tests until passing, and creates 1 commit for `#{n}`.
  4. **Hard Pre-Merge Critique Gate → Single GitHub PR → Cloud CI / Merge & Spec Promotion (Step 7)**: Runs changed-file-scoped deterministic checks, Pre-Merge Critique Gate, ships a single PR via `scripts/ship-branch.sh`, closes any parent Story, archives `openspec/changes/<slug>/`, and resets `.planning/`.
- **Completion is an observation, never a claim.** Each issue is complete locally only when `git log -1` shows its commit on `{run_branch}` after passing tests; `merged` means `gh pr view --json state` read `MERGED`.

## Step 1: Detect the Repository

1. Run `bash ~/.gemini/config/plugins/workflow-suite/scripts/branches.sh` to resolve `{owner}`, `{repo}`, `{repo_root}`, and `{integration_branch}`. If `owner` is empty, stop with an error.

## Step 2: Parse the Flags (Strict)

Token stripping is order-independent:

1. **`auto`** → `{automerge} = true`; otherwise `false`.
2. **`--swarm` or `swarm`** → `{use_swarm} = true`; otherwise **`false`** (default OFF).
3. **`parallel=N`** → `{parallel} = N` (positive integer; **never** sets `{use_swarm}` on its own). Default `{parallel}` is `3` when `--swarm`/`swarm` is passed alone, else `1`.
4. **Optional capability-tier override** (standalone whitespace-delimited token; passing more than one is a usage error):
   - `inherit` / `default` → `{exec_override} = inherit`.
   - `flash` / `fast` → `{exec_override} = flash`.
   - `pro` / `complex` → `{exec_override} = pro`.
   - With none, `{exec_override}` is empty and each issue's `Model` tier comes from `## Exec tier` per `work/SKILL.md` §0c (defaulting to **`inherit`**).
5. **Scope tokens**:
   - `milestone="<title>"` (or `milestone=none`) — exact match against `gh api repos/{owner}/{repo}/milestones --jq '.[].title'`.
   - `label=<name>[,<name>…]` — commas inside one token are OR; separate tokens are AND.
   - `-label=<name>[,<name>…]` — excludes matching issues.
   - `include=epic|blocked|all` — cancels default exclusions (`epic` and `blocked` are excluded by default unless explicitly named or re-included).
6. **Remainder**: issue selector (`#N`, `#A-B`, `#1,#3,5`) or empty (whole open backlog). Anything else is a hard usage error — never fuzzy-search in `/backlog`.

## Step 3: Enumerate the Backlog (Always in Full)

```bash
gh issue list --repo {owner}/{repo} --state open --limit 1000 \
  --json number,title,body,milestone,labels
```

**Assert the count is below `--limit`.** Filter `{scope} ⊆ {universe}` using `jq` after fetching the full open set so out-of-scope open parents are never mistaken for closed issues.

## Step 4: Build the Dependency Graph and Order the Queue

1. Parse each issue `body` both **strictly** (line-anchored `Blocked by #N`, `Depends on #N`, `Requires #N`, `Needs #N` with one `#N` per line) and **permissively**. Report any disagreement between the two parses at the gate.
2. Drop edges pointing to `epic`-labelled issues (state how many were dropped). Keep edges to open out-of-scope or `blocked` issues in `{parents}` so preflight guard 8 skips dependent children cleanly.
3. Topologically sort, breaking ties by milestone `dueOn`, milestone `title`, then issue `.number`:
   ```
   sort_by([ (if .milestone.dueOn then 0 else 1 end),
             (.milestone.dueOn // ""),
             (.milestone.title // "~"),
             .number ])
   ```
4. Any cycle is a hard error: name the cycle members and stop.
5. **Determine the single `{run_branch}` for the run**:
   - If `{queue}` has 1 issue `#N`: `{run_branch} = "{type}/{N}-{slug}"`.
   - If `{queue}` has multiple issues (`first` .. `last`): `{run_branch} = "feat/backlog-{first}-{last}"`.

## Step 5: Run Start and Confirmation Gate

1. **Whole-run preflight & single run-branch creation**:
   ```bash
   bash ~/.gemini/config/plugins/workflow-suite/scripts/backlog-preflight.sh 0 --run-start \
     --integration "{integration_branch}" --worktrees 1 --branch "{run_branch}"
   ```
2. **Detect whether a cloud review workflow (`.github/workflows/review.yml`) is active** on `{integration_branch}`.
3. **The gate**: Print the scope line (with denominator), excluded `epic` and `blocked` issues (and any `⚠` downstream children they gate), every issue in `{queue}` with milestone/labels/parents/annotations, single run branch `{run_branch}`, tier policy (`inherit` default, `flash` for fast scans/mechanical work, `pro` for complex work or retry escalation), per-issue testing policy (`run tests after each issue, commit 1 commit per issue on {run_branch}, proceed to next issue`), and end-of-run single PR policy. If `{automerge}` is `false`, call `ask_question` to confirm starting the backlog run; if `{automerge}` is `true` (`auto` passed), bypass `ask_question` and proceed directly to Step 5.4 and Step 6.
4. **Initialize the ledger** at `{repo_root}/.agents/plans/_run-ledger.jsonl` (rotating any completed `_run-ledger.jsonl` first).

## Step 6: The Per-Issue Single-Branch Implementation & Testing Loop

> **Opt-In Swarm Wave Mode (`{use_swarm} == true` ONLY — when `--swarm` / `swarm` was explicitly passed)**: Read [`../work/references/swarm-execution.md`](../work/references/swarm-execution.md). Even under `--swarm`, fold each verified wave's per-issue commits onto the single `{run_branch}` (1 commit per issue) so Step 7 ships a single PR from `{run_branch}`.

For default sequential subagent execution (`{use_swarm} == false`), never call `swarm{action: "add"}`. Execute each issue `#{n}` in `{queue}` directly on `{run_branch}`:

### 6a. Preflight on `{run_branch}`, Snapshot & Sentinel
```bash
bash ~/.gemini/config/plugins/workflow-suite/scripts/backlog-preflight.sh {n} \
  --parents {comma_separated_parents} --integration "{integration_branch}" \
  --repo {owner}/{repo} --stash --tree "{repo_root}" --worktrees 1 \
  --branch "{run_branch}"
printf '{"issue":%s,"stage":"plan","branch":"%s","owner":"%s","repo":"%s","session":"%s"}\n' \
  "{n}" "{run_branch}" "{owner}" "{repo}" "${ANTIGRAVITY_CONVERSATION_ID:-${CONVERSATION_ID:-}}" > "{repo_root}/.agents/work-active-{n}"
bash ~/.gemini/config/plugins/workflow-suite/scripts/stage-processes.sh snapshot {n}
```
Act on exit code (`0` = proceed; `8` = parent not completed → mark `skipped` and continue; any other rc = handle per contract). Record `head_before=$(jq -r '.base_tip' "{repo_root}/.agents/plans/issue-{n}.preflight.json")`.

### 6b. Scout Stage (`work-scout` — Skipped When Warm `skip_scout=1`)
- **`skip_scout=1` (Default whenever repo map exists, explicit files are named, or after issue #1)**: Skip `work-scout` and proceed directly to Step 6c (`work-plan`) in the same turn to avoid context churn.
- **`skip_scout=0` (Cold unmapped repo only)**: Dispatch `work-scout` (`Model: "flash"`), launch `subagent-watchdog.sh` (`WaitMsBeforeAsync: 500`), and **end turn immediately with zero further tool calls**. On `<SYSTEM_MESSAGE>`, kill `{scout_id}` and dispatch `work-plan` in the **same turn**.

### 6c. Plan Stage (`work-plan`)
Record `epoch=$(date +%s)` in `_run-ledger.jsonl`, dispatch `work-plan` per `/work` Step 3 (`Model: "inherit"`), launch `subagent-watchdog.sh` (`WaitMsBeforeAsync: 500`), and end turn with zero further tool calls. On `<SYSTEM_MESSAGE>` (`{plan_file} · tier=<default|fast|complex> · <1-line summary>`):
1. Kill `{plan_id}` via `manage_subagents(Action: "kill")`.
2. Resolve `{exec_model}` per `/work` §0c (`inherit`, `flash`, or `pro`) and dispatch Step 6d in the **same turn**.

### 6d. Per-Issue Local Exec, Testing, & Commit Stage (`work-exec` on `{run_branch}`)
Update `.agents/work-active-{n}` to `"exec"`, dispatch `work-exec` (`Model: "{exec_model}"`) with `/work` Step 4's prompt on `{run_branch}`, launch `bash ~/.gemini/config/plugins/workflow-suite/scripts/subagent-watchdog.sh --subagent "{exec_id}" --workspace "{repo_root}"` (`WaitMsBeforeAsync: 500`), and end turn with zero further tool calls.
- `work-exec` implements issue `#{n}` on `{run_branch}`, **runs the tests for issue `#{n}` until passing**, and creates **one commit** (`<type>(<scope>): <summary> (#{n})` + `Co-authored-by: Gemini <noreply@google.com>`) on `{run_branch}`.
- **Timeout / Watchdog Stall Escalation (`inherit`/`flash` → `pro`)**: If `work-exec` reports `exit 124`, `BLOCKED`, or `subagent-watchdog.sh` wakes you with `SUBAGENT_STALLED` / `SUBAGENT_STUCK_WATCH_MODE` / `SUBAGENT_TIMEOUT`:
  1. Read `tail -n 10 ~/.gemini/antigravity-cli/brain/{exec_id}/.system_generated/logs/transcript.jsonl` (or the watchdog diagnostics) to pinpoint the hung command/test.
  2. Kill `{exec_id}` and sweep orphans (`stage-processes.sh sweep {n} --tree "{repo_root}"` and `reap-orphans.sh --kill`).
  3. Respawn **once on `work-exec` with `Model: "pro"`** and the diagnosed root cause injected. If the `pro` retry also fails, record `BLOCKED` in `_run-ledger.jsonl` and continue to teardown.
- On success (`LOCAL #{n} · branch={run_branch} · committed {short_sha} ...`), kill `{exec_id}`, verify `{run_branch}` advanced past `head_before`, append `{n}` to `{completed_issues}`, record `local-done` in `_run-ledger.jsonl`, and run Step 6e (+ next issue's Step 6a preflight and Step 6c dispatch) in the **same turn**.

### 6e. Per-Issue Local Stage Teardown (Keeping `{run_branch}` Checked Out)
On **every** exit from an issue's local stages, run teardown with `--keep-branch` so `HEAD` stays on `{run_branch}` for the next issue:
```bash
bash ~/.gemini/config/plugins/workflow-suite/scripts/backlog-teardown.sh {n} \
  --integration "{integration_branch}" --root "{repo_root}" --branch "{run_branch}" --keep-branch
```

---

## Step 7: Hard Pre-Merge Critique Gate & Single PR Ship Phase

Once all issues / sub-issues in `{queue}` have been implemented, verified, and committed on `{run_branch}`:

### 7a. Step 1: Deterministic Changed-File-Scoped Checks (No `act`)
1. Run `bash ~/.gemini/config/plugins/workflow-suite/scripts/run-local-ci.sh --branch "{run_branch}" --base "{integration_branch}" --list-scope` to compute `CI_SCOPE`, `SKIP_CI`, `RUN_API`, `RUN_UI`, and `AFFECTED_TOOL`.
2. If `SKIP_CI=1` (`docs-only`), run `run-local-ci.sh --mark-verified`, skip deterministic tests and agentic critique, and proceed directly to Step 7c.
3. Otherwise, run the repository's deterministic build, typecheck, formatter, linter, and tests matching `CI_SCOPE` (preferring `.agents/ci.json` or `AFFECTED_TOOL`). Fix any failures on `{run_branch}`, then run `run-local-ci.sh --branch "{run_branch}" --base "{integration_branch}" --mark-verified`.

### 7b. Step 2 & 3: Risk-Tiered Pre-Merge Critique Gate & Bounded Fix Loop (Max 2 Rounds)
Per [`../work/references/e2e-delivery.md`](../work/references/e2e-delivery.md) Phase 4, run against `git diff {integration_branch}...HEAD` with an adversarial >80% confidence blocking bar (1 holistic reviewer on `Model: "inherit"` for ≤3-file non-UI diffs; 2+1 parallel reviewers for larger/UI diffs: Reviewer 1 E2E/Spec/Quality/Minimal-Diff on `Model: "inherit"`, Reviewer 2 Test Signal/Mutation on `Model: "flash"`, Reviewer 3 Live UI/UX on `Model: "inherit"` *only when `RUN_UI=1`*).
- If any reviewer returns `FAIL`, dispatch `work-exec` (`Model: "inherit"` or `"pro"`) to fix verified blocking findings on `{run_branch}`, re-run Step 7a, and re-run failing reviewer(s) (**hard cap: max 2 rounds**; escalate remaining items after round 2).

### 7c. Ship the Single PR, Verify Cloud CI, Merge & Promote Spec (`ship-branch.sh`)
```bash
bash ~/.gemini/config/plugins/workflow-suite/scripts/ship-branch.sh \
  --branch "{run_branch}" --issues "{comma_separated_completed_issues}" \
  --integration "{integration_branch}" --repo "{owner}/{repo}" {--automerge_if_auto}
```
- **Exit `0` (`SHIPPED_AND_MERGED` or `SHIPPED_OPEN`)**: Record `merged` (or `pr-open`) for all completed issues in `_run-ledger.jsonl`. When merged, close any parent Story issue, archive `openspec/changes/<feature-slug>/` into `openspec/specs/` + `openspec/archive/` (if present), and reset/archive `.planning/` (if present).
- **Exit `2` (`CI_FAILED`) or `3` (`REVIEWS_PENDING`)**: Dispatch `remediator` (`Model: "inherit"`; escalate to `work-exec` with `Model: "pro"` if a CI failure survives 2 attempts), launch `subagent-watchdog.sh`, wait reactively, kill on return, and re-run `ship-branch.sh --branch "{run_branch}" --issues "{comma_separated_completed_issues}" ...`.
- **Exit `5` (`COPILOT_FOLLOWUP_REQUIRED`)**: Record `merged` for primary issues in `_run-ledger.jsonl`. Create `fix/copilot-review-followup-${pr_num}` from `{integration_branch}`, dispatch `work-exec` (`Model: "pro"`) to implement `.agents/copilot-followups.jsonl`, run changed-file tests, and commit (`fix: address Copilot review findings from #{pr_num}`), then ship via `ship-branch.sh --branch "fix/copilot-review-followup-${pr_num}" --integration "{integration_branch}" --repo "{owner}/{repo}" --followup-file "{repo_root}/.agents/copilot-followups.jsonl" --automerge`.
- **Exit `4` (`CONFLICT`)**: Halt the run and report.

## Step 8: Final Summary
Remove `{repo_root}/.agents/ci-verified`, ensure `{integration_branch}` is checked out if not already, and build the final burndown summary from `_run-ledger.jsonl`, `gh pr view`, critique verdicts, and `git log --name-only` over `docs/` and `openspec/`.
