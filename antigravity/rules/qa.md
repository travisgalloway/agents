---
trigger: model_decision
description: Runtime QA and adversarial verification rules: evidence-over-assertion bar, spec-first anti-rubber-stamp oracle discipline, bounded fix-and-retest with regression lock-in, and clean server/process teardown. Apply whenever running live QA, verifying user/agent workflows, or validating a branch/PR/release before sign-off.
---

# Runtime QA Rules

Complement `rules/testing.md` (automated test code quality) and `rules/AGENTS.md` (orchestration invariants) during live verification and exploratory QA.

## 1. Evidence-Over-Assertion Bar

- **Never mark a workflow `PASS` from static code reading alone.** Require concrete runtime evidence: command exit code, HTTP status + response payload, Playwright/browser DOM + console/network check, or simulator/device snapshot.
- **Report honest verdicts for every tested flow:**
  - `PASS` — observed live with concrete runtime evidence.
  - `FAIL` — reproduced with minimal repro steps and captured evidence (trace, screenshot, `curl`, or CLI output).
  - `BLIND` — could not be observed (missing credentials, unavailable external service, no simulator/runtime). **Never** report `BLIND` as `PASS` or `clean`.

## 2. Adversarial Oracle Discipline (Anti-Rubber-Stamp)

- **Derive the test oracle from specs and user/agent intent first** (OpenSpec deltas, issue acceptance criteria, PR intent, Diátaxis workflow guides) — never by reading the implementation and asserting whatever it currently does.
- **Challenge correctness, ergonomics, and failure modes:** Probe empty/missing/malformed inputs, auth/tenant boundaries, double-submit/idempotency, state transitions, error clarity, and recovery paths.
- **Never paper over broken behavior:** Do not weaken assertions, over-mock away real boundaries, or document workarounds for unclear UX or poorly implemented code. Remediate the implementation directly (or report `FAIL` in `--report-only` mode).
- **Locator healing vs. functional assertions:** Updating a brittle selector after an intentional UI change is acceptable; altering an expected outcome to match buggy code is forbidden.

## 3. Bounded Remediation & Regression Lock-In

- **Cap fix-and-retest loops** at 2–3 rounds per target to avoid infinite churn. If a defect remains unresolved after the cap, stop and report the exact blocker and evidence.
- **Lock every confirmed bug fix** with a minimal, high-signal regression or invariant test following `rules/testing.md` (anti-tautology, mental mutation check, DAMP over DRY) and re-verify the live flow until `PASS`.
- **Scope disposition (`rules/AGENTS.md` §4):** Fix small or tangential in-scope defects directly on the active branch; file a GitHub issue (`gh issue create`) with repro steps and `file:line` context for large out-of-scope refactors or product decisions. Never park findings in a dead markdown file.

## 4. Runtime & Process Hygiene

- **Ephemeral artifacts stay out of git:** Write QA traces, screenshots, logs, and reports under `.agents/qa/<run>/` (never tracked repository directories).
- **Bound and clean up all spawned processes:** Wrap probes with `scripts/lib/run-with-timeout.sh`. Capture dev server PIDs (`$!`), terminate descendants (`pgrep -P`) on every exit path, and verify via `ps` before returning.
- **Zero global system mutation:** Prefer tools already installed in the repo or on `PATH`; never run `npm install -g` or mutate global toolchains during QA.
