# Part C. Codebase norms in AGENTS.md / CLAUDE.md

Load this **once per repository**, when its `AGENTS.md` / `CLAUDE.md` has no norms section or a stale one.
Revisit when the stack changes.

A definition of done is only checkable if the codebase's conventions are written down. Otherwise
every issue re-litigates where files go, which test runner to use, and what an error response
looks like.

## C1. Derive the norms, do not invent them

**Read the repository before writing anything:**

- Package manifests and lockfiles, for the stack and versions
- Config for the linter, formatter and typechecker
- The test setup, and how suites are actually invoked
- The directory layout, and where recent features actually landed
- Two or three recent merged changes, to see the real house style rather than the aspirational one

Where the codebase is **inconsistent**, say so and ask which way is correct rather than silently
picking one. Where it is **consistent**, describe what is already true. A norms file that
documents an aspiration instead of the code is worse than no norms file, because every future task
trusts it.

## C2. What to write

Follow the canonical thin `AGENTS.md` template in `rules/agents-md-curation.md` (**target <100 lines**):
- **Commands**: exact Build, Lint & Format, Single test (default during iteration), and Full test suite commands.
- **Hard Boundaries**: complete E2E slices only, minimal diff, follow repo norms.
- **Testing Summary**: extend existing tests first, test behavior not implementation, prune as you go.
- **Repo map** (≤40 lines if needed): layout, entry points, and where each concern lives — omit anything obvious from `ls`.
- **Scoped References**: link out to `docs/architecture.md` (API contracts, DB migrations, state management, logging), `docs/ui-norms.md` (UI primitives, states, Playwright selectors), `docs/feature-matrix.md` / `docs/test-plan.md`, global/repo testing rules (`~/.gemini/config/plugins/workflow-suite/rules/testing.md`), and a canonical test file to mirror. Do **not** stuff deep architecture manuals into `AGENTS.md`.

## C3. Write the shared definition of done into AGENTS.md / CLAUDE.md

Add a section stating that **every functionality request — whether it arrives as an issue, a
design doc, or a message in a chat — must have an explicit definition of done before
implementation starts**, and that the default criteria are the ones in `decomposition.md` §A2.
Include the template **inline** so nobody has to go looking for it, and state the discovery rule:
fix reasonably small or tangential findings in the current work branch, and open GitHub issues for
decisions or large refactors/remediations outside the scope of the current change (no markdown
parking lots).

State the escalation plainly: **if a request arrives without criteria, the first step is to write
them and confirm them, not to start coding.**

## C4. Keep it honest

`AGENTS.md` / `CLAUDE.md` is load bearing, so **stale content is worse than missing content**.

- When you change a convention as part of an issue, update the norms **in the same change**.
- When you notice `AGENTS.md` / `CLAUDE.md` contradicts the codebase, fix it in the current branch
  if small, or open a GitHub issue if it requires a decision or broader remediation.

## Scope note

Writing the norms section is itself a task, and it obeys Part B: it is **not** a licence to
perform large refactors of the codebase while reading. Document what is true, and open GitHub
issues for architectural inconsistencies that require a decision or large refactor.
