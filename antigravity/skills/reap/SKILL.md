---
name: reap
description: Tear down active Agent Swarm workers, subagents, background tasks, sentinels, and orphaned dev-server processes to restore a clean environment.
---

# Reap Skill

Safely terminate all background work — active **Agent Swarm** members, child subagents, in-flight background tasks, stage/swarm sentinels, worktrees, and orphaned operating system processes.
- **Model & Effort**: Runs on **Fast Scan & Gate — Gemini 4 Hydrogen (Low / Medium)** (`gemini-4-hydrogen-low` / `gemini-4-hydrogen-medium`) to reconcile live swarm/subagent/task state against OS process tables.

## Step 1: Terminate Active Agent Swarm Workers (If Any)
1. If the `swarm` tool is available in this session, call `swarm` with `action: "status"` to inspect any live swarm roster (`working`, `waiting`, or `stopped` members).
2. Before killing any worker whose `workspace` is `"share"` or `"branch"`, check `git -C "$repo_root" worktree list` / `git status --porcelain` in that worktree path so uncommitted work is reported (or stashed/branched) rather than silently lost.
3. For every non-`killed` swarm worker (including `monitor`, `narrator`, `verifier`, and authors), call `swarm` with `action: "kill", name: "<member>"`.
4. Report the number of terminated swarm workers.

## Step 2: Terminate Active Subagents
1. Query running subagents via `manage_subagents` with `Action: "list"`.
2. Terminate all subagents and their descendants via `manage_subagents` with `Action: "kill_all"`.
   *(Antigravity automatically cleans up temporary subagent workspaces when terminated).*
3. Report the number of stopped subagents.

## Step 3: Cancel In-Flight Background Tasks
1. List currently running background tasks via `manage_task` with `Action: "list"`.
2. For each running task ID, call `manage_task` with `Action: "kill"` and `TaskId: "<id>"`.
3. Report the terminated tasks.

## Step 4: Sweep Orphaned OS Dev-Server Processes, `act` Containers & Sentinels
Grandchild processes (`workerd`, Vite, Next.js dev servers, leaked test runners) reparent to PID 1 when parents exit, and interrupted `act` runs can leave `act-*` Docker containers/volumes behind.
1. Run the orphan reaper, clean all `.agents/*-active*` sentinels (including `swarm-active*`), and prune stale worktrees:
   ```bash
   bash ~/.gemini/config/plugins/workflow-suite/scripts/reap-orphans.sh --kill
   repo_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
   rm -f "$repo_root"/.agents/work-active* "$repo_root"/.agents/automerge-active* "$repo_root"/.agents/swarm-active* "$repo_root"/.agents/claude-active
   git -C "$repo_root" worktree prune 2>/dev/null || true
   ```
2. Report the reaped processes, removed `act-*` Docker containers/volumes, pruned worktrees, and cleaned `.agents/` sentinel files.

## Step 5: Summary
Display a clean teardown summary:
- Swarm workers retired
- Subagents stopped
- Background tasks cancelled
- Orphaned OS processes reaped & worktrees/sentinels cleaned
- Confirm the session is clean and ready for new tasks
