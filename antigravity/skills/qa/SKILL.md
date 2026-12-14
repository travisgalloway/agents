---
name: qa
description: Multi-repo adversarial QA skill: auto-detects repo archetypes (Web UI, Backend API, Native Apple/Mobile, CLI/SDK, Data/AI-Agent, Cross-Repo), challenges implementation correctness against specs and logical user/agent workflows, runs repo-appropriate E2E and formal/property/mutation verification, remediates defects in a bounded fix-and-retest loop (or produces an evidence-backed --report-only verdict), and optionally syncs end-user or internal Diátaxis workflow docs.
---

# QA Skill

Run evidence-backed, adversarial runtime QA against any repository — standalone on a branch, PR, feature, or live URL, or composed inside `/work-spec` and `/backlog-spec`.

Follow `rules/qa.md` (evidence-over-assertion, anti-rubber-stamp oracles, bounded remediation, process hygiene) and `rules/testing.md` (anti-bloat, mental mutation check, DAMP over DRY).

## Usage & Flags

```text
/qa [<target: diff | #PR | path | workflow | --url URL>] [--fix | --report-only] [--deep] [--docs] [--claude] [--swarm]
```

- **`<target>`**: Defaults to `diff` (changes vs. the integration branch via `scripts/lib/changed-scope.sh`). Also accepts a PR number (`#42`), directory/file/feature name, workflow description, or `--url <URL>` for a running app/API.
- **`--fix`** *(default on feature branches and inside `/work-spec` / `/backlog-spec`)*: Challenge implementation correctness → reproduce failures with runtime evidence → fix root cause directly in code + lock in regression/E2E/invariant tests → re-verify live (capped at **max 2 rounds** for standard, **max 3 rounds** for `--deep`).
- **`--report-only`** *(default on protected/integration branches or `--url` targets)*: Zero repository edits; writes a structured QA report to `.agents/qa/<run>/report.md` with `PASS` / `FAIL` / `BLIND` verdicts, repro steps, and evidence.
- **`--deep`**: Enables Tier 2+ formal & strength checks — diff-scoped mutation testing (`stryker --incremental`, `cargo mutants --in-diff`, `gremlins unleash --diff`, `mutmut`), stateful property-based testing (`Hypothesis`, `fast-check`, `proptest`, `rapid`), and repo formal provers (`Kani`, `Quint`/`TLA+`).
- **`--docs`**: Runs Pass B (`Workflow Documenter`) to draft/update end-user workflow docs (or internal/operator/agent docs when no end-user doc surface exists) grounded in the verified, remediated behavior. Automatically enabled when invoked from `/work-spec` or `/backlog-spec`.
- **`--claude`**: Routes subagents to Claude Opus 5.5 / Sonnet 5.5 instead of Gemini 4 Neon / Hydrogen.
- **`--swarm`**: Opt-in only (`false` by default). Never auto-enabled.

---

## References (Load on Demand)

- **Archetype detection, E2E/contract stacks & server teardown:** `~/.gemini/config/plugins/workflow-suite/skills/qa/references/repo-archetypes.md`
- **Adversarial oracles, stateful PBT, diff-scoped mutation & formal ladder:** `~/.gemini/config/plugins/workflow-suite/skills/qa/references/adversarial-and-formal.md`
- **Diátaxis workflow docs (end-user vs. internal):** `~/.gemini/config/plugins/workflow-suite/skills/qa/references/workflow-docs-oracle.md`

---

## Step 1: Scope, Mode & Archetype Detection

1. **Resolve mode & branch safety**:
   - Run `bash ~/.gemini/config/plugins/workflow-suite/scripts/branches.sh` to detect `{integration_branch}`, `{release_branch}`, and current branch.
   - If neither `--fix` nor `--report-only` was passed: select `--report-only` when on `{integration_branch}`/`{release_branch}` or when `--url` is given; otherwise select `--fix`.
2. **Resolve scope & fast path**:
   - When `<target>` is `diff` (default), run:
     ```bash
     bash ~/.gemini/config/plugins/workflow-suite/scripts/run-local-ci.sh --list-scope
     ```
   - If scope is `docs-only` and `--docs` was not explicitly passed, report `QA skipped (docs-only diff)` and stop cleanly.
3. **Detect repository archetype(s)**:
   - Read `repo-archetypes.md` and inspect repo manifests/configs (`package.json`, `playwright.config.*`, `openapi.*`, `*.graphql`, `*.xcodeproj`, `Package.swift`, `.maestro/`, `Cargo.toml`, `pyproject.toml`, `go.mod`, `dbt_project.yml`, `promptfooconfig.*`, `.agents/qa.json`, `.agents/ux-audit.json`).
   - Record active archetype(s), available E2E/contract/formal runners, and whether an end-user doc surface exists.
4. **Live progress**: Call `update_steps` for the active stages (`Detect scope and QA charter`, `Run adversarial E2E and formal QA`, `Sync workflow docs` [if `--docs`], `Publish QA verdict and clean up`).

---

## Step 2: Build Spec-First Adversarial QA Charter

Before inspecting implementation internals, construct a concise QA Charter grounded in external intent:
1. Gather requirements from any available OpenSpec delta specs (`openspec/changes/*/`), GitHub issue/PR body (`gh issue view` / `gh pr view`), existing workflow docs, or the user's target description.
2. Enumerate the **logical human or agent workflows** to verify, covering:
   - Primary happy paths (end-to-end across real boundaries)
   - Invalid/empty/malformed inputs & boundary conditions
   - Auth, permissions, and tenant isolation boundaries
   - State transitions, persistence across reload/relaunch, concurrency, and idempotency
   - Error clarity and recovery paths (5-state UI completeness for UIs; structured error envelopes for APIs; exit codes/stderr for CLIs)
3. Select the formal/invariant tier from `adversarial-and-formal.md`:
   - **Standard**: Tier 0 (contract/schema/boundary) + Tier 1 (stateful PBT / Schemathesis fuzzing where applicable).
   - **`--deep` or high-risk logic** (auth, billing, parsers, state machines, `unsafe` Rust): add Tier 2 (diff-scoped mutation testing / Kani) and Tier 3 (existing Quint/TLA+/DST specs if present).

---

## Step 3: Pass A — Adversarial Runtime QA & Bounded Remediation

Dispatch the **Adversarial QA Verifier** subagent via `invoke_subagent` (or run inline only for trivial 1-file checks):

- **Subagent selection**:
  - `work-exec-neon` (`Model: "inherit"`, Neon Medium/High) for `--deep`, cross-repo, complex state machines, security/auth, or multi-archetype targets.
  - `work-exec` (`Model: "inherit"` on Hydrogen High / `--claude`) for standard single-repo targets.
  - `Role: "Adversarial QA Verifier"`.
- **Reactive wakeup**: End the spawn turn with **zero tool calls** and wait for `<SYSTEM_MESSAGE>`.
- **Mandatory teardown**: As soon as its completion `<SYSTEM_MESSAGE>` (`sender=<conversation_id>`) arrives, immediately call `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])`.

### Subagent Brief Requirements

Instruct the subagent to:
1. Follow `rules/qa.md`, `rules/testing.md`, `repo-archetypes.md`, and `adversarial-and-formal.md`.
2. **Never rubber-stamp current behavior:** Challenge implementation correctness against the Step 2 QA Charter. Never weaken a functional assertion or document around a fixable bug.
3. **Execute live verification per archetype:**
   - Start any required local server/simulator using the PID + descendant-teardown hygiene in `repo-archetypes.md`, bound probes with `scripts/lib/run-with-timeout.sh`, and write ephemeral evidence to `.agents/qa/<run>/`.
   - Run/extend repo-appropriate E2E workflow tests (Playwright CLI / Cypress / XCUITest / Maestro / HTTP-gRPC integration / CLI harness / Promptfoo-DeepEval) and contract/formal/mutation checks for the active tier.
4. **Act according to mode:**
   - **`--fix` mode (max 2 rounds; max 3 for `--deep`):** For every confirmed in-scope defect or unclear/poorly implemented workflow, remediate the root cause in production code, lock in a minimal regression/invariant test (`rules/testing.md`), and re-verify live until `PASS`. For large out-of-scope refactors or product ambiguities, do not hack around them — flag them for issue filing (`gh issue create`) or user decision.
   - **`--report-only` mode:** Make **zero** repository edits. Record exact minimal repros (`curl`, CLI command, Playwright trace, failing PBT seed, or screenshot path) under `.agents/qa/<run>/`.
5. **Clean up all spawned processes** and verify zero orphaned servers/browsers remain before returning a structured summary (`PASS` / `FAIL` / `BLIND` per workflow, remediations applied, tests/formal checks run, and blockers).

If Pass A surfaces an unresolvable product or architectural ambiguity, pause and ask the user before proceeding to Step 4.

---

## Step 4: Pass B — Workflow Documentation Sync (`--docs` Only)

Run **only when `--docs` is passed** (including calls from `/work-spec` and `/backlog-spec`), and always **after Pass A** so docs reflect the final remediated, verified behavior.

1. Read `workflow-docs-oracle.md`.
2. Dispatch `invoke_subagent` (`TypeName: "work-exec"`, `Model: "inherit"`, `Role: "Workflow Documenter"`). End the spawn turn with **zero tool calls** and wait for `<SYSTEM_MESSAGE>`.
3. **Subagent mandate**:
   - Detect whether the repo has an **end-user doc surface** (`docs/guides/`, `docs/user/`, docs site, user-facing `README.md`) or **internal-only docs** (`docs/workflows/`, `docs/guides/`, `docs/architecture/`, `docs/runbooks/`, `docs/`, `README.md`).
   - Draft or update Diátaxis workflow guides (Tutorials / How-To Guides / Reference updates) for the logical human, operator, or agent workflows verified in Pass A.
   - Ground every command, route, UI label, flag, payload, and error recovery step in the final remediated behavior and passing E2E tests, and update relevant nav/index/matrix links.
4. **Mandatory teardown**: Immediately call `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` when its `<SYSTEM_MESSAGE>` arrives.

---

## Step 5: Final Verification, Cleanup & Structured QA Verdict

1. In `--fix` mode, verify the final working tree passes the repo's relevant tests/lint/typecheck (`run-local-ci.sh` or native commands).
2. Confirm no spawned servers or stray processes remain and no `.agents/qa/` artifacts are staged/tracked in git (`git status --porcelain`).
3. Mark all steps done via `update_steps` and present a concise QA Verdict report:
   - **Target & Mode**: `<target>` (`--fix | --report-only`, `--deep`, `--docs`), detected archetype(s)
   - **Workflow Verdicts**: table of each workflow with observed status (`PASS` / `FAIL` / `BLIND`) and concrete runtime evidence
   - **Challenges & Remediations**: implementation flaws fixed in code (or repros logged in `--report-only`), plus any out-of-scope GitHub issues filed
   - **E2E & Formal/Mutation Coverage**: frameworks, stateful PBT, mutation scores, or formal provers executed
   - **Workflow Docs** *(if `--docs`)*: end-user or internal docs created/updated
   - **Evidence Directory**: `.agents/qa/<run>/` (if ephemeral artifacts were captured)
