# Repository Guide (`agents`)

## Active Toolchain Status
- **Primary daily driver (as of Nov 2026):** **Antigravity CLI** (`antigravity/` `workflow-suite` plugin) and **Gemini Chat**.
- **Archived / Stale:** All skills, hooks, agents, and installers under `claude/` (and `docs/claude-*.md`, `install/claude.sh`, `install/install-hooks.sh`) are **archived** and no longer actively maintained. Do not spend effort updating `claude/` unless explicitly asked.
- **Reserved:** `gemini/` is reserved for non-plugin Gemini CLI configuration.

## Layout & Key Paths
- `antigravity/` — Active Antigravity plugin (`plugin.json`, `hooks.json`, `skills/`, `agents/`, `rules/`, `scripts/`, `templates/`, `tests/`).
- `install/antigravity.sh` — Symlinks `antigravity/` into `~/.gemini/config/plugins/workflow-suite`, merges `hooks.json` into `~/.gemini/config/hooks.json`, and runs `agy plugin validate --strict`.
- `openspec/` — Main OpenSpec specifications (`openspec/specs/`) and archived changes (`openspec/changes/archive/`).
- `templates/` — Starter CI workflow (`ci-hybrid-workflow.yml`, kept in sync with `antigravity/templates/ci-hybrid-workflow.yml`).

## Conventions & Verification
- Every `antigravity/skills/*/SKILL.md` body must stay `<= 24,000` bytes and use only documented frontmatter keys (`name`, `description`).
- Subagent definitions in `antigravity/agents/*.md` are **model-independent** (`model: inherit`) and route via `invoke_subagent`'s native `Model: "inherit" | "flash" | "pro"` capability tiers rather than hardcoded model IDs.
- All scripts under `antigravity/scripts/` must be executable (`chmod +x`), pass `bash -n`, and avoid macOS/Linux portability traps (try GNU `stat -c` before BSD `stat -f`).
- Run full verification before finishing any change:
  ```bash
  bash antigravity/tests/run-all.sh
  openspec validate --specs
  ```
- After adding or removing tracked files under `antigravity/`, re-run `bash install/antigravity.sh install` so symlinks in `~/.gemini/config/plugins/workflow-suite` stay in sync.
