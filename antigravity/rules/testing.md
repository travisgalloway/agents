---
trigger: model_decision
description: Testing rules for writing, modifying, or reviewing tests: anti-bloat principles, LLM test-strength gates (anti-tautology, mutation check, property-based testing, DAMP, state-over-interaction, hermeticity), stack-specific patterns (Go, Python, TypeScript/React, Swift), and pre-finish audit.
---

# Testing Rules

## Core Anti-Bloat & Test-Strength Principles

1. **Leverage and extend existing tests first (DAMP, not DRY):**
   - Before creating a new test function or test file, read the existing tests covering that module.
   - Prefer adding a case to an existing table-driven/parameterized test, adding an assertion to an existing behavioral test, or reusing existing **fixtures/factories** (not opaque shared assertion helpers or control-flow loops — keep each test readable top-to-bottom).
   - Only create a new test function when testing a genuinely distinct behavior or failure mode that does not fit an existing test.
2. **Plausible-bug & mutation gate:**
   - Every test or added assertion must answer: *"What plausible bug makes this fail?"*
   - Perform a **mental mutation check**: verify that flipping a comparison (`<` vs `<=`), inverting a boolean, or dropping a side effect causes a test to fail. For high-risk logic (auth, billing, state machines), consider diff-scoped mutation testing (`cargo mutants --in-diff`, `stryker --incremental`, `mutmut --paths-to-mutate`).
   - Reject "change-detector" tests that only verify internal helper calls or break on behavior-preserving refactors.
3. **Assertion strength & anti-tautology gate:**
   - Ban **assertion-free / existence-only tests** (`expect(res).toBeDefined()`, "doesn't throw" without checking resulting state/output) unless crash-resistance on malformed input is the explicit contract.
   - Ban **tautological tests** that recompute expected outputs with the same formula as production code or merely assert mocked return values (`test-the-mock`).
   - Prefer **state verification over interaction verification** (assert observable outputs/state rather than `assert_called_with` / `toHaveBeenCalledTimes`; reserve interaction assertions strictly for external side effects like webhooks, emails, or audit logs).
4. **Test public contracts, not internals:**
   - Test user-visible outcomes and public APIs. Do not test private/unexported functions directly.
   - Rely on static types, linters, and schema validators as the base layer (Testing Trophy): do not write tests for what the compiler/typechecker already enforces.
5. **Strict test budget & property-based testing:**
   - Default to 1 test per acceptance criterion plus genuine boundary/error cases (empty, invalid input, failure paths).
   - For parsers, serializers, normalizers, or invariant-heavy pure logic, prefer **1 property-based test** (`Hypothesis`, `fast-check`, `proptest`, `rapid`) over sprawling example tables.
   - Minimize mocks: prefer real dependencies or lightweight in-memory fakes. If a test needs >2–3 mocks, rewrite it as an integration test or delete it.
6. **Hermeticity & test pyramid protection:**
   - Unit tests must be deterministic and hermetic: forbid wall-clock `sleep`/`setTimeout`, real network calls, unseeded randomness, or shared mutable global state.
   - Keep committed E2E/browser tests reserved for critical user journeys; push validation down to fast unit/integration tests and use one-off browser checks for visual/UX verification.
7. **Prune before adding:**
   - When modifying a module, audit its existing tests and delete or merge duplicates, tautologies, or tests coupled to removed internals.

## Stack-Specific Patterns

### Go
- **Extend tables:** Add new rows to existing `[]struct{ ... }` table-driven tests (`t.Run`) instead of creating new `Test*` functions.
- **Fakes over mocks:** Prefer small hand-written fakes or real local structs over generated mock assertions (`EXPECT().Call()`).
- **Targeted runs:** Use `go test ./path/to/pkg -run TestName/CaseName` during iteration.

### Python (`pytest`)
- **Extend parametrization:** Append new cases to existing `@pytest.mark.parametrize` decorators or add assertions to existing behavioral tests.
- **Reuse fixtures:** Use existing `conftest.py` fixtures instead of duplicating setup boilerplate.
- **Avoid over-mocking:** Prefer real objects, lightweight fakes, or `TestClient` over deep `unittest.mock.patch` chains that mirror implementation structure.
- **SSE / `httpx.ASGITransport` streaming invariant:** `ASGITransport.handle_async_request()` executes the app to completion before returning the `Response` to `client.stream("GET", ...)`, so a `break` inside `aiter_lines()` is unreachable for infinite generators. Trigger generator termination from a concurrent `asyncio.create_task(...)` started *before* entering `async with client.stream(...)` (or cap `max_events` / test via `anext()`), wrapped in `asyncio.wait_for(..., timeout=5.0)`.
- **Targeted runs:** Use `pytest path/to/test.py -k "test_name"` during iteration.

### TypeScript / React (`Vitest` & Playwright)
- **Extend tables & flows:** Append cases to `test.each` / `it.each` blocks, or add assertions to existing component interaction tests instead of adding separate single-assertion tests.
- **Query like a user:** Assert on accessible roles, labels, and visible text rather than internal state, CSS classes, or large snapshots.
- **Keep Playwright lean:** Add assertions to existing critical-path specs where possible; do not add new Playwright specs for logic already covered by unit/component tests.
- **Targeted runs:** Use `pnpm vitest run path/to/file.test.ts -t "case name"` during iteration.

### Swift (`Swift Testing` / `XCTest`)
- **Extend parameterized tests:** Prefer Swift Testing `@Test(arguments: ...)` and append new inputs/conditions to existing argument lists instead of adding separate `@Test` functions.
- **Test state & contracts:** Test public types, view models, and state transitions rather than private SwiftUI view internals.
- **Value types over mock protocols:** Prefer concrete value types or minimal in-memory fakes over introducing mock-only protocols.

## Pre-Finish Audit

Before marking work complete, verify:
- [ ] New coverage extended existing tests wherever natural rather than proliferating new test functions.
- [ ] Every added or modified test kills a plausible mutation/bug on a public contract (no assertion-free or tautological tests).
- [ ] No compiler-redundant checks, private-helper tests, brittle mock call-order assertions, or `sleep`/network flakiness were added.
- [ ] New/modified async or concurrency tests pass deterministically on repeated runs.
- [ ] Any obsolete or overlapping tests in touched files were consolidated or deleted.
