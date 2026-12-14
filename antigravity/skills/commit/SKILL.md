---
name: commit
description: Make a properly formatted Conventional Commit with issue reference, staging verification, and branch protection guards.
---

# Commit Skill

Create a git commit adhering to the Conventional Commits standard with automated issue reference extraction, branch protection guards, and pre-commit quality gates.

## Step 1: Resolve Repository Context
Execute the branch resolver script using `run_command`:
```bash
bash ~/.gemini/config/plugins/workflow-suite/scripts/branches.sh
```
Read the output variables:
- `current_branch`
- `integration_branch`
- `release_branch`
- `branch_issue`

## Step 2: Validate Current Branch
1. **Detached HEAD Guard**: If `current_branch` is empty, stop:
   `"❌ Detached HEAD — check out a branch before committing."`
2. **Branch Protection Guard**:
   - If `integration_branch` or `release_branch` is empty, the guard cannot be enforced; report that and stop rather than committing blind.
   - If `current_branch` equals `integration_branch` or `release_branch`, abort immediately:
     `"❌ Cannot commit directly to protected branch {current_branch}. Please create a feature branch first."`

## Step 3: Inspect Working Tree & Changes
1. Check working directory status:
   ```bash
   git status --porcelain
   ```
2. **Empty Diff Guard**: If output is empty, stop and report:
   `"Nothing to commit — working tree clean."`
   Do not proceed when the working tree is clean (`git commit` with an empty index fails, and inside `/work`'s exec stage that failure would read as a blocker when a previous step already committed everything).
3. Display the exact list of modified, added, and deleted files to be committed so nothing unintended is included silently.

## Step 4: Run `/code-review` & Remediate All Findings (Skip on Docs-Only)
1. Check whether the diff contains any non-documentation files (files outside `*.md`, `*.txt`, `*.rst`, `docs/`, `openspec/`, `.planning/`). If docs-only, skip code review and proceed to Step 5.
2. Stage current changes (`git add -A`) and run `/code-review`:
   - In a main/coordinator session (where `invoke_subagent` is available), dispatch `invoke_subagent(..., TypeName: "code-reviewer", Model: "inherit")` against `git diff --cached` and end your turn with zero tool calls. As soon as `code-reviewer`'s completion `<SYSTEM_MESSAGE>` (`sender=<conversation_id>`) arrives, **terminate it immediately** via `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` before remediating or proceeding to Step 5.
   - Inside an autonomous exec subagent without `invoke_subagent` (e.g., `work-exec*`), perform a thorough self-review against the `code-reviewer` checklist on `git diff --cached` (with `pre-commit.sh` and the end-of-run 5-subagent Critique Gate providing independent review).
3. **Remediate all findings (max 2 rounds)**: Fix every verified actionable defect, edge case, formatting/lint issue, and missing test directly on the branch, re-run changed-file-scoped tests (UI-only for UI changes; API + UI when `RUN_UI=1`), re-stage (`git add -A`), and re-verify until clean (**hard cap: max 2 rounds**; surface any remaining non-trivial trade-off to the user).

## Step 5: Determine Commit Type and Format
1. Select the conventional commit type based on this commit's changes (not the branch prefix):
   - `feat:` — New capabilities or features
   - `fix:` — Bug fixes
   - `docs:` — Documentation changes
   - `test:` — Test additions or modifications
   - `refactor:` — Code changes without functional alteration
   - `chore:` — Build scripts, dependencies, or tooling updates
2. Message extraction:
   - If a message was provided by the user in the prompt, use it.
   - If no message was provided, formulate a concise, imperative subject line from the staged diff.
3. Issue reference:
   - If `branch_issue` is present, append `(#{branch_issue})` to the commit subject (e.g. `feat: add storage adapter interface (#12)`).
   - If `branch_issue` is empty, omit the issue suffix entirely (`chore: bump deps`). Never substitute a PR number.
4. Append the required git commit trailer at the end of the commit message body:
   `Co-authored-by: Gemini <noreply@google.com>`

## Step 6: Stage and Commit
1. Stage all changes across the repository:
   ```bash
   git add -A
   ```
   *(Always use `-A`, not `git add .`, so running from a subdirectory or worktree never omits files outside the current directory).*
2. Execute the commit (if `--claude` or `claude` was passed to `/commit`, prefix `PRECOMMIT_CLAUDE=1` so the pre-commit review uses Claude Sonnet/Opus credits instead of Gemini):
   ```bash
   git commit -m "{formatted_message}"
   # Or when --claude is passed: PRECOMMIT_CLAUDE=1 git commit -m "{formatted_message}"
   ```
3. **Pre-Commit Quality Gate (`scripts/pre-commit.sh`)**:
   When the repository has the pre-commit gate installed (`bash ~/.gemini/config/plugins/workflow-suite/scripts/install-hooks.sh` writes a shim into `.git/hooks/pre-commit`), `git commit` runs:
   - **Code Review (`agy -p` — Hydrogen Low → Neon Medium Fallback; Gemini default or `--claude`)**: No `act` container runs in pre-commit. Docs-only changes (`*.md`, `*.txt`, `*.rst`, `docs/`, `openspec/`, `.planning/`) and rebases are skipped automatically, and identical staged trees hit the `last-reviewed-tree` cache. On code changes, a headless `agy -p` pass on **Gemini 4 Hydrogen Low** (`gemini-4-hydrogen-low` by default, or `claude-sonnet-5-5-low` when `PRECOMMIT_CLAUDE=1` / `.agents/claude-active` is present) inspects the staged diff using random nonce delimiters (`=== DIFF ... ===`) and emits a structured JSON schema result (`reviewed: boolean`, `high`, `medium`, `low`). A `high` finding rejects the commit and prints `file:line`, the defect, and a suggestion. `medium` findings print as advisory; `low` findings are counted. A review that fails or hits an error escalates once to the **Neon Medium** fallback model (`gemini-4-neon-medium` default, or `claude-opus-5-5-medium` under `--claude`); if both attempts fail or `reviewed` is `false`, the commit is rejected (an unobservable check is never a pass).
4. **Handling Pre-Commit Hook Rejections**:
   - On rejection, read the hook output, fix what it names, run `git add -A`, and commit again.
   - The bypasses are `SKIP_REVIEW=1`, `SKIP_HOOKS=1`, or `git commit --no-verify`. Use one **only** when the user explicitly asks for it, and **never** inside an autonomous `/work` or `/backlog` stage.
5. Report the result:
   - Commit type used
   - Full commit message
   - Short commit SHA (`git rev-parse --short HEAD`)
   - Files changed summary
