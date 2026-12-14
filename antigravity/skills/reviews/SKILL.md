---
name: reviews
description: Fetch, analyze, and remediate PR review comments, reply to feedback, and resolve review threads.
---

# Reviews Skill

Retrieve, evaluate, and resolve pull request review comments and threads on GitHub. Supports `interactive` mode (default — present analysis and confirm plan before fixing) and `auto` mode (remediate `VALID` comments and resolve threads autonomously without prompting, used by `/automerge` via the `remediator` subagent).
- **Model Routing (`Gemini` Default vs. `--claude`)**: In `/reviews auto` (via `remediator`), localized fixes and test verification run by default on **Gemini 4 Hydrogen High** (`gemini-4-hydrogen-high`, `Model: "inherit"`) or **Claude Opus 5.5 Medium** (`claude-opus-5-5-medium` when `--claude` is passed, setting `PRECOMMIT_CLAUDE=1` on commits); interactive architectural thread triage and complex cross-subsystem `VALID_LARGE_REFACTOR` follow-ups run on **Gemini 4 Neon Medium / High** (`gemini-4-neon-medium` / `gemini-4-neon-high`; never escalate to Carbon without explicit user approval).

## Pre-Commit Review vs. Pull-Request Review
- **Pre-Commit Local Review**: Runs on your machine before any push (`scripts/pre-commit.sh` runs `/code-review` on the staged diff and blocks commits on `high` findings; see `/commit`).
- **Pull-Request Review (This Skill)**: Retrieves, analyzes, and remediates feedback posted on an open GitHub pull request, then resolves the review threads.

## Two Separate Feedback Lanes
Keep the two GitHub review endpoints in separate lanes throughout execution:

| Lane | Endpoint | Repliable? | Resolvable? |
|---|---|---|---|
| **Line comments** | `pulls/{n}/comments` | Yes — `/comments/{id}/replies` | Yes — belongs to a GraphQL review thread (`PRRT_...`) |
| **Review summaries** | `pulls/{n}/reviews` | **No** — no replies endpoint (404s) | **No** — has no review thread |

Never pass a review summary ID to `/comments/{id}/replies` or `resolveReviewThread`.

## Step 1: Detect PR Context
1. Resolve repository context:
   ```bash
   bash ~/.gemini/config/plugins/workflow-suite/scripts/branches.sh
   ```
   Verify `owner`, `repo`, and `current_branch` are non-empty.
2. Identify the open PR for `{current_branch}`:
   ```bash
   gh pr list --head "{current_branch}" --state open --json number,url -q '.[0]'
   ```
   If no open PR exists, stop and inform the user to run `/pr` first.

## Step 2: Retrieve Feedback & Paginated Review Threads
1. Fetch line comments and review summaries into separate collections:
   ```bash
   gh api "repos/{owner}/{repo}/pulls/{pr_number}/comments" --paginate
   gh api "repos/{owner}/{repo}/pulls/{pr_number}/reviews" --paginate
   ```
   For review summaries, keep only entries with a non-empty `.body`.
2. Query GraphQL review threads with cursor pagination (`first: 100, after: $cursor`) and `comments(first: 50)` so replies inside threads also map to their parent `PRRT_...` thread node ID:
   ```bash
   gh api graphql -f query='
   query($cursor: String) {
     repository(owner: "{owner}", name: "{repo}") {
       pullRequest(number: {pr_number}) {
         reviewThreads(first: 100, after: $cursor) {
           pageInfo { hasNextPage endCursor }
           nodes {
             id
             isResolved
             comments(first: 50) {
               nodes { id databaseId body path line author { login } }
             }
           }
         }
       }
     }
   }'
   ```
3. **Drop threads where `isResolved` is `true`**. Already-resolved threads are out of scope (no analysis, no reply, no re-resolve).

## Step 3: Analyze Validity & Present Analysis
Categorize each unresolved comment and actionable summary item:
- **`VALID` (In-Branch Fix)** — Technically correct bug, security issue, edge-case gap, convention fix, or reasonably small/tangential improvement; fix directly in the current branch / PR.
- **`VALID_LARGE_REFACTOR` (Follow-Up Issue / PR)** — Valid finding that requires a large refactor or cross-cutting architectural change outside the scope of the current PR; reserve follow-up issues/PRs strictly for large refactors.
- **`QUESTIONABLE`** — Subjective preference or ambiguous feedback; address with a note or skip with reasoning.
- **`INVALID`** — Incorrect reading of the code, breaking suggestion, or already addressed; skip with reasoning.

Maintain a tracking map (`comment_id`, `thread_node_id`, `file`, `line`, `body`, `category`, `reasoning`, `status`) and display the categorized summary.

## Step 4: Plan or Proceed by Mode
- **Interactive Mode (default)**: Present the analysis and ask the user to confirm before making edits. Formulate a surgical plan covering file context, validity re-evaluation, code edits, and verification steps.
- **Auto Mode (`/reviews auto` — Used by `/automerge`, `/work`, and `/backlog` via `remediator`)**:
  - Do not prompt. Judge every unresolved review thread (both Copilot and human):
    - **`VALID` (Relevant / Localized Fix — Default for valid bugs, edge cases, missing null/error guards, type fixes, or small tangential improvements)**:
      - Proceed to Step 5 to fix directly in the same branch / PR, run targeted local tests, commit + push, and resolve via `resolve-review-thread.sh --disposition fixed`.
    - **`VALID_LARGE_REFACTOR` (Large refactor outside the scope of the current PR)**:
      - Reply on the PR, resolve the thread, and record for a follow-up issue/PR via:
        ```bash
        bash ~/.gemini/config/plugins/workflow-suite/scripts/resolve-review-thread.sh \
          --pr {pr_number} --repo "{owner}/{repo}" --thread-id "{thread_node_id}" --comment-id "{comment_id}" \
          --disposition valid-followup --reason "{concise specification of the large refactor}"
        ```
    - **`INVALID` / `QUESTIONABLE` (False positive, stylistic nit, or already handled)**:
      - Reply (`⏭️ Skipped — {reason}`) and resolve the thread without editing code via:
        ```bash
        bash ~/.gemini/config/plugins/workflow-suite/scripts/resolve-review-thread.sh \
          --pr {pr_number} --repo "{owner}/{repo}" --thread-id "{thread_node_id}" --comment-id "{comment_id}" \
          --disposition skipped --reason "{concise technical explanation}"
        ```

## Step 5: Remediate In-Branch Valid Comments, Commit, and Push
1. Implement all `VALID` fixes in the current branch and run relevant targeted tests/typechecks locally.
2. Update the tracking map statuses (`fixed`, `skipped`, `discussed`, `valid-followup`).
3. **Commit only if code changed** (if zero comments were fixed in-branch, skip committing and pushing and go straight to Step 6):
   ```bash
   git add -A
   git commit -m "refactor: address review feedback (#{pr_number})"
   ```
   *(Remember to include the `Co-authored-by: Gemini <noreply@google.com>` trailer, and if the `pre-commit` gate rejects the commit, fix what it names and re-commit).*
4. **Rebase and Push**:
   Rebase onto the remote branch first so concurrent pushes or suggestion commits do not cause non-fast-forward failures:
   ```bash
   git pull --rebase origin "{current_branch}" && git push origin "{current_branch}"
   ```
   - If rebase reports conflicts, **stop** and surface them.
   - If rebase succeeded and rewrote history, push with `git push --force-with-lease origin "{current_branch}"` (never bare `--force`).
   - If the `pre-push` gate (`pre-push.local`) rejects the push, fix the reported failure and push again.
5. Capture `commit_sha=$(git rev-parse HEAD)`.

## Step 6: Reply, Resolve Threads (`resolve-review-thread.sh`), and Acknowledge Summaries
1. **Reply and Resolve Each Unresolved Line Comment's Thread** using `resolve-review-thread.sh`:
   ```bash
   bash ~/.gemini/config/plugins/workflow-suite/scripts/resolve-review-thread.sh \
     --pr {pr_number} --repo "{owner}/{repo}" \
     --thread-id "{thread_node_id}" --comment-id "{comment_id}" \
     --disposition "{valid-followup|skipped|fixed|addressed}" \
     --reason "{reasoning or commit_sha}"
   ```
   If any reply or thread resolution fails, **stop immediately** and report the failing comment, error message, and retry command.
2. **Acknowledge Review Summaries (Separate Lane)**:
   If any review summary carried actionable content not already covered by inline threads, post **one** batched issue-style PR comment (`gh pr comment {pr_number} --repo {owner}/{repo} --body "..."`) summarizing the disposition per reviewer. Skip if no summary carried actionable content.
