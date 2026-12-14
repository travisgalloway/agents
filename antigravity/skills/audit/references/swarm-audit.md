# Opt-In Native Agent Swarm Mode (`--swarm`) for `/audit` and `/closure-audit`

> **Strictly Opt-In (`--swarm` / `swarm` flag ONLY)**: Native Agent Swarms consume tokens rapidly. Load and execute this runbook **only** when `/audit` or `/closure-audit` is explicitly invoked with `--swarm` (or `swarm`). By default, both commands use standard `invoke_subagent` (`Model: "inherit"` on `gemini-4-hydrogen-medium`).

---

## Why Opt-In `--swarm` Mode Exists

In default subagent mode, Waves 1 and 2 run isolated leaf subagents and write JSONL files for the orchestrator to reconcile. When `--swarm` is explicitly passed, a native **Agent Swarm** (`swarm`, `post_message`, `read_board`, `swarm_wait`) routes passes by **Gemini 4 role specialization**:

- **Fast Scan (`gemini-4-hydrogen-medium` default; `claude-sonnet-5-5-medium` under `--claude`)**: Sharded pass scanners (`closure-1..5`, `lens-1..k`, `workspace: "inherit"`) execute read-only codebase passes in parallel.
- **Architectural Adjudication (`gemini-4-neon-medium` default; `claude-opus-5-5-medium` under `--claude`)**: A dedicated **`adjudicator`** verifier worker cross-checks `PLAUSIBLE` findings against source files, enforces the 3-way zero-denominator rule (`n/a` vs `BLIND` vs `clean`), and deduplicates overlapping `file + symbol` rows across lenses on the board before waking the coordinator.
- **Cross-Lens Decision Synthesis (`gemini-4-neon-medium` / `gemini-4-neon-high` default; `claude-opus-5-5-high` under `--claude`)**: The **`coordinator`** (this session) synthesizes architectural `decision` items, resolves cross-lens contradictions, presents the single Step 6 user gate, and executes Step 7 writes. (Never use Gemini 4 Carbon without explicit user approval.)

---

## Execution Protocol

1. **Turn 1 — Launch the Audit Swarm**:
   - Write `{repo_root}/.agents/swarm-active` (`{"mode":"audit-swarm","session":"..."}`).
   - `swarm{action: "title", title: "audit: {owner}/{repo}"}`.
   - To conserve tokens, skip `narrator` unless running all 5 lenses; add `monitor` (`gemini-4-hydrogen-low`, if `swarm_monitor` is available) only when `≥ 4` pass workers run concurrently.
   - If `swarm` supports `channel`, create `#closure` and `#lenses` channels so area chatter stays out of `#main`.
   - Add `adjudicator` (`model: "gemini-4-neon-medium"`, `workspace: "inherit"`):
     - Brief: owns verifying `PLAUSIBLE` findings, validating positive controls on `0` counts, deduping `file + symbol` collisions across `{run_dir}/*.jsonl`, writing `{run_dir}/reconciled.jsonl`, and posting `@coordinator RECONCILED {run_dir}/reconciled.jsonl · counts=...` when all active passes have reported.
   - Add Wave 1 closure pass workers using sharded `tasks` (`name: "closure"`, `model: "gemini-4-hydrogen-medium"`, `workspace: "inherit"`, `tasks: ["Pass A ...", "Pass B ...", "Pass C ...", "Pass D ...", "Pass E ..."]`) when `closure` is selected; instruct each worker to write its JSONL output under `{run_dir}/` and post `@adjudicator` (not `@coordinator`) with its path, denominator, and count.
   - If `closure` was deselected, add Wave 2 lens workers (`design`, `api`, `requirements`, `ux-static`, `ux-live` — all `model: "gemini-4-hydrogen-medium"`, `workspace: "inherit"`, with `ux-live` strictly killing its `$!` server PID before posting) immediately on Turn 1; otherwise spawn Wave 2 on Turn 2 once Wave 1 closure finishes so `design` D1 and `requirements` R1 read closure's output.
   - Print the Swarm board link (`/swarm board` / `alt+s`) and **end Turn 1**.

2. **Turn 2+ — Board Coordination & Quota Failover**:
   - Sleep free with `swarm_wait{since: LAST}`.
   - If any worker hits quota exhaustion, switch its model in place via `swarm{action: "model", name, model}` (`neon-medium -> hydrogen-high -> hydrogen-low`).
   - Once `@adjudicator` posts `RECONCILED {run_dir}/reconciled.jsonl`, retire finished pass workers and `adjudicator` (`swarm{action: "kill"}`), post `[done] Audit passes reconciled; presenting proposal gate` (with no `@`) so `monitor` goes dormant, remove `{repo_root}/.agents/swarm-active`, and proceed directly to `/audit` Step 5 & Step 6 (the single confirmation gate).
