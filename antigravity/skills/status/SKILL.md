---
name: status
description: Show current development status for the active feature branch — issue details, checklist progress, and git statistics against the base branch.
---

# Status Skill

Display development status for the active feature branch, including linked GitHub issue progress, checklist burndown, active workflow/swarm sentinels, and git statistics.
- **Model & Effort**: Runs on **Fast Scan & Gate — Gemini 4 Hydrogen (Low)** (`gemini-4-hydrogen-low`) for fast, lightweight status inspection.

## Step 1: Resolve Context
Run the branch resolver script using `run_command`:
```bash
bash ~/.gemini/config/plugins/workflow-suite/scripts/branches.sh
```
Extract `owner`, `repo`, `current_branch`, `integration_branch`, `branch_issue`, and `branch_recognized`.

## Step 2: Branch Preflight Checks
1. If `owner` or `repo` is empty, inform the user that an authenticated GitHub repository is required and stop.
2. If `current_branch` is empty (detached HEAD), report:
   `"❌ Detached HEAD — not currently on any branch."` and exit.
3. Determine branch recognition from `branch_recognized` and `branch_issue`:
   - `branch_recognized=false` → report `"Not a recognized work branch (expected a Conventional Commits type, e.g. fix/17-null-deref)"` and exit.
   - `branch_recognized=true` with non-empty `branch_issue` → continue to Step 3.
   - `branch_recognized=true` with empty `branch_issue` (e.g. `chore/bump-deps`) → skip Step 3 and proceed directly to Step 4 (git statistics).

## Step 3: Fetch Linked GitHub Issue Details
If `branch_issue` is present:
1. Query issue metadata:
   ```bash
   gh issue view {branch_issue} --json number,title,state,labels,milestone,body
   ```
   *(If this fails, retry with `gh pr view {branch_issue} --json number,title,state,body`; if both fail, report `"No issue or PR #{branch_issue} found"` and continue to Step 4).*
2. Display:
   - **Issue #**: #{number} — {title}
   - **State**: {state}
   - **Labels**: {labels}
   - **Milestone**: {milestone or "None"}
3. Parse and count checklist items from the issue body (`- [ ]` vs `- [x]`):
   - Display progress: `Tasks: {completed_count}/{total_count}`
   - List completed tasks (✓)
   - List remaining tasks (○)

## Step 4: Compute Git Statistics
1. Refresh remote base reference first so commit and diff counts are not measured against a stale local ref:
   ```bash
   git fetch origin {integration_branch}
   ```
   *(If offline or fetch fails, fall back to local `{integration_branch}` and note `(base ref may be stale — fetch failed)`).*
2. Gather metrics against `origin/{integration_branch}`:
   - **Commits ahead**: `git rev-list --count origin/{integration_branch}..HEAD`
   - **Files changed**: `git diff --shortstat origin/{integration_branch}...HEAD`
   - **Last commit**: `git log -1 --format="%h - %s (%cr)"`

## Step 5: Active Workflow / Swarm Sentinels & Suggested Next Actions
Check `ls .agents/*-active* 2>/dev/null` (and `swarm` `action: "status"` if a `.agents/swarm-active*` sentinel is present) to report any active `/work`, `/backlog`, `/automerge`, or Agent Swarm run. Then present available slash commands:
- `/commit [--claude]` — Stage and commit changes with Conventional Commit format
- `/ci [--claude] [--swarm]` — Check CI status and remediate failures (`/ci local` for changed-file-scoped local CI)
- `/reviews [--claude]` — Address PR review feedback comments
- `/code-review [--claude] [hydrogen|neon|neon-high|carbon|--swarm]` — Run role-based review (Neon default; Hydrogen for fast contract/test review; Carbon with user approval; `--claude` for Sonnet/Opus)
- `/pr` — Push branch and create pull request
- `/automerge [this|all] [--claude] [--swarm]` — Autonomously remediate and squash-merge open PRs
- `/work [--claude] [--swarm] [hydrogen|hydrogen-xhigh|neon|neon-high|carbon] {issue}` — Start or resume issue(s) (Neon orchestrator/plan + Hydrogen High default delegated exec + Neon complex exec; `--claude` for Sonnet/Opus)
