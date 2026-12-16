---
name: work-spec
description: End-to-end OpenSpec delivery pipeline: parse text or GitHub issue(s), cluster related tasks into one or more cohesive OpenSpec changes in dependency order, and for each change run propose -> apply -> adversarial E2E/formal verification, remediation & workflow docs -> /code-review & auto-fix -> delta-to-main spec sync & archive.
---

# Work-Spec Skill

Run the full OpenSpec lifecycle automatically in one command — parsing issues/tasks, grouping related work into **one or more cohesive OpenSpec changes** in dependency order, and executing the full lifecycle for **each** change sequentially:
**Propose** (`openspec-propose`) → **Apply** (`openspec-apply-change`) → **Adversarial Verification, Remediation & Workflow Docs** → **Code Review & Fix** (`/code-review`, up to 2 rounds) → **Sync & Archive** (`openspec-sync-specs` + `openspec-archive-change`).

Works in any repository that uses OpenSpec, whether or not the individual `openspec-*` skills are installed in that workspace.

## Usage & Flags

```text
/work-spec "<text description | #N | #1,#2 | #1-3>" [--store <id>] [--schema <schema-name>] [--claude] [--swarm]
```

- **Input**: A free-text description of what to build/fix, or one or more GitHub issue references (`#42`, `42`, `#12,#15`, `#10-12`, or GitHub issue URLs).
- **`--store <id>`**: Target a registered OpenSpec store (`openspec store list --json`). Once set, pass `--store "<id>"` on every OpenSpec CLI command that accepts it (`new change`, `status`, `instructions`, `list`, `show`, `validate`, `archive`, `doctor`, `context`, `schemas`, `view`).
- **`--schema <schema-name>`**: Override the default OpenSpec workflow schema.
- **`--swarm`**: Opt-in only — enables 3-specialist Agent Swarm during `/code-review`. Default is `false` (single `code-reviewer` subagent via `invoke_subagent`).

## Operating Policy

- **End-to-end automation**: Unlike standalone `/openspec-propose` (which stops at the planning boundary), invoking `/work-spec` explicitly authorizes running all five stages continuously without intermediate confirmation prompts.
- **Pause only on real blockers**: Stop and ask the user only when:
  1. No input was provided, or the input has material ambiguity affecting scope, externally observable behavior, compatibility, or acceptance criteria.
  2. OpenSpec is not initialized (`no_openspec_root`) or a declared store cannot be resolved.
  3. Multiple active OpenSpec changes ambiguously match the request (ask which change to resume vs. creating a new one).
  4. Implementation or adversarial flow verification hits a blocker, unresolved product/design ambiguity, or unresolvable test failure.
  5. Code review still has `high` (blocker) findings or failing tests after 2 remediation rounds.
  6. Spec sync is blocked or `openspec validate --specs` fails, or the archive target path already exists.
- **Live progress**: Use `update_steps`. For a single change, track the 5 stages (`Propose OpenSpec change`, `Implement change tasks`, `Verify flows, remediate, and document`, `Run code review and fix findings`, `Sync delta specs and archive`). For multiple grouped changes (`K > 1`), track one step per change (`Deliver spec change: <slug>`) plus a final summary step (grouping if `K > 10`).
- **Sequential sync-before-next & partial-failure handling**: When executing multiple changes (`K > 1`), complete **Stages 1 → 5** (including `openspec validate --specs` and archiving into `openspec/changes/archive/`) for change `i` **before** proposing change `i+1`, so downstream changes propose against freshly synced main specs in `openspec/specs/`. If change `i` blocks (Stage 2 failure, unresolved Stage 4 `high` finding, or Stage 5 validation/archive error), halt any dependent downstream changes and report a partial summary listing completed/archived changes, the blocked/active change, and unstarted changes so the user can fix and resume.
- **Subagent liveness watchdog**: Whenever Stage 3 or Stage 4 dispatches a subagent (`<sub_id>`), launch `bash ~/.gemini/config/plugins/workflow-suite/scripts/subagent-watchdog.sh --subagent "<sub_id>" --parent-id "${ANTIGRAVITY_CONVERSATION_ID:-${CONVERSATION_ID:-}}" --workspace "<repo_root>"` (`WaitMsBeforeAsync: 500`) before ending your turn with zero tool calls. On a watchdog `SUBAGENT_STALLED`, `SUBAGENT_STUCK_WATCH_MODE`, or `SUBAGENT_TIMEOUT` alert, kill `<sub_id>`, sweep orphans (`reap-orphans.sh --kill`), and retry once with the watchdog diagnostics injected.
- **Git state**: All changes are delivered on your current branch; leave commits/PRs to the user (e.g., `/commit` or `/pr` for a single PR) unless the user explicitly asks to commit.

---

## Stage 0: Input Resolution & OpenSpec Preflight

1. **Parse flags and input**:
   - Strip `--store <id>`, `--schema <schema-name>`, `--claude`, and `--swarm`.
   - If the remaining input is empty, ask the user what change or GitHub issue(s) to work on and stop.
   - **GitHub issue(s)** (`#N`, `N`, `#1,#2`, `#A-B`, or issue URLs):
     - Expand all issue references/ranges and fetch each issue with:
       ```bash
       gh issue view <N> --json number,title,body,labels,milestone,comments
       ```
     - If an issue has sub-issues, check `gh api repos/{owner}/{repo}/issues/<N>/sub_issues` (best-effort; ignore if unavailable).
     - Extract explicit dependency edges (`Blocked by #N`, `Depends on #N`, `Requires #N`, `Needs #N`) and any existing `openspec/changes/<slug>/` references.
   - **Free-text input**: Parse distinct goals/tasks and any explicit dependencies.
   - If the input has material ambiguity that would change scope, external behavior, compatibility, or acceptance criteria, ask the user before creating any change. For minor details, make reasonable assumptions and record them in the planning artifacts.

2. **Verify OpenSpec root (never initialize as a side effect)**:
   - Run `openspec context --json` (with `--store "<id>"` if selected).
   - If it reports `no_openspec_root` (or `openspec list --json` returns `"root": null`), do **not** run `openspec init` or create `openspec/` files automatically:
     - If the error starts with `Declared in` or `Invalid store declaration in`, display its `message` and `fix` and stop.
     - Otherwise stop and ask the user whether to initialize OpenSpec (`openspec init`), target a registered store (`--store <id>`), or cancel.
   - When `root.path` is resolved, read `<root.path>/openspec/config.yaml` (or `config.yml` only if `config.yaml` does not exist). If its `context` field is a valid string (`<= 51,200` UTF-8 bytes), apply it as project constraints without copying it into artifacts.

3. **Cluster related issues/tasks into ordered OpenSpec changes**:
   - Run `openspec list --json` (with `--store "<id>"` if set) to inspect active changes.
   - **Single issue or single cohesive topic**: Produce 1 planned change (`<name>`).
   - **Multiple issues or multi-topic input**: Partition the issues/tasks into **cohesive OpenSpec changes** rather than forcing unrelated work into one monolithic change or creating one change per trivial task:
     - **Combine** issues/tasks that share the same capability/domain, parent Story, overlapping files/contracts, or tightly coupled behavioral boundary into one change with a concise kebab-case slug (e.g., `#10,#11` → `add-user-auth`).
     - **Split** independent domains/capabilities into separate changes (e.g., `#12,#13` → `billing-webhooks`; `#15` → `fix-csv-export`).
     - **Reuse** any active change in `openspec list --json` that unambiguously matches a cluster.
     - **Unique slugs & archive pre-check**: Ensure every planned `<slug>` is unique across all `K` clusters and does not collide with an existing `<planningHome.changesDir>/archive/YYYY-MM-DD-<slug>` (disambiguate upfront before starting Stage 1).
     - **Order** changes topologically by cross-issue dependencies (hard error on cycles), breaking ties by milestone/issue number.
   - When `K > 1` changes are planned, print a compact **Spec Change Plan** table (`Order | Change Slug | Issues / Tasks | Action (Propose / Reuse) | Depends On`) before starting Stage 1, then run **Stages 1 → 5** for each change in order (recording a baseline snapshot of modified/untracked files before each change `i` so Stages 3–4 scope strictly to change `i`).

---

## Stage 1: Propose (`openspec-propose` — Auto-Skip If Already Exists, Per Change)

1. **Check for an existing active change for `<name>`**:
   - Inspect `openspec list --json` (with `--store "<id>"` if set) for the current planned cluster `<name>`.
   - **Exact/unambiguous match found**:
     - Announce: `"Resuming existing change: <name>"`.
     - Run `openspec status --change "<name>" --json` (with `--store "<id>"` if set).
     - If every required artifact in the transitive `applyRequires` closure is already `done` or `skipped`, **skip Stage 1 completely** (marking the propose step `skipped` in `update_steps` when `K == 1`) and jump straight to **Stage 2**.
     - If some required artifacts are still missing, generate only the missing artifacts in Step 3 below, then proceed to **Stage 2**.
   - **Multiple ambiguous matches**: Ask the user which existing change to resume or whether to create a new one.
   - **No existing match**: Proceed to Step 2.

2. **Scaffold the change** (only when creating a new change):
   ```bash
   openspec new change "<name>"             # add --schema "<schema>" and/or --store "<id>" if set
   openspec status --change "<name>" --json # add --store "<id>" if set
   ```

3. **Generate all required artifacts in dependency order**:
   - Compute the required set: `applyRequires` plus every artifact transitively reachable via `requires` edges in `status --json`.
   - Loop while any required artifact is not `done`, `skipped`, or deliberately skipped:
     - Pick a `ready` artifact and run:
       ```bash
       openspec instructions <artifact-id> --change "<name>" --json
       ```
     - Re-read completed dependency artifacts from disk (never rely on memory).
     - Inspect relevant codebase files, tests, and config (read-only, proportional to the change) so proposal, specs, design, and tasks are grounded in real code rather than generic placeholders. Identify the logical human/agent workflows and repo-appropriate E2E/formal verification targets in `specs` and `tasks`.
     - Determine the concrete output path from `resolvedOutputPath` (if a glob, pick a matching path inside `changeRoot` and verify it stays inside `changeRoot` after resolving symlinks).
     - Skip an artifact only when `status` is already `skipped` (`skip_specs`) or its `instruction` explicitly marks it conditional/optional (e.g., `design.md` when trivial). Never skip `specs` on your own judgment.
     - Write the artifact using `template` and `instruction`. Apply `context` and `rules` as constraints only — never copy them verbatim into the file.
     - Verify the file exists on disk, then re-run `openspec status --change "<name>" --json`.

---

## Stage 2: Apply (`openspec-apply-change`)

1. **Load apply instructions**:
   ```bash
   openspec instructions apply --change "<name>" --json
   ```
   - If `state == "blocked"`, report `missingArtifacts` or the CLI recovery instruction and stop.
   - If `state == "all_done"`, proceed directly to verification and Stage 3.
   - Read every file listed in `contextFiles` from disk. Treat `context` as required project constraints and `operationGuidance` as advisory.

2. **Implement all pending tasks**:
   - Work through each pending task in order:
     - Implement minimal, focused changes that satisfy the spec and design.
     - Never silently drop, narrow, or defer specified behavior — if a task uncovers a real design issue or unexpected scope, pause and report.
     - Confirm the checkbox at `sourcePath:line` still matches the task, mark `- [ ]` → `- [x]`, and re-run `openspec instructions apply --change "<name>" --json` to verify progress updated.

3. **Verify implementation before adversarial verification**:
   - Run the repository's relevant tests, typechecker, and linter (use `bash ~/.gemini/config/plugins/workflow-suite/scripts/run-local-ci.sh` if applicable, or the project's native test/build commands).
   - Fix any failures directly. Only proceed to Stage 3 once tests and checks pass.

---

## Stage 3: Adversarial Flow Verification, Remediation & Workflow Docs (`/qa --fix --docs`)

Follow `rules/qa.md`, `~/.gemini/config/plugins/workflow-suite/skills/qa/SKILL.md` (`--fix --docs`, adding `--deep` for high-risk auth/billing/parser/state-machine changes), and `~/.gemini/config/plugins/workflow-suite/skills/work-spec/references/docs-and-adversarial-verification.md` before dispatching subagents.

1. **Docs-only fast path**:
   - Inspect the files touched by the current change `<name>` (when `K == 1`, `git status --porcelain`; when `K > 1`, only files created/modified since change `i` began). If all files touched by change `i` are strictly documentation/spec files (`*.md`, `*.txt`, `*.rst`, `docs/`, `openspec/`, `.planning/`), note that Stage 3 was skipped for docs-only changes and proceed to Stage 4.

2. **Pass A — Adversarial Flow Verifier & Remediator (subagent)**:
   - Dispatch `invoke_subagent` (`TypeName: "work-exec"`, `Model: "pro"` for complex/state-machine/security/multi-module changes or `Model: "inherit"` for standard changes, `Role: "Adversarial Flow Verifier"`), launch `subagent-watchdog.sh` (`WaitMsBeforeAsync: 500`), then end the spawn turn with **zero further tool calls** and wait for `<SYSTEM_MESSAGE>`.
   - **Mandate**:
     - Challenge the correctness, clarity, and completeness of the implementation against the OpenSpec delta specs and logical human/agent workflows — **never** write tests merely to align with the current state.
     - If any behavior, error path, contract, or UX is unclear or poorly implemented, **remediate it directly in code** (and update affected specs/tests) instead of working around it.
     - Cover the logical user/agent flows with the repository's appropriate E2E framework (e.g., Playwright/Cypress for web UI, XCUITest/Swift Testing/Maestro for native/mobile, multi-step HTTP/gRPC/CLI integration tests for services/CLIs/agent tools) and repo-appropriate formal or lightweight formal verification (existing TLA+/Alloy/Lean/Kani/schema provers, or property-based/state-machine/invariant tests per `rules/testing.md`).
   - **Mandatory teardown**: Immediately call `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` (and kill the watchdog task if still running) when its completion `<SYSTEM_MESSAGE>` arrives.
   - If Pass A reports an unresolvable product/design ambiguity, pause and ask the user before continuing.

3. **Pass B — Workflow Documenter (subagent)**:
   - Run **after Pass A** so docs match the final remediated, verified behavior.
   - Dispatch `invoke_subagent` (`TypeName: "work-exec"`, `Model: "inherit"`, `Role: "Workflow Documenter"`), launch `subagent-watchdog.sh` (`WaitMsBeforeAsync: 500`), then end the spawn turn with **zero further tool calls** and wait for `<SYSTEM_MESSAGE>`.
   - **Mandate**:
     - Draft or update documentation organized around **logical human (or operator/agent) workflows** for the features introduced or changed.
     - **Repo-appropriate surface**: Write end-user workflow docs when the repository has an end-user doc surface (`docs/guides/`, `docs/user/`, docs site, user-facing `README.md`); if the repository has no end-user docs, document **internally** (`docs/workflows/`, `docs/guides/`, `docs/architecture/`, `docs/runbooks/`, `docs/`, or `README.md`) for operators, developers, or agent callers. Update relevant doc indexes/nav links.
   - **Mandatory teardown**: Immediately call `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` (and kill the watchdog task if still running) when its completion `<SYSTEM_MESSAGE>` arrives.

4. **Post-remediation verification gate**:
   - Confirm tests, E2E/invariant checks, typecheck, and lint pass after Pass A & Pass B before entering Stage 4.

---

## Stage 4: Code Review & Auto-Fix All Findings (Max 2 Rounds)

1. **Docs-only fast path**:
   - Inspect the files touched by the current change `<name>` (scoped to change `i` when `K > 1`). If all files touched by change `i` are strictly documentation/spec files (`*.md`, `*.txt`, `*.rst`, `docs/`, `openspec/`, `.planning/`), note that code review was skipped for docs-only changes and proceed to Stage 5.

2. **Review & remediation loop (up to 2 rounds)**:
   - For `round` in `1..2`:
     - **Run `/code-review`**:
       - **Default (`--swarm` not passed)**: Dispatch `invoke_subagent` with `TypeName: "code-reviewer"`, `Model: "inherit"`, `Role: "Code Reviewer"`, passing the change summary, OpenSpec delta spec paths, and the exact file list touched by change `<name>` (so `K > 1` runs do not re-review already-archived changes) against `/code-review` standards (correctness, concurrency, security, breaking changes, resource/performance, tests, and spec conformance). Launch `subagent-watchdog.sh` (`WaitMsBeforeAsync: 500`), then end the spawn turn with **zero further tool calls** and wait for `<SYSTEM_MESSAGE>`.
       - **Mandatory teardown**: As soon as `code-reviewer`'s completion `<SYSTEM_MESSAGE>` (`sender=<conversation_id>`) arrives, **immediately terminate it** via `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` (and kill the watchdog task if still running) before fixing or proceeding.
       - **Opt-in `--swarm` only**: Follow `/code-review --swarm` (3 specialists), deduplicate findings, and kill workers before proceeding.
     - **Evaluate findings**:
       - If **0 findings** across `high`, `medium`, and `low`: break out of the loop and proceed to Stage 5.
       - Otherwise, **fix every verified finding** (`high`, `medium`, and `low`) directly in the working tree.
       - Re-run tests, typecheck, and lint after applying fixes.
       - If `round == 1`, run Round 2 of `code-reviewer` (with immediate `manage_subagents` kill on return) to verify the fixes introduced no regressions and left no remaining findings.
   - **Post-loop gate**:
     - If any `high` (blocker) finding or test failure remains after Round 2, **stop and report** the remaining blockers — do **not** sync or archive.
     - Otherwise proceed to Stage 5 (listing any minor unfixable trade-offs in the final summary).

---

## Stage 5: Auto-Sync Delta Specs & Archive (`openspec-sync-specs` + `openspec-archive-change`)

1. **Pre-archive checks**:
   - Run `openspec instructions archive --change "<name>" --json` (advisory; ignore non-zero on older CLIs).
   - Run `openspec status --change "<name>" --json` and verify all required artifacts are `done` or `skipped`.
   - Run `openspec list --json` and find the exact entry for `<name>`; verify `completedTasks == totalTasks` (when `totalTasks > 0`). If tasks or required artifacts are unexpectedly incomplete, pause and report rather than archiving silently.
   - Compute `<target-name>`: use `<name>` as-is if it already starts with `YYYY-MM-DD-`, otherwise prepend today's date as `YYYY-MM-DD-<name>`.
   - Check that `<planningHome.changesDir>/archive/<target-name>` does **not** already exist. If it does, stop before writing any main spec and report the collision.

2. **Automatic delta-to-main spec sync (no prompt)**:
   - Read `artifactPaths.specs.existingOutputPaths` from `status --json` (the sole authoritative source of delta specs).
   - If empty or missing, skip sync (`No delta specs`) and go to Step 3.
   - Otherwise, run `openspec instructions specs --change "<name>" --json` once (stop on non-zero or invalid JSON; apply returned `rules` only as constraints on written specs, never copying them verbatim).
   - Perform the intelligent merge **inline** (never in a background task) for every delta spec into `<planningHome.root>/openspec/specs/<capability-path>/spec.md`:
     - **Existing main spec**: Preserve title, `## Purpose`, and all untouched requirements/scenarios. Apply `ADDED`, `MODIFIED` (preserving unmentioned scenarios), `REMOVED`, and `RENAMED` (`FROM:` → `TO:`).
     - **New main spec**: Only `ADDED` requirements may create a new main spec (block if `MODIFIED`/`RENAMED` targets a missing main spec). Copy delta `## Purpose` verbatim (or TBD placeholder). Use `# <capability> Specification`, `## Purpose`, and `## Requirements`.
     - **Capability retirement**: Delete `spec.md` only when removing the delta's requirements leaves zero requirements, `.openspec.yaml` declares `retire_capabilities: true`, no other authored sections exist, and the path resolves inside the real specs root. Otherwise stop and report the blocker.
     - **Format hygiene**: Verify zero delta headers (`## ADDED/MODIFIED/REMOVED/RENAMED Requirements`) remain in any main spec.
   - **Validate synced main specs**:
     ```bash
     openspec validate --specs # add --store "<id>" if set
     ```
     If validation fails or any capability is sync-blocked or still shows unapplied delta changes on re-check, **stop immediately and do NOT archive** (leave `changeRoot` untouched).

3. **Archive the change**:
   - Re-check that `<planningHome.changesDir>/archive/<target-name>` still does not exist.
   - Move `changeRoot` into the archive directory:
     ```bash
     mkdir -p "<planningHome.changesDir>/archive"
     mv "<changeRoot>" "<planningHome.changesDir>/archive/<target-name>"
     ```

4. **Final summary** (after all `K` planned changes finish Stages 1–5):
   Mark all steps done via `update_steps` and present a concise report covering every delivered change:
   - **Changes (`K/K`)**: `<name>` (source text or GitHub issue `#N` links) and archive path `<planningHome.changesDir>/archive/<target-name>/`
   - **Tasks**: `N/N complete` per change
   - **Verification**: test/lint/typecheck commands run and status
   - **Adversarial Flow Verification & Remediation**: implementation flaws challenged/remediated, E2E flow tests & formal/invariant checks run (or skipped for docs-only)
   - **Workflow Docs**: end-user or internal workflow docs created/updated
   - **Code Review**: rounds run, findings fixed (high/medium/low)
   - **Specs**: `✓ Synced to main specs` (listing updated capabilities) or `No delta specs`
   - **Next step**: show `git status -sb` summary so the user can commit (`/commit`) or open a single PR (`/pr`).
