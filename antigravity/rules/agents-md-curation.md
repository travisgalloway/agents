---
trigger: model_decision
description: Global guidance and canonical template for creating, auditing, or curating a repository's AGENTS.md (or CLAUDE.md / GEMINI.md).
---

# Curating Repository `AGENTS.md`

When creating, auditing, or updating a repository's `AGENTS.md` (or symlinked `CLAUDE.md` / `GEMINI.md`):

- **Keep `AGENTS.md` dense, scannable, and honest (<100 lines):** Apply the deletion test — omit anything an agent can discover from `ls` or manifests. Derive every command and path from actual configs, never invent aspirational commands.
- **Keep deep reference material out of `AGENTS.md`:** Link to scoped reference docs (`docs/architecture.md`, `docs/ui-norms.md`, global/repo testing rules, and a canonical test file to mirror) so agents load only what they need without blowing the ~150–200 instruction budget.
- **Update in place when reality changes:** Whenever a build/test command, boundary, or canonical reference changes, update `AGENTS.md` in the same commit.

## Canonical `AGENTS.md` Template

```markdown
# AGENTS.md

## Commands

- **Build:** `[e.g. go build ./... | pnpm build | swift build]`
- **Lint & Format:** `[e.g. ruff check && ruff format --check | golangci-lint run | pnpm biome check]`
- **Single test (default during iteration):** `[e.g. pytest path/to/test.py -k name | go test ./pkg -run TestName | pnpm vitest run path/to/file.ts -t "name"]`
- **Full test suite (run before finishing):** `[e.g. pytest | go test ./... | pnpm test]`

## Hard Boundaries

- **Complete E2E slices only:** Do not leave stubs, TODOs, dead UI controls, or half-wired paths.
- **Minimal diff:** Implement only what is needed. Avoid speculative abstractions, unrelated refactors, or extra files.
- **Follow repo norms:** Match neighboring code patterns, error handling, formatting, and documentation conventions.

## Testing Summary

- **Extend existing tests first:** Before writing a new test function or file, check existing tests for the module and add a new condition, assertion, or table/parameterized case where it fits.
- **Test behavior, not implementation:** Every test must catch a plausible bug on a public contract. Never test private helpers, compiler-guaranteed types, or mock call sequences.
- **Prune as you go:** Delete or consolidate redundant, vacuous, or obsolete tests when modifying a module.

## Scoped References (Read Before Touching These Areas)

- Architecture & data flow: `docs/architecture.md`
- UI components, typography & states: `docs/ui-norms.md`
- Detailed testing rules & stack patterns: `~/.gemini/config/plugins/workflow-suite/rules/testing.md` (or repo `.agents/rules/testing.md` if customized)
- OpenSpec (when present): `openspec/project.md`, active `openspec/changes/`, and tracking mode in `openspec/config.yaml` (single-repo native sub-issues vs. multi-repo GitHub Project v2; in multi-repo sibling repos, point to `../openspec/project.md` and `../openspec/changes/`)
- Canonical test example to mirror: `[path/to/best_example_test]`
```
