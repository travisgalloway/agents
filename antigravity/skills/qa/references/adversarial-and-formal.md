# Adversarial QA, Anti-Rubber-Stamp Oracles & Formal Verification

Prevent the **"photographic test fallacy"** (writing tests that merely mirror whatever the current code does) by decoupling the oracle from the implementation and escalating through a risk-proportional formal verification ladder.

---

## 1. Spec-First Adversarial Oracle Protocol

1. **Build the QA Charter *before* reading implementation internals:**
   - Read the OpenSpec delta specs (`proposal.md`, `specs/*/spec.md`), GitHub issue acceptance criteria, PR description, or Diátaxis workflow docs first.
   - List the logical human or agent workflows, invariants, boundary conditions, and failure modes that **must** hold.
2. **Challenge the implementation against the charter:**
   - Ask: *Does this workflow make sense to a real user or agent? Are defaults safe? Are error messages actionable? What happens on empty input, duplicate submission, stale state, missing permissions, partial upstream failure, or concurrent writes?*
   - **Never** weaken an assertion or rationalize a confusing flow just to get a green run.
   - **Never** over-mock away real integration boundaries; prefer real dependencies, lightweight fakes, or Testcontainers (`rules/testing.md`).
3. **Remediate vs. Report:**
   - In `--fix` mode: fix root-cause implementation defects directly in code, add a minimal regression/invariant test (`rules/testing.md`), and re-run the live workflow to confirm `PASS`.
   - In `--report-only` mode: record `FAIL` with exact minimal repro steps (`curl`, CLI invocation, Playwright trace, or failing input seed) without editing repository files.
   - Pause and ask the user **only** when a defect reflects genuine product or architectural ambiguity that cannot be resolved from the spec and codebase.

---

## 2. Tiered Formal & Invariant Verification Ladder

Select the highest tier warranted by the change's risk and the repository's existing tooling:

| Tier | When to Apply | Techniques & Tools | What It Catches |
|---|---|---|---|
| **Tier 0 — Structural & Contract** | **Always** (standard `/qa`) | Strict schema validation (Zod, Pydantic, OpenAPI, Protobuf, GraphQL), exhaustive union/enum handling, API/DB constraint parity, boundary & error-envelope assertions | Invalid payloads accepted, missing validation, schema/code drift, unhandled 500s |
| **Tier 1 — Stateful Property-Based & API Fuzzing** | **Default** for state machines, parsers, serializers, normalizers, or HTTP/GraphQL APIs | **Python:** Hypothesis `RuleBasedStateMachine` (`@initialize`, `@rule`, `@precondition`, `@invariant`)<br>**TypeScript:** `fast-check` (`ICommand` + `fc.modelRun`)<br>**Rust:** `proptest` · **Go:** `rapid`<br>**APIs:** Schemathesis stateful mode (`phases = ["examples", "coverage", "fuzzing", "stateful"]`) | Operation-ordering bugs, broken round-trips, idempotency violations, state corruption, unhandled edge payloads (with automatic shrinking to minimal repros) |
| **Tier 2 — Diff-Scoped Mutation & Bounded Model Checking** | **`--deep` mode** or high-risk logic (auth, billing, permissions, parsers, `unsafe` Rust) | **JS/TS/.NET:** `npx stryker run --incremental`<br>**Rust:** `git diff <base>...HEAD > pr.diff && cargo mutants --in-diff pr.diff --in-place` · **Kani** (`kani::any()` proof harnesses)<br>**Go:** `gremlins unleash --diff "<base>"`<br>**Python:** `mutmut run --paths-to-mutate="<changed>"` | Tautological/weak tests that survive flipped comparisons, inverted booleans, or dropped side effects; panics/overflows/UB in bounded Rust state spaces |
| **Tier 3 — Protocol Specs & Deterministic Simulation** | Repos with existing formal specs or distributed/consensus/concurrency protocols | **Quint / TLA+** model checking (`quint run` / `quint verify`), **Alloy**, **Z3/SMT**, **Deterministic Simulation Testing (DST)** with seedable schedulers | Deadlocks, split-brain races, liveness/safety violations across interleaved schedules |

---

## 3. Mutation & Regression Lock-In Checklist

Before marking a remediated defect `PASS`:
- [ ] Every new or updated test kills a plausible mutation on a public contract (`rules/testing.md`).
- [ ] Existing test suites were extended where natural (table-driven/parameterized cases or existing E2E specs) rather than proliferating redundant test files.
- [ ] No functional assertion was loosened to match buggy output.
- [ ] Live re-verification passed after the final code edit.
