---
name: ci
description: Check CI status for current PR and remediate failures interactively or autonomously using Hydrogen High / Neon Medium by default (escalating to Neon High for complex failures, and Carbon only with user approval; optional opt-in Swarm debugging via --swarm).
---

# CI Skill

Check GitHub Actions CI status for the current pull request and remediate any test, lint, or build failures.

## Modes & Role-Based Model Routing (`Gemini` Default vs. `--claude`)
- **Interactive (default)**: Inspect CI status for open PR, analyze failure logs, formulate a remediation plan artifact, and confirm fixes with the user before applying.
- **Auto (`/ci auto`)**: Autonomous remediation loop used by `/automerge` without interactive prompts.
- **Local (`/ci local`)**: Run changed-file-scoped local verification (`scripts/run-local-ci.sh`) without touching GitHub or requiring `act`/Docker.
- **Opt-In `--claude` (`/ci --claude [auto]`)**: Switches this session and commits (`PRECOMMIT_CLAUDE=1`) to Claude credits (`claude-opus-5-5-medium` by default, escalating to `claude-opus-5-5-high` for complex failures).
- **Opt-In Swarm (`/ci --swarm` or `/ci swarm` — OFF by default)**: Because Agent Swarms burn tokens quickly, never launch a swarm unless `--swarm` (or `swarm`) is explicitly passed. When explicitly passed, launch a native **Agent Swarm** (`swarm{action: "title", title: "ci: PR #{pr_number}"}`) with parallel per-job investigators (`workspace: "inherit"`).
- **Model Selection**:
  - **Execution & Test/Build Remediation (`gemini-4-hydrogen-high` default; `claude-opus-5-5-medium` under `--claude`)**: Standard lint, typecheck, build, unit, and integration test fixes.
  - **Complex Root-Cause Diagnosis (`gemini-4-neon-medium` / `gemini-4-neon-high` via `debugger` `Model: "inherit"` default)**: Multi-module regressions, concurrency/race conditions, flaky E2E deadlocks, or attempt #3+.
  - **Frontier Escalation (`gemini-4-carbon-medium` — USER APPROVAL REQUIRED)**: Only after explicit user approval via `ask_question` (never auto-escalate).

## Step 0: Local Mode (`local`)
Only when invoked with `local` (e.g. `/ci local`). Steps 1 to 4 do not apply; stop after this step.
1. Run `bash ~/.gemini/config/plugins/workflow-suite/scripts/run-local-ci.sh` (which classifies changed files into `CI_SCOPE` and skips CI on `docs-only`). If no built-in runner matched and `SKIP_CI=0`, run the stack's native tests matching `CI_SCOPE` (`RUN_API`, `RUN_UI`) and then invoke `run-local-ci.sh --mark-verified`.
2. Exit 0: report `"Changed-file-scoped local CI passed (scope=$CI_SCOPE, .agents/ci-verified written)."` and stop.
3. Exit non-zero: show the failing step's output, name the likely fix, and stop without touching GitHub or committing.

## Step 1: Detect PR Context (Cloud Modes)
1. Resolve branch context via `bash ~/.gemini/config/plugins/workflow-suite/scripts/branches.sh`.
2. Locate the open PR for the active branch:
   ```bash
   gh pr list --head "$(git branch --show-current)" --state open --json number,url -q '.[0]'
   ```
   If no PR is found, report `"No open PR found for current branch. Run /pr to create one (or /ci local for local checks)."` and exit.

## Step 2: Fetch CI Check Results (`wait-pr-checks.sh`)
1. Run `bash ~/.gemini/config/plugins/workflow-suite/scripts/wait-pr-checks.sh {pr_number} --checks-only`.
2. Exit `0` (`READY`): Report `"✓ All CI checks passing!"` and exit immediately.
3. Exit `2` (`CI_FAILED`): Proceed directly to Step 3 using the `run_id` printed by `wait-pr-checks.sh`.

## Step 3: Analyze Failures (`Hydrogen` → `Neon` + Opt-In `--swarm`)
For each failing check:
1. Retrieve failing step logs via `gh run view "$run_id" --log-failed`.
2. Route diagnosis by mode:
   - **Default (without `--swarm` / `swarm`)**: Diagnose directly on **Hydrogen High / Neon Medium** or delegate via `invoke_subagent` (`debugger` on `Model: "inherit"` for `gemini-4-neon-medium`, escalating to `gemini-4-neon-high` on retries; never escalate to Carbon without user approval) — **never** auto-spawn a swarm, even when multiple jobs fail. When delegating via `invoke_subagent`, end your turn with zero tool calls and call `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` as soon as its completion `<SYSTEM_MESSAGE>` arrives.
   - **Opt-In Swarm (`--swarm` or `swarm` explicitly passed)**: Launch a micro-swarm (`swarm{action: "add"}`) with one reader/investigator per failing job (`workspace: "inherit"`, `model: "gemini-4-hydrogen-high"` for lint/build/unit jobs, `"gemini-4-neon-medium"` or `"gemini-4-neon-high"` for race/integration jobs) to post root causes + `file:line` fixes to `@coordinator` in parallel, then retire workers immediately (`swarm{action: "kill"}`).

## Step 4: Remediate Failures (Local-First Gate)
1. **Interactive Mode**: Create an Antigravity Plan artifact (`write_file`) outlining root causes, the exact `.github/workflows/*.yml` command(s) to reproduce locally, and proposed fixes, then call `ask_question` to confirm applying them.
2. **Auto Mode**: Inspect `.github/workflows/*.yml` for each failing job's exact command, reproduce the failure locally, apply fixes (`edit_file`), and **verify locally before pushing**:
   - Re-run every failing CI job's exact command locally (`WaitMsBeforeAsync: 10000`) until exit `0`.
   - Run `bash ~/.gemini/config/plugins/workflow-suite/scripts/run-local-ci.sh` (or the repo's lint + typecheck + affected test suite when `tool=none`) until exit `0` so no secondary lint/type/test failure causes another remote CI cycle.
3. Commit and push **once** after local verification passes (including `Co-authored-by: Gemini <noreply@google.com>`):
   ```bash
   git add -A && git commit -m "fix: resolve CI failure in {check_name}"
   git pull --rebase origin "{current_branch}" && git push origin "{current_branch}"
   ```
   *(Use `--force-with-lease` if rebase rewrote history; read and fix any `pre-commit` or `pre-push` hook output without `--no-verify` or `SKIP_*`).*
