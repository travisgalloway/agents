# Adversarial Flow Verification, Remediation & Workflow Documentation

Shared protocol for `/work-spec` (Stage 3) and `/backlog-spec` (Step 4A.4 / Step 4B). Composes directly with the standalone `/qa` skill (`~/.gemini/config/plugins/workflow-suite/skills/qa/SKILL.md`) and `rules/qa.md` — running equivalent to **`/qa diff --fix --docs`** (or **`/qa diff --fix --deep --docs`** for `cross-repo-spec`, security/auth, billing, parsers, or state-machine changes). Runs **after** task implementation (`Apply`) and **before** `/code-review`, so code review audits the remediated implementation, E2E/formal tests, and workflow documentation together.

Consult the `/qa` reference playbooks for full per-stack matrices, mutation/formal tools, and server-teardown hygiene:
- `~/.gemini/config/plugins/workflow-suite/skills/qa/references/repo-archetypes.md`
- `~/.gemini/config/plugins/workflow-suite/skills/qa/references/adversarial-and-formal.md`
- `~/.gemini/config/plugins/workflow-suite/skills/qa/references/workflow-docs-oracle.md`

**Docs-only fast path**: Skip this protocol when every changed/untracked file in the touched repo(s) is strictly documentation or planning/spec files (`*.md`, `*.txt`, `*.rst`, `docs/`, `openspec/`, `.planning/`).

---

## 1. Adversarial Correctness Challenge & Remediation Mandate

Do **not** treat the current implementation as the source of truth when writing tests or documentation.

- **Challenge the implementation**: Evaluate the built behavior against:
  1. The OpenSpec delta specs, requirements, and scenarios.
  2. Logical human or agent workflows (mental model, step ordering, defaults, ergonomics, discoverability, error messages, and recovery paths).
  3. Edge cases and failure modes (empty/missing/malformed inputs, auth/tenant boundaries, concurrency/idempotency, partial failures, and state transitions).
- **Never rubber-stamp current state**:
  - Do **not** write tests that merely mirror or rationalize buggy, confusing, or incomplete behavior just to get a green run.
  - Do **not** document workarounds for unclear UX, inconsistent APIs, or leaky abstractions that should be fixed in code.
- **Remediate first**:
  - If something is unclear, awkward, inconsistent with the spec, or poorly implemented, **fix the implementation directly** in the working tree (and update affected specs/tests) before finalizing docs.
  - Follow `rules/testing.md` (anti-tautology, mental mutation check, DAMP over DRY, state verification over brittle mock-call assertions).
- **When to escalate**: Pause and ask the user **only** if a discovered flaw reflects a genuine product or architectural ambiguity that cannot be resolved from the OpenSpec artifacts and existing codebase conventions.

---

## 2. Repo-Appropriate E2E Flow Coverage & Formal/Invariant Verification

Inspect the repository's stack, existing test suites, and tooling first. Match the verification method to the project's actual user/agent surface rather than assuming a fixed framework.

### 2A. End-to-End User / Agent Flow Tests

| Project Surface | Appropriate E2E Flow Framework / Approach | What to Cover |
|---|---|---|
| **Web UI / Full-Stack** | Playwright, Cypress, or the repo's configured browser E2E runner | Logical human workflows end-to-end: navigation, form submission, loading/empty/error/filtered/populated states, auth/permission boundaries, persistence across reload |
| **Native Apple / Mobile / Desktop** | XCUITest / Swift Testing, Maestro, Detox, or `device-interaction` UI flows | Primary user journeys, state persistence, error/recovery flows, accessibility labels/focus |
| **Backend API / Microservice** | Multi-step integration/contract E2E tests (`pytest` + `TestClient`/`httpx`, `go test` HTTP/gRPC, `vitest`/`supertest`, `cargo test`) | Full caller/agent workflows across real routing, validation, authZ, persistence, and error envelopes |
| **CLI / Library / SDK / Agent Tool / Skill** | End-to-end CLI invocation tests, shell/harness suites, transcript/workflow tests, or golden fixture flows | Real command/API workflows, exit codes, stdout/stderr contracts, flag combinations, idempotency, and failure recovery |
| **Cross-Repo / Producer-Consumer** | Contract + cross-boundary integration/smoke flows across touched worktrees | Schema/wire compatibility, producer → consumer handoffs, backward-compatibility invariants |

Extend existing critical-path E2E specs where natural instead of creating redundant files (`rules/testing.md`).

### 2B. Formal & Invariant Verification

Apply formal verification proportional to the repository's tooling and the change's risk:

1. **Repo has dedicated formal tools**: If the repository already uses TLA+, Alloy, Lean, Kani, Prusti, Coq, Z3/SMT solvers, model checkers, OpenAPI/JSON Schema/GraphQL/Protobuf contract verifiers, or state-machine exhaustiveness checks, update the relevant specifications/proofs/schemas and run them.
2. **No dedicated formal prover configured (lightweight formal verification)**: Enforce machine-checked invariants using the stack's native tools:
   - **Property-based testing** (`Hypothesis`, `fast-check`, `proptest`, `rapid`) for parsers, serializers, normalizers, state transitions, and round-trip/idempotency invariants.
   - **State-machine / transition-invariant tests** verifying illegal transitions are rejected, terminal states hold, and invariants survive concurrent or repeated operations.
   - **Exhaustive schema/type/contract verification** (strict schema validation, exhaustive union/enum handling, API/DB constraint parity).

---

## 3. Workflow-Oriented Documentation (End-User or Internal)

Draft or update documentation organized around **logical human (or operator/agent) workflows** for the features introduced or changed — not merely file lists or raw symbol dumps.

### 3A. Detect the Repo's Documentation Surface

Inspect the repository layout before writing:

1. **End-user documentation exists** (e.g., `docs/guides/`, `docs/user/`, `docs/workflows/`, Docusaurus/Mintlify/MkDocs/VitePress/Starlight/help-center docs, or user-facing `README.md` guides):
   - Draft or update **end-user workflow guides** in that established location, matching the repo's tone, formatting, and navigation/sidebar/index files.
2. **No end-user documentation exists** (e.g., backend service, internal platform, SDK, CLI, infra, or agent tooling repo):
   - Document **internally** in the repo's internal docs location (`docs/workflows/`, `docs/guides/`, `docs/architecture/`, `docs/runbooks/`, `docs/`, or `README.md` if no `docs/` directory exists).
   - Frame workflows around the actual consumers: operators, developers, integrators, or AI agents calling the service/CLI/library.

### 3B. Workflow Doc Quality Bar

- Structure each workflow around: **Goal / When to use** → **Prerequisites** → **Step-by-step workflow** → **Expected outcome** → **Common errors & recovery**.
- Ground every command, route, UI control, flag, payload, and error message in the **final remediated implementation** — verify directly against code and passing E2E tests.
- Update any relevant index, TOC, sidebar, `README.md`, or `docs/feature-matrix.md` links in the same pass.

---

## 4. Subagent Dispatch & Mandatory Teardown

Run two focused subagent passes via `invoke_subagent` (obeying `rules/AGENTS.md` reactive wakeup and mandatory `manage_subagents(Action: "kill", ...)` immediately on completion):

### Pass A — Adversarial Flow Verifier & Remediator

- **Subagent**: `work-exec-neon` (`Model: "inherit"`, Neon Medium/High) for `cross-repo-spec`, complex state machines, security/auth, or multi-module workflows; `work-exec` (Hydrogen High) for standard single-repo changes.
- **Role**: `"Adversarial Flow Verifier"`
- **Brief must include**:
  - Target repo/worktree path(s) and OpenSpec delta spec / `contextFiles` paths
  - Explicit mandate: challenge correctness of the implementation against specs and logical user/agent workflows — **do not** write tests just to match current behavior
  - Remediate unclear, awkward, incomplete, or poorly implemented behavior directly in code
  - Add/extend repo-appropriate E2E flow tests + formal/property-based/invariant verification and run them until green
  - Return a concise structured summary: (1) implementation challenges & remediations applied, (2) E2E flow tests added/updated & run results, (3) formal/invariant checks run, (4) any unresolvable product/design blocker requiring user input
- **Teardown**: End the spawn turn with zero tool calls; immediately call `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` when its `<SYSTEM_MESSAGE>` arrives.

### Pass B — Workflow Documenter

- **Run after Pass A** so documentation reflects the final remediated and verified behavior. (In multi-repo or multi-surface runs with disjoint doc roots, Pass B may fan out across disjoint repos/doc surfaces.)
- **Subagent**: `work-exec` (Hydrogen High; or `Model: "inherit"` under `--claude`).
- **Role**: `"Workflow Documenter"`
- **Brief must include**:
  - Target repo/worktree path(s), OpenSpec delta specs, and Pass A's summary of remediated behavior and verified workflows
  - Instruction to detect whether the repo has end-user docs or internal-only docs, and draft/update workflow-oriented documentation for logical human (or operator/agent) workflows in the repo-appropriate location + update doc indexes/nav
  - Return the list of created/updated doc files and the workflows documented
- **Teardown**: End the spawn turn with zero tool calls; immediately call `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` when its `<SYSTEM_MESSAGE>` arrives.
