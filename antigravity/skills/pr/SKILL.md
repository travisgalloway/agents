---
name: pr
description: Push current feature branch and open a GitHub pull request with automated squash-merge classification.
---

# PR Skill

Push the current feature branch and open or verify a pull request on GitHub, applying a multi-scenario squash-merge detection ladder to avoid duplicate PRs.

## Step 1: Resolve Context & Grammar
1. Run repository facts resolver:
   ```bash
   bash ~/.gemini/config/plugins/workflow-suite/scripts/branches.sh
   ```
   Retrieve `owner`, `repo`, `current_branch`, `integration_branch`, `branch_issue`, and `branch_recognized`.
2. Verify `owner` is non-empty; otherwise stop with an error that an authenticated GitHub repository is required.
3. Guard against detached HEAD:
   ```bash
   [ -n "$current_branch" ] || { echo "Detached HEAD — check out a feature branch first."; exit 1; }
   ```
4. Verify Conventional Commits branch format (`branch_recognized=true`):
   Branch format must match `{type}[({scope})][!]/[{issue_number}-]{slug}` (where `{type}` is `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`, `revert`, or legacy `feature`). If unrecognized, error and stop.

## Step 2: Preflight & Squash-Merge Ladder
Before pushing or opening a PR, check whether the branch's work has already been incorporated into `{integration_branch}` (including via `/automerge` squash merge, where commit counts stay `> 0`):

1. Check remote branch presence:
   ```bash
   gh api repos/{owner}/{repo}/branches/"{current_branch}" 2>/dev/null
   ```
2. Fetch latest integration branch:
   ```bash
   git fetch origin {integration_branch}:{integration_branch}
   ```
3. Count local commits ahead of `{integration_branch}` and check working tree status:
   ```bash
   git rev-list --count {integration_branch}..HEAD
   git status --porcelain
   ```
4. **Squash-Merge Detection Ladder**:
   Execute the three tests in order; the first that matches sets `already_merged=true`:
   ```bash
   # 1. Ordinary merge commit or fast-forward
   git merge-base --is-ancestor HEAD {integration_branch} && echo D

   # 2. Squash merge, integration branch not advanced since (tip vs tip, two dots)
   git diff --quiet {integration_branch} HEAD && echo D

   # 3. Squash merge, integration advanced since (compare only paths this branch touched)
   base=$(git merge-base {integration_branch} HEAD)
   git diff --name-only "$base" HEAD \
     | tr '\n' '\0' | xargs -0 git diff --quiet {integration_branch} HEAD -- && echo D
   ```

## Step 3: Scenario Evaluation (Order: A → B → D → C)
Evaluate scenarios in exact order **A → B → D → C** (because D and C share the "remote deleted, count > 0" precondition and are separated by `already_merged`):

- **Scenario A (Normal Flow)**: Remote branch exists or branch was never pushed.
  → Continue to Step 4.
- **Scenario B (Remote Deleted, No Local Changes)**: Remote branch deleted, 0 commits ahead of `{integration_branch}`, clean working tree.
  → Report `"✓ PR was merged and branch cleaned up remotely. Your local branch is clean."`, suggest `git checkout {integration_branch} && git pull && git branch -D "{current_branch}"`, and exit without creating a PR.
- **Scenario D (Remote Deleted, Commits Already in Integration Branch)**: Remote branch deleted, local commits exist (`count > 0`), and `already_merged=true`.
  → Report `"✓ PR was merged. Your commits are already in {integration_branch}."`, suggest `git checkout {integration_branch} && git pull && git branch -D "{current_branch}"`, and exit without creating a PR.
- **Scenario C (Remote Deleted, Genuinely New Local Work — Needs Recovery)**: Remote branch deleted, local commits exist (`count > 0`), and `already_merged=false`.
  → Automatically create a follow-up branch by suffixing the current branch name (`git checkout -b "{current_branch}-followup"` — never rebuild the branch name from `feature/`), report `"✓ PR was merged. Created follow-up branch: {current_branch}-followup"`, and continue to Step 4 with the new branch name.

## Step 4: Run Changed-File-Scoped Verification, `/code-review`, & Remediate All Findings
1. Run `bash ~/.gemini/config/plugins/workflow-suite/scripts/run-local-ci.sh --branch "{current_branch}" --base "{integration_branch}" --list-scope` to determine `CI_SCOPE`, `SKIP_CI`, `RUN_API`, and `RUN_UI`.
2. If `SKIP_CI=0` (non-docs changes):
   - Run the repository's deterministic build/typecheck/lint/test suite matching `CI_SCOPE` (UI-only for `ui`; both API and UI for `api+ui`; full for `full`) and ensure it passes.
   - Run `/code-review` against the full branch diff (`git diff {integration_branch}...HEAD`) via `invoke_subagent(..., TypeName: "code-reviewer", Model: "inherit")` (end turn with zero tool calls; as soon as its completion `<SYSTEM_MESSAGE>` arrives, call `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` to terminate the reviewer).
   - **Remediate all findings (max 2 rounds)**: Fix every verified actionable finding directly on `{current_branch}`, re-run the affected deterministic checks, commit the fixes (via `/commit`), and re-verify until clean (**hard cap: max 2 rounds**; surface any remaining trade-off to the user).
   - Mark HEAD verified (`bash ~/.gemini/config/plugins/workflow-suite/scripts/run-local-ci.sh --branch "{current_branch}" --base "{integration_branch}" --mark-verified`) once deterministic checks and review pass.

## Step 5: Confirm Issue & Push with Pre-Push Gate
1. **Confirm Issue or Fall Back to Issue-Less Mode**:
   - If `branch_issue` is non-empty, verify it against GitHub:
     ```bash
     gh issue view {branch_issue} --json title -q .title
     ```
   - If that command fails (for example, `fix/2024-01-migration` where `2024` is a year, not an issue), treat the branch as **issue-less** — drop `branch_issue`, use the title-cased branch slug for the PR title, and omit `Closes` from the PR body.
2. **Push Current Branch to Origin**:
   ```bash
   git push -u origin "{current_branch}"
   ```
   **Pre-Push Gate (`scripts/pre-push.sh`)**:
   When the repository has the pre-push gate installed (`install-hooks.sh` writes a shim into `.git/hooks/pre-push`), `git push` no longer requires `act` or Docker. It skips docs-only pushes automatically, honors fresh `.agents/ci-verified` stamps written by changed-file-scoped `scripts/run-local-ci.sh`, and runs `.git/hooks/pre-push.local` if present.
   - On rejection from a local hook, fix what the output names, commit, and push again.
   - Bypasses are `SKIP_HOOKS=1` or `git push --no-verify`. Use one **only** when the user explicitly asks for it, and **never** inside an autonomous `/work` or `/backlog` stage.

## Step 6: Open Pull Request
1. Check if an open PR already exists for `{current_branch}`:
   ```bash
   gh pr list --head "{current_branch}" --state open --json number,url -q '.[0]'
   ```
   If an open PR already exists, display the PR URL and exit.
2. Determine the PR title prefix (`feat:`, `fix:`, `docs:`, `test:`, `refactor:`, `chore:`) from the diff that actually landed (the diff wins over the branch prefix; never rename the branch to match).
3. Create the PR against `{integration_branch}`:
   ```bash
   gh pr create \
     --base "{integration_branch}" \
     --head "{current_branch}" \
     --title "{type}: {issue_or_slug_title}" \
     --body "$(cat <<'EOF'
   {Closes_or_Refs_line}

   ## Summary
   {bullet_points_of_changes}

   ## Testing
   - [ ] Tests added/updated
   - [ ] All tests passing
   - [ ] Manual testing completed
   EOF
   )"
   ```
   - First line of body: `Closes #{branch_issue}` normally, `Refs #{branch_issue}` on a Scenario C `-followup` branch, or omitted entirely in issue-less mode.
4. Display the PR URL, PR number, and linked issue.
