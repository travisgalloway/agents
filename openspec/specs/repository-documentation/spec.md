# repository-documentation Specification

## Purpose

Keeps the repository's top-level `README.md` accurate and aligned with the current active toolchain, clearly stating that Antigravity is the primary daily driver as of Nov 2026 and that Claude Code skills and configuration are stale.

## Requirements

### Requirement: Accurate primary toolchain status in README
The top-level `README.md` SHALL clearly state that Antigravity (`antigravity/` `workflow-suite` plugin) is the primary daily driver as of Nov 2026 and that the `claude/` skills and configuration are stale (retained for historical reference only).

#### Scenario: Reader opens README.md
- **WHEN** a reader inspects `README.md`
- **THEN** the opening overview identifies Antigravity as the primary daily driver as of Nov 2026, documents the `antigravity/` layout, installation (`install/antigravity.sh`), validation (`agy plugin validate`), and test suite (`antigravity/tests/run-all.sh`), and clearly marks `claude/` as stale/legacy rather than active
