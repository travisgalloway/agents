---
name: sync
description: Fast-forward synchronize release, integration, and current branches with remote without switching branches.
---

# Sync Skill

Synchronize release, integration, and current feature branches with remote tracking branches in a single operation (`git fetch --all -p`) without switching branches or mutating state when any branch is unsafe.
- **Model & Effort**: Runs on **Fast Scan & Gate — Gemini 4 Hydrogen (Low)** (`gemini-4-hydrogen-low`) for fast repository synchronization.

## Step 1: Resolve Branch Set
1. Run repository facts resolver:
   ```bash
   bash ~/.gemini/config/plugins/workflow-suite/scripts/branches.sh
   ```
   Retrieve `integration_branch`, `release_branch`, and `current_branch`.
2. Build the deduplicated candidate sync set:
   - `{release_branch}`
   - `{integration_branch}` (if different from `{release_branch}`)
   - `{current_branch}` (if not detached HEAD and not already in the set)
3. Filter every member of the candidate set for a remote counterpart:
   ```bash
   git rev-parse --verify --quiet "origin/<branch>" >/dev/null
   ```
   A branch with no `origin/<branch>` counterpart is skipped and reported as `⊘ <branch>: skipped (no remote counterpart)`. If the filtered set is empty, report `Nothing to sync (no branches with remote counterparts)` and exit 0.

## Step 2: Preflight Validation (Abort Before Mutating Anything)
1. **Working Tree Cleanliness**:
   ```bash
   git status --porcelain
   ```
   If non-empty, abort immediately:
   `"❌ Working tree has uncommitted changes. Commit or stash before running /sync."` (Never auto-stash.)
2. **Prune Fetch**:
   ```bash
   git fetch --all -p
   ```
3. **Classify Each Branch** against `origin/<branch>`:
   - **up-to-date**: `git rev-parse <branch>` equals `git rev-parse origin/<branch>`.
   - **behind (fast-forwardable)**: `git merge-base --is-ancestor <branch> origin/<branch>` exits 0 and tips differ.
   - **no local branch yet**: only `origin/<branch>` exists locally; treated as fast-forwardable.
   - **diverged/ahead**: local branch exists and is not an ancestor of `origin/<branch>`.
4. **Abort on Any Divergence**:
   If *any* branch is classified **diverged/ahead**, abort the entire sync before touching any branch:
   `"❌ {branch} has local commits not on origin (diverged) — cannot fast-forward. Resolve manually."`
   List every offending branch and leave all branches untouched.

## Step 3: Apply Fast-Forward Updates
For each branch classified as **behind** or **no local branch yet**:
1. Record previous tip SHA before updating (for commit counting):
   ```bash
   branch_before=$(git rev-parse <branch> 2>/dev/null || echo "")
   ```
2. Apply fast-forward update:
   - **Current checked-out branch**: `git pull --ff-only`
   - **Non-current branch**: `git fetch origin <branch>:<branch>` (fast-forwards or creates the local ref without checkout)
   - **Up-to-date branch**: no-op.

## Step 4: Summary Report
Print per-branch status:
```
Sync complete

✓ {release_branch}: updated ({n} new commits)
✓ {integration_branch}: updated ({n} new commits)
• {current_branch}: already up to date
⊘ {skipped_branch}: skipped (no remote counterpart)

Pruned {count} deleted remote branch(es)
💡 Consider rebasing your feature branch onto the updated {integration_branch}.
```
Compute `{n}` with `git rev-list --count <branch_before>..origin/<branch>` (capture `<branch_before>` prior to Step 3 so the range counts commits reachable from `origin/<branch>` after the update). Show the rebase reminder only when a separate current feature branch was part of the sync set.
