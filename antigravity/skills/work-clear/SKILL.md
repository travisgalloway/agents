---
name: work-clear
description: Pin the active git worktree, branch, and optional 1-line handoff note before running /clear (or /new) so the fresh session automatically stays anchored to the same worktree. Also supports --status and --reset to inspect or unpin.
---

# Work Clear Skill

Pin the active git worktree and branch to `<main_repo>/.agents/active-worktree.json` right before clearing conversation context. When you run `/clear` (or `/new`), the `workflow-suite` `SessionStart` hook (`scripts/hooks/session-start.sh`) automatically reads this pin and injects the live worktree path, branch, HEAD commit, dirty file count, and optional handoff note into the fresh session.

## Supported Invocations

- `/work-clear` — Pin the current worktree (inferred from conversation context or `git worktree list`) with a concise 1-line summary of the active task if relevant.
- `/work-clear <note>` — Pin the current worktree with an explicit handoff note (e.g., `/work-clear finishing OAuth callback tests`).
- `/work-clear --path <worktree-or-branch> [note]` — Pin a specific worktree by path, `.worktrees/<name>`, or branch name.
- `/work-clear --status` — Show the currently pinned worktree.
- `/work-clear --reset` (or `/work-clear off`) — Remove the worktree pin so future cleared sessions start unpinned.

## Procedure

### Step 1: Parse Arguments
- If `--reset`, `reset`, `clear`, or `off` is passed:
  ```bash
  bash ~/.gemini/config/plugins/workflow-suite/scripts/worktree-pin.sh clear
  ```
  Report the result and stop.
- If `--status` or `status` is passed:
  ```bash
  bash ~/.gemini/config/plugins/workflow-suite/scripts/worktree-pin.sh show
  ```
  Report the result and stop.

### Step 2: Determine Target Worktree & Handoff Note
1. If `--path <target>` was explicitly supplied, pass `--path "<target>"`.
2. Otherwise, if this conversation has been actively working inside a specific linked worktree (for example, `<repo>/.worktrees/<name>`), pass `--path "<that_worktree_path>"` explicitly so there is zero ambiguity even if multiple worktrees exist.
3. If the user supplied a note, pass `--note "<user_note>"`. Otherwise, if there is an obvious in-progress task in the current conversation, synthesize a crisp 1-line `--note` (under 140 characters) describing what to continue next.

### Step 3: Pin the Worktree
Run `worktree-pin.sh set` via `run_command`:
```bash
bash ~/.gemini/config/plugins/workflow-suite/scripts/worktree-pin.sh set [--path "<target>"] [--note "<note>"]
```
- If `worktree-pin.sh` exits with code `2` (`MULTIPLE_WORKTREES`), present the listed worktrees via `ask_question` (or a concise prompt) so the user can pick which one to pin, then re-run `worktree-pin.sh set --path "<chosen>"`.

### Step 4: Confirm & Hand Off to `/clear`
Print a concise confirmation block showing:
- **Worktree**: `<worktree_path>`
- **Branch**: `<branch>` (`<last_commit>`)
- **Handoff note**: `<note>` (if set)
- **Next step**: Tell the user to run `/clear` (or `/new`) now — the fresh session will automatically stay anchored to this worktree via `SessionStart`. (Remind them they can run `/work-clear --reset` whenever they finish with this worktree.)
